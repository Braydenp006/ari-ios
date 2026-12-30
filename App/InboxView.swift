import AriKit
import SwiftUI

/// What Ari wants to do, and what it told you lately. Messages can be swiped away; requests need an answer.
struct InboxView: View {
    @ObservedObject var ari: Ari
    @AppStorage("inbox") private var sorting = Sorting.newest

    /// Everything by time, everything by category, or one category (its `NoticeKind`).
    private enum Sorting {
        static let newest = "newest", category = "category"
    }

    private var kinds: [NoticeKind] { NoticeKind.allCases.filter { kind in ari.notices.contains { $0.about == kind } } }
    private var only: NoticeKind? { NoticeKind(rawValue: sorting).flatMap { kinds.contains($0) ? $0 : nil } }   // once it's empty, everything shows again
    private var shown: [Notice] { only.map { kind in ari.notices.filter { $0.about == kind } } ?? ari.notices }

    var body: some View {
        List {
            if !ari.approvals.isEmpty {
                Section { ForEach(ari.approvals) { RequestView(ari: ari, approval: $0).card() } } header: { Text("Needs your OK").font(.heading) }
                    .ledgerRow()
            }
            if sorting == Sorting.category {
                ForEach(kinds, id: \.self) { kind in messages(kind.name, ari.notices.filter { $0.about == kind }) }
            } else if !shown.isEmpty {
                messages(only?.name ?? "From Ari", shown)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay { if ari.approvals.isEmpty, ari.notices.isEmpty { ContentUnavailableView("Nothing here", systemImage: "tray") } }
        .refreshable { await ari.refresh() }
        .onChange(of: kinds) { _, now in if let kind = NoticeKind(rawValue: sorting), !now.contains(kind) { sorting = Sorting.newest } }   // or it would jump back with the next message of that kind
        .safeAreaInset(edge: .top, spacing: 0) { SectionBar(title: "Inbox", here: .inbox, back: { ari.back() }) { if !ari.notices.isEmpty { sorter } } }
        .background(Color.ground)
    }

    private var ways: [PopItem] {
        func way(_ name: String, _ value: String) -> PopItem { PopItem(name: name, on: sorting == value) { sorting = value } }
        return [way("Newest first", Sorting.newest), way("By category", Sorting.category)] + kinds.map { kind in way("\(kind.name) (\(ari.notices.filter { $0.about == kind }.count))", kind.rawValue) }
    }

    private var sorter: some View {
        PopMenu(items: ways, edge: .top) {
            Label(only?.name ?? (sorting == Sorting.category ? "By category" : "Newest"), systemImage: "line.3.horizontal.decrease")
        }
        .accessibilityLabel("Sort messages")
    }

    private func messages(_ name: String, _ some: [Notice]) -> some View {
        Section {
            ForEach(some) { notice in
                message(notice)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button("Clear", role: .destructive) { Task { await ari.clear([notice]) } }
                    }
            }
        } header: {
            HStack {
                Text(name).font(.heading)
                Spacer()
                Button("Clear all") { Task { await ari.clear(some) } }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Clear all: \(name)")
            }
        }
        .ledgerRow()
    }

    private func message(_ notice: Notice) -> some View {
        Button { Task { await ari.open(notice) } } label: {
            HStack(spacing: 12) {
                if let id = PreviewID(notice.open), let home = ari.home { Thumbnail(request: home.thumbnail(of: id)) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: notice.title).font(.heading)
                    Text(verbatim: notice.message).font(.subheadline)
                    Text(Date(timeIntervalSince1970: TimeInterval(notice.at)), format: .relative(presentation: .named)).font(.caption).foregroundStyle(Color.dim)
                }
                Spacer(minLength: 0)
            }
            .card()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(notice.open.isEmpty)
    }
}

private extension View {
    func ledgerRow() -> some View { listRowBackground(Color.ground).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 5, leading: 14, bottom: 5, trailing: 14)) }
}

/// One request in full, exactly as it's signed. Yes needs Face ID.
struct RequestView: View {
    @ObservedObject var ari: Ari
    let approval: Approval
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: approval.title).font(.heading)
            Text(verbatim: approval.text)
            Text(Date(timeIntervalSince1970: TimeInterval(approval.at)), style: .relative).font(.caption).foregroundStyle(Color.dim)
            HStack {
                Button("Deny") { answer(yes: false) }.buttonStyle(.ledger(.danger, wide: true))
                Button { answer(yes: true) } label: { Label("Approve", systemImage: "faceid") }.buttonStyle(.ledger(.main, wide: true))
            }
            .disabled(busy)
        }
        .padding(.vertical, 6)
    }

    private func answer(yes: Bool) {
        busy = true
        Task {
            await ari.answer(approval, yes: yes)
            busy = false
        }
    }
}

/// The newest version of a picture, small. AsyncImage can't send the phone's key.
private struct Thumbnail: View {
    let request: URLRequest
    @State private var image: UIImage?

    var body: some View {
        Color.raise
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle.control)
            .overlay { RoundedRectangle.control.strokeBorder(Color.line) }
            .accessibilityHidden(true)
            .task {
                guard let (data, answer) = try? await URLSession.shared.data(for: request), (answer as? HTTPURLResponse)?.statusCode == 200 else { return }
                image = UIImage(data: data)
            }
    }
}
