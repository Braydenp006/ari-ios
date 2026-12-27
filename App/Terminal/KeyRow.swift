import AriKit
import SwiftUI

/// The keys an iPhone's keyboard doesn't have, right above it.
struct KeyRow: View {
    @ObservedObject var tab: TerminalTab
    @ObservedObject var all: Terminals
    let open: (TerminalSheet) -> Void
    @State private var number = false   // F_ waits for its number
    @State private var typed = ""
    @FocusState private var typing: Bool

    private var prefs: TerminalPrefs { all.prefs }

    var body: some View {
        VStack(spacing: 6) {
            if number {
                numbers
            } else {
                if prefs.keys == "three" { row { keys([("Home", .home), ("End", .end), ("PgUp", .pageUp), ("PgDn", .pageDown), ("Ins", .insert), ("Del", .delete)]) } }
                if prefs.keys != "one" { row { keys(["/", "-", "|", "~", "_", "\\", "$", "&", ";", "*"].map { ($0, .text($0)) }) } }
                row { main }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background { Color.side.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Rectangle().fill(Color.line).frame(height: 1) }
        .geometryGroup()   // it follows the keyboard as one piece
        .onAppear { keyboard = tab.console.isFirstResponder }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .sensoryFeedback(.impact(weight: .light), trigger: pressed) { _, _ in prefs.haptics }
    }

    @State private var pressed = 0
    @State private var keyboard = false   // it's on screen

    private func row(@ViewBuilder _ keys: () -> some View) -> some View { HStack(spacing: 4) { keys() }.frame(height: 40) }

    @ViewBuilder private var main: some View {
        key("Esc") { tab.press(.escape) }
        key("Tab") { tab.press(.tab) }
        key("Ctrl", on: tab.control) { tab.hold(control: !tab.control) }
        key("Alt", on: tab.alt) { tab.hold(alt: !tab.alt) }
        if prefs.arrows == "four" {
            ForEach([("chevron.left", "Left", TerminalKey.left), ("chevron.down", "Down", .down), ("chevron.up", "Up", .up), ("chevron.right", "Right", .right)], id: \.1) { image, name, arrow in
                Button { hit { tab.press(arrow) } } label: { Image(systemName: image) }.buttonStyle(TerminalKeyStyle()).buttonRepeatBehavior(.enabled).accessibilityLabel(name)
            }
        } else {
            ArrowKey { arrow in hit { tab.press(arrow) } }
        }
        key("F_") { number = true; typing = true }.accessibilityLabel("Function key")
        // iOS's own button: with any other it asks every time whether pasting is fine
        PasteButton(payloadType: String.self) { texts in if let text = texts.first { Task { @MainActor in hit { tab.paste(text) } } } }
            .labelStyle(.iconOnly).buttonBorderShape(.roundedRectangle(radius: 8)).controlSize(.small).tint(.raise).frame(height: 36)
        Button { hit { if keyboard { tab.rest() } else { tab.focus() } } } label: {
            ZStack {   // both are always there: a new picture would jump to where the row ends up, ahead of its button
                Image(systemName: "keyboard").opacity(keyboard ? 0 : 1)
                Image(systemName: "keyboard.chevron.compact.down").opacity(keyboard ? 1 : 0)
            }
        }
            .buttonStyle(TerminalKeyStyle()).accessibilityLabel(keyboard ? "Hide the keyboard" : "Show the keyboard")
        PopMenu(items: more, edge: .bottom) { Image(systemName: "ellipsis") }.buttonStyle(TerminalKeyStyle()).accessibilityLabel("More keys")
    }

    private var more: [PopItem] {
        var some = [PopItem(name: "Saved commands", image: "bookmark") { open(.saved) }, PopItem(name: "History", image: "clock.arrow.circlepath") { open(.history) }]
        if let text = tab.console.getSelection(), !text.isEmpty { some.append(PopItem(name: "Copy what's selected", image: "doc.on.doc") { UIPasteboard.general.string = text }) }
        if prefs.keys != "three" {
            let keys: [(String, TerminalKey)] = [("Home", .home), ("End", .end), ("Page up", .pageUp), ("Page down", .pageDown), ("Insert", .insert), ("Delete", .delete)]
            for (name, key) in keys { some.append(PopItem(name: name) { hit { tab.press(key) } }) }
        }
        return some
    }

    private var numbers: some View {
        HStack(spacing: 8) {
            Text("F").font(.system(.title3, design: .monospaced)).foregroundStyle(Color.gold)
            TextField("1 to 12", text: $typed)
                .keyboardType(.numberPad)
                .focused($typing)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Color.well, in: RoundedRectangle.control)
                .accessibilityLabel("Number of the function key")
            Button("Send") { if let n = wanted { hit { tab.press(.function(n)) } }; done() }.buttonStyle(.ledger(.main, slim: true)).disabled(wanted == nil)
            Button { done() } label: { Image(systemName: "xmark") }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Never mind")
        }
        .frame(height: 40)
    }

    private var wanted: Int? { Int(typed).flatMap { (1 ... 12).contains($0) ? $0 : nil } }
    private func done() { (number, typed) = (false, ""); tab.focus() }
    private func hit(_ act: () -> Void) { pressed += 1; act() }

    private func keys(_ some: [(String, TerminalKey)]) -> some View { ForEach(some, id: \.0) { name, what in key(name) { tab.press(what) } } }

    private func key(_ name: String, on: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button { hit(act) } label: { Text(name) }.buttonStyle(TerminalKeyStyle(on: on)).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct TerminalKeyStyle: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(on ? Color.onGold : .ink)
            .frame(maxWidth: .infinity, minHeight: 34)
            .key(on ? .gold : .raise, edge: on ? .goldEdge : .edge, in: RoundedRectangle(cornerRadius: 8), height: 2, down: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// All four arrows in one: swipe a way, and hold it there to repeat.
private struct ArrowKey: View {
    let press: (TerminalKey) -> Void
    @State private var way: TerminalKey?
    @State private var repeating: Task<Void, Never>?

    var body: some View {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            .font(.system(size: 15))
            .foregroundStyle(way == nil ? Color.ink : .gold)
            .frame(maxWidth: .infinity, minHeight: 34)
            .key(.raise, in: RoundedRectangle(cornerRadius: 8), height: 2, down: way != nil)
            .contentShape(Rectangle().inset(by: -6))
            .gesture(DragGesture(minimumDistance: 0).onChanged { moved($0.translation) }.onEnded { _ in stop() })
            .onDisappear(perform: stop)
            .accessibilityElement()
            .accessibilityLabel("Arrows")
            .accessibilityHint("Swipe up, down, left or right on it")
            .accessibilityActions {
                Button("Up") { press(.up) }
                Button("Down") { press(.down) }
                Button("Left") { press(.left) }
                Button("Right") { press(.right) }
            }
    }

    private func moved(_ by: CGSize) {
        guard max(abs(by.width), abs(by.height)) > 12 else { return }
        let new: TerminalKey = abs(by.width) > abs(by.height) ? (by.width > 0 ? .right : .left) : (by.height > 0 ? .down : .up)
        guard new != way else { return }
        way = new
        press(new)
        repeating?.cancel()
        repeating = Task {
            try? await Task.sleep(for: .milliseconds(350))
            while !Task.isCancelled {
                press(new)
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    private func stop() {
        repeating?.cancel()
        (repeating, way) = (nil, nil)
    }
}
