import SwiftUI

@main
struct TeleDriveMacApp: App {
    @StateObject private var client = TDClient()

    var body: some Scene {
        WindowGroup {
            MacContentView()
                .environmentObject(client)
                .frame(minWidth: 900, minHeight: 600)
                .onAppear { client.ensureStarted() }
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
