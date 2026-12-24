import AVFoundation
import AriKit
import CallKit
import LiveKit
import PushKit

/// Every conversation is a call to iOS, so it has Apple's banner and controls: Ari ringing you, or you pressing Talk.
/// In the car Talk makes Ari ring you, because a call you start from an app may not show on the car's screen.
/// The server sends a notification by itself when nobody answers: answering clears the message it came from.
@MainActor
final class Ringer: NSObject {
    static let shared = Ringer()

    private struct Call {
        let id: UUID
        let chat: String
        let notice: String
        var answered = false
        var mine = false       // you started it, so Ari doesn't open with why it called
        var rung = false
        var first: String?     // said for you once it's connected
    }

    private var call: Call?
    private var soundOn = false   // iOS gave the call the sound
    private var registry: PKPushRegistry?
    private let provider: CXProvider

    override private init() {
        let setup = CXProviderConfiguration()
        setup.supportedHandleTypes = [.generic]
        setup.maximumCallGroups = 1
        setup.maximumCallsPerCallGroup = 1
        setup.supportsVideo = false
        setup.includesCallsInRecents = false   // calling back from there wouldn't do anything
        provider = CXProvider(configuration: setup)
        super.init()
        provider.setDelegate(self, queue: nil)   // nil means the main queue
    }

    /// On every launch, also when iOS starts the app in the background for a call.
    func listen() {
        guard registry == nil else { return }
        let new = PKPushRegistry(queue: .main)
        new.delegate = self
        new.desiredPushTypes = [.voIP]
        registry = new
    }

    /// The conversation is over, whoever ended it.
    func talkEnded(_ problem: CallProblem?) {
        guard let old = call, old.answered else { return }
        provider.reportCall(with: old.id, endedAt: nil, reason: problem == nil ? .remoteEnded : .failed)
        close()
    }

    func muted(_ on: Bool) {
        guard let call, call.answered else { return }
        CXCallController().request(CXTransaction(action: CXSetMutedCallAction(call: call.id, muted: on))) { _ in }
    }

    /// iOS handles the sound now, not LiveKit.
    var hasCall: Bool { call?.answered == true }

    var inCar: Bool { AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .carAudio } }

    /// You pressed Talk. False when iOS wouldn't make it a call: then it goes on without one.
    func begin() async -> Bool {
        guard call == nil else { return false }
        let new = Call(id: UUID(), chat: "", notice: "", answered: true, mine: true)
        call = new
        soundOn = false
        do {
            try await CXCallController().request(CXTransaction(action: CXStartCallAction(call: new.id, handle: CXHandle(type: .generic, value: "Ari"))))
        } catch {
            if call?.id == new.id { close() }
            return false
        }
        for _ in 0 ..< 60 {
            guard call?.id == new.id else { return false }   // ended meanwhile
            if soundOn { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        provider.reportCall(with: new.id, endedAt: nil, reason: .failed)
        close()
        return false
    }

    /// The conversation you started is on.
    func connected() {
        guard let call, call.mine, !call.rung else { return }
        provider.reportOutgoingCall(with: call.id, connectedAt: nil)
    }

    /// You pressed Talk in the car: Ari rings, and you answer on the car's screen.
    func ringBack(in chat: String?, first: String?) async -> Bool {
        guard call == nil else { return true }   // it's ringing already
        await withCheckedContinuation { done in ring(chat: chat, notice: nil, mine: true, first: first) { done.resume() } }
        return call != nil
    }

    private func prepareSound() {
        // The category has to be set before iOS turns the sound on, which it does once the call's action is fulfilled.
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
    }

    private func close() {
        call = nil
        soundOn = false
        ownAudio(false)
    }

    /// During a call iOS decides when the sound may start. The rest of the time LiveKit does it by itself.
    private func ownAudio(_ on: Bool) {
        AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = !on
        try? AudioManager.shared.setEngineAvailability(on ? .none : .default)
    }

    private func ring(chat: String?, notice: String?, mine: Bool = false, first: String? = nil, done: @escaping () -> Void) {
        let new = Call(id: UUID(), chat: chat ?? "", notice: notice ?? "", mine: mine, rung: true, first: first)
        let caller = CXCallUpdate()
        caller.remoteHandle = CXHandle(type: .generic, value: "Ari")
        caller.localizedCallerName = "Ari"
        caller.hasVideo = false
        (caller.supportsHolding, caller.supportsDTMF, caller.supportsGrouping, caller.supportsUngrouping) = (false, false, false, false)
        // iOS insists that every push like this becomes a call, so one that can't be taken is shown and ended at once.
        let possible = call == nil && !Talk.shared.isOn && Ari.shared.home != nil && (new.chat.isEmpty || UUID(uuidString: new.chat) != nil)   // empty: the widget's button
        if possible { call = new }
        provider.reportNewIncomingCall(with: new.id, update: caller) { error in
            Task { @MainActor in
                if !possible {
                    self.provider.reportCall(with: new.id, endedAt: nil, reason: .failed)
                } else if error != nil {   // a Focus is on, for example
                    self.call = nil
                } else {
                    Task {
                        try? await Task.sleep(for: .seconds(40))
                        guard let now = self.call, now.id == new.id, !now.answered else { return }
                        self.provider.reportCall(with: new.id, endedAt: nil, reason: .unanswered)
                        self.call = nil
                    }
                }
                done()
            }
        }
    }
}

extension Ringer: @preconcurrency PKPushRegistryDelegate {
    func pushRegistry(_: PKPushRegistry, didUpdate credentials: PKPushCredentials, for _: PKPushType) {
        let token = credentials.token
        Task { await Ari.shared.register(callToken: token) }
    }

    func pushRegistry(_: PKPushRegistry, didReceiveIncomingPushWith push: PKPushPayload, for _: PKPushType, completion: @escaping () -> Void) {
        ring(chat: push.dictionaryPayload["chat"] as? String, notice: push.dictionaryPayload["notice"] as? String, done: completion)
    }
}

extension Ringer: @preconcurrency CXProviderDelegate {
    func providerDidReset(_: CXProvider) {
        guard let old = call else { return }
        close()
        if old.answered { Task { await Talk.shared.end() } }
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        guard let now = call, now.id == action.callUUID else { return action.fail() }
        call?.answered = true
        ownAudio(true)
        prepareSound()
        action.fulfill()
        Task {
            await Talk.shared.start(in: now.chat.isEmpty ? nil : now.chat, rang: !now.mine, answered: true, first: now.first)
            if let home = Ari.shared.home, !now.notice.isEmpty { _ = try? await Ari.shared.send(home.clear(notice: now.notice)) }
        }
    }

    func provider(_: CXProvider, perform action: CXStartCallAction) {
        guard let now = call, now.id == action.callUUID else { return action.fail() }
        ownAudio(true)
        prepareSound()
        let about = CXCallUpdate()
        about.localizedCallerName = "Ari"
        about.hasVideo = false
        (about.supportsHolding, about.supportsDTMF, about.supportsGrouping, about.supportsUngrouping) = (false, false, false, false)
        provider.reportCall(with: now.id, updated: about)
        provider.reportOutgoingCall(with: now.id, startedConnectingAt: nil)
        action.fulfill()
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        let old = call
        close()
        action.fulfill()
        if old?.answered == true { Task { await Talk.shared.end() } }
    }

    func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        let on = action.isMuted
        action.fulfill()
        Task { if Talk.shared.muted != on { await Talk.shared.toggleMute() } }
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) {
        try? AudioManager.shared.setEngineAvailability(.default)
        soundOn = true
    }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        if call != nil { try? AudioManager.shared.setEngineAvailability(.none) }
    }
}
