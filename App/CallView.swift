import AriKit
import SwiftUI

/// One big button that starts and ends a call.
struct CallView: View {
    @ObservedObject var calls: CallManager
    let home: Home?
    let pair: (Home) -> Void
    @State private var badLink = false

    var body: some View {
        VStack(spacing: 40) {
            Spacer()
            Text("Ari").font(.system(size: 56, weight: .bold, design: .serif))
            status.font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(minHeight: 60)
            if let home {
                Button {
                    Task {
                        if calls.isBusy { await calls.end() } else { await calls.start(home) }
                    }
                } label: {
                    Image(systemName: calls.isBusy ? "phone.down.fill" : "phone.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.white)
                        .frame(width: 180, height: 180)
                        .background(calls.isBusy ? Color.red : Color.green, in: Circle())
                }
                .accessibilityLabel(calls.isBusy ? "End call" : "Call Ari")
            }
            Spacer()
            PasteButton(payloadType: String.self) { texts in
                let link = texts.first.flatMap(Home.init(link:))
                Task { @MainActor in
                    badLink = link == nil
                    if let link { pair(link) }
                }
            }
            .opacity(home == nil ? 1 : 0.4)
            .disabled(calls.isBusy)
            Text(badLink ? "That isn't a pairing link." : home == nil ? "Open or paste the pairing link from your server." : "Paste a new pairing link to change servers.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var status: some View {
        switch calls.state {
        case .idle: Text(home == nil ? "Not paired yet" : "Ready")
        case .connecting: Text("Calling…")
        case .live(let since): Text(since, style: .timer).monospacedDigit()
        case .failed(let problem): Text(problem.text)
        }
    }
}
