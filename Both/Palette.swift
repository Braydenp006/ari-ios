import SwiftUI

/// Ledger in pine: green-black, pale gold, and keycaps with a hard edge under them. Styli has the warm, soft look; this one is meant to differ. The values are in docs/iphone-app.md in the ari repo, and the same as the web pages'.
extension Color {
    static let ground = Color(red: 0.051, green: 0.082, blue: 0.071)
    static let side = Color(red: 0.078, green: 0.125, blue: 0.106)    // cards and the bar
    static let raise = Color(red: 0.125, green: 0.188, blue: 0.161)   // buttons
    static let well = Color(red: 0.027, green: 0.051, blue: 0.039)    // where you type
    static let edge = Color(red: 0.016, green: 0.031, blue: 0.024)     // under a key or a card
    static let goldEdge = Color(red: 0.490, green: 0.408, blue: 0.220)
    static let gold = Color(red: 0.812, green: 0.722, blue: 0.486)
    static let green = Color(red: 0.373, green: 0.682, blue: 0.533)      // Talk
    static let greenEdge = Color(red: 0.184, green: 0.373, blue: 0.286)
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
    /// A keycap: a face with light along its top, standing `height` above a hard edge. Pressed, it goes down onto the edge.
    func key(_ face: Color, edge: Color = .edge, in shape: RoundedRectangle = .control, height: CGFloat = 3, down: Bool = false) -> some View {
        background {
            shape.fill(face)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(down ? 0.06 : 0.14), .clear], startPoint: .top, endPoint: .center)) }
        }
        .offset(y: down ? height : 0)
        .background {
            shape.inset(by: -1).fill(Color.edge).offset(y: height)
            shape.fill(edge).offset(y: height)
        }
    }

    func card() -> some View { padding(14).frame(maxWidth: .infinity, alignment: .leading).key(.side, in: .card, height: 2) }
}
