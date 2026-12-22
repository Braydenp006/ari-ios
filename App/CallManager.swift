import AVFoundation
import AriKit
import CallKit
import LiveKit
import SwiftUI

/// Makes a conversation with Ari a real phone call: it shows on the lock screen and in the car, and iOS keeps it running.
/// CallKit owns the audio, so LiveKit only gets it between didActivate and didDeactivate (LiveKit's own CallKit example does the same).
@MainActor
final class CallManager: NSObject, ObservableObject {
    enum State {
        case idle, connecting
        case live(since: Date)
        case failed(CallProblem)
    }

    static let shared = CallManager()

    @Published private(set) var state = State.idle
    private var call: UUID?
    private var home: Home?
    private var connecting: Task<Void, Never>?
    private let room = Room()
    private let provider: CXProvider
    private let controller = CXCallController()

    var isBusy: Bool { call != nil }

    override private init() {
        let setup = CXProviderConfiguration()
        setup.supportedHandleTypes = [.generic]
        setup.maximumCallGroups = 1
        setup.maximumCallsPerCallGroup = 1
        setup.supportsVideo = false
        setup.includesCallsInRecents = false
        provider = CXProvider(configuration: setup)
        super.init()
        provider.setDelegate(self, queue: nil)   // nil means the main queue
        room.add(delegate: self)
        AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = false
        try? AudioManager.shared.setEngineAvailability(.none)
    }

    func start(_ home: Home) async {
        guard call == nil else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .failed(.noMicrophone)
            return
        }
        guard call == nil else { return }
        let id = UUID()
        call = id
        self.home = home
        state = .connecting
        do {
            try await controller.request(CXTransaction(action: CXStartCallAction(call: id, handle: CXHandle(type: .generic, value: "Ari"))))
        } catch {
            finish(id, .dropped)
        }
    }

    func end() async {
        guard let id = call else { return }
        do {
            try await controller.request(CXTransaction(action: CXEndCallAction(call: id)))
        } catch {
            finish(id, nil)
        }
    }

    private func connect(_ id: UUID, to home: Home) async {
        do {
            let body: Data, answer: URLResponse
            do {
                (body, answer) = try await URLSession.shared.data(for: home.callRequest)
            } catch {
                throw CallProblem.unreachable
            }
            let ticket = try home.ticket(status: (answer as? HTTPURLResponse)?.statusCode ?? 0, body: body)
            try Task.checkCancellation()
            try await room.connect(url: ticket.url, token: ticket.token)
            try Task.checkCancellation()
            try await room.localParticipant.setMicrophone(enabled: true)
            guard call == id else { return await room.disconnect() }
            state = .live(since: Date())
            provider.reportOutgoingCall(with: id, connectedAt: Date())
        } catch {
            guard call == id else { return await room.disconnect() }   // already hung up
            provider.reportCall(with: id, endedAt: Date(), reason: .failed)
            finish(id, error as? CallProblem ?? .unreachable)
        }
    }

    /// Clears up after a call, however it ended.
    private func finish(_ id: UUID, _ problem: CallProblem?) {
        guard call == id else { return }
        call = nil
        connecting?.cancel()
        connecting = nil
        state = problem.map(State.failed) ?? .idle
        Task { await room.disconnect() }
    }
}

extension CallManager: @preconcurrency CXProviderDelegate {
    func providerDidReset(_: CXProvider) {
        if let id = call { finish(id, nil) }
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        guard action.callUUID == call, let home else { return action.fail() }
        // The category has to be set before iOS activates the audio, which it does once this action is fulfilled.
        try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
        action.fulfill()
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        let id = action.callUUID
        connecting = Task { await connect(id, to: home) }
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        finish(action.callUUID, nil)
        action.fulfill()
    }

    func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        let muted = action.isMuted
        Task {
            do {
                try await room.localParticipant.setMicrophone(enabled: !muted)
                action.fulfill()
            } catch {
                action.fail()
            }
        }
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) {
        try? AudioManager.shared.setEngineAvailability(.default)
    }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        try? AudioManager.shared.setEngineAvailability(.none)
    }
}

extension CallManager: RoomDelegate {
    /// LiveKit reconnects by itself after a short gap. This is when it has given up, or Ari's side ended the call.
    nonisolated func room(_: Room, didDisconnectWithError _: LiveKitError?) {
        Task { @MainActor in
            guard let id = call, case .live = state else { return }
            provider.reportCall(with: id, endedAt: Date(), reason: .remoteEnded)
            finish(id, .dropped)
        }
    }
}
