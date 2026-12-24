import ActivityKit
import AriKit
import Foundation

/// Puts agents that are working on the Lock Screen. iOS only lets an app start one while it's open, so an agent
/// that starts with the app closed, such as a scheduled task, doesn't show up until you open Ari.
@MainActor
final class Agents {
    static let shared = Agents()

    private typealias Shown = Activity<AgentAttributes>
    private var following: [String: Task<Void, Never>] = [:]   // agent's ID: passes on Apple's address for it

    /// `leaving`: also show agents that only just started, because the screen is about to turn off.
    func refresh(leaving: Bool = false) async {
        guard let home = Ari.shared.home, ActivityAuthorizationInfo().areActivitiesEnabled,
              let agents: [Working] = await Ari.shared.fetch(home.agents) else { return }
        for shown in Shown.activities where shown.activityState == .active || shown.activityState == .stale {
            if !agents.contains(where: { $0.id == shown.attributes.id }) { await finish(shown, "Finished") }
        }
        for agent in agents where leaving || Int(Date().timeIntervalSince1970) - agent.since >= 8 {
            let known = Shown.activities.first { $0.attributes.id == agent.id }
            // Already stopped or swiped away stays that way.
            if let known, known.activityState != .active, known.activityState != .stale { continue }
            guard let shown = known ?? start(agent) else { continue }
            follow(shown, home)
        }
    }

    private func start(_ agent: Working) -> Shown? {
        guard !gone.contains(agent.id) else { return nil }
        let about = AgentAttributes(id: agent.id, name: agent.name, what: agent.what, since: agent.since, chat: agent.chat)
        let started = try? Shown.request(attributes: about, content: ActivityContent(state: .init(doing: agent.doing), staleDate: Date().addingTimeInterval(660)), pushType: .token)
        if started != nil { gone.insert(agent.id) }
        return started
    }

    private var gone: Set<String> = []   // shown once already, so swiping it away is final

    private func follow(_ shown: Shown, _ home: Home) {
        let id = shown.attributes.id
        guard following[id] == nil else { return }
        following[id] = Task {
            for await token in shown.pushTokenUpdates { _ = try? await Ari.shared.send(home.follow(id, pushToken: token)) }
            following[id] = nil
        }
    }

    func stop(_ id: String) async {
        guard let home = Ari.shared.home, let shown = Shown.activities.first(where: { $0.attributes.id == id }) else { return }
        let answer = try? await Ari.shared.send(home.stop(id))
        if answer == 200 {
            await finish(shown, "Stopped")
        } else if answer == 404 {
            await finish(shown, "Finished")
        } else {
            await shown.update(ActivityContent(state: .init(doing: "Couldn't reach Ari to stop it"), staleDate: Date().addingTimeInterval(660)))
        }
    }

    /// Gone from the Lock Screen right away. What needs you comes as a notification.
    private func finish(_ shown: Shown, _ word: String) async {
        await shown.end(ActivityContent(state: .init(doing: word), staleDate: nil), dismissalPolicy: .immediate)
    }
}
