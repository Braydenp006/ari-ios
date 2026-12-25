import SwiftUI
import UIKit

/// Ledger in pine: green-black, pale gold, and keycaps with a hard edge under them. Styli has the warm, soft look; this one is meant to differ. The values are in docs/iphone-app.md in the ari repo, and the same as the web pages'.
extension Color {
    static let ground = Color(red: 0.051, green: 0.082, blue: 0.071)
    static let side = Color(red: 0.078, green: 0.125, blue: 0.106)    // cards and the bar
    static let raise = Color(red: 0.125, green: 0.188, blue: 0.161)   // buttons
    static let well = Color(red: 0.027, green: 0.051, blue: 0.039)    // where you type
    static let edge = Color(red: 0.016, green: 0.031, blue: 0.024)     // under a key or a card
    static let goldEdge = Color(red: 0.490, green: 0.408, blue: 0.220)
    static let gold = Color(red: 0.812, green: 0.722, blue: 0.486)
    static let line = Color(red: 0.141, green: 0.212, blue: 0.180)
    static let ink = Color(red: 0.933, green: 0.953, blue: 0.933)
    static let dim = Color(red: 0.616, green: 0.702, blue: 0.659)
    static let onGold = Color(red: 0.090, green: 0.075, blue: 0.039)
    static let warning = Color(red: 1, green: 0.541, blue: 0.478)
}

extension RoundedRectangle {
    static let control = RoundedRectangle(cornerRadius: 10, style: .circular)
    static let card = RoundedRectangle(cornerRadius: 14, style: .circular)
}

extension Font {
    static let heading = Font.system(.headline, design: .serif)
}

extension Animation {
    static let ari = Animation.spring(duration: 0.38, bounce: 0.06)
}

extension View {
    /// A keycap: a face with light along its top, standing `height` above a hard edge. Pressed, it goes down onto the edge.
    func key(_ face: Color, edge: Color = .edge, in shape: RoundedRectangle = .control, height: CGFloat = 3, down: Bool = false) -> some View {
        background {
            shape.fill(face)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(down ? 0.06 : 0.14), .clear], startPoint: .top, endPoint: .center)) }
        }
        .offset(y: down ? height : 0)
        .background {
            shape.inset(by: -1).fill(Color.edge).offset(y: height)
            shape.fill(edge).offset(y: height)
        }
    }

    func card() -> some View { padding(14).frame(maxWidth: .infinity, alignment: .leading).key(.side, in: .card, height: 2) }
}

/// `main` is the one gold button. All of them go down when you press them.
struct LedgerButton: ButtonStyle {
    enum Kind { case main, plain, danger }

    var kind = Kind.plain
    var wide = false
    var slim = false   // in a bar at the top: drawn lower, but a finger still gets 44 points
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(kind == .main ? .semibold : .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, slim ? 12 : 16)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: slim ? 34 : 44)
            .foregroundStyle(kind == .main ? Color.onGold : kind == .danger ? .warning : .ink)
            .key(kind == .main ? .gold : .raise, edge: kind == .main ? .goldEdge : .edge, down: configuration.isPressed)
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
            Text(verbatim: title).font(.heading).lineLimit(1).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            right.fixedSize()
        }
        .buttonStyle(.ledger(slim: true))
        .padding(.horizontal)
        .padding(.vertical, 8)
    }
}

/// The top of a section that slides in: its name on the left and Talk on the right, where the chats have them too.
struct SectionBar<Extra: View>: View {
    let title: String
    var talks = true
    @ViewBuilder let extra: Extra

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: title).font(.system(.title3, design: .serif).weight(.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            extra.fixedSize()
            if talks { TalkButton() }
        }
        .buttonStyle(.ledger(slim: true))
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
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

struct TextSizeView: View {
    let close: () -> Void
    @AppStorage(TextSize.key) private var percent = 100.0

    var body: some View {
        VStack(spacing: 16) {
            TopBar(title: "Text size") {
                Button("Reset") { percent = 100 }.disabled(percent == 100)
            } right: {
                Button("Done", action: close)
            }
            HStack(spacing: 14) {
                Text("A").font(.system(size: 13, design: .serif)).accessibilityHidden(true)
                Slider(value: $percent, in: TextSize.range, step: 5) { Text("Text size") }
                Text("A").font(.system(size: 24, design: .serif)).accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            Text("\(Int(percent))%, for everything in the app").font(.subheadline).foregroundStyle(Color.dim)
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .background(Color.ground)
        .presentationDetents([.height(200)])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)   // so you see it change behind this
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
