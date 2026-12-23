import AriKit
import SwiftUI

/// What Ari wants to do, in full and exactly as it's signed (yes needs Face ID), and what it told you lately.
struct InboxView: View {
    @ObservedObject var ari: Ari
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                if !ari.approvals.isEmpty {
                    Section("Needs your OK") { ForEach(ari.approvals) { approval in request(approval) } }
                }
                if !ari.notices.isEmpty {
                    Section("From Ari") { ForEach(ari.notices) { notice in message(notice) } }
                }
            }
            .overlay { if ari.approvals.isEmpty, ari.notices.isEmpty { ContentUnavailableView("Nothing here", systemImage: "tray") } }
            .navigationTitle("Inbox")
            .toolbar { Button("Done") { ari.showInbox = false } }
            .refreshable { await ari.refresh() }
        }
    }

    private func request(_ approval: Approval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: approval.title).font(.headline)
            Text(verbatim: approval.text)
            Text(Date(timeIntervalSince1970: TimeInterval(approval.at)), style: .relative).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Deny", role: .destructive) { answer(approval, yes: false) }.buttonStyle(.bordered)
                Spacer()
                Button { answer(approval, yes: true) } label: { Label("Approve", systemImage: "faceid") }
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(.black)
            }
            .disabled(busy)
        }
        .padding(.vertical, 6)
    }

    private func message(_ notice: Notice) -> some View {
        Button { ari.open(notice.open) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: notice.title).font(.headline)
                Text(verbatim: notice.message).font(.subheadline)
                Text(Date(timeIntervalSince1970: TimeInterval(notice.at)), format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .disabled(notice.open.isEmpty)
    }

    private func answer(_ approval: Approval, yes: Bool) {
        busy = true
        Task {
            await ari.answer(approval, yes: yes)
            busy = false
        }
    }
}
