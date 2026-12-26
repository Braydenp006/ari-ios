import SwiftUI

/// A list that pops out of a button, in the app's look. iOS's own Menu can't be coloured.
struct PopItem: Identifiable {
    let id = UUID()
    let name: String
    var image: String?
    var on = false            // the one that's chosen now
    var danger = false
    var enabled = true
    let act: () -> Void
}

struct PopMenu<Label: View>: View {
    let items: [PopItem]
    var edge = Edge.bottom    // which side of the button the arrow is at
    @ViewBuilder let label: Label
    @State private var open = false

    var body: some View {
        Button { open = true } label: { label }
            .popover(isPresented: $open, attachmentAnchor: .rect(.bounds), arrowEdge: edge) { PopList(items: items) { open = false } }
            .accessibilityAddTraits(.isButton)
    }
}

struct PopList: View {
    let items: [PopItem]
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    Button {
                        close()
                        Task { try? await Task.sleep(for: .milliseconds(60)); item.act() }   // what it opens can't come while this still closes
                    } label: {
                        HStack(spacing: 12) {
                            if let image = item.image { Image(systemName: image).foregroundStyle(item.danger ? Color.warning : .gold).frame(width: 24) }
                            Text(item.name).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                            if item.on { Image(systemName: "checkmark").foregroundStyle(Color.gold) }
                        }
                        .font(.callout)
                        .foregroundStyle(item.danger ? Color.warning : .ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PopRow())
                    .opacity(item.enabled ? 1 : 0.4)
                    .disabled(!item.enabled)
                    .accessibilityAddTraits(item.on ? .isSelected : [])
                    if item.id != items.last?.id { Rectangle().fill(Color.line).frame(height: 1).padding(.leading, 14) }
                }
            }
            .padding(.vertical, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 220, idealWidth: 260, maxWidth: 320, maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
        .presentationCompactAdaptation(.popover)
        .presentationBackground(Color.side)
        .preferredColorScheme(.dark)
        .sizedText()
    }
}

private struct PopRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label.background(configuration.isPressed ? Color.raise : .clear) }
}

/// A question or message in the app's look, over everything on its screen. iOS's own alert can't be coloured either.
struct Asking<Buttons: View>: View {
    let title: String, words: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.system(.title3, design: .serif).weight(.semibold)).accessibilityAddTraits(.isHeader)
                ScrollView { Text(words).foregroundStyle(Color.dim).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { buttons }
            }
            .card()
            .frame(maxWidth: 340)
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .transition(.opacity)
    }
}
