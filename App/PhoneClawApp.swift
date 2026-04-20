import SwiftUI

@main
struct PhoneClawApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .onOpenURL { url in
                    _ = PhoneClawURLHandler.handle(url)
                }
        }
    }
}
