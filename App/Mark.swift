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
        web?.endEditing(true)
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

/// The ... in a preview. The desktop's page has its own (desktop/web/desktop.js).
struct MarkMenu: View {
    let circle: () -> Void

    var body: some View {
        Menu {
            Button(action: circle) { Label("Circle something", systemImage: "pencil.tip.crop.circle") }
        } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button)
            .buttonStyle(.ledger())
            .accessibilityLabel("More")
    }
}

/// Drawn right on what you're looking at, which holds still for it. Nothing else opens.
struct MarkView: View {
    let marking: Marking
    let add: (Data) -> Void
    let close: () -> Void
    @State private var drawing = PKDrawing()

    var body: some View {
        Image(uiImage: marking.picture)
            .accessibilityLabel("What was on screen")
            .overlay { Pen(drawing: $drawing).accessibilityLabel("Draw here") }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .ignoresSafeArea(.container, edges: .top)   // the desktop's page reaches up there too
            .overlay(alignment: .top) { message }
    }

    private var message: some View {
        HStack(spacing: 8) {
            if drawing.strokes.isEmpty {
                Text("Circle what you want to show Ari").font(.callout).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button { drawing.strokes.removeLast() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Undo")
                Button("Add to chat") { if let data = marked() { add(data) } else { Ari.shared.problem = "The picture couldn't be made. Try again." } }.buttonStyle(.ledger(.main, wide: true, slim: true))
            }
            Button(action: close) { Image(systemName: "xmark") }.buttonStyle(.ledger(slim: true)).accessibilityLabel("Stop circling")
        }
        .padding(10)
        .frame(maxWidth: 480)
        .card()
        .padding(8)
    }

    /// The picture with the lines on it, at most 1600 pixels.
    private func marked() -> Data? {
        let whole = marking.picture.size
        guard whole.width > 0, whole.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(marking.picture.scale, 1600 / max(whole.width, whole.height))
        let place = CGRect(origin: .zero, size: whole)
        return UIGraphicsImageRenderer(size: whole, format: format).jpegData(withCompressionQuality: 0.85) { _ in
            marking.picture.draw(in: place)
            drawing.image(from: place, scale: format.scale).draw(in: place)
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
