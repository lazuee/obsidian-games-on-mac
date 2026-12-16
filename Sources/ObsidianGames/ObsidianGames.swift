import SwiftUI

@main
struct ObsidianGamesApp: App {
    @NSApplicationDelegateAdaptor(AppMenu.self) private var appMenu
    @State private var runner = Runner()

    var body: some Scene {
        WindowGroup { ContentView(runner: runner) }
            .windowResizability(.contentSize)
    }
}
