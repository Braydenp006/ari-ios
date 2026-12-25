import AriKit
import SwiftUI
import WidgetKit

/// Your GitHub commits, a square for each day. The server asks GitHub, so there's no key for it on the phone.
struct CommitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.braydenp.ari.commits", provider: CommitNews()) { CommitsView(now: $0) }
            .configurationDisplayName("GitHub")
            .description("Your commits, day by day.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct CommitDays: TimelineEntry {
    let date: Date
    var commits: Commits?   // nil when Ari can't be reached
}

struct CommitNews: TimelineProvider {
    private static let example = Commits(days: (0 ..< 140).map { Commits.Day(date: "\($0)", count: $0 * 7 % 5) }, today: 4, week: 19, streak: 6)

    func placeholder(in _: Context) -> CommitDays { CommitDays(date: .now, commits: Self.example) }

    func getSnapshot(in context: Context, completion: @escaping (CommitDays) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(CommitDays(date: .now, commits: await self.commits())) }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<CommitDays>) -> Void) {
        Task {
            let now = await self.commits()
            completion(Timeline(entries: [CommitDays(date: .now, commits: now)], policy: .after(Date().addingTimeInterval(now == nil ? 15 * 60 : 30 * 60))))
        }
    }

    private func commits() async -> Commits? {
        guard let home = HomeStore.load(), let (data, answer) = try? await URLSession.shared.data(for: home.commits), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(Commits.self, from: data)
    }
}

private struct CommitsView: View {
    let now: CommitDays
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("GitHub").font(.system(.headline, design: .serif)).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if let now = now.commits { Text("\(now.today) today").font(.caption).foregroundStyle(Color.gold) }
            }
            if let now = now.commits {
                squares(now.weeks(family == .systemSmall ? 9 : 20))
                Text(family == .systemSmall ? "\(now.streak) day streak" : "\(now.week) in 7 days, \(now.streak) day streak").font(.caption2).foregroundStyle(Color.dim)
            } else {
                Text("Can't reach Ari").font(.footnote).foregroundStyle(Color.dim).frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(Color.side, for: .widget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.commits.map { "GitHub: \($0.today) commits today, \($0.week) in 7 days, \($0.streak) day streak" } ?? "GitHub: can't reach Ari")
    }

    private func squares(_ weeks: [[Int]]) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                VStack(spacing: 3) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, level in
                        RoundedRectangle(cornerRadius: 2.5, style: .circular).fill(level == 0 ? Color.raise : Color.gold.opacity([0.27, 0.45, 0.68, 1][level - 1]))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
