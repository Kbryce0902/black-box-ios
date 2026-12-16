import SwiftUI

@main struct LibraryApp: App {
    @AppStorage("appearance") private var appearance = "system"
    @StateObject private var player = Player()
    @StateObject private var metadata = MetadataStore()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(player).environmentObject(metadata)
                .task(id:player.bookmarks.map(\.id)) { await metadata.sync(player.bookmarks) }
                #if targetEnvironment(simulator) && DEBUG
                .task {
                    if ProcessInfo.processInfo.arguments.contains("--metadata-test") { player.tab = .library }
                    else { await player.simulatorCheck() }
                }
                #endif
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .tint(Color(uiColor: UIColor { traits in
                    traits.userInterfaceStyle == .dark
                    ? UIColor(red:0.36,green:0.86,blue:0.79,alpha:1)
                    : UIColor(red:0.0,green:0.42,blue:0.40,alpha:1)
                }))
                .onChange(of:phase) { _, new in
                    player.sceneChanged(background:new == .background, active:new == .active)
                    if new == .active { metadata.resume() }
                }
                .alert("Progress",isPresented:Binding(get:{player.storageError != nil},set:{if !$0 {player.storageError = nil}})) {
                    Button("OK") { player.storageError = nil }
                } message: { Text(player.storageError ?? "") }
        }
    }
}
