import SwiftUI

@main struct LibraryApp: App {
    @StateObject private var player = Player()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(player)
                #if targetEnvironment(simulator) && DEBUG
                .task { await player.simulatorCheck() }
                #endif
                .tint(Color(red:0.05,green:0.58,blue:0.55))
                .onChange(of:phase) { _, new in if new != .active { player.save() } }
                .alert("Progress",isPresented:Binding(get:{player.storageError != nil},set:{if !$0 {player.storageError = nil}})) {
                    Button("OK") { player.storageError = nil }
                } message: { Text(player.storageError ?? "") }
        }
    }
}
