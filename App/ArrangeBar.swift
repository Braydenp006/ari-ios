import AriKit
import SwiftUI

extension BarItem {
    var name: String {
        switch self {
        case .studio: "Studio"
        case .desktop: "Desktop"
        case .translate: "Translate a conversation"
        case .study: "Study"
        case .settings: "Settings"
        case .terminal: "Terminal"
        case .inbox: "Inbox"
        case .dashboard: "Dashboard"
        case .agents: "Agents"
        case .scheduled: "Scheduled"
        case .library: "Library"
        case .notes: "Notes"
        case .archive: "Archived chats"
        }
    }

    /// Under its button on the bar.
    var short: String { switch self { case .translate: "Translate"; case .archive: "Archive"; default: name } }

    var image: String {
        switch self {
        case .studio: "cube"
        case .desktop: "display"
        case .translate: "translate"
        case .study: "graduationcap"
        case .settings: "gearshape"
        case .terminal: "terminal"
        case .inbox: "tray"
        case .dashboard: "gauge.with.dots.needle.33percent"
        case .agents: "person.2"
        case .scheduled: "clock"
        case .library: "books.vertical"
        case .notes: "note.text"
        case .archive: "archivebox"
        }
    }

    /// Pages of the chat screen itself. The others are screens of the app.
    var isInChats: Bool { [.scheduled, .library, .notes, .archive].contains(self) }
}

extension BarLayout.Place {
    var name: String { switch self { case .bar: "On the bar"; case .more: "Under Tools"; case .list: "At the top of Chats" } }
    var image: String { switch self { case .bar: "dock.rectangle"; case .more: "square.grid.2x2"; case .list: "sidebar.left" } }
}

/// Where each screen's button is: on the bar beside Now and Chats, under Tools, or at the top of Chats. Never in two of them.
struct ArrangeBar: View {
    let close: () -> Void
    @AppStorage("bar2") private var layout = BarLayout()

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Arrange the bar") {
                Button("Reset") { withAnimation { layout = BarLayout() } }.disabled(layout == BarLayout())
            } right: {
                Button("Done", action: close)
            }
            List {
                ForEach(BarLayout.Place.allCases, id: \.self) { place in
                    Section {
                        ForEach(layout[place], id: \.self) { row($0, in: place) }
                            .onMove { from, to in
                                var items = layout[place]
                                items.move(fromOffsets: from, toOffset: to)
                                layout.order(place, items)
                            }
                    } header: { Text(place.name).font(.heading) } footer: {
                        if place == .bar { Text(layout.full ? "That's as many as fit. Move one away to make room." : "Hold a row and drag it to change the order.").foregroundStyle(Color.dim) }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .background(Color.ground)
    }

    private func row(_ item: BarItem, in place: BarLayout.Place) -> some View {
        HStack {
            Label(item.name, systemImage: item.image)
            Spacer()
            PopMenu(items: BarLayout.Place.allCases.filter { $0 != place }.map { to in
                PopItem(name: to.name, image: to.image, enabled: layout.fits(item, in: to)) { withAnimation { layout.move(item, to: to) } }
            }, edge: .trailing) { Image(systemName: "arrow.up.arrow.down").font(.callout).foregroundStyle(Color.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Move \(item.name)")
        }
        .listRowBackground(Color.ground)
        .listRowSeparatorTint(.line)
    }
}
