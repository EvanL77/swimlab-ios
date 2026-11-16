import SwiftUI

@main
struct SwimLabApp: App {
    @State private var session = SwimSession()

    init() {
        PickedVideo.clearLeftovers()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(session)
                .preferredColorScheme(.dark)
                .tint(.accent)
                #if DEBUG
                .task { await AutoRun.runIfRequested(session: session) }
                #endif
        }
    }
}
