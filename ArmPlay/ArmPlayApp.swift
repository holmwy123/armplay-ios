import SwiftUI

@main
struct ArmPlayApp: App {
    init() {
        Log.note("ArmPlay started (build \(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")). \(Device.summary)")
    }
    var body: some Scene {
        WindowGroup { RootView() }
    }
}
