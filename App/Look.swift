import SwiftUI
import UIKit

// The colours, shapes and buttons are in Both/Palette.swift, because the widgets use them too.

extension Font {
    static let heading = Font.system(.headline, design: .serif)
}

extension Animation {
    static var ari: Animation { .spring(duration: 0.38, bounce: 0.06).speed(Pace.now) }
}

/// `main` is the gold button. All of them shrink a little when you press them.
struct LedgerButton: ButtonStyle {
    enum Kind { case main, plain, danger }

    var kind = Kind.plain
    var wide = false
    var slim = false   // in a bar at the top: drawn lower, but a finger still gets 44 points
    @Environment(\.isEnabled) private var enabled
    @AppStorage(TextSize.key) private var percent = 100.0
    private var zoom: Double { TextSize.zoom(percent) }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((slim ? Font.system(size: 15 * zoom) : .callout).weight(kind == .main ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, slim ? 12 * zoom : 16)
            .frame(minWidth: slim ? 44 * zoom : nil, maxWidth: wide ? .infinity : nil, minHeight: slim ? 34 * zoom : 44)
            .foregroundStyle(kind == .main ? Color.onGold : kind == .danger ? .warning : .ink)
            .key(kind == .main ? .gold : .raise, down: configuration.isPressed)
            .contentShape(Rectangle().inset(by: slim ? -5 : 0))
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == LedgerButton {
    static func ledger(_ kind: LedgerButton.Kind = .plain, wide: Bool = false, slim: Bool = false) -> LedgerButton { LedgerButton(kind: kind, wide: wide, slim: slim) }
}

/// The top of a screen: a title between buttons. iOS's own bar would turn them into Liquid Glass.
struct TopBar<Left: View, Right: View>: View {
    let title: String
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right

    var body: some View {
        HStack(spacing: 8) {
            left.fixedSize()
            BarTitle(title: title).frame(maxWidth: .infinity, alignment: .leading)
            right.fixedSize()
        }
        .buttonStyle(.ledger(slim: true))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

/// The name in a bar at the top. Bars have the same sizes as the pages' (desktop/web/look.css and chat/web/chat.css in the ari repo), so they go by the percentage alone, like the pages do.
private struct BarTitle: View {
    let title: String
    @AppStorage(TextSize.key) private var percent = 100.0

    var body: some View {
        Text(verbatim: title).font(.system(size: 22 * TextSize.zoom(percent), weight: .semibold, design: .serif)).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
    }
}

/// The top of a section the app draws itself: its name on the left, and Talk, the Inbox and the Dashboard on the right, like the pages have (desktop/web/bar.js). It goes in `safeAreaInset`, so the list slides away under it.
struct SectionBar<Extra: View>: View {
    let title: String
    var talks = true
    var solid = false   // nothing slides away under it
    var here: Ari.Page?   // the Inbox has no button to itself
    var back: (() -> Void)?   // an arrow before the name, like `backs` in desktop/web/bar.js
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(spacing: 8) {
            if let back { Button(action: back) { Image(systemName: "chevron.left") }.accessibilityLabel("Back to your chats") }
            BarTitle(title: title)
            Spacer(minLength: 8)
            extra.fixedSize()
            if talks { TalkButton() }
            QuickButtons(here: here)
        }
        .buttonStyle(.ledger(slim: true))
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .background {
            if solid { Color.ground.ignoresSafeArea(edges: .top) } else { Rectangle().fill(.ultraThinMaterial).overlay(Color.ground.opacity(0.55)).ignoresSafeArea(edges: .top) }
        }
    }
}

/// The Inbox and Dashboard, at the top right of every screen. The pages draw the same two (desktop/web/bar.js).
struct QuickButtons: View {
    var here: Ari.Page?
    @ObservedObject private var ari = Ari.shared

    var body: some View {
        if here != .inbox {
            Button { ari.page = .inbox } label: { Image(systemName: "tray") }
                .overlay(alignment: .topTrailing) { if !ari.approvals.isEmpty { Circle().fill(Color.warning).frame(width: 9, height: 9).padding(6) } }
                .accessibilityLabel(ari.approvals.isEmpty ? "Inbox" : "Inbox, \(ari.approvals.count) to approve")
        }
        Button { ari.page = .dashboard } label: { Image(systemName: "gauge.with.dots.needle.33percent") }.accessibilityLabel("Dashboard")
    }
}

/// Starts talking, or shows the conversation that's going on.
struct TalkButton: View {
    @ObservedObject private var talk = Talk.shared

    var body: some View {
        Button { talk.open() } label: { Image(systemName: "waveform").symbolEffect(.variableColor.iterative, isActive: talk.isOn) }
            .buttonStyle(.ledger(.main, slim: true))
            .accessibilityLabel(talk.isOn ? "Talking with Ari" : "Talk")
    }
}

/// One size for the whole app, in percent of its own. The phone's text size still counts. The chat page has the same setting, and they keep each other up to date.
enum TextSize {
    static let key = "textSize", range = 75.0 ... 150.0
    static var now: Double { let n = UserDefaults.standard.double(forKey: key); return range.contains(n) ? n : 100 }
    static func zoom(_ percent: Double) -> Double { range.contains(percent) ? percent / 100 : 1 }
    /// iOS has steps, not percents. At 100% it's two below the phone's own size, because that looked big.
    static func steps(_ percent: Double) -> Int { Int(((percent - 100) / 10).rounded()) - 2 }
}

private struct Sized: ViewModifier {
    @AppStorage(TextSize.key) private var percent = 100.0

    func body(content: Content) -> some View {
        content.transformEnvironment(\.dynamicTypeSize) { size in
            let all = DynamicTypeSize.allCases
            if let now = all.firstIndex(of: size) { size = all[max(0, min(all.count - 1, now + TextSize.steps(percent)))] }
        }
    }
}

extension View {
    func sizedText() -> some View { modifier(Sized()) }
}

/// What's still loading: grey shapes where it will be, like the pages have (desktop/web/look.css). They wait a moment, so what's there at once doesn't blink.
struct Skeleton: View {
    enum Kind { case rows, page, block }

    var kind = Kind.rows
    @State private var on = false
    @State private var dim = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch kind {
            case .rows: ForEach(0 ..< 7, id: \.self) { line([0.8, 0.55, 0.68][$0 % 3]) }
            case .page: ForEach(0 ..< 4, id: \.self) { _ in shape(.card).frame(height: 104) }
            case .block: shape(.card)
            }
            if kind != .block { Spacer(minLength: 0) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(on ? dim ? 0.4 : 1 : 0)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel("Loading")
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.easeOut(duration: 0.25)) { on = true }
            guard !still else { return }
            try? await Task.sleep(for: .milliseconds(250))
            withAnimation(.easeInOut(duration: 1 / Pace.now).repeatForever(autoreverses: true)) { dim = true }
        }
    }

    private func shape(_ outline: RoundedRectangle) -> some View { outline.fill(Color.raise) }

    private func line(_ part: Double) -> some View {
        GeometryReader { all in shape(RoundedRectangle(cornerRadius: 6)).frame(width: all.size.width * part) }.frame(height: 15)
    }
}

/// A line to type on, with a Send button. Whatever can be said can be typed. It's kept when sending fails.
struct TypeBar: View {
    let prompt: String
    var enabled = true
    var beside: AnyView?   // another button, next to Send
    let send: (String) async -> Bool
    @State private var text = ""
    @State private var sending = false

    private var ready: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(prompt, text: $text, axis: .vertical)
                .lineLimit(1 ... 4)
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .frame(minHeight: 44)
                .background(Color.well, in: RoundedRectangle.control)
                .overlay { RoundedRectangle.control.strokeBorder(Color.line) }
            Button("Send") {
                let now = ready
                sending = true
                Task {
                    if await send(now), ready == now { text = "" }
                    sending = false
                }
            }
            .buttonStyle(.ledger(.main))
            .disabled(ready.isEmpty || sending || !enabled)
            if let beside { beside }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }
}

enum Look {
    /// Serif titles on pine, for the screen iOS draws itself: the one that sends a text.
    @MainActor static func apply() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = UIColor(Color.ground)
        bar.shadowColor = UIColor(Color.line)
        func serif(_ size: CGFloat, _ style: UIFont.TextStyle) -> [NSAttributedString.Key: Any] {
            let plain = UIFont.systemFont(ofSize: size, weight: .semibold)
            let font = plain.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? plain
            return [.font: UIFontMetrics(forTextStyle: style).scaledFont(for: font), .foregroundColor: UIColor(Color.ink)]
        }
        bar.titleTextAttributes = serif(18, .headline)
        bar.largeTitleTextAttributes = serif(32, .largeTitle)
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
    }
}

/// How fast things move: 1 is as made, 2 twice as fast. Settings has the slider, and the pages follow it too.
enum Pace {
    static let key = "pace", range = 0.5 ... 2.0
    static var now: Double { let n = UserDefaults.standard.double(forKey: key); return range.contains(n) ? n : 1 }
    /// Every page's own animations. The chat page listens for them itself (chat/web/ui.js).
    static var script: String {
        "window.ariPace = \(now); if (!window.ariPacing) { window.ariPacing = true; for (const e of ['animationstart', 'transitionrun']) document.addEventListener(e, () => { for (const a of document.getAnimations()) if (a.playbackRate !== window.ariPace) a.playbackRate = window.ariPace }, true) }"
    }
}

/// How strong the light around a working agent is, how far buttons sink, and whether you feel taps. Settings has the choices, and the pages show them (feel.js).
@MainActor
enum Feel {
    private static func picked(_ key: String, _ most: Int) -> Int { min(max(UserDefaults.standard.object(forKey: key) as? Int ?? 2, 0), most) }
    private static var taps: Bool { UserDefaults.standard.object(forKey: "feel.taps") as? Bool ?? true }
    static var script: String {
        "window.ariFeel = { glow: \(picked("feel.glow", 3)), press: \(picked("feel.press", 2)), taps: \(taps) }; if (document.documentElement) window.ariFeels?.()"
    }

    /// What a page says: a new choice, or that something was pressed or finished.
    static func hear(_ said: [String: Any]) {
        if let glow = said["glow"] as? Int, 0 ... 3 ~= glow { UserDefaults.standard.set(glow, forKey: "feel.glow") }
        if let press = said["press"] as? Int, 0 ... 2 ~= press { UserDefaults.standard.set(press, forKey: "feel.press") }
        if let on = said["taps"] as? Bool { UserDefaults.standard.set(on, forKey: "feel.taps") }
        guard taps, let tap = said["tap"] as? String else { return }
        switch tap {
        case "light": UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case "click": UISelectionFeedbackGenerator().selectionChanged()
        case "firm": UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case "done": UINotificationFeedbackGenerator().notificationOccurred(.success)
        default: break
        }
    }
}
