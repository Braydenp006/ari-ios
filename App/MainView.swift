import AriKit
import SwiftUI

/// Chats, with a thin bar on top for talking and approvals.
struct MainView: View {
    @StateObject private var chats: Chats
    @ObservedObject private var ari = Ari.shared
    @ObservedObject private var talk = Talk.shared
    @Environment(\.scenePhase) private var phase

    init(home: Home) { _chats = StateObject(wrappedValue: Chats(home: home)) }

    var body: some View {
        VStack(spacing: 0) {
            bar
            ChatsView(chats: chats)
                .overlay {
                    if chats.failed {
                        VStack(spacing: 16) {
                            Text(CallProblem.unreachable.text)
                            Button("Try again") { chats.retry() }.buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                    }
                }
        }
        .background(.black)
        .ignoresSafeArea(.keyboard)
        .sheet(isPresented: $talk.showing) { TalkView(talk: talk) }
        .sheet(isPresented: $ari.showApprovals) { ApprovalsView(ari: ari) }
        .onChange(of: talk.isOn) { _, on in
            if !on, let chat = talk.chat { chats.show(chat) }   // what was said is in the chat now
        }
        .onChange(of: ari.chatToOpen, initial: true) { _, chat in
            guard let chat else { return }
            chats.show(chat)
            ari.chatToOpen = nil
        }
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                await ari.refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var bar: some View {
        HStack {
            Button { ari.showApprovals = true } label: {
                Image(systemName: ari.approvals.isEmpty ? "checkmark.shield" : "exclamationmark.shield.fill").font(.title3)
            }
            .accessibilityLabel(ari.approvals.isEmpty ? "Approvals, none waiting" : "Approvals, \(ari.approvals.count) waiting")
            Spacer()
            Button {
                if talk.isOn { talk.showing = true } else { Task { await talk.start(in: chats.open) } }
            } label: {
                Label(talk.isOn ? "Talking" : chats.open == nil ? "Talk" : "Talk in this chat", systemImage: "waveform").font(.headline)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(.black)
            if talk.isOn {
                Button { Task { await talk.end() } } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .tint(.red)
                    .accessibilityLabel("End")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }
}

/// Shown until the phone is paired.
struct PairView: View {
    @State private var badLink = false

    var body: some View {
        VStack(spacing: 24) {
            Text("Ari").font(.system(size: 56, weight: .bold, design: .serif)).foregroundStyle(Color.gold)
            Text("Run pair.py on your server, then point the camera at the code. You can also paste the link.").multilineTextAlignment(.center)
            PasteButton(payloadType: String.self) { texts in
                let link = texts.first.flatMap(Home.init(link:))
                Task { @MainActor in
                    badLink = link == nil
                    Ari.shared.offered = link
                }
            }
            if badLink { Text("That isn't a pairing link.").foregroundStyle(.red) }
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}
