import SwiftUI

@main
struct ArmPlayApp: App {
    init() {
        Log.note("ArmPlay started. \(Device.summary)")
    }
    var body: some Scene {
        WindowGroup { RootView() }
    }
}
