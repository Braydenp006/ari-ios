import AriKit
import UIKit
import UserNotifications

/// Apple's push only says that there's something. NoticeExtension fetches the real text from the server.
/// A notification that leads to a chat opens it when tapped. Held down, it also takes a typed reply and has a Talk button.
final class Notifications: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    private static let talk = "talk", reply = "reply"

    @MainActor static func ask() async {
        if (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) == true {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(identifier: "chat", actions: [
            UNTextInputNotificationAction(identifier: Self.reply, title: "Reply", options: [.authenticationRequired], icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                                          textInputButtonTitle: "Send", textInputPlaceholder: "Reply to Ari"),
            UNNotificationAction(identifier: Self.talk, title: "Talk", options: [.foreground, .authenticationRequired], icon: UNNotificationActionIcon(systemImageName: "waveform")),
            UNNotificationAction(identifier: "read", title: "Open chat", options: [.foreground, .authenticationRequired], icon: UNNotificationActionIcon(systemImageName: "text.bubble")),
        ], intentIdentifiers: [])])
        Ringer.shared.listen()   // iOS may have started the app just for a call
        if HomeStore.load() != nil { application.registerForRemoteNotifications() }   // the address can change, so it's sent on every launch
        return true
    }

    /// Holding the icon while the app isn't running arrives here; after that it goes to QuickActions.
    func application(_: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { Task { @MainActor in QuickActions.run(item) } }
        let setup = UISceneConfiguration(name: nil, sessionRole: session.role)
        setup.delegateClass = QuickActions.self
        return setup
    }

    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { @MainActor in await Ari.shared.register(pushToken: token) }
    }

    func userNotificationCenter(_: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let info = notification.request.content.userInfo
        let open = info["open"] as? String ?? "", id = info["notice"] as? String
        if open == Errand.push, await Talk.shared.isOn {   // you just asked for it out loud
            await Ari.shared.runErrand(id)
            return []
        }
        await Ari.shared.refresh()
        return await MainActor.run { () -> UNNotificationPresentationOptions in
            guard Talk.shared.isOn, PreviewID(open) != nil else { return [.banner, .sound] }
            Ari.shared.open(open)   // no banner: it's on the screen already
            return []
        }
    }

    func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let open = response.notification.request.content.userInfo["open"] as? String ?? ""
        if let typed = response as? UNTextInputNotificationResponse { return await reply(typed.userText, in: open) }
        if open == Errand.push { return await Ari.shared.runErrand(response.notification.request.content.userInfo["notice"] as? String) }
        let talk = response.actionIdentifier == Self.talk
        await MainActor.run {   // first, so a slow connection doesn't hold it up
            Ari.shared.open(open)
            if talk, UUID(uuidString: open) != nil { Ari.shared.talkIn = open }
        }
        await Ari.shared.refresh()
    }

    /// Ari's answer comes back as a notification. What didn't get through does too, so it isn't lost.
    private func reply(_ text: String, in chat: String) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var answer = 0
        if let home = await Ari.shared.home { answer = await (try? Ari.shared.send(home.reply(in: chat, text))) ?? 0 }
        guard answer != 200 else { return }
        let content = UNMutableNotificationContent()
        content.title = answer == 409 ? "Ari is still working in that chat" : "Your reply didn't reach Ari"
        content.body = text
        content.userInfo = ["open": chat]
        content.categoryIdentifier = "chat"
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
