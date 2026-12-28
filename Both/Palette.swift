import SwiftUI

/// Ledger in pine: green-black and pale gold, with soft buttons. Styli is warm brown; this one is meant to differ. The values are in docs/iphone-app.md in the ari repo, and the same as the web pages'.
extension Color {
    static let ground = Color(red: 0.051, green: 0.082, blue: 0.071)
    static let side = Color(red: 0.078, green: 0.125, blue: 0.106)    // cards and the bar
    static let raise = Color(red: 0.125, green: 0.188, blue: 0.161)   // buttons
    static let well = Color(red: 0.027, green: 0.051, blue: 0.039)    // where you type
    static let deepGold = Color(red: 0.490, green: 0.408, blue: 0.220)
    static let gold = Color(red: 0.812, green: 0.722, blue: 0.486)
    static let line = Color(red: 0.141, green: 0.212, blue: 0.180)
    static let ink = Color(red: 0.933, green: 0.953, blue: 0.933)
    static let dim = Color(red: 0.616, green: 0.702, blue: 0.659)
    static let onGold = Color(red: 0.090, green: 0.075, blue: 0.039)
    static let warning = Color(red: 1, green: 0.541, blue: 0.478)
}

extension RoundedRectangle {
    static let control = RoundedRectangle(cornerRadius: 10, style: .circular)
    static let card = RoundedRectangle(cornerRadius: 14, style: .circular)
}

extension View {
    /// A soft button: a slight fade from light to dark, and a blurred shadow. Pressed, it shrinks a little.
    func key(_ face: Color, in shape: RoundedRectangle = .control, down: Bool = false) -> some View {
        background {
            shape.fill(face)
                .shadow(color: .black.opacity(0.35), radius: 1, y: 1)
                .shadow(color: .black.opacity(0.2), radius: 6, y: 4)
            shape.fill(LinearGradient(colors: [.white.opacity(0.09), .clear, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom))
        }
        .brightness(down ? -0.04 : 0)
        .scaleEffect(down ? 0.97 : 1)
    }

    func card() -> some View { padding(14).frame(maxWidth: .infinity, alignment: .leading).key(.side, in: .card) }
}
