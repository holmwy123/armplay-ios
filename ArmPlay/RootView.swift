import SwiftUI

/// Placeholder screens so the pipeline can be tested end to end. The real ArmPlay screens (Home, library, game page, Settings) are
/// built after their mockups are approved.
struct RootView: View {
    var body: some View {
        TabView {
            LibraryPlaceholder().tabItem { Label("Games", systemImage: "gamecontroller") }
            LogView().tabItem { Label("Log", systemImage: "doc.text") }
        }
    }
}

struct LibraryPlaceholder: View {
    var body: some View {
        NavigationStack {
            List(Systems.all) { s in
                VStack(alignment: .leading) {
                    Text(s.title)
                    Text(s.plan == "now" ? "planned for the first builds" : "we'll try it and see how fast it runs").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("ArmPlay")
        }
    }
}

struct LogView: View {
    @ObservedObject private var log = Log.shared
    var body: some View {
        NavigationStack {
            ScrollView { Text(log.text).font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding() }
                .navigationTitle("Log")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: log.text) }
                    ToolbarItem(placement: .topBarLeading) { Button("Clear") { log.clear() } }
                }
        }
    }
}
