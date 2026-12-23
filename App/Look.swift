import SwiftUI
import UIKit

/// Ledger: black, thin gold lines, slight corners, pale gold. The table is in docs/iphone-app.md in the ari repo.
extension Color {
    static let gold = Color(red: 0.812, green: 0.722, blue: 0.486)
    static let line = Color(red: 0.290, green: 0.251, blue: 0.161)
    static let ink = Color(red: 0.953, green: 0.937, blue: 0.902)
    static let dim = Color(red: 0.682, green: 0.655, blue: 0.588)
    static let onGold = Color(red: 0.078, green: 0.063, blue: 0.031)
    static let warning = Color(red: 1, green: 0.541, blue: 0.478)
}

extension Font {
    static let heading = Font.system(.headline, design: .serif)
}

/// `main` is the one gold button; the rest have a thin line.
struct LedgerButton: ButtonStyle {
    enum Kind { case main, plain, danger }

    var kind = Kind.plain
    var wide = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(kind == .main ? .semibold : .regular))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
            .foregroundStyle(kind == .main ? Color.onGold : kind == .danger ? .warning : .ink)
            .background(kind == .main ? Color.gold : .black, in: RoundedRectangle(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(kind == .main ? Color.gold : .line) }
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == LedgerButton {
    static func ledger(_ kind: LedgerButton.Kind = .plain, wide: Bool = false) -> LedgerButton { LedgerButton(kind: kind, wide: wide) }
}

/// A line to type on, with a Send button. Whatever can be said can be typed. It's kept when sending fails.
struct TypeBar: View {
    let prompt: String
    var enabled = true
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
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.line) }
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
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
    }
}

enum Look {
    /// Serif titles on black, for every screen with a title bar.
    @MainActor static func apply() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = .black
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
