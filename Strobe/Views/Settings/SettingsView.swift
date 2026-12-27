import SwiftUI

/// App settings: a grouped form in a sheet on iOS, with timing, the
/// while-reading options, and reading aloud on their own pages; a tabbed
/// Settings window on macOS. Both are built from the same sections. The
/// Read Aloud page shows only where reading aloud is offered
/// (``KokoroVoiceModel/isOffered``).
struct SettingsView: View {
    @State private var showWelcome = false
    @State private var showWhatsNew = false

    var body: some View {
        #if os(macOS)
        TabView {
            Form {
                ReaderPreviewSection()
                ReadingAppearanceSection()
            }
            .settingsForm()
            .tabItem { Label("Reading", systemImage: "textformat.size") }

            Form {
                TimingSections()
            }
            .settingsForm()
            .tabItem { Label("Timing", systemImage: "timer") }

            Form {
                WhileReadingSections()
            }
            .settingsForm()
            .tabItem { Label("Display", systemImage: "eye") }

            if KokoroVoiceModel.isOffered {
                Form {
                    ReadAloudSettingsSections()
                }
                .settingsForm()
                .tabItem { Label("Read Aloud", systemImage: "speaker.wave.2") }
            }

            Form {
                ReadingControlsSection()
                ImportSettingsSection()
                SyncSettingsSection()
                AboutSection(showWelcome: $showWelcome, showWhatsNew: $showWhatsNew)
            }
            .settingsForm()
            .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 560, height: 680)
        .welcomeSheet(isPresented: $showWelcome)
        .whatsNewSheet(isPresented: $showWhatsNew)
        #else
        NavigationStack {
            Form {
                ReaderPreviewSection()

                Group {
                    ReadingAppearanceSection()
                    SettingsPagesSection()
                    ReadingControlsSection()
                    ImportSettingsSection()
                    SyncSettingsSection()
                    AboutSection(showWelcome: $showWelcome, showWhatsNew: $showWhatsNew)
                }
                .settingsRows()
            }
            .settingsForm()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    DoneButton()
                }
            }
        }
        .welcomeSheet(isPresented: $showWelcome)
        .whatsNewSheet(isPresented: $showWhatsNew)
        #endif
    }
}

#if os(iOS)
/// The settings with pages of their own.
private struct SettingsPagesSection: View {
    @AppStorage(ReaderSettings.Keys.readAloudEnabled) private var readAloudEnabled: Bool = ReaderSettings.Defaults.readAloudEnabled

    var body: some View {
        Section {
            NavigationLink {
                SettingsPage(title: "Timing") {
                    TimingSections()
                }
            } label: {
                SettingsPageLabel(title: "Timing", symbol: "timer")
            }
            NavigationLink {
                SettingsPage(title: "While Reading") {
                    WhileReadingSections()
                }
            } label: {
                SettingsPageLabel(title: "While Reading", symbol: "eye")
            }
            if KokoroVoiceModel.isOffered {
                NavigationLink {
                    SettingsPage(title: "Read Aloud") {
                        ReadAloudSettingsSections()
                    }
                } label: {
                    SettingsPageLabel(
                        title: "Read Aloud",
                        symbol: "speaker.wave.2",
                        value: readAloudEnabled ? "On" : "Off"
                    )
                }
            }
        }
    }
}
#endif
