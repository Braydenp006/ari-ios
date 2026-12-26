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
    @Published private(set) var loud: Bool?       // on the speaker, or on the earpiece; nil with headphones or in the car
    @Published private(set) var working = false   // the agent is busy with something; it carries on after the call
    private(set) var big = false
    @Published private(set) var hears = false     // recording already, while still connecting
    @Published private(set) var photo = ""        // what happened to the last photo
    @Published private(set) var filming: LocalVideoTrack?   // the camera is on, and Ari sees it
    @Published private(set) var sharing = false { didSet { if sharing != oldValue { updateCard() } } }   // Ari sees this phone's screen, in other apps too
    private var picking = false                   // Apple's list of what to share is open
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
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.findSpeaker() }
        }
    }

    /// `big` covers the chats, which are still loading when Siri opened the app.
    /// `rang`: Ari called, so it says why. `answered`: you picked up a call, so the phone may be locked. `first` is said for you.
    /// The Talk button in the top right. `chat` is the one on screen.
    func open(in chat: String? = nil) {
        if isOn { showing = true } else { Task { await start(in: chat) } }
    }

    func start(in chat: String?, big: Bool = false, rang: Bool = false, answered: Bool = false, first: String? = nil) async {
        if big, isOn { showing = true }
        if !answered, !isOn, Ari.shared.home != nil, Ringer.shared.inCar, await Ringer.shared.ringBack(in: chat, first: first) { return }
        guard !isOn, let home = Ari.shared.home else { return }
        state = .connecting   // before anything waits, so a second tap can't start another one
        (lines, doing, muted, showing, photo, lastPreview, working) = ([], "", false, true, "", "", false)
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
        connecting = Task { await connect(room, home, chat, rang: rang, answered: answered, first: first) }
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

    func toggleSpeaker() { speaker(loud != true) }

    private func speaker(_ on: Bool) {
        if Ringer.shared.hasCall {
            guard !on || AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType == .builtInReceiver else { return findSpeaker() }   // never away from headphones
            try? AVAudioSession.sharedInstance().overrideOutputAudioPort(on ? .speaker : .none)
        } else {
            AudioManager.shared.isSpeakerOutputPreferred = on
        }
        findSpeaker()
    }

    private func findSpeaker() {
        let now = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType
        loud = now == .builtInSpeaker ? true : now == .builtInReceiver ? false : nil
    }

    private func connect(_ room: Room, _ home: Home, _ chat: String?, rang: Bool, answered: Bool, first: String?) async {
        do {
            try await listen(to: room)
            let pass = Task { try await ticket(home, chat, rang: rang) }   // meanwhile the app comes on screen
            if answered {
                try await join(room, pass.value)
            } else {
                for _ in 0 ..< 100 where UIApplication.shared.applicationState != .active {   // iOS refuses the microphone until then
                    try await Task.sleep(for: .milliseconds(50))
                }
                let isCall = await Ringer.shared.begin()
                try Task.checkCancellation()
                if isCall { speaker(true) }   // you're looking at the phone, not holding it to your ear
                // What you say while it's still connecting is recorded, and Ari hears it afterwards.
                try await room.withPreConnectAudio { [weak self] in
                    await self?.nowHears()
                    try await self?.join(room, pass.value)
                }
            }
            guard self.room === room else { return await room.disconnect() }   // ended while connecting
            state = .live
            Ringer.shared.connected()
            findSpeaker()
            if !answered { showCard() }   // a call you answered has Apple's own screen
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
        return ActivityContent(state: .init(doing: sharing ? "\(word), sees your screen" : word, muted: muted), staleDate: Date().addingTimeInterval(900))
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

    /// Ends what the agent is doing, not the conversation.
    func stopWork() async {
        guard let room, state == .live else { return }
        _ = try? await room.localParticipant.sendText("stop", for: "ari.stop")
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

    /// While it's on, Ari gets one picture with everything you say. A few frames a second are enough, also on a slow connection.
    func film(_ on: Bool) async {
        guard let room, state == .live, on != (filming != nil) else { return }
        if on { await share(false) }
        photo = ""
        do {
            let allowed = on ? await AVCaptureDevice.requestAccess(for: .video) : true
            guard allowed else {
                photo = "Ari can't use the camera. Turn it on in Settings, under Apps, Ari."
                return
            }
            let made = try await room.localParticipant.setCamera(enabled: on, captureOptions: CameraCaptureOptions(position: .back, dimensions: .h720_169, fps: 15),
                                                                 publishOptions: VideoPublishOptions(encoding: VideoEncoding(maxBitrate: 500_000, maxFps: 5), simulcast: false))
            guard self.room === room else { return }
            filming = on ? made?.track as? LocalVideoTrack : nil
        } catch {
            filming = nil
            photo = on ? "The camera didn't start." : "The camera didn't stop. End the call to be sure."
        }
    }

    /// Like the camera, but the phone's own screen. iOS asks what to share and shows that it's on. It carries on in other apps, until you stop it or the call ends.
    func share(_ on: Bool) async {
        guard #available(iOS 27.0, *), let room, state == .live, on != sharing, !picking else { return }
        photo = ""
        if on { await film(false) }   // one picture at a time
        picking = true
        defer { picking = false }
        do {
            _ = try await room.localParticipant.set(source: .screenShareVideo, enabled: on, captureOptions: ScreenShareCaptureOptions(dimensions: Dimensions(width: 828, height: 1792)),
                                                    publishOptions: VideoPublishOptions(screenShareEncoding: VideoEncoding(maxBitrate: 1_000_000, maxFps: 5), simulcast: false))
            guard self.room === room else { return }
            sharing = on && room.localParticipant.isScreenShareEnabled()   // it can be stopped from iOS's own button meanwhile
        } catch {
            guard self.room === room else { return }
            if !on { photo = "Sharing didn't stop. End the call to be sure." } else if (error as? LiveKitError)?.type != .cancelled { photo = "The screen couldn't be shared." }
        }
    }

    func turnCamera() async { _ = try? await (filming?.capturer as? CameraCapturer)?.switchCameraPosition() }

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
        filming = nil
        sharing = false
        connecting?.cancel()
        connecting = nil
        state = problem.map(State.failed) ?? .idle
        if problem == nil { showing = false }
        await old.disconnect()
        if working, UIApplication.shared.applicationState == .active { await Agents.shared.refresh(leaving: true) }   // it's still at it: the Lock Screen gets its Stop button
        working = false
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
            working = now["ari.work"] == "1"
            if now["ari.photo"] != nil, photo == "Sending the photo…" { photo = "Ari can see it. Ask away." }
            if let new = now["ari.preview"], new != lastPreview {   // "<id> <changes with every version>"
                lastPreview = new
                Ari.shared.preview = PreviewID("preview/\(new.prefix(16))")
                NotificationCenter.default.post(name: .previewChanged, object: nil)
            }
        }
    }

    /// Also when you stop it with iOS's own button.
    nonisolated func room(_ room: Room, participant _: LocalParticipant, didUnpublishTrack publication: LocalTrackPublication) {
        guard publication.source == .screenShareVideo else { return }
        Task { @MainActor in if room === self.room { sharing = false } }
    }

    /// LiveKit reconnects by itself after a short gap. This is when it has given up, or Ari's side stopped.
    nonisolated func room(_ room: Room, didDisconnectWithError _: LiveKitError?) {
        Task { @MainActor in
            guard room === self.room, state == .live else { return }
            await finish(.dropped)
        }
    }
}
