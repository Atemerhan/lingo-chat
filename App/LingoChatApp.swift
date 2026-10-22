import SwiftUI

@main
struct LingoChatApp: App {
    @StateObject private var environment = AppEnvironment.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .task {
                    environment.currentUser = await environment.auth.currentUser()
                }
        }
    }
}
