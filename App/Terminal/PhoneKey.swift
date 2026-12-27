import AriSSH
import CryptoKit
import Foundation
import LocalAuthentication

/// This phone's key for SSH. Like FaceKey it's in the iPhone's security chip and can't be copied out. Adding a new face to the phone ends it, and then a new one has to be made.
@MainActor
enum PhoneKey {
    private static let file = URL.applicationSupportDirectory.appending(path: "terminal/key")   // means nothing outside this phone's chip
    private static var opened: LAContext?   // your face counts until you leave the app

    #if DEBUG
    static var test: SSHKey?   // a simulator has no security chip (TryTerminal.swift)
    #endif

    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func make() throws {
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil) else { throw SSHProblem.failed(1, "The phone didn't make a key.") }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try key.dataRepresentation.write(to: file, options: [.atomic, .completeFileProtection])
        opened = nil
    }

    /// The line for ~/.ssh/authorized_keys. Reading it needs no Face ID.
    static var line: String? { (try? key(nil)).map { $0.line("ari-iphone") } }

    /// nil when there's no key yet, or Face ID didn't go through: then a password still works.
    static func unlock(_ why: String, keep: Bool) async -> SSHKey? {
        #if DEBUG
        if let test { return test }
        #endif
        guard exists else { return nil }
        if keep, let opened, let key = try? key(opened) { return key }
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], nil) else { return nil }
        let context = LAContext()
        guard (try? await context.evaluateAccessControl(access, operation: .useKeySign, localizedReason: why)) == true else { return nil }
        if keep { opened = context }
        return try? key(context)
    }

    static func lock() { opened = nil }

    private static func key(_ context: LAContext?) throws -> SSHKey {
        SSHKey(chip: try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: Data(contentsOf: file), authenticationContext: context))
    }
}
