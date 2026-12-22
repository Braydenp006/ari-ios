import AriKit
import SwiftUI

/// The full text of what Ari wants to do, exactly as it's signed. Yes needs Face ID.
struct ApprovalsView: View {
    @ObservedObject var ari: Ari
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List(ari.approvals) { approval in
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
            .overlay { if ari.approvals.isEmpty { ContentUnavailableView("Nothing to approve", systemImage: "checkmark.shield") } }
            .navigationTitle("Approvals")
            .toolbar { Button("Done") { ari.showApprovals = false } }
            .refreshable { await ari.refresh() }
        }
    }

    private func answer(_ approval: Approval, yes: Bool) {
        busy = true
        Task {
            await ari.answer(approval, yes: yes)
            busy = false
        }
    }
}
