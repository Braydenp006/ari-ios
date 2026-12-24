import UIKit

/// What holding the app's icon offers. The list itself is in project.yml.
final class QuickActions: NSObject, UIWindowSceneDelegate {
    func windowScene(_: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        Self.run(item)
        completionHandler(true)
    }

    @MainActor static func run(_ item: UIApplicationShortcutItem) {
        let ari = Ari.shared
        guard ari.home != nil else { return }
        ari.preview = nil   // it would cover them
        ari.page = nil
        switch item.type {
        case "talk": Task { await Talk.shared.start(in: nil, big: true) }
        case "scan": ari.scanning = true
        case "inbox": ari.page = .inbox
        default: break
        }
    }
}
