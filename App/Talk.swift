import ActivityKit
import AVFoundation
import AriKit
import LiveKit
import SwiftUI
import UIKit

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
    @Published private(set) var doing = "" { didSet { if doing != oldValue { updateCard() } } }        // what Ari's side reports: listening, thinking or speaking
    @Published private(set) var muted = false { didSet { if muted != oldValue { updateCard() } } }
    @Published private(set) var chat: String?     // known from the start in an old chat, or after the first answer in a new one
    @Published var showing = false
    private(set) var big = false
    @Published private(set) var hears = false     // recording already, while still connecting
    @Published private(set) var photo = ""        // what happened to the last photo
    private var looking: String?                  // the preview on screen, for "make it darker"
    private var lastPreview = ""
    private var room: Room?
    private var card: Activity<TalkAttributes>?   // on the Lock Screen
    private var connecting: Task<Void, Never>?

    var isOn: Bool { state == .connecting || state == .live }

    /// How loud Ari is now, 0 to 1.
    var level: Float { room?.agentParticipant?.audioLevel ?? 0 }

    override private init() {
        super.init()
        Task { for old in Activity<TalkAttributes>.activities where old.id != card?.id { await old.end(nil, dismissalPolicy: .immediate) } }   // the app was closed while talking
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let ended = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue
            if ended { Task { @MainActor in await self?.pickUpAgain() } }
        }
    }

    /// `big` covers the chats, which are still loading when Siri opened the app.
    /// `rang`: you answered Ari's call, so iOS handles the sound (Ringer) and the phone may be locked. `first` is said for you.
    func start(in chat: String?, big: Bool = false, rang: Bool = false, first: String? = nil) async {
        if big, isOn { showing = true }
        guard !isOn, let home = Ari.shared.home else { return }
        state = .connecting   // before anything waits, so a second tap can't start another one
        (lines, doing, muted, showing, photo, lastPreview) = ([], "", false, true, "", "")
        self.chat = chat
        self.big = big
        hears = false
        guard await AVAudioApplication.requestRecordPermission() else {
            await finish(.noMicrophone)
            return
        }
        let room = Room()
        self.room = room
        room.add(delegate: self)
        connecting = Task { await connect(room, home, chat, rang: rang, first: first) }
    }

    func end() async { await finish(nil) }

    func toggleMute() async {
        guard let room, state == .live else { return }
        do {
            _ = try await room.localParticipant.setMicrophone(enabled: muted)
            muted.toggle()
            Ringer.shared.muted(muted)
        } catch {
            await finish(.dropped)
        }
    }

    private func connect(_ room: Room, _ home: Home, _ chat: String?, rang: Bool, first: String?) async {
        do {
            try await listen(to: room)
            let pass = Task { try await ticket(home, chat, rang: rang) }   // meanwhile the app comes on screen
            if rang {
                try await join(room, pass.value)
            } else {
                for _ in 0 ..< 100 where UIApplication.shared.applicationState != .active {   // iOS refuses the microphone until then
                    try await Task.sleep(for: .milliseconds(50))
                }
                // What you say while it's still connecting is recorded, and Ari hears it afterwards.
                try await room.withPreConnectAudio { [weak self] in
                    await self?.nowHears()
                    try await self?.join(room, pass.value)
                }
            }
            guard self.room === room else { return await room.disconnect() }   // ended while connecting
            state = .live
            if !rang { showCard() }   // a call has Apple's own screen
            await tellPreview()
            if let first, !first.isEmpty { _ = await type(first) }
        } catch {
            guard self.room === room else { return await room.disconnect() }
            let denied = (error as? LiveKitError)?.type == .deviceAccessDenied
            await finish(denied ? .noMicrophone : error as? CallProblem ?? .unreachable)
        }
    }

    private var cardNow: ActivityContent<TalkAttributes.ContentState> {
        let word = ["listening": "Listening", "thinking": "Thinking", "speaking": "Speaking"][doing] ?? "Connected"
        return ActivityContent(state: .init(doing: word, muted: muted), staleDate: Date().addingTimeInterval(900))
    }

    private func showCard() {
        guard card == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        card = try? Activity.request(attributes: TalkAttributes(), content: cardNow)
    }

    private func updateCard() {
        guard let card else { return }
        Task { await card.update(cardNow) }   // whatever is true by then
    }

    private func nowHears() {
        hears = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()   // you can start talking without looking
    }

    private func ticket(_ home: Home, _ chat: String?, rang: Bool) async throws -> Ticket {
        let body: Data, answer: URLResponse
        do {
            (body, answer) = try await URLSession.shared.data(for: home.talk(in: chat, rang: rang))
        } catch {
            throw CallProblem.unreachable
        }
        return try home.ticket(status: (answer as? HTTPURLResponse)?.statusCode ?? 0, body: body)
    }

    private func join(_ room: Room, _ ticket: Ticket) async throws {
        try Task.checkCancellation()
        try await room.connect(url: ticket.url, token: ticket.token)
        _ = try await room.localParticipant.setMicrophone(enabled: true)
    }

    /// What Ari's side sends and asks for.
    private func listen(to room: Room) async throws {
        try await room.registerTextStreamHandler(for: "lk.transcription") { [weak self, weak room] reader, from in
            let mine = from == room?.localParticipant.identity
            let id = reader.info.attributes["lk.segment_id"] ?? reader.info.id
            var text = ""
            for try await part in reader {
                text += part
                await self?.show(id, mine: mine, text)
            }
        }
        try await room.registerRpcMethod("ari.where") { _ in
            do {
                return try await Whereabouts.shared.now()
            } catch {
                return "not known. " + ((error as? Whereabouts.Unknown)?.why ?? "The phone couldn't find its location.")   // the server looks for these words
            }
        }
    }

    /// Tells Ari which preview is on screen.
    func look(at preview: PreviewID?, version: Int) async {
        looking = preview.map { "\($0.id) \(version)" }
        await tellPreview()
    }

    private func tellPreview() async {
        guard let room, state == .live, let looking else { return }
        _ = try? await room.localParticipant.sendText(looking, for: "ari.looking")
    }

    /// Typing in the same conversation. Ari still answers out loud.
    func type(_ text: String) async -> Bool {
        guard let room, state == .live, (try? await room.localParticipant.sendText(text, for: "lk.chat")) != nil else { return false }
        show(UUID().uuidString, mine: true, text)
        return true
    }

    /// Ari sees it with the next thing you say.
    func send(_ image: UIImage) async {
        guard let room, state == .live else { return }
        photo = "Sending the photo…"
        let scale = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        do {
            _ = try await room.localParticipant.sendBytes(data, for: "ari.photo")
        } catch {
            photo = "The photo didn't go through."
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
        Ringer.shared.talkEnded(problem)
        if let card {
            self.card = nil
            await card.end(nil, dismissalPolicy: .immediate)
        }
        guard let old = room else {
            if let problem { state = .failed(problem) }
            return
        }
        room = nil
        connecting?.cancel()
        connecting = nil
        state = problem.map(State.failed) ?? .idle
        if problem == nil { showing = false }
        await old.disconnect()
    }
}

extension Notification.Name {
    static let previewChanged = Notification.Name("ari.previewChanged")
}

extension Talk: RoomDelegate {
    nonisolated func room(_ room: Room, participant: Participant, didUpdateAttributes _: [String: String]) {
        let now = participant.attributes
        Task { @MainActor in
            guard room === self.room else { return }
            if let state = now["lk.agent.state"] { doing = state }
            if let id = now["ari.chat"] { chat = id }
            if now["ari.photo"] != nil, photo == "Sending the photo…" { photo = "Ari can see it. Ask away." }
            if let new = now["ari.preview"], new != lastPreview {   // "<id> <changes with every version>"
                lastPreview = new
                Ari.shared.preview = PreviewID("preview/\(new.prefix(16))")
                NotificationCenter.default.post(name: .previewChanged, object: nil)
            }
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
