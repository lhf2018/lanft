import SwiftUI

@main
struct LanFTApp: App {
    @StateObject private var node = LanFTNode()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup { ContentView(node: node).onAppear { node.start() } }
            .onChange(of: scenePhase) { phase in
                if phase == .active { node.start() }
                else if phase == .background { node.stop() }
            }
    }
}
