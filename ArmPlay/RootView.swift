import SwiftUI

/// Placeholder screens so the pipeline can be tested end to end. The real ArmPlay screens (Home, library, game page, Settings) are
/// built after their mockups are approved.
struct RootView: View {
    var body: some View {
        LauncherRepresentable().ignoresSafeArea().background(Color(red: 0x0B / 255, green: 0x0D / 255, blue: 0x12 / 255)).preferredColorScheme(.dark)
    }
}

struct LogView: View {
    @ObservedObject private var log = Log.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView { Text(log.text).font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding() }
                .navigationTitle("Log")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Image(systemName: "xmark") } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Copy") { UIPasteboard.general.string = log.text }
                        Button("Clear") { log.clear() }
                        ShareLink(item: log.text)
                    }
                }
        }
    }
}
