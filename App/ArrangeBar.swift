import AriKit
import SwiftUI

extension BarItem {
    var name: String {
        switch self {
        case .inbox: "Inbox"
        case .desktop: "Desktop"
        case .dashboard: "Dashboard"
        case .scan: "Scan a document"
        case .mark: "Circle something on screen"
        case .translate: "Translate a conversation"
        case .study: "Study cards"
        case .settings: "Settings"
        case .size: "Text size"
        }
    }

    /// Under its icon on the bar.
    var short: String {
        switch self {
        case .scan: "Scan"
        case .mark: "Circle"
        case .translate: "Translate"
        case .study: "Study"
        case .size: "Text"
        default: name
        }
    }

    var image: String {
        switch self {
        case .inbox: "tray"
        case .desktop: "display"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .scan: "doc.viewfinder"
        case .mark: "pencil.tip.crop.circle"
        case .translate: "translate"
        case .study: "rectangle.on.rectangle.angled"
        case .settings: "gearshape"
        case .size: "textformat.size"
        }
    }
}

/// Which buttons are on the bar beside Chat, in what order, and which are under More.
struct ArrangeBar: View {
    let close: () -> Void
    @AppStorage("bar") private var layout = BarLayout()

    private var full: Bool { layout.pinned.count >= BarLayout.most }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Arrange the bar") {
                Button("Reset") { layout = BarLayout() }.disabled(layout == BarLayout())
            } right: {
                Button("Done", action: close)
            }
            List {
                Section {
                    ForEach(layout.pinned, id: \.self) { item in
                        row(item, "minus.circle", "Move \(item.name) under More") { layout.unpin(item) }
                    }
                    .onMove { layout.pinned.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("On the bar").font(.heading) } footer: {
                    Text(full ? "That's as many as fit. Move one under More to make room." : "Hold a row and drag it to change the order.").foregroundStyle(Color.dim)
                }
                Section {
                    ForEach(layout.rest, id: \.self) { item in
                        row(item, "plus.circle", "Put \(item.name) on the bar") { layout.pin(item) }.disabled(full)
                    }
                    .onMove { layout.rest.move(fromOffsets: $0, toOffset: $1) }
                } header: { Text("Under More").font(.heading) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(Color.ground)
    }

    private func row(_ item: BarItem, _ image: String, _ does: String, _ move: @escaping () -> Void) -> some View {
        HStack {
            Label(item.name, systemImage: item.image)
            Spacer()
            Button { withAnimation { move() } } label: { Image(systemName: image).font(.title3).frame(width: 44, height: 44) }
                .buttonStyle(.borderless)
                .accessibilityLabel(does)
        }
        .listRowBackground(Color.ground)
        .listRowSeparatorTint(.line)
    }
}
