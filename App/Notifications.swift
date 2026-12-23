import AriKit
import UIKit
import UserNotifications

/// Apple's push only says that there's something. NoticeExtension fetches the real text from the server.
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

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let open = notification.request.content.userInfo["open"] as? String ?? ""
        await Ari.shared.refresh()
        return await MainActor.run { () -> UNNotificationPresentationOptions in
            guard Talk.shared.isOn, PreviewID(open) != nil else { return [.banner, .sound] }
            Ari.shared.open(open)   // no banner: it's on the screen already
            return []
        }
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let open = response.notification.request.content.userInfo["open"] as? String ?? ""
        await Ari.shared.refresh()
        await MainActor.run {
            Ari.shared.open(open)
        }
    }
}
