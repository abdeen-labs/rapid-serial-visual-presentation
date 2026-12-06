import SwiftUI
import SwiftData

extension View {
    /// Edit Author for the library: while `document` is set, asks for its
    /// author (see ``AuthorEditor``).
    func editsAuthor(of document: Binding<Document?>) -> some View {
        modifier(AuthorEditor(document: document))
    }
}

/// Edit Author, from a document's menu in the library: one field holding the
/// author line as it shows (``AuthorNames``), such as "Neil Gaiman and Terry
/// Pratchett". It's kept as typed, with its whitespace collapsed; an empty
/// field removes the author. The change is saved, which sync follows like a
/// rename.
struct AuthorEditor: ViewModifier {
    /// The document whose author is being edited: set to ask, cleared when
    /// the alert closes.
    @Binding var document: Document?
    @Environment(\.modelContext) private var modelContext
    /// The document the alert shows, set once its field holds the author,
    /// so the field never opens on another document's.
    @State private var editing: Document?
    @State private var text = ""
    @State private var saveError: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: document?.id) { _, id in
                guard id != nil, let document else { return }
                text = document.author ?? ""
                editing = document
            }
            .alert("Edit Author", isPresented: .init(isPresent: $editing), presenting: editing) { document in
                TextField("Author", text: $text)
                Button("Save") { save(text, to: document) }
                Button("Cancel", role: .cancel) {}
            }
            // A document being edited stays until it's done, even if it's
            // deleted on another device meanwhile.
            .onChange(of: editing?.id) { old, new in
                if new == nil { document = nil }
                LibrarySync.shared.documentReferenceChanged(from: old, to: new)
            }
            .alert("Save Error", isPresented: .init(isPresent: $saveError)) {
                Button("OK") { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
    }

    private func save(_ text: String, to document: Document) {
        let author = AuthorNames.edited(text)
        // Gone meanwhile, as when the library was replaced.
        guard author != document.author, !document.isDeleted, document.modelContext != nil else { return }
        document.author = author
        do {
            try modelContext.save()
        } catch {
            saveError = "Could not save the author: \(error.localizedDescription)"
        }
    }
}
