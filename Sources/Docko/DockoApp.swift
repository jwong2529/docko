import SwiftUI

@main
struct DockoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Docko", id: "main") {
            ContentView(store: appDelegate.store)
        }
        .windowResizability(.contentSize)
    }
}
