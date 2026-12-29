import SwiftUI

/// iOS shell. No game code is included or run by the shell itself: the
/// finale build statically links the Paint Splash runtime plus game code
/// recompiled on the builder's Mac from their own dump (see README,
/// "The finale flow"). Assets are imported on-device at first run.
@main
struct PaperMarioColorSplashIOSApp: App {
    @StateObject private var session = GameSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(session)
        }
        .onChange(of: scenePhase) { _, newPhase in
            session.handleScenePhase(newPhase)
        }
    }
}
