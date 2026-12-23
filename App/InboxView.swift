import AriKit
import SwiftUI

/// What Ari wants to do, and what it told you lately. Messages can be swiped away; requests need an answer.
struct InboxView: View {
    @ObservedObject var ari: Ari

    var body: some View {
        NavigationStack {
            List {
                if !ari.approvals.isEmpty {
                    Section { ForEach(ari.approvals) { RequestView(ari: ari, approval: $0) } } header: { Text("Needs your OK").font(.heading) }
                        .ledgerRow()
                }
                if !ari.notices.isEmpty {
                    Section {
                        ForEach(ari.notices) { notice in
                            message(notice)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button("Clear", role: .destructive) { Task { await ari.clear([notice]) } }
                                }
                        }
                    } header: { Text("From Ari").font(.heading) }
                        .ledgerRow()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(.black)
            .overlay { if ari.approvals.isEmpty, ari.notices.isEmpty { ContentUnavailableView("Nothing here", systemImage: "tray") } }
            .navigationTitle("Inbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !ari.notices.isEmpty { Button("Clear all") { Task { await ari.clear(ari.notices) } } }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { ari.page = nil } }
            }
            .refreshable { await ari.refresh() }
        }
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(notice.open.isEmpty)
    }
}

private extension View {
    func ledgerRow() -> some View { listRowBackground(Color.black).listRowSeparatorTint(.line) }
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
        Color.black
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.line) }
            .accessibilityHidden(true)
            .task {
                guard let (data, answer) = try? await URLSession.shared.data(for: request), (answer as? HTTPURLResponse)?.statusCode == 200 else { return }
                image = UIImage(data: data)
            }
    }
}
