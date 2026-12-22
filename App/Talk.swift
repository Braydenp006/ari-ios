import AVFoundation
import AriKit
import LiveKit
import SwiftUI

/// One spoken conversation at a time. It keeps going with the screen locked, because the app may play and record in the background.
@MainActor
final class Talk: NSObject, ObservableObject {
    enum State: Equatable {
        case idle, connecting, live
        case failed(CallProblem)
    }

    struct Line: Identifiable {
        let id: String
        let mine: Bool
        var text: String
    }

    static let shared = Talk()

    @Published private(set) var state = State.idle
    @Published private(set) var lines: [Line] = []
    @Published private(set) var doing = ""        // what Ari's side reports: listening, thinking or speaking
    @Published private(set) var muted = false
    @Published private(set) var chat: String?     // known from the start in an old chat, or after the first answer in a new one
    @Published var showing = false
    private var room: Room?
    private var connecting: Task<Void, Never>?

    var isOn: Bool { state == .connecting || state == .live }

    /// How loud Ari is now, 0 to 1.
    var level: Float { room?.agentParticipant?.audioLevel ?? 0 }

    override private init() {
        super.init()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
            if ended { Task { @MainActor in await self?.pickUpAgain() } }
        }
    }

    func start(in chat: String?) async {
        guard !isOn, let home = Ari.shared.home else { return }
        state = .connecting   // before anything waits, so a second tap can't start another one
        (lines, doing, muted, showing) = ([], "", false, true)
        self.chat = chat
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .failed(.noMicrophone)
            return
        }
        let room = Room()
        self.room = room
        room.add(delegate: self)
        connecting = Task { await connect(room, home, chat) }
    }

    func end() async { await finish(nil) }

    func toggleMute() async {
        guard let room, state == .live else { return }
        do {
            _ = try await room.localParticipant.setMicrophone(enabled: muted)
            muted.toggle()
        } catch {
            await finish(.dropped)
        }
    }

    private func connect(_ room: Room, _ home: Home, _ chat: String?) async {
        do {
            let body: Data, answer: URLResponse
            do {
                (body, answer) = try await URLSession.shared.data(for: home.talk(in: chat))
            } catch {
                throw CallProblem.unreachable
            }
            let ticket = try home.ticket(status: (answer as? HTTPURLResponse)?.statusCode ?? 0, body: body)
            try await room.registerTextStreamHandler(for: "lk.transcription") { [weak self, weak room] reader, from in
                let mine = from == room?.localParticipant.identity
                let id = reader.info.attributes["lk.segment_id"] ?? reader.info.id
                var text = ""
                for try await part in reader {
                    text += part
                    await self?.show(id, mine: mine, text)
                }
            }
            try Task.checkCancellation()
            try await room.connect(url: ticket.url, token: ticket.token)
            _ = try await room.localParticipant.setMicrophone(enabled: true)
            guard self.room === room else { return await room.disconnect() }   // ended while connecting
            state = .live
        } catch {
            guard self.room === room else { return await room.disconnect() }
            await finish(error as? CallProblem ?? .unreachable)
        }
    }

    private func show(_ id: String, mine: Bool, _ text: String) {
        if let index = lines.firstIndex(where: { $0.id == id }) {
            lines[index].text = text
        } else {
            lines.append(Line(id: id, mine: mine, text: text))
        }
    }

    /// After a phone call or an alarm took the sound away.
    private func pickUpAgain() async {
        guard let room, state == .live, !muted else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        _ = try? await room.localParticipant.setMicrophone(enabled: false)
        _ = try? await room.localParticipant.setMicrophone(enabled: true)
    }

    private func finish(_ problem: CallProblem?) async {
        guard let old = room else { return }
        room = nil
        connecting?.cancel()
        connecting = nil
        state = problem.map(State.failed) ?? .idle
        if problem == nil { showing = false }
        await old.disconnect()
    }
}

extension Talk: RoomDelegate {
    nonisolated func room(_ room: Room, participant: Participant, didUpdateAttributes _: [String: String]) {
        let now = participant.attributes
        Task { @MainActor in
            guard room === self.room else { return }
            if let state = now["lk.agent.state"] { doing = state }
            if let id = now["ari.chat"] { chat = id }
        }
    }

    /// LiveKit reconnects by itself after a short gap. This is when it has given up, or Ari's side stopped.
    nonisolated func room(_ room: Room, didDisconnectWithError _: LiveKitError?) {
        Task { @MainActor in
            guard room === self.room, state == .live else { return }
            await finish(.dropped)
        }
    }
}
