import SwiftUI

@main
struct MTGScannerApp: App {
    @State private var store = CollectionStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TabView(selection: $store.tab) {
                CollectionView()
                    .tabItem { Label("Collection", systemImage: "square.stack") }
                    .tag(AppTab.collection)
                LocationsView()
                    .tabItem { Label("Binders & Decks", systemImage: "books.vertical") }
                    .tag(AppTab.decks)
                ScanView()
                    .tabItem { Label("Scan", systemImage: "camera.viewfinder") }
                    .tag(AppTab.scan)
            }
            .environment(store)
            .task { await store.refreshPricesIfStale() }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { store.saveNow() }
            }
        }
    }
}
