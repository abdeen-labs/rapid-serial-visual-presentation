import AppIntents
import SwiftUI

extension View {
    /// Tells Siri which document this screen shows, so "this" in a request
    /// means that document.
    @ViewBuilder
    func onscreenDocument(_ id: UUID) -> some View {
        if #available(iOS 18.4, macOS 15.4, *) {
            appEntityIdentifier(EntityIdentifier(for: DocumentEntity.self, identifier: id))
        } else {
            self
        }
    }
}
