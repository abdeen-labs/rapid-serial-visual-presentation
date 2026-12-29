import Observation
import SwiftUI

/// What the File menu opens over the library. `ContentView` owns one per
/// window, shows what it asks for, and publishes it to the app's menu bar
/// commands. It's a model rather than closures, which SwiftUI can't compare:
/// with those, the menus would update each time the library redraws.
@Observable
final class LibraryActions {
    var isImporting = false
    var showTextInput = false
    var showAddArticle = false
    /// False while another sheet is up, where Add Article's couldn't show.
    var canAddArticle = false
}

/// File ▸ New Text… (⌘N), Import File… (⌘O), and Add Article… (⌘L), in
/// place of New Window.
struct LibraryCommands: Commands {
    @FocusedValue(LibraryActions.self) private var actions

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Text…") {
                actions?.showTextInput = true
            }
            .keyboardShortcut("n")
            .disabled(actions == nil)

            Button("Import File…") {
                actions?.isImporting = true
            }
            // iOS has its own ⌘O in this menu while the menu is built, and
            // over a repeated shortcut it drops this whole group. There
            // `importsFileWithKeyboard(_:)` takes ⌘O.
            #if os(macOS)
            .keyboardShortcut("o")
            #endif
            .disabled(actions == nil)

            // ⌘L, as for Open Location… in Safari and QuickTime Player.
            Button("Add Article…") {
                actions?.showAddArticle = true
            }
            .keyboardShortcut("l")
            .disabled(actions?.canAddArticle != true)
        }
    }
}

extension View {
    /// ⌘O for Import File… on iOS, where the File menu can't have it
    /// (`LibraryCommands`).
    @ViewBuilder
    func importsFileWithKeyboard(_ actions: LibraryActions) -> some View {
        #if os(iOS)
        background {
            Button("Import File…") {
                actions.isImporting = true
            }
            .keyboardShortcut("o")
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        #else
        self
        #endif
    }
}
