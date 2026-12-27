import RemoteKit
import SwiftUI

@main
struct PhoneApp: App {
    @State private var store = MacStore()

    var body: some Scene {
        WindowGroup {
            HomeView(store: store)
        }
    }
}
