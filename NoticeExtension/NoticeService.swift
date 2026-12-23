import AriKit
import UserNotifications

/// Apple only delivers "Ari has something for you". This swaps in the real text, fetched from the server over WireGuard.
/// If the server can't be reached, the notification stays as it came.
final class NoticeService: UNNotificationServiceExtension {
    private var asking: URLSessionDataTask?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler deliver: @escaping (UNNotificationContent) -> Void) {
        guard let id = request.content.userInfo["notice"] as? String, let home = HomeStore.load(),
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return deliver(request.content) }
        asking = URLSession.shared.dataTask(with: home.recentNotices) { data, _, _ in
            if let data, let notice = (try? JSONDecoder().decode([Notice].self, from: data))?.first(where: { $0.id == id }) {
                content.title = notice.title
                content.body = notice.message
            }
            deliver(content)
        }
        asking?.resume()
    }

    override func serviceExtensionTimeWillExpire() {
        asking?.cancel()   // its handler delivers what there is
    }
}
