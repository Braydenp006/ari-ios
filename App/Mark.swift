import PencilKit
import SwiftUI
import WebKit

/// What was on screen, to draw on. It goes into the chat's message box, where you write what's wrong and send it.
struct Marking: Identifiable {
    let id = UUID()
    let picture: UIImage
    var about = ""      // which preview it is, for Ari

    /// What a page shows right now, such as a part from the side you turned it to.
    @MainActor static func of(_ web: WKWebView?, about: String = "") -> Marking? {
        var done = false
        let picture = web.map { web in   // not WebKit's own snapshot, which can leave out 3D
            UIGraphicsImageRenderer(bounds: web.bounds).image { _ in done = web.drawHierarchy(in: web.bounds, afterScreenUpdates: true) }
        }
        guard done, let picture else {
            Ari.shared.problem = "The screen couldn't be copied. Try again."
            return nil
        }
        return Marking(picture: picture, about: about)
    }
}

struct MarkView: View {
    let marking: Marking
    let add: (Data) -> Void
    @State private var drawing = PKDrawing()
    @State private var size = CGSize.zero
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Circle it") {
                Button("Cancel") { dismiss() }
            } right: {
                Button("Add to chat") {
                    guard let data = marked() else { return Ari.shared.problem = "The picture couldn't be made. Try again." }
                    dismiss()
                    add(data)
                }
                .disabled(drawing.strokes.isEmpty)
            }
            Image(uiImage: marking.picture)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("What was on screen")
                .overlay { Pen(drawing: $drawing).accessibilityLabel("Draw here") }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { drawing.strokes.removeLast() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.ledger(slim: true))
                .disabled(drawing.strokes.isEmpty)
                .padding(8)
        }
        .background(Color.ground)
        .interactiveDismissDisabled()   // drawing downwards would close it
    }

    /// The picture with the lines on it, at most 1600 pixels.
    private func marked() -> Data? {
        let whole = marking.picture.size
        guard size.width > 0, whole.width > 0, whole.height > 0 else { return nil }
        let shrink = min(marking.picture.scale, 1600 / max(whole.width, whole.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = shrink
        let place = CGRect(origin: .zero, size: whole)
        return UIGraphicsImageRenderer(size: whole, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            marking.picture.draw(in: place)
            drawing.image(from: CGRect(origin: .zero, size: size), scale: shrink * whole.width / size.width).draw(in: place)
        }
    }
}

/// A red pen for a finger.
private struct Pen: UIViewRepresentable {
    @Binding var drawing: PKDrawing

    func makeCoordinator() -> Coordinator { Coordinator($drawing) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .red, width: 6)
        canvas.overrideUserInterfaceStyle = .light   // in dark mode PencilKit changes the colours
        canvas.isOpaque = false
        canvas.backgroundColor = .clear
        canvas.isScrollEnabled = false
        canvas.delegate = context.coordinator
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context _: Context) {
        if canvas.drawing != drawing { canvas.drawing = drawing }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        private let drawing: Binding<PKDrawing>
        init(_ drawing: Binding<PKDrawing>) { self.drawing = drawing }

        func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {
            if drawing.wrappedValue != canvas.drawing { drawing.wrappedValue = canvas.drawing }
        }
    }
}
