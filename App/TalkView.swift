import SwiftUI
import UIKit

/// Swiping this down keeps the conversation going; the bar on the main screen brings it back.
struct TalkView: View {
    @ObservedObject var talk: Talk
    @State private var camera = false

    var body: some View {
        VStack(spacing: 16) {
            Wave(talk: talk).frame(height: 90).padding(.top, 28)
            Text(status).font(.headline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(talk.lines) { line in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(line.mine ? "You" : "Ari").font(.caption.bold()).foregroundStyle(line.mine ? Color.secondary : Color.gold)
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
            if !talk.photo.isEmpty { Text(talk.photo).font(.footnote).foregroundStyle(.secondary) }
            HStack(spacing: 40) {
                if talk.isOn {
                    round(talk.muted ? "mic.slash.fill" : "mic.fill", talk.muted ? "Unmute" : "Mute", .gray) { await talk.toggleMute() }
                    round("camera.fill", "Show Ari a photo", .gray) { camera = true }
                        .disabled(talk.state != .live || !UIImagePickerController.isSourceTypeAvailable(.camera))
                    round("xmark", "End", .red) { await talk.end() }
                } else {
                    round("arrow.clockwise", "Try again", .green) { await talk.start(in: talk.chat) }
                }
            }
            .padding(.bottom)
        }
        .fullScreenCover(isPresented: $camera) {
            Camera { image in
                camera = false
                if let image { Task { await talk.send(image) } }
            }
            .ignoresSafeArea()
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
    }

    private var status: String {
        switch talk.state {
        case .idle: "Finished"
        case .connecting: "Connecting…"
        case .failed(let problem): problem.text
        case .live where talk.muted: "Muted"
        case .live: ["listening": "Listening", "thinking": "Thinking…", "speaking": "Speaking"][talk.doing] ?? "Waking Ari up…"
        }
    }

    private func round(_ icon: String, _ name: String, _ color: Color, _ action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: icon).font(.title2).foregroundStyle(.white).frame(width: 64, height: 64).background(color, in: Circle())
        }
        .accessibilityLabel(name)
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
                    Capsule().fill(Color.gold).frame(width: 10, height: max(10, 90 * shape * (0.25 + 0.75 * level * wobble)))
                }
            }
            .animation(.easeOut(duration: 0.1), value: level)
        }
        .accessibilityHidden(true)
    }
}
