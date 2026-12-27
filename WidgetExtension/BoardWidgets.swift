import AppIntents
import AriKit
import SwiftUI
import WidgetKit

/// The dashboard on the Home Screen: what's used of your plans, what's running, and what handoff saved. A tap opens that tab.
struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "com.braydenp.ari.usage", intent: ChoosePlan.self, provider: UsageNews()) { UsageView(now: $0) }
            .configurationDisplayName("Usage")
            .description("How much of your plans is used, the fullest first. Hold the widget and tap Edit to pick one plan.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct RunningWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.braydenp.ari.running", provider: RunningNews()) { RunningView(now: $0) }
            .configurationDisplayName("Running now")
            .description("The agents at work, and for how long.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SavedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.braydenp.ari.saved", provider: SavedNews()) { SavedView(now: $0) }
            .configurationDisplayName("Handoff")
            .description("What handing work to other models saved you on Claude.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// What they ask the server

private func ask<T: Decodable>(_ request: (Home) -> URLRequest) async -> T? {
    guard let home = HomeStore.load(), let (data, answer) = try? await URLSession.shared.data(for: request(home)), (answer as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
}

/// iOS lets a widget ask a few dozen times a day. Sooner after a failure.
private func again(_ got: Bool) -> TimelineReloadPolicy { .after(Date().addingTimeInterval(got ? 20 * 60 : 10 * 60)) }

struct BoardNow: TimelineEntry {
    let date: Date
    var board: Board?   // nil when Ari can't be reached
    var plan: String?

    static let example = BoardNow(date: .now, board: Board(
        agents: [.init(name: "DeepSeek", what: "Find a train to the coast", since: Int(Date().timeIntervalSince1970) - 260), .init(name: "Neon", what: "Fix the login page", since: Int(Date().timeIntervalSince1970) - 900)],
        limits: [.init(name: "Claude", windows: [.init(label: "weekly", percent: 62, resets: 90000)]), .init(name: "Google AI Pro", windows: [.init(label: "5h", percent: 38, resets: 5000)]), .init(name: "Colab", windows: [.init(label: "units", percent: 13, resets: nil)])]))
}

struct SavedNow: TimelineEntry {
    let date: Date
    var saved: Saved?
}

struct ChoosePlan: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Usage"
    @Parameter(title: "Plan", description: "Without one, the fullest come first.", optionsProvider: Plans()) var plan: String?

    struct Plans: DynamicOptionsProvider {
        func results() async throws -> [String] {
            let board: Board? = await ask(\.board)
            return board?.plans(nil).map(\.name) ?? []
        }
    }
}

struct UsageNews: AppIntentTimelineProvider {
    func placeholder(in _: Context) -> BoardNow { .example }
    func snapshot(for chosen: ChoosePlan, in context: Context) async -> BoardNow {
        if context.isPreview { return .example }
        return BoardNow(date: .now, board: await ask(\.board), plan: chosen.plan)
    }

    func timeline(for chosen: ChoosePlan, in _: Context) async -> Timeline<BoardNow> {
        let board: Board? = await ask(\.board)
        return Timeline(entries: [BoardNow(date: .now, board: board, plan: chosen.plan)], policy: again(board != nil))
    }
}

struct RunningNews: TimelineProvider {
    func placeholder(in _: Context) -> BoardNow { .example }
    func getSnapshot(in context: Context, completion: @escaping (BoardNow) -> Void) {
        if context.isPreview { return completion(.example) }
        Task { completion(BoardNow(date: .now, board: await ask(\.board))) }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<BoardNow>) -> Void) {
        Task {
            let board: Board? = await ask(\.board)
            completion(Timeline(entries: [BoardNow(date: .now, board: board)], policy: again(board != nil)))
        }
    }
}

struct SavedNews: TimelineProvider {
    private static let example = SavedNow(date: .now, saved: Saved(tokens: 3_500_000, runs: 28, rate: 85))
    func placeholder(in _: Context) -> SavedNow { Self.example }
    func getSnapshot(in context: Context, completion: @escaping (SavedNow) -> Void) {
        if context.isPreview { return completion(Self.example) }
        Task { completion(SavedNow(date: .now, saved: await ask(\.saved))) }
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<SavedNow>) -> Void) {
        Task {
            let saved: Saved? = await ask(\.saved)
            completion(Timeline(entries: [SavedNow(date: .now, saved: saved)], policy: again(saved != nil)))
        }
    }
}

/// Asks the server again. iOS draws the widget anew after any button in it.
struct LookAgain: AppIntent {
    static let title: LocalizedStringResource = "Refresh"
    static let isDiscoverable = false
    func perform() async throws -> some IntentResult { .result() }
}

// How they look

/// The name at the top, what's beside it, and what's inside or why there's nothing.
private struct Tile<Aside: View, Inside: View>: View {
    let title: String
    let tab: String
    let reached: Bool
    @ViewBuilder let aside: Aside
    @ViewBuilder let inside: Inside

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(.headline, design: .serif)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                aside.font(.caption).foregroundStyle(Color.gold)
            }
            if reached { inside } else { Text(HomeStore.load() == nil ? "Open Ari and pair first" : "Can't reach Ari").font(.footnote).foregroundStyle(Color.dim) }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(Color.side, for: .widget)
        .widgetURL(URL(string: "ari://dashboard/\(tab)"))
    }
}

private struct UsageView: View {
    let now: BoardNow
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let plans = now.board?.plans(now.plan) ?? []
        Tile(title: plans.count == 1 ? plans[0].name : "Usage", tab: "usage", reached: now.board != nil) {} inside: {
            if plans.isEmpty {
                Text("No numbers yet").font(.footnote).foregroundStyle(Color.dim)
            } else if plans.count == 1 {   // one plan: each of its limits
                ForEach(Array(plans[0].windows.filter { $0.percent != nil }.sorted { $0.percent! > $1.percent! }.prefix(3).enumerated()), id: \.offset) { _, window in row(window.label, window, resets: family != .systemSmall) }
            } else {
                ForEach(Array(plans.prefix(3).enumerated()), id: \.offset) { _, plan in if let top = plan.top { row(plan.name, top, resets: family != .systemSmall) } }
            }
        }
    }

    private func row(_ name: String, _ window: Board.Plan.Window, resets: Bool) -> some View {
        let used = min(100, max(0, window.percent ?? 0)), low = now.board?.low(window) == true
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(name).foregroundStyle(Color.ink).lineLimit(1)
                if resets, let left = window.resets, left > 0 { Text("resets \(now.date.addingTimeInterval(left), style: .relative)").foregroundStyle(Color.dim).lineLimit(1) }
                Spacer(minLength: 0)
                Text("\(Int(used.rounded()))%").monospacedDigit().foregroundStyle(low ? Color.warning : .dim)
            }
            .font(.caption)
            GeometryReader { box in
                RoundedRectangle(cornerRadius: 2.5, style: .circular).fill(Color.raise)
                    .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2.5, style: .circular).fill(low ? Color.warning : .gold).frame(width: box.size.width * used / 100) }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(Int(used.rounded())) percent used")
    }
}

private struct RunningView: View {
    let now: BoardNow
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let busy = now.board?.busy ?? [], most = family == .systemSmall ? 2 : 3
        Tile(title: family == .systemSmall ? "Running" : "Running now", tab: "now", reached: now.board != nil) {
            HStack(spacing: 6) {
                Text(now.date, style: .time).foregroundStyle(Color.dim).accessibilityLabel("Checked at \(now.date.formatted(date: .omitted, time: .shortened))")
                Button(intent: LookAgain()) { Image(systemName: "arrow.clockwise").padding(6).contentShape(Rectangle()) }.buttonStyle(.plain).padding(-6).accessibilityLabel("Refresh")
            }
        } inside: {
            if busy.isEmpty { Text("Nothing is running").font(.footnote).foregroundStyle(Color.dim) }
            ForEach(Array(busy.prefix(most).enumerated()), id: \.offset) { _, agent in
                if family != .systemSmall, let chat = URL(string: "ari://chat/\(agent.chat)"), Home.chat(inLink: chat) != nil { Link(destination: chat) { row(agent) } } else { row(agent) }
            }
            if busy.count > most { Text("and \(busy.count - most) more").font(.caption2).foregroundStyle(Color.dim) }
        }
    }

    private func row(_ agent: Board.Agent) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(agent.name).font(.caption.weight(.semibold)).foregroundStyle(Color.gold).lineLimit(1)
                Spacer(minLength: 0)
                if agent.asking == true { Text("needs you").font(.caption2).foregroundStyle(Color.warning) } else if agent.since > 0 {
                    Text(Date(timeIntervalSince1970: TimeInterval(agent.since)), style: .timer).font(.caption2).monospacedDigit().foregroundStyle(Color.dim).multilineTextAlignment(.trailing).frame(maxWidth: 60, alignment: .trailing)
                }
            }
            Text(verbatim: agent.what).font(.caption).foregroundStyle(Color.ink).lineLimit(1).privacySensitive()
        }
    }
}

private struct SavedView: View {
    let now: SavedNow
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Tile(title: "Handoff", tab: "handoff", reached: now.saved != nil) {} inside: {
            if let saved = now.saved {
                Text(Saved.short(saved.tokens)).font(.system(size: 34, weight: .semibold, design: .serif)).monospacedDigit().foregroundStyle(Color.gold).minimumScaleFactor(0.6).lineLimit(1)
                Text(family == .systemSmall ? "tokens saved on Claude" : "tokens Claude didn't have to use").font(.caption).foregroundStyle(Color.ink)
                Text(facts(saved)).font(.caption2).foregroundStyle(Color.dim).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func facts(_ saved: Saved) -> String {
        [saved.dollars.map { "about $\(String(format: "%.2f", $0))" }, "\(saved.runs) runs", "\(saved.rate)% passed"].compactMap { $0 }.joined(separator: ", ")
    }
}
