#if DEBUG
import SwiftUI

/// The check build starts the app with this on an iPhone Duo simulator (tools/try_duo.sh): it opens one screen and says how big everything is, each time that changes. It isn't in the real app.
struct TryLayout: View {
    private static let given = ProcessInfo.processInfo.environment
    static var wanted: Bool { given["ARI_TRY"] == "layout" }

    var body: some View {
        GeometryReader { space in
            let edges = space.safeAreaInsets
            Color.clear.onChange(of: "size \(space.size) top \(edges.top) left \(edges.leading) bottom \(edges.bottom) right \(edges.trailing)", initial: true) { _, now in
                FileHandle.standardError.write(Data("LAYOUT \(now)\n".utf8))   // print() would wait until there's more
            }
        }
        .task { if let page = Self.given["ARI_PAGE"].flatMap(Ari.Page.init) { try? await Task.sleep(for: .seconds(2)); Ari.shared.page = page } }
    }
}
#endif
