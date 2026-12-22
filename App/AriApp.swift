import AriKit
import SwiftUI

@main
struct AriApp: App {
    @StateObject private var calls = CallManager.shared
    @State private var home = HomeStore.load()
    @State private var offered: Home?

    var body: some Scene {
        WindowGroup {
            CallView(calls: calls, home: home, pair: { offered = $0 })
                .preferredColorScheme(.dark)
                .onOpenURL { offered = Home(link: $0.absoluteString) }
                .alert("Pair with Ari?", isPresented: Binding(get: { offered != nil }, set: { if !$0 { offered = nil } }), presenting: offered) { new in
                    Button("Pair") {
                        HomeStore.save(new)
                        home = new
                    }
                    Button("Cancel", role: .cancel) {}
                } message: { new in
                    Text("Calls will go to \(new.host). Only continue if you just asked for this on your own server.")
                }
        }
    }
}
