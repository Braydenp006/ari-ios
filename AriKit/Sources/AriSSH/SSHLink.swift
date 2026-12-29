import Foundation
import NIOCore
import NIOPosix
@preconcurrency import NIOSSH
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

public enum SSHProblem: Error, Equatable { case unreachable(String), broke(String), refused, noPassword, changedKey, notTrusted, closed, failed(Int, String) }

/// The phone's key for SSH, without which kind it is.
public struct SSHKey: Sendable {
    let key: NIOSSHPrivateKey

    public init(_ key: P256.Signing.PrivateKey) { self.key = NIOSSHPrivateKey(p256Key: key) }
    #if canImport(Darwin)
    /// In the iPhone's security chip. It signs there, and can't be copied out.
    public init(chip key: SecureEnclave.P256.Signing.PrivateKey) { self.key = NIOSSHPrivateKey(secureEnclaveP256Key: key) }
    #endif

    /// The line for ~/.ssh/authorized_keys.
    public func line(_ name: String) -> String { String(openSSHPublicKey: key.publicKey) + " " + name }
}

/// One connection to a machine. Terminals, uploads and lists of files each get a channel in it.
public final class SSHLink: @unchecked Sendable {   // `channel` is set once, before anyone else has the link
    /// `asks` is what the machine wants to know when that isn't the password, such as a code.
    public typealias Ask = @Sendable (_ again: Bool, _ asks: String?) async -> String?
    public typealias Trust = @Sendable (_ key: String, _ fingerprint: String) async -> Bool

    private static let group = MultiThreadedEventLoopGroup.singleton
    private let channel: Channel
    private init(_ channel: Channel) { self.channel = channel }

    /// `password` is only asked for when the key isn't accepted. `trust` gets the machine's own key, before anything about you is sent.
    public static func open(host: String, port: Int, user: String, key: SSHKey?, password: @escaping Ask, trust: @escaping Trust, seconds: Int64 = 12) async throws -> SSHLink {
        let ready = group.next().makePromise(of: Void.self)
        let checking = Checking(trust), entering = Entering(user: user, key: key?.key, ask: password) { ready.fail($0) }
        let start = ClientBootstrap(group: ready.futureResult.eventLoop)
            .connectTimeout(.seconds(seconds))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .channelOption(ChannelOptions.socketOption(.so_keepalive), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    try channel.pipeline.syncOperations.addHandlers([
                        NIOSSHHandler(role: .client(.init(userAuthDelegate: entering, serverAuthDelegate: checking)), allocator: channel.allocator, inboundChildChannelInitializer: nil),
                        Door(ready),
                    ])
                }
            }
        let channel: Channel
        // An address is used as it is. Looked up like a name, a mobile network with only IPv6 makes another one of it, which goes past WireGuard.
        do {
            if let address = try? SocketAddress(ipAddress: host, port: port) { channel = try await start.connect(to: address).get() } else { channel = try await start.connect(host: host, port: port).get() }
        } catch {
            ready.fail(error)
            throw SSHProblem.unreachable("\(error)")
        }
        do { try await ready.futureResult.get() } catch {
            channel.close(promise: nil)
            throw checking.problem ?? error as? SSHProblem ?? SSHProblem.broke("\(error)")
        }
        return SSHLink(channel)
    }

    public var isOpen: Bool { channel.isActive }
    public func close() { channel.close(promise: nil) }
    public func whenClosed(_ act: @escaping @Sendable () -> Void) { channel.closeFuture.whenComplete { _ in act() } }

    private func child(_ handler: Speaking) async throws -> Channel {
        guard channel.isActive else { throw SSHProblem.closed }
        let made = channel.eventLoop.makePromise(of: Channel.self), all = channel
        all.eventLoop.execute {
            do {
                try all.pipeline.syncOperations.handler(type: NIOSSHHandler.self).createChannel(made) { child, _ in
                    child.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).flatMapThrowing { try child.pipeline.syncOperations.addHandler(handler) }
                }
            } catch { made.fail(error) }
        }
        return try await made.futureResult.get()
    }

    /// A terminal. `command` nil is the usual shell. `heard` comes in order, and `ended` once.
    public func terminal(_ command: String?, columns: Int, rows: Int, heard: @escaping @Sendable ([UInt8]) -> Void, ended: @escaping @Sendable (Int?) -> Void) async throws -> SSHTerminal {
        let handler = Speaking(heard: { bytes, _ in heard(bytes) }, ended: ended)
        let child = try await child(handler)
        try await child.triggerUserOutboundEvent(SSHChannelRequestEvent.PseudoTerminalRequest(wantReply: true, term: "xterm-256color", terminalCharacterWidth: columns, terminalRowHeight: rows, terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:]))).get()
        child.triggerUserOutboundEvent(SSHChannelRequestEvent.EnvironmentRequest(wantReply: false, name: "LANG", value: "en_US.UTF-8"), promise: nil)
        if let command {
            try await child.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)).get()
        } else {
            try await child.triggerUserOutboundEvent(SSHChannelRequestEvent.ShellRequest(wantReply: true)).get()
        }
        return SSHTerminal(child)
    }

    /// Runs something without a terminal, and waits for it. `most`: more than this is an error, so a huge file can't fill the phone's memory.
    public func run(_ command: String, input: Data = Data(), most: Int = 200_000_000, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        let done = channel.eventLoop.makePromise(of: Int?.self), got = Got(most)
        let child: Channel
        do {
            child = try await self.child(Speaking(heard: { bytes, wrong in if !got.add(bytes, wrong) { done.fail(SSHProblem.failed(0, "It's too big for the phone.")) } }, ended: { done.succeed($0) }))
        } catch { done.fail(error); throw error }
        do {
            try await child.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)).get()
            var at = input.startIndex
            while at < input.endIndex {
                let end = min(at + 32768, input.endIndex)
                try await child.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: input[at ..< end])))).get()   // waits when the other side can't keep up
                at = end
                progress?(Double(at - input.startIndex) / Double(input.count))
            }
            child.close(mode: .output, promise: nil)
        } catch where !(error is SSHProblem) {
            // It may have stopped reading and said why, such as when the disk is full
        }
        do {
            let status = try await withTaskCancellationHandler { try await done.futureResult.get() } onCancel: { child.close(promise: nil) }
            guard status == 0 else { throw status == nil ? SSHProblem.closed : SSHProblem.failed(status!, String(decoding: got.wrong.prefix(500), as: UTF8.self)) }
            return got.data
        } catch { child.close(promise: nil); throw error }
    }

    /// Is it still there? After the phone slept, a dead connection can look open.
    public func answers(within seconds: Double = 4) async -> Bool {
        guard channel.isActive else { return false }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { (try? await self.run("true")) != nil }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private final class Got: @unchecked Sendable {   // only on the connection's own thread until it's done
        var data = Data(), wrong = Data()
        let most: Int
        init(_ most: Int) { self.most = most }
        func add(_ bytes: [UInt8], _ isWrong: Bool) -> Bool {
            if isWrong { if wrong.count < 4000 { wrong.append(contentsOf: bytes) }; return true }
            data.append(contentsOf: bytes)
            return data.count <= most
        }
    }
}

public final class SSHTerminal: Sendable {
    private let channel: Channel
    init(_ channel: Channel) { self.channel = channel }

    public func send(_ bytes: [UInt8]) { channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: bytes))), promise: nil) }
    public func resize(columns: Int, rows: Int) {
        channel.triggerUserOutboundEvent(SSHChannelRequestEvent.WindowChangeRequest(terminalCharacterWidth: columns, terminalRowHeight: rows, terminalPixelWidth: 0, terminalPixelHeight: 0), promise: nil)
    }
    public func close() { channel.close(promise: nil) }
}

/// Waits until you're in, or it's over.
private final class Door: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    private let ready: EventLoopPromise<Void>
    init(_ ready: EventLoopPromise<Void>) { self.ready = ready }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent { ready.succeed(()) }
        context.fireUserInboundEventTriggered(event)
    }
    func errorCaught(context: ChannelHandlerContext, error: Error) { ready.fail(error); context.close(promise: nil) }
    func channelInactive(context: ChannelHandlerContext) { ready.fail(SSHProblem.closed); context.fireChannelInactive() }
}

private final class Checking: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let trust: SSHLink.Trust
    private(set) var problem: SSHProblem?
    init(_ trust: @escaping SSHLink.Trust) { self.trust = trust }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise done: EventLoopPromise<Void>) {
        let line = String(openSSHPublicKey: hostKey), raw = line.split(separator: " ").dropFirst().first.flatMap { Data(base64Encoded: String($0)) } ?? Data()
        let print = "SHA256:" + Data(SHA256.hash(data: raw)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        Task {
            if await trust(line, print) { done.succeed(()) } else { problem = .notTrusted; done.fail(SSHProblem.notTrusted) }
        }
    }
}

/// The key first, then a password, three times at most. With nothing left to offer the library would wait for ever, so `over` ends it.
private final class Entering: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let user: String, ask: SSHLink.Ask, over: @Sendable (SSHProblem) -> Void
    private var key: NIOSSHPrivateKey?, tries = 0, first = true
    init(user: String, key: NIOSSHPrivateKey?, ask: @escaping SSHLink.Ask, over: @escaping @Sendable (SSHProblem) -> Void) { (self.user, self.key, self.ask, self.over) = (user, key, ask, over) }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods, nextChallengePromise next: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        defer { first = false }
        if first, key == nil { return next.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .none)) }   // so it says what it takes
        if availableMethods.contains(.publicKey), let key {
            self.key = nil
            return next.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
        }
        guard !availableMethods.isDisjoint(with: [.password, .keyboardInteractive]), tries < 3 else { next.succeed(nil); return over(tries == 0 ? .noPassword : .refused) }
        tries += 1
        guard availableMethods.contains(.password) else { return next.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .keyboardInteractive(.init()))) }
        let again = tries > 1
        Task {
            if let word = await ask(again, nil) { next.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .password(.init(password: word)))) } else { next.succeed(nil); over(.refused) }
        }
    }

    /// FreeBSD and some others ask their own questions, usually just the password. None at all is also a question, and wants an answer.
    func respondToKeyboardInteractiveChallenge(_ challenge: NIOSSHKeyboardInteractiveChallenge, responsePromise answers: EventLoopPromise<[String]>) {
        let again = tries > 1
        Task {
            var said: [String] = []
            for prompt in challenge.prompts {
                let text = String(prompt.prompt.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init).prefix(200)).trimmingCharacters(in: .whitespaces)
                let usual = !prompt.echo && text.lowercased().hasPrefix("password")
                guard let word = await ask(again, usual || text.isEmpty ? nil : text) else { over(.refused); return answers.fail(SSHProblem.refused) }
                said.append(word)
            }
            answers.succeed(said)
        }
    }
}

private final class Speaking: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    private let heard: @Sendable ([UInt8], Bool) -> Void
    private var ended: (@Sendable (Int?) -> Void)?, status: Int?
    init(heard: @escaping @Sendable ([UInt8], Bool) -> Void, ended: @escaping @Sendable (Int?) -> Void) { (self.heard, self.ended) = (heard, ended) }

    func channelRead(context _: ChannelHandlerContext, data: NIOAny) {
        let data = unwrapInboundIn(data)
        if case .byteBuffer(let bytes) = data.data { heard(Array(bytes.readableBytesView), data.type == .stdErr) }
    }
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let exit = event as? SSHChannelRequestEvent.ExitStatus { status = exit.exitStatus }
        if event is ChannelFailureEvent { context.close(promise: nil) }   // it won't run that
        context.fireUserInboundEventTriggered(event)
    }
    func errorCaught(context: ChannelHandlerContext, error _: Error) { context.close(promise: nil) }
    func channelInactive(context: ChannelHandlerContext) { finish(); context.fireChannelInactive() }
    func handlerRemoved(context _: ChannelHandlerContext) { finish() }
    private func finish() { ended?(status); ended = nil }
}
