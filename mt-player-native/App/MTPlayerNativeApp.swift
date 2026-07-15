import SwiftUI

@main
struct MTPlayerNativeApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(.dark)
        }
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
    }
}
