import AppIntents
import AriKit
import SwiftUI
import WidgetKit

/// What Ari is up to, and a button that makes it call you. In the car that's an ordinary phone call, on the car's own screen.
struct CallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.braydenp.ari.call", provider: News()) { CallView(now: $0) }
            .configurationDisplayName("Ari")
            .description("What Ari is doing, and a button to have it call you.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// How many approvals wait, on the Lock Screen. Never what they're about.
struct WaitingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.braydenp.ari.waiting", provider: News()) { now in
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: now.waiting == nil ? "wifi.slash" : now.waiting == 0 ? "checkmark.shield" : "exclamationmark.shield.fill")
                    if let count = now.waiting, count > 0 { Text("\(count)").font(.headline) }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(now.waiting.map { "Ari: \($0) to approve" } ?? "Can't reach Ari")
            .widgetURL(URL(string: "ari://inbox"))
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Approvals")
        .description("How many of Ari's questions wait for your yes.")
        .supportedFamilies([.accessoryCircular])
    }
}

/// Runs in the widget, without opening the app.
struct CallMe: AppIntent {
    static let title: LocalizedStringResource = "Have Ari call"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        var said = "Open Ari and pair first"
        if let home = HomeStore.load() {
            let answer = try? await URLSession.shared.data(for: home.ring).1 as? HTTPURLResponse
            said = answer?.statusCode == 200 ? "Calling you…" : answer == nil ? "Can't reach Ari" : "The call didn't go through"
        }
        UserDefaults.standard.set(said, forKey: "said")
        UserDefaults.standard.set(Date(), forKey: "at")
        return .result()   // iOS draws the widget again after this
    }
}

struct Now: TimelineEntry {
    let date: Date
    var lines: [String]
    var said: String?   // how pressing the button went
    var waiting: Int?   // approvals; nil when Ari can't be reached
}

struct News: TimelineProvider {
    func placeholder(in _: Context) -> Now { Now(date: .now, lines: ["Nothing going on"], waiting: 0) }

    func getSnapshot(in context: Context, completion: @escaping (Now) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { let (lines, waiting) = await self.news(); completion(Now(date: .now, lines: lines, waiting: waiting)) }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<Now>) -> Void) {
        Task {
            let (lines, waiting) = await self.news()
            var entries = [Now(date: .now, lines: lines, waiting: waiting)]
            if let at = UserDefaults.standard.object(forKey: "at") as? Date, Date().timeIntervalSince(at) < 30 {
                entries = [Now(date: .now, lines: lines, said: UserDefaults.standard.string(forKey: "said"), waiting: waiting), Now(date: at.addingTimeInterval(30), lines: lines, waiting: waiting)]
            }
            completion(Timeline(entries: entries, policy: .after(Date().addingTimeInterval(15 * 60))))   // the app and new messages also refresh it
        }
    }

    /// The most important first.
    private func news() async -> ([String], Int?) {
        guard let home = HomeStore.load() else { return (["Open Ari and pair first"], nil) }
        async let approvals: [Approval]? = fetch(home.openApprovals)
        async let agents: [Working]? = fetch(home.agents)
        async let notices: [Notice]? = fetch(home.recentNotices)
        let (asks, busy, news) = await (approvals, agents, notices)
        guard asks != nil || busy != nil || news != nil else { return (["Can't reach Ari"], nil) }
        var lines = (asks ?? []).map { "Needs your OK: \($0.title)" }
        lines += (busy ?? []).map { "\($0.name): \($0.doing)" }
        lines += (news ?? []).map(\.title)
        return (lines.isEmpty ? ["Nothing going on"] : lines, asks?.count)
    }

    private func fetch<T: Decodable>(_ request: URLRequest) async -> T? {
        guard let (data, answer) = try? await URLSession.shared.data(for: request), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

private struct CallView: View {
    let now: Now
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Nugget().stroke(Color.gold, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)).frame(width: 26, height: 23).accessibilityHidden(true)
                Text("Ari").font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if let waiting = now.waiting, waiting > 0 {
                    Text("\(waiting)").font(.caption.weight(.semibold)).foregroundStyle(Color.onGold).padding(.horizontal, 7).padding(.vertical, 2).background(Color.gold, in: RoundedRectangle(cornerRadius: 7, style: .circular))
                        .accessibilityLabel("\(waiting) to approve")
                }
            }
            if let said = now.said {
                Text(said).font(.footnote).foregroundStyle(Color.gold)
            } else {
                ForEach(Array(now.lines.prefix(family == .systemSmall ? 1 : 2).enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).font(.footnote).foregroundStyle(Color.dim).lineLimit(family == .systemSmall ? 2 : 1).privacySensitive()
                }
            }
            Spacer(minLength: 0)
            Button(intent: CallMe()) {
                Label("Call me", systemImage: "phone.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.onGold).frame(maxWidth: .infinity, minHeight: 40)
                    .key(.gold, edge: .goldEdge)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 3)
            .accessibilityLabel("Have Ari call you")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(Color.side, for: .widget)
    }
}

/// Ari's logo. The corners are the app icon's, in its pixels.
private struct Nugget: Shape {
    private static let lines: [[(CGFloat, CGFloat)]] = [
        [(512, 204), (704, 321), (849, 597), (801, 748), (701, 806), (326, 806), (223, 748), (174, 605), (298, 366), (512, 204)],
        [(518, 328), (671, 474), (616, 638), (404, 667), (344, 532), (518, 328)],
        [(512, 204), (518, 328)], [(704, 321), (671, 474)], [(849, 597), (671, 474)], [(701, 806), (616, 638)], [(326, 806), (404, 667)], [(174, 605), (344, 532)], [(298, 366), (344, 532)],
    ]

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 675, rect.height / 602)
        return Path { path in
            for line in Self.lines { path.addLines(line.map { CGPoint(x: rect.midX + ($0.0 - 511.5) * scale, y: rect.midY + ($0.1 - 505) * scale) }) }
        }
    }
}
