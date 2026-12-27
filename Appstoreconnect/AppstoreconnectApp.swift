import SwiftUI

extension Notification.Name {
    /// Posted by the Help menu; `object` is the `GuideTopic` to open.
    static let openGuide = Notification.Name("openGuide")
}

@main
struct AppstoreconnectApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 800, minHeight: 550)
        }
        .defaultSize(width: 1100, height: 750)
        .commands {
            CommandGroup(replacing: .help) {
                Button("App Store Connect Guide") {
                    NotificationCenter.default.post(name: .openGuide, object: GuideTopic.gettingStarted)
                }
                .keyboardShortcut("?", modifiers: .command)
                Button("Create Starter Kit…") {
                    NotificationCenter.default.post(name: .openGuide, object: GuideTopic.starterKit)
                }
            }
        }
    }
}
