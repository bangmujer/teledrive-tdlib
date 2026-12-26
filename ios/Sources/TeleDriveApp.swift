import SwiftUI

@main
struct TeleDriveApp: App {
    @StateObject private var client = TDClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
        }
    }
}
