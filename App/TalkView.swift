import struct LiveKit.SwiftUIVideoView
import SwiftUI
import UIKit

/// Swiping this down keeps the conversation going; the bar on the main screen brings it back.
struct TalkView: View {
    @ObservedObject var talk: Talk
    @State private var camera = false
    @State private var size = PresentationDetent.medium

    init(talk: Talk) {
        self.talk = talk
        _size = State(initialValue: talk.big ? .large : .medium)
    }

    var body: some View {
        VStack(spacing: 16) {
            if let film = talk.filming {
                SwiftUIVideoView(film, layoutMode: .fit)
                    .frame(height: 300)
                    .overlay(alignment: .bottomTrailing) {
                        Button { Task { await talk.turnCamera() } } label: { Image(systemName: "arrow.triangle.2.circlepath.camera") }
                            .buttonStyle(.ledger(slim: true)).padding(8).accessibilityLabel("Use the other camera")
                    }
                    .padding(.top, 28)
                    .accessibilityLabel("What Ari sees")
            } else {
                Wave(talk: talk).frame(height: 90).padding(.top, 28)
            }
            if talk.sharing { Label("Ari sees your screen, in other apps too", systemImage: "rectangle.on.rectangle").font(.footnote).foregroundStyle(Color.gold) }
            Text(status).font(.headline).foregroundStyle(Color.dim).multilineTextAlignment(.center)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(talk.lines) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.mine ? "You" : "Ari").font(.caption.bold()).foregroundStyle(line.mine ? Color.dim : Color.gold)
                                Text(line.text)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                            .id(line.id)
                        }
                    }
                    .padding(.horizontal)
                }
                .onChange(of: talk.lines.last?.text) { if let last = talk.lines.last { scroll.scrollTo(last.id, anchor: .bottom) } }
            }
            if talk.isOn, talk.working {
                HStack(spacing: 12) {
                    Text("Working on it. You can hang up.").font(.footnote).foregroundStyle(Color.dim)
                    Spacer(minLength: 0)
                    Button("Stop the work") { Task { await talk.stopWork() } }.buttonStyle(.ledger())
                }
                .padding(.horizontal)
            }
            if !talk.photo.isEmpty { Text(talk.photo).font(.footnote).foregroundStyle(Color.dim) }
            HStack(spacing: 8) {
                if talk.isOn {
                    Button(talk.muted ? "Unmute" : "Mute") { Task { await talk.toggleMute() } }.buttonStyle(.ledger(wide: true))
                    if let loud = talk.loud {
                        Button(loud ? "Earpiece" : "Speaker") { talk.toggleSpeaker() }.buttonStyle(.ledger(wide: true))
                    }
                    if talk.filming != nil {
                        Button("Camera off") { Task { await talk.film(false) } }.buttonStyle(.ledger(.main, wide: true))
                    } else if talk.sharing {
                        Button("Stop sharing") { Task { await talk.share(false) } }.buttonStyle(.ledger(.main, wide: true))
                    } else {
                        Menu("Show") {
                            Group {
                                Button { size = .large; Task { await talk.film(true) } } label: { Label("Live camera", systemImage: "video") }
                                Button { camera = true } label: { Label("Take a photo", systemImage: "camera") }
                            }
                            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                            if #available(iOS 27.0, *) {
                                Button { Task { await talk.share(true) } } label: { Label("This phone's screen", systemImage: "rectangle.on.rectangle") }
                            }
                        }
                        .menuStyle(.button)
                        .buttonStyle(.ledger(wide: true))
                        .disabled(talk.state != .live)
                    }
                    Button("End") { Task { await talk.end() } }.buttonStyle(.ledger(.danger, wide: true))
                } else {
                    Button("Try again") { Task { await talk.start(in: talk.chat) } }.buttonStyle(.ledger(.main, wide: true))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal)
            TypeBar(prompt: "Type instead", enabled: talk.state == .live) { await talk.type($0) }
        }
        .background(Color.ground)
        .onDisappear { Task { await talk.film(false) } }   // never on without seeing it
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in Task { await talk.film(false) } }
        .fullScreenCover(isPresented: $camera) {
            Camera { image in
                camera = false
                if let image { Task { await talk.send(image) } }
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.medium, .large], selection: $size)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
    }

    private var status: String {
        switch talk.state {
        case .idle: "Finished"
        case .connecting: talk.hears ? "Go ahead, I'm listening" : "Connecting…"
        case .failed(let problem): problem.text
        case .live where talk.muted: "Muted"
        case .live: ["listening": "Listening", "thinking": "Thinking…", "speaking": "Speaking"][talk.doing] ?? "Waking Ari up…"
        }
    }
}

private struct Camera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_: UIImagePickerController, context _: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_: UIImagePickerController) { done(nil) }
    }
}

/// Five bars like the icon, moving with Ari's voice.
private struct Wave: View {
    let talk: Talk
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: still || !talk.isOn)) { time in
            let level = CGFloat(min(1, talk.level * 2.5)), now = time.date.timeIntervalSinceReferenceDate
            HStack(spacing: 10) {
                ForEach(0 ..< 5, id: \.self) { i in
                    let shape: CGFloat = [0.3, 0.63, 1, 0.63, 0.3][i]
                    let wobble = 0.75 + 0.25 * CGFloat(sin(now * 9 + Double(i) * 1.7))
                    RoundedRectangle(cornerRadius: 2).fill(Color.gold).frame(width: 10, height: max(10, 90 * shape * (0.25 + 0.75 * level * wobble)))
                }
            }
            .animation(.easeOut(duration: 0.1), value: level)
        }
        .accessibilityHidden(true)
    }
}
