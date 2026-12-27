import SwiftUI

// MARK: - Forms

extension View {
    /// Styles a settings form. On iOS it lies on Strobe's own light, turned
    /// down low so the controls stand clear of it. macOS keeps the Settings
    /// window's system material, as other apps' settings have.
    func settingsForm() -> some View {
        #if os(iOS)
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background { AmbientBackdrop(tone: .ember, strength: 0.45) }
            .softTopEdge()
        #else
        formStyle(.grouped)
        #endif
    }

    /// Lifts the rows of a settings form over its light by as much as
    /// `strobeCard` lifts a card. macOS keeps the system's rows.
    func settingsRows() -> some View {
        #if os(iOS)
        listRowBackground(Color.white.opacity(0.07))
        #else
        self
        #endif
    }
}

#if os(iOS)
/// A pushed settings page holding one group of sections.
struct SettingsPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        Form {
            content()
                .settingsRows()
        }
        .settingsForm()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A row that opens a settings page: a quiet symbol, the page's name, and
/// its setting where one short value says it.
struct SettingsPageLabel: View {
    let title: String
    let symbol: String
    var value: String? = nil

    var body: some View {
        if let value {
            LabeledContent {
                Text(value)
            } label: {
                name
            }
        } else {
            name
        }
    }

    private var name: some View {
        Label {
            Text(title)
        } icon: {
            // A form tints its symbols with the accent, which marks reading.
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
        }
    }
}

/// One choice in a settings page's list, checked while it's the one chosen.
struct SettingsChoiceRow<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        Button(action: action) {
            HStack {
                content()
                Spacer(minLength: 12)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
#endif
