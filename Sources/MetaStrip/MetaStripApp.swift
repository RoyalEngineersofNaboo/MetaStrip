import SwiftUI

@main
struct MetaStripApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 760, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 880, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
