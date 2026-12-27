import SwiftUI

/// The Done button of a sheet's toolbar. On iOS it's the text color, as the
/// other toolbar buttons are: in the accent, it would be red on the sheet's
/// own red light.
struct DoneButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button("Done") { dismiss() }
            #if os(iOS)
            .tint(.primary)
            #endif
    }
}

extension View {
    /// Lets content fade out under the top bar, rather than end at a line
    /// that would cut across the light behind a sheet.
    @ViewBuilder
    func softTopEdge() -> some View {
        #if os(iOS)
        if #available(iOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
