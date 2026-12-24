import SwiftUI
import Vision
import VisionKit

/// Apple's document scanner. The pages become one PDF that Ari can read, because the phone puts the words it recognises in it.
struct ScanView: UIViewControllerRepresentable {
    let done: ([UIImage]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_: VNDocumentCameraViewController, context _: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([UIImage]) -> Void
        init(_ done: @escaping ([UIImage]) -> Void) { self.done = done }

        func documentCameraViewController(_: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done((0 ..< scan.pageCount).map(scan.imageOfPage(at:)))
        }

        func documentCameraViewControllerDidCancel(_: VNDocumentCameraViewController) { done([]) }

        func documentCameraViewController(_: VNDocumentCameraViewController, didFailWithError error: Error) {
            done([])
            Task { @MainActor in Ari.shared.problem = "The scanner stopped.\n\n\(error.localizedDescription)" }
        }
    }
}

enum Scan {
    /// The words are drawn first and the page on top of them, so you see the scan and Ari can read it.
    static func pdf(_ pages: [UIImage]) async -> Data {
        await Task.detached(priority: .userInitiated) {
            UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { pdf in
                for page in pages {
                    autoreleasepool {
                        let scale = min(1, 2200 / max(page.size.width, page.size.height))
                        let area = CGRect(x: 0, y: 0, width: page.size.width * scale, height: page.size.height * scale)
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        let small = UIGraphicsImageRenderer(size: area.size, format: format).jpegData(withCompressionQuality: 0.6) { _ in page.draw(in: area) }
                        guard let image = UIImage(data: small) else { return }
                        pdf.beginPage(withBounds: area, pageInfo: [:])
                        for (text, place) in words(in: image) {
                            let spot = CGRect(x: place.minX * area.width, y: (1 - place.maxY) * area.height, width: place.width * area.width, height: place.height * area.height)
                            (text as NSString).draw(at: spot.origin, withAttributes: [.font: UIFont.systemFont(ofSize: max(4, spot.height * 0.8))])
                        }
                        image.draw(in: area)
                    }
                }
            }
        }.value
    }

    /// Lines of text and where they are, from 0 to 1 and counted from the bottom.
    private static func words(in image: UIImage) -> [(String, CGRect)] {
        guard let picture = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try? VNImageRequestHandler(cgImage: picture).perform([request])
        return (request.results ?? []).compactMap { line in line.topCandidates(1).first.map { ($0.string, line.boundingBox) } }
    }
}
