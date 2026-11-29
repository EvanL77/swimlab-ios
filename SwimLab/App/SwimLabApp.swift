import SwiftUI

@main
struct SwimLabApp: App {
    @State private var session = SwimSession(store: ClipStore())

    init() {
        PickedVideo.clearLeftovers()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .preferredColorScheme(.dark)
                .tint(.accent)
                #if DEBUG
                .task { await AutoRun.runIfRequested(session: session) }
                #endif
        }
    }
}
