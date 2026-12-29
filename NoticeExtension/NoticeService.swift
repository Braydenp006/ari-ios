import AriKit
import Foundation
import UserNotifications
import WidgetKit

/// Apple only delivers "Ari has something for you". This swaps in the real text and picture, fetched from the server over WireGuard.
/// If the server can't be reached, the notification stays as it came.
final class NoticeService: UNNotificationServiceExtension {
    private var asking: URLSessionDataTask?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler deliver: @escaping (UNNotificationContent) -> Void) {
        guard let id = request.content.userInfo["notice"] as? String, let home = HomeStore.load(),
              let content = request.content.mutableCopy() as? UNMutableNotificationContent else { return deliver(request.content) }
        WidgetCenter.shared.reloadAllTimelines()
        asking = URLSession.shared.dataTask(with: home.recentNotices) { data, _, _ in
            guard let data, let notice = (try? JSONDecoder().decode([Notice].self, from: data))?.first(where: { $0.id == id }) else { return deliver(content) }
            content.title = notice.title
            content.body = notice.message
            guard let preview = PreviewID(notice.open) else { return deliver(content) }
            self.asking = URLSession.shared.dataTask(with: home.thumbnail(of: preview)) { data, answer, _ in
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
                if let data, (answer as? HTTPURLResponse)?.statusCode == 200, (try? data.write(to: file)) != nil,
                   let picture = try? UNNotificationAttachment(identifier: "picture", url: file) { content.attachments = [picture] }
                deliver(content)
            }
            self.asking?.resume()
        }
        asking?.resume()
    }

    override func serviceExtensionTimeWillExpire() {
        asking?.cancel()   // its handler delivers what there is
    }
}
