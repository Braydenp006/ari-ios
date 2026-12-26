import AriKit
import SwiftTerm
import SwiftUI

typealias Color = SwiftUI.Color   // SwiftTerm has one too

/// SwiftTerm's screen, in the app's colours, with an outline round each command and what it wrote.
final class Console: TerminalView {
    var pasting: (String) -> Void = { _ in }
    let outlines = Outlines()
    var grew: () -> Void = {}

    override var contentSize: CGSize { didSet { if contentSize != oldValue { grew() } } }

    /// From the menu iOS shows when you hold the screen, or a keyboard.
    override func paste(_: Any?) { if let text = UIPasteboard.general.string { pasting(text) } }

    /// The height of a row, worked out like SwiftTerm does it.
    var rowHeight: CGFloat {
        let scale = max(window?.screen.scale ?? traitCollection.displayScale, 1)
        return ceil(ceil(font.ascender - font.descender + font.leading) * scale) / scale
    }

    var top: Int {   // the oldest row that's kept, counted from the first ever
        let now = terminalContentSnapshotNow
        return now.top - max(0, Int((contentSize.height / rowHeight).rounded()) - terminalDimensions.rows)
    }

    /// Where the cursor is, counted from the first row ever.
    var cursorRow: Int { terminalContentSnapshotNow.cursor }

    private var terminalContentSnapshotNow: (top: Int, cursor: Int) {
        guard let now = terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else { return (0, 0) }
        return (now.liveTopRow, now.cursorRow)
    }

    func text(_ rows: Range<Int>) -> String {
        guard let found = terminalContentSnapshot(region: .rows(rows)) else { return "" }
        return found.rows.reduce(into: "") { $0 += ($1.isWrapped || $0.isEmpty && $1.absoluteRow == found.rows.first?.absoluteRow ? "" : "\n") + $1.text }.trimmingCharacters(in: .newlines)
    }

    /// What's been on it last.
    func last(_ lines: Int) -> String {
        let end = cursorRow + 1
        return text(max(0, end - lines) ..< end)
    }

    func dress(_ prefs: TerminalPrefs) {
        let look = ConsoleLook.named(prefs.theme), size = CGFloat(prefs.size)
        let new = prefs.font == "menlo" ? UIFont(name: "Menlo", size: size) : prefs.font == "courier" ? UIFont(name: "Courier New", size: size) : nil
        let wanted = new ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        if font != wanted { font = wanted }
        nativeBackgroundColor = look.back
        nativeForegroundColor = look.ink
        isOpaque = false   // SwiftTerm draws only the letters; its layer has the colour
        installColors(look.colours.map { SwiftTerm.Color(red: UInt16($0 >> 16 & 255) * 257, green: UInt16($0 >> 8 & 255) * 257, blue: UInt16($0 & 255) * 257) })
        caretColor = UIColor(Color.gold)
        selectedTextBackgroundColor = UIColor(Color.gold).withAlphaComponent(0.35)
        selectionHandleColor = UIColor(Color.gold)
        keyboardAppearance = .dark
        bellStyle = prefs.bell == "off" ? .none : prefs.bell == "flash" ? .visual : .sound   // "sound" asks the tab, which buzzes
        setCursorStyle(prefs.cursor == "block" ? (prefs.blink ? .blinkBlock : .steadyBlock) : prefs.cursor == "underline" ? (prefs.blink ? .blinkUnderline : .steadyUnderline) : prefs.blink ? .blinkBar : .steadyBar)
        (autocorrectionType, autocapitalizationType, spellCheckingType) = (.no, .none, .no)
        (smartQuotesType, smartDashesType, smartInsertDeleteType) = (.no, .no, .no)
    }
}

/// The colours: black to white, then the bright ones.
struct ConsoleLook {
    let back: UIColor, ink: UIColor, colours: [Int]

    static func named(_ name: String) -> Self {
        switch name {
        case "black": Self(back: .black, ink: UIColor(white: 0.9, alpha: 1), colours: pine)
        case "contrast": Self(back: .black, ink: .white, colours: [0x000000, 0xFF6060, 0x60FF80, 0xFFE060, 0x70B0FF, 0xFF80FF, 0x60FFFF, 0xFFFFFF, 0xA0A0A0, 0xFF9090, 0x90FFA8, 0xFFF090, 0xA0CCFF, 0xFFB0FF, 0xA0FFFF, 0xFFFFFF])
        default: Self(back: UIColor(Color.ground), ink: UIColor(Color.ink), colours: pine)
        }
    }

    private static let pine = [0x14201B, 0xFF8A7A, 0x8FD0A0, 0xCFB87C, 0x8AB4D8, 0xC9A3D6, 0x86C9BE, 0xDCE5DE, 0x6F8479, 0xFFB0A3, 0xB2E6BE, 0xE8D7A5, 0xB2D2EE, 0xE0C4EA, 0xB0E4DB, 0xFFFFFF]
}

/// A command and what it wrote, on the phone's own tab.
struct Block: Identifiable, Equatable {
    let id = UUID()
    let command: String
    let start: Int      // the row of the command, counted from the first ever
    var output: Int     // where what it wrote begins
    var end: Int?       // the row after it; nil while it runs
    var status: Int32 = 0
}

/// Lines round the blocks. It lies over the text, moves with it, and lets every touch through.
final class Outlines: UIView {
    private var layers: [CAShapeLayer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

    func draw(_ blocks: [Block], chosen: UUID?, in console: Console) {
        let height = console.rowHeight, top = console.top, live = console.cursorRow
        frame = CGRect(x: 0, y: 0, width: console.bounds.width, height: max(console.contentSize.height, 1))
        layers.forEach { $0.removeFromSuperlayer() }
        layers = blocks.suffix(200).compactMap { block in
            let from = max(block.start, top), to = block.end ?? live + 1
            guard to > from else { return nil }
            let shape = CAShapeLayer()
            shape.path = UIBezierPath(roundedRect: CGRect(x: -6, y: CGFloat(from - top) * height - 3, width: bounds.width + 12, height: CGFloat(to - from) * height + 6), cornerRadius: 9).cgPath
            let bad = block.end != nil && block.status != 0
            shape.fillColor = (block.id == chosen ? UIColor(Color.gold).withAlphaComponent(0.10) : bad ? UIColor(Color.warning).withAlphaComponent(0.05) : .clear).cgColor
            shape.strokeColor = UIColor(block.id == chosen ? Color.gold : bad ? Color.warning.opacity(0.75) : Color.line).cgColor
            shape.lineWidth = 1
            layer.addSublayer(shape)
            return shape
        }
    }
}

/// The screen with room at its sides for the outlines.
struct ConsoleView: UIViewRepresentable {
    let console: Console

    func makeUIView(context _: Context) -> UIView { Box(console) }
    func updateUIView(_ box: UIView, context _: Context) { box.backgroundColor = console.nativeBackgroundColor }

    private final class Box: UIView {
        private let console: Console

        init(_ console: Console) {
            self.console = console
            super.init(frame: .zero)
            clipsToBounds = true
            console.clipsToBounds = false
            addSubview(console)
        }

        @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }

        /// It has no size at first, and a screen that's made to fit that never comes back.
        override func layoutSubviews() {
            super.layoutSubviews()
            let place = bounds.insetBy(dx: 10, dy: 0)
            if console.superview === self, bounds.width > 40, bounds.height > 0, console.frame != place { console.frame = place }
        }
    }
}
