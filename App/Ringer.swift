import AVFoundation
import AriKit
import CallKit
import LiveKit
import PushKit

/// Ari ringing you, when you asked for a call. iOS shows it like any phone call, on the Lock Screen and in the car.
/// The server sends a notification by itself when nobody answers: answering clears the message it came from.
@MainActor
final class Ringer: NSObject {
    static let shared = Ringer()

    private struct Call {
        let id: UUID
        let chat: String
        let notice: String
        var answered = false
    }

    private var call: Call?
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

    private func close() {
        call = nil
        ownAudio(false)
    }

    /// During a call iOS decides when the sound may start. The rest of the time LiveKit does it by itself.
    private func ownAudio(_ on: Bool) {
        AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = !on
        try? AudioManager.shared.setEngineAvailability(on ? .none : .default)
    }

    private func ring(chat: String?, notice: String?, done: @escaping () -> Void) {
        let new = Call(id: UUID(), chat: chat ?? "", notice: notice ?? "")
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
        // The category has to be set before iOS turns the sound on, which it does once this action is fulfilled.
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
        action.fulfill()
        Task {
            await Talk.shared.start(in: now.chat.isEmpty ? nil : now.chat, rang: true)
            if let home = Ari.shared.home, !now.notice.isEmpty { _ = try? await Ari.shared.send(home.clear(notice: now.notice)) }
        }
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

    func provider(_: CXProvider, didActivate _: AVAudioSession) { try? AudioManager.shared.setEngineAvailability(.default) }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        if call != nil { try? AudioManager.shared.setEngineAvailability(.none) }
    }
}
