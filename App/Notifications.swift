import UIKit
import UserNotifications

/// Apple's push only says "Ari needs you". What it's about is fetched from the server.
final class Notifications: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor static func ask() async {
        if (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) == true {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        if HomeStore.load() != nil { application.registerForRemoteNotifications() }   // the address can change, so it's sent on every launch
        return true
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { @MainActor in await Ari.shared.register(pushToken: token) }
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
        await Ari.shared.refresh()
        return [.banner, .sound]
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let open = response.notification.request.content.userInfo["open"] as? String   // "approvals" or a chat's ID
        await Ari.shared.refresh()
        await MainActor.run {
            if let open, UUID(uuidString: open) != nil { Ari.shared.chatToOpen = open } else { Ari.shared.showApprovals = true }
        }
    }
}
