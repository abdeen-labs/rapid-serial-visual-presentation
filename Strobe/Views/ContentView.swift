import SwiftUI
import SwiftData
import StoreKit
internal import UniformTypeIdentifiers

/// The library: a grid of covers under the document the reader was last
/// in, which lights the screen, with import, sort, and search in the toolbar.
///
/// Also the navigation root. It registers the reader and chapter list
/// destinations and owns importing (the file picker, drag and drop, and the
/// File menu commands), plain-text entry, and legacy word storage migration.
/// It asks for an App Store rating when ``ReviewPrompt`` says one is due,
/// asks about iCloud sync when a ``SyncPrompt`` is waiting, shows What's New
/// once after an update (``WhatsNew``), and offers to merge books that may
/// be in the library twice (``LikelyDuplicates``).
struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.requestReview) private var requestReview
    @Query(sort: \Document.dateAdded, order: .reverse) private var documents: [Document]

    @AppStorage(ReaderSettings.Keys.defaultWPM) private var defaultWPM: Int = ReaderSettings.Defaults.defaultWPM
    @AppStorage(TextCleaningLevel.storageKey) private var textCleaningLevel = TextCleaningLevel.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.hasSeenTutorial) private var hasSeenTutorial = false
    @AppStorage(ReaderSettings.Keys.iCloudSyncPrompt) private var pendingSyncPrompt: SyncPrompt?
    @AppStorage(ReaderSettings.Keys.didCompactLegacyWordStorage) private var didCompactLegacyWordStorage = false
    @AppStorage(LibrarySortOrder.storageKey) private var librarySortOrderRaw = LibrarySortOrder.defaultValue.rawValue

    /// The file picker and the sheets that the File menu opens too.
    @State private var actions = LibraryActions()
    @State private var isProcessingImport = false
    @State private var importFileName = ""
    @State private var importTask: Task<Void, Never>?
    @State private var importQueue = ImportQueue()
    @State private var importError: ImportQueue.Report?
    @State private var persistenceError: String?
    @State private var showSettings = false
    @State private var showStatistics = false
    @State private var showWelcome = false
    @State private var documentPendingDeletion: Document?
    @State private var documentPendingRename: Document?
    /// The document whose cover is being edited (`CoverEditor`).
    @State private var documentPendingCoverEdit: Document?
    /// The document whose author is being edited (`AuthorEditor`).
    @State private var documentPendingAuthorEdit: Document?
    @State private var renameText = ""
    @State private var searchText = ""
    @State private var isDropTargeted = false
    @State private var navigationPath = NavigationPath()
    @State private var isReviewingDuplicates = false
    /// Joins a cover in the grid to the book page it opens.
    @Namespace private var coverNamespace

    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 148, maximum: 190), spacing: 30, alignment: .top)]
        #else
        let isRegular = horizontalSizeClass == .regular
        // Three across on a phone, smaller than the hero above them; two at
        // the accessibility text sizes.
        let compactMinimum: CGFloat = dynamicTypeSize.isAccessibilitySize ? 150 : 100
        return [GridItem(
            .adaptive(minimum: isRegular ? 168 : compactMinimum, maximum: 220),
            spacing: isRegular ? 32 : 16,
            alignment: .top
        )]
        #endif
    }

    /// The margin beside the library's content.
    private var contentMargin: CGFloat {
        #if os(macOS)
        30
        #else
        horizontalSizeClass == .regular ? 32 : 20
        #endif
    }

    private var sortOrder: LibrarySortOrder {
        LibrarySortOrder(rawValue: librarySortOrderRaw) ?? LibrarySortOrder.defaultValue
    }

    private var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Documents re-sorted by the user's chosen order and filtered by the
    /// search query. The base `@Query` is already newest-first by date added.
    private var displayedDocuments: [Document] {
        var result = documents
        switch sortOrder {
        case .dateAdded:
            break
        case .lastRead:
            result.sort { ($0.lastReadDate ?? .distantPast) > ($1.lastReadDate ?? .distantPast) }
        case .title:
            result.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
        let query = trimmedSearchText
        guard !query.isEmpty else { return result }
        return result.filter { $0.matchesSearch(query) }
    }

    /// The most recently read document that's started but not finished.
    /// Hidden while searching, and in a one-document library, where it would
    /// repeat the only cover.
    private var continueReadingDocument: Document? {
        guard trimmedSearchText.isEmpty, documents.count > 1 else { return nil }
        return Document.mostRecentlyRead(in: documents)
    }

    /// Whether a waiting sync question can be asked: after the welcome, on
    /// the library itself (never over the reader), with nothing else up.
    private var canAskAboutSync: Bool {
        hasSeenTutorial && !showWelcome && !showSettings && !showStatistics && !actions.showTextInput
            && !actions.showAddArticle && !actions.isImporting && !isReviewingDuplicates && navigationPath.isEmpty
            && documentPendingRename == nil && documentPendingDeletion == nil
            && documentPendingCoverEdit == nil && documentPendingAuthorEdit == nil
            && importError == nil && persistenceError == nil
    }

    /// Whether File ▸ Add Article… can open its sheet: not over another
    /// sheet or the file picker, where it couldn't show.
    private var canOpenAddArticle: Bool {
        !showWelcome && !showSettings && !showStatistics && !actions.showTextInput && !actions.showAddArticle
            && !actions.isImporting && !isReviewingDuplicates && documentPendingCoverEdit == nil
            && documentPendingAuthorEdit == nil
    }

    /// Whether What's New can show: as for a sync question, which goes
    /// first when one is waiting.
    private var canShowWhatsNew: Bool {
        canAskAboutSync && pendingSyncPrompt == nil && !isProcessingImport && AppRouter.shared.pendingFiles.isEmpty
    }

    /// Whether files opened with Strobe can start importing: after the
    /// welcome and any sync question, with no file picker, text entry, or
    /// alert up.
    private var canTakeOpenedFiles: Bool {
        hasSeenTutorial && !showWelcome && pendingSyncPrompt == nil && !actions.showTextInput && !actions.showAddArticle
            && !actions.isImporting && documentPendingRename == nil && documentPendingDeletion == nil
            && documentPendingCoverEdit == nil && documentPendingAuthorEdit == nil
            && importError == nil && persistenceError == nil
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            libraryContent
                .navigationTitle("Library")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.large)
                #endif
                .toolbar { libraryToolbar }
                .modifier(LibrarySearch(isEnabled: !documents.isEmpty, text: $searchText))
                // Value-based so a destination isn't built until the user
                // navigates — an eager `destination:` link would construct a
                // ReaderView (and decode word blobs) for every visible cover.
                .navigationDestination(for: Document.self) { document in
                    if document.chapters.isEmpty {
                        ReaderView(document: document)
                            .id(document.id)
                    } else {
                        ChapterListView(document: document)
                            .zoomsFromCover(id: document.id, in: coverNamespace)
                    }
                }
                .navigationDestination(for: ReaderRoute.self) { route in
                    // A link can swap one book's reader for another's in place.
                    // Without its own identity the reader would keep the first
                    // book's words, and save their position to the second.
                    ReaderView(document: route.document, startingWordIndex: route.startingWordIndex)
                        .id(route.document.id)
                }
        }
        .onChange(of: navigationPath.count) { oldCount, newCount in
            // Backing out of the reader or a book page is a natural pause,
            // never the middle of reading.
            if newCount < oldCount {
                requestReviewIfDue(atDepth: newCount)
            }
        }
        .focusedSceneValue(actions)
        .importsFileWithKeyboard(actions)
        .onChange(of: canOpenAddArticle, initial: true) { _, canOpen in
            actions.canAddArticle = canOpen
        }
        #if os(iOS)
        // On macOS, settings open in the standard Settings window (Cmd+,).
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        #endif
        .welcomeSheet(isPresented: $showWelcome)
        .syncPrompt(canAsk: canAskAboutSync)
        .whatsNewAfterUpdate(canShow: canShowWhatsNew)
        .sheet(isPresented: $actions.showTextInput) {
            TextInputView()
        }
        .sheet(isPresented: $actions.showAddArticle) {
            AddArticleView { file in
                importQueue.enqueue(.init(url: file, deleteAfterImport: true))
                startNextImport()
            }
        }
        .sheet(isPresented: $isReviewingDuplicates) {
            LikelyDuplicatesReview()
        }
        .sheet(isPresented: $showStatistics) {
            StatisticsView()
        }
        .fileImporter(
            isPresented: $actions.isImporting,
            allowedContentTypes: DocumentImportPipeline.supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert(importError?.title ?? "Couldn't Import File", isPresented: .init(isPresent: $importError)) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError?.message ?? "")
        }
        .alert("Save Error", isPresented: .init(isPresent: $persistenceError)) {
            Button("OK") { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "")
        }
        .alert(
            "Rename Document",
            isPresented: .init(isPresent: $documentPendingRename),
            presenting: documentPendingRename
        ) { doc in
            TextField("Title", text: $renameText)
            Button("Save") {
                let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    doc.title = trimmed
                    saveOrReport("Could not rename the document")
                }
                documentPendingRename = nil
            }
            Button("Cancel", role: .cancel) {
                documentPendingRename = nil
            }
        }
        .alert(
            "Delete this document?",
            isPresented: .init(isPresent: $documentPendingDeletion),
            presenting: documentPendingDeletion
        ) { doc in
            Button("Delete", role: .destructive) {
                modelContext.delete(doc)
                // Surfaced because a silently failed save rolls the delete
                // back — the document would reappear on next launch with
                // no explanation.
                saveOrReport("Could not delete the document")
                documentPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                documentPendingDeletion = nil
            }
        } message: { doc in
            Text("\u{201C}\(doc.title)\u{201D} will be permanently removed from your library.")
        }
        .editsCover(of: $documentPendingCoverEdit)
        .editsAuthor(of: $documentPendingAuthorEdit)
        // A document in an open alert stays until the alert closes, even if
        // it's deleted on another device meanwhile.
        .onChange(of: documentPendingRename?.id) { old, new in
            LibrarySync.shared.documentReferenceChanged(from: old, to: new)
        }
        .onChange(of: documentPendingDeletion?.id) { old, new in
            LibrarySync.shared.documentReferenceChanged(from: old, to: new)
        }
        .onAppear {
            compactLegacyWordStorageIfNeeded()
            if !hasSeenTutorial {
                showWelcome = true
            }
        }
        .onOpenURL { url in
            if url.isFileURL {
                AppRouter.shared.openFiles([url])
            } else if let link = AppLink(url: url) {
                AppRouter.shared.open(link)
            }
        }
        // Links and opened files go to this window rather than opening
        // another one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        // Initial, for a request made while the app was launching.
        .onChange(of: AppRouter.shared.pendingLink, initial: true) {
            openPendingLink()
        }
        .onChange(of: AppRouter.shared.pendingFiles, initial: true) {
            takeOpenedFiles()
        }
        .onChange(of: canTakeOpenedFiles) {
            takeOpenedFiles()
        }
    }

    // MARK: - Library content

    private var libraryContent: some View {
        let displayed = displayedDocuments
        return Group {
            if documents.isEmpty && !isProcessingImport {
                emptyLibrary
            } else if displayed.isEmpty && !isProcessingImport {
                ContentUnavailableView.search(text: trimmedSearchText)
            } else {
                libraryGrid(displayed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { LibraryBackdrop(documents: documents) }
        #if os(macOS)
        // With no grid scrolling under it, the window toolbar would draw
        // its background as a bar over the empty state.
        .toolbarBackground(displayed.isEmpty && !isProcessingImport ? .hidden : .automatic, for: .windowToolbar)
        #endif
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            guard !providers.isEmpty else { return false }
            handleDrop(providers)
            return true
        }
        .overlay {
            if isDropTargeted {
                dropHighlight
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isDropTargeted)
    }

    private func libraryGrid(_ displayed: [Document]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if let document = continueReadingDocument {
                    ContinueReadingCard(document: document)
                }

                if trimmedSearchText.isEmpty {
                    LikelyDuplicatesNotice(documents: documents) {
                        isReviewingDuplicates = true
                    }
                }

                LazyVGrid(columns: columns, alignment: .leading, spacing: 30) {
                    if isProcessingImport {
                        ImportingTile(
                            fileName: importFileName,
                            position: importQueue.startedCount,
                            count: importQueue.queuedCount
                        ) {
                            cancelImports()
                        }
                    }
                    ForEach(displayed) { document in
                        DocumentTile(
                            document: document,
                            coverNamespace: coverNamespace,
                            onRename: { beginRename(document) },
                            onEditAuthor: { documentPendingAuthorEdit = document },
                            onEditCover: { documentPendingCoverEdit = document },
                            onDelete: { documentPendingDeletion = document }
                        )
                    }
                }
            }
            .padding(.horizontal, contentMargin)
            .padding(.top, 12)
            .padding(.bottom, 40)
            .frame(maxWidth: 1200)
            .frame(maxWidth: .infinity)
        }
    }

    private var emptyLibrary: some View {
        EmptyLibraryView(
            importFile: { actions.isImporting = true },
            newText: { actions.showTextInput = true }
        )
    }

    private var dropHighlight: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return shape
            .fill(.black.opacity(0.5))
            .overlay {
                shape.strokeBorder(.white.opacity(0.45), lineWidth: 1.5)
            }
            .overlay {
                VStack(spacing: 14) {
                    Image(systemName: "arrow.down.doc")
                        .font(.largeTitle.weight(.light))
                        .foregroundStyle(.white.opacity(0.72))
                        .accessibilityHidden(true)
                    Text("Drop to Import")
                        .displayType(26, relativeTo: .title)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 28)
                .strobeCard(cornerRadius: 24)
                .background(.regularMaterial, in: .rect(cornerRadius: 24, style: .continuous))
            }
            .padding(12)
            .allowsHitTesting(false)
            .transition(.opacity)
    }

    // MARK: - Toolbar

    // Toolbar controls stay neutral; the accent is kept for reading.
    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        #if os(iOS)
        ToolbarItemGroup(placement: .topBarLeading) {
            Button {
                showSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .tint(.primary)
            statisticsButton
        }
        #endif
        ToolbarItemGroup(placement: .primaryAction) {
            #if os(macOS)
            statisticsButton
            #endif
            if !documents.isEmpty {
                sortMenu
                    .tint(.primary)
            }
            addMenu
                .tint(.primary)
        }
    }

    private var statisticsButton: some View {
        Button {
            showStatistics = true
        } label: {
            Label("Statistics", systemImage: "chart.bar")
        }
        .tint(.primary)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort By", selection: $librarySortOrderRaw) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Text(order.displayName).tag(order.rawValue)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Sort", systemImage: "arrow.up.arrow.down")
        }
        .menuIndicator(.hidden)
        .accessibilityValue(sortOrder.displayName)
    }

    private var addMenu: some View {
        Menu {
            Button {
                actions.isImporting = true
            } label: {
                Label("Import File…", systemImage: "doc.badge.plus")
            }
            Button {
                actions.showTextInput = true
            } label: {
                Label("New Text…", systemImage: "text.cursor")
            }
            Button {
                actions.showAddArticle = true
            } label: {
                Label("Add Article…", systemImage: "link")
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .menuIndicator(.hidden)
    }

    // MARK: - Document actions

    private func beginRename(_ document: Document) {
        renameText = document.title
        documentPendingRename = document
    }

    /// Saves the model context, surfacing failures in the Save Error alert
    /// (mirrors `ReaderView.persistState` — `try?` here silently rolled the
    /// change back on next launch).
    private func saveOrReport(_ what: String) {
        do {
            try modelContext.save()
        } catch {
            persistenceError = "\(what): \(error.localizedDescription)"
        }
    }

    // MARK: - Links

    /// Carries out a request from outside the library: a widget tap, a
    /// `strobe://` link, or a shortcut (see ``AppRouter``).
    private func openPendingLink() {
        guard let link = AppRouter.shared.takePendingLink() else { return }
        switch link {
        case .library:
            navigationPath = NavigationPath()
        case .reader(let documentID):
            guard AppRouter.shared.openReaderDocumentID != documentID else { return }
            let descriptor = FetchDescriptor<Document>(predicate: #Predicate<Document> { $0.id == documentID })
            guard let document = try? modelContext.fetch(descriptor).first else {
                // Deleted since the widget last updated.
                navigationPath = NavigationPath()
                return
            }
            showSettings = false
            showStatistics = false
            navigationPath = NavigationPath([ReaderRoute(document: document)])
        }
    }

    /// Imports the files opened with Strobe through the import queue, as a
    /// drop's, on the library: a reader or book page closes, and so do
    /// Settings, Statistics, and the duplicates review. A file opened on its
    /// own opens once it's imported.
    private func takeOpenedFiles() {
        guard canTakeOpenedFiles, !AppRouter.shared.pendingFiles.isEmpty else { return }
        let urls = AppRouter.shared.takePendingFiles()
        navigationPath = NavigationPath()
        showSettings = false
        showStatistics = false
        isReviewingDuplicates = false
        for url in urls {
            importQueue.enqueue(OpenedFile.item(for: url, opensAfterImport: urls.count == 1))
        }
        startNextImport()
    }

    // MARK: - Review prompt

    /// Asks for an App Store rating if one is due. Waits a moment first, so
    /// the reader has closed and counted its words, and the prompt doesn't
    /// land during the transition.
    private func requestReviewIfDue(atDepth depth: Int) {
        Task {
            try? await Task.sleep(for: .seconds(1))
            // The reader may have been opened again in the meantime.
            guard navigationPath.count == depth else { return }
            let version = ReviewPrompt.currentAppVersion
            var prompt = ReviewPrompt.load()
            guard prompt.isDue(at: .now, appVersion: version) else { return }
            requestReview()
            prompt.recordPrompt(at: .now, appVersion: version)
            prompt.save()
        }
    }
}

/// Adds library search once there's something to search.
private struct LibrarySearch: ViewModifier {
    let isEnabled: Bool
    @Binding var text: String

    func body(content: Content) -> some View {
        if isEnabled {
            content.searchable(text: $text, placement: placement, prompt: "Search")
        } else {
            content
        }
    }

    private var placement: SearchFieldPlacement {
        #if os(iOS)
        .navigationBarDrawer(displayMode: .always)
        #else
        .automatic
        #endif
    }
}

// MARK: - Library sort order

/// User-selectable sort orders for the library grid, persisted in UserDefaults.
enum LibrarySortOrder: String, CaseIterable, Identifiable {
    static let storageKey = "librarySortOrder"
    static let defaultValue: LibrarySortOrder = .dateAdded

    case dateAdded
    case lastRead
    case title

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dateAdded: "Recently Added"
        case .lastRead: "Recently Read"
        case .title: "Title"
        }
    }
}

// MARK: - Import Logic

extension ContentView {
    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                importQueue.enqueue(.init(url: url, deleteAfterImport: false))
            }
            startNextImport()
        case .failure(let error):
            importError = .init(message: error.localizedDescription)
        }
    }

    /// Queues every dropped file as it loads, starting the first right away.
    private func handleDrop(_ providers: [NSItemProvider]) {
        let generation = importQueue.beginLoading(providers.count)
        for provider in providers {
            Self.loadDroppedFile(from: provider) { result in
                Task { @MainActor in
                    receiveDroppedFile(result, from: generation)
                }
            }
        }
    }

    /// Loads a dropped file via `loadInPlaceFileRepresentation`, then hands
    /// `completion` the file to import or why it can't be. The raw `fileURL`
    /// item is unusable on iOS — it points into the source app's sandbox
    /// with no security scope, so opening it fails with a misleading
    /// "corrupted file" error. The in-place/copied representation is
    /// readable; the system reclaims copies when the handler returns, so
    /// they're cloned out first.
    nonisolated private static func loadDroppedFile(
        from provider: NSItemProvider,
        completion: @escaping @Sendable (ImportQueue.DropResult) -> Void
    ) {
        let supported = DocumentImportPipeline.supportedContentTypes
        let typeID = provider.registeredTypeIdentifiers.first { id in
            guard let type = UTType(id) else { return false }
            return supported.contains { type.conforms(to: $0) }
        }

        guard let typeID else {
            // A Finder drag on macOS lists only the file's URL, never its
            // type, so the type has to come from the file itself.
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                completion(Self.untypedDropResult(for: url))
            }
            return
        }

        let suggestedName = provider.suggestedName
        _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: typeID) { url, inPlace, _ in
            guard let url else {
                completion(.rejected(.unreadable(fileName: suggestedName)))
                return
            }
            if inPlace {
                completion(.file(.init(url: url, deleteAfterImport: false)))
                return
            }
            // The system deletes this copy when the handler returns —
            // clone it to our own temp location first.
            do {
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("drop_\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let copy = dir.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: copy)
                completion(.file(.init(url: copy, deleteAfterImport: true)))
            } catch {
                completion(.rejected(.unreadable(fileName: url.lastPathComponent)))
            }
        }
    }

    /// A dropped file whose drag didn't list its type: imported if the file
    /// is one Strobe reads. Only on macOS: there the drag grants access to
    /// the URL itself, while on iOS it's unreadable and only names the file.
    nonisolated private static func untypedDropResult(for url: URL?) -> ImportQueue.DropResult {
        guard let url else { return .rejected(.unsupported(fileName: nil)) }
        #if os(macOS)
        let contentType = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if DocumentImportPipeline.resolveSourceType(for: url, detectedContentType: contentType) != .unknown {
            return .file(.init(url: url, deleteAfterImport: false))
        }
        #endif
        return .rejected(.unsupported(fileName: url.lastPathComponent))
    }

    private func receiveDroppedFile(_ result: ImportQueue.DropResult, from generation: Int) {
        guard importQueue.receive(result, from: generation) else {
            // Its batch was cancelled while it loaded.
            if case .file(let item) = result, item.deleteAfterImport {
                try? FileManager.default.removeItem(at: item.url)
            }
            return
        }
        startNextImport()
    }

    /// Starts the next waiting file unless one is importing. Once nothing is
    /// left, reports the batch's failures in one alert.
    private func startNextImport() {
        guard !isProcessingImport else { return }
        if let item = importQueue.next() {
            importDocument(item)
        } else if let report = importQueue.finishBatch() {
            importError = report
        }
    }

    /// The importing tile's Cancel: stops the running import and drops the
    /// files waiting behind it.
    private func cancelImports() {
        for item in importQueue.cancel() where item.deleteAfterImport {
            try? FileManager.default.removeItem(at: item.url)
        }
        importTask?.cancel()
    }

    private func importDocument(_ item: ImportQueue.Item) {
        let url = item.url
        let deleteAfterImport = item.deleteAfterImport
        let opensAfterImport = item.opensAfterImport
        let isSecurityScoped = url.startAccessingSecurityScopedResource()

        let bookmarkData: Data
        #if os(iOS)
        let bookmarkOptions: URL.BookmarkCreationOptions = .minimalBookmark
        #else
        let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
        #endif
        if let data = try? url.bookmarkData(
            options: bookmarkOptions,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        ) {
            bookmarkData = data
        } else {
            bookmarkData = Data()
        }

        isProcessingImport = true
        importFileName = url.lastPathComponent
        let fileName = url.lastPathComponent

        importTask = Task(priority: .userInitiated) {
            defer {
                if isSecurityScoped { url.stopAccessingSecurityScopedResource() }
                if deleteAfterImport { try? FileManager.default.removeItem(at: url) }
                isProcessingImport = false
                importFileName = ""
                importTask = nil
                startNextImport()
            }

            do {
                let cleaningLevel = TextCleaningLevel.resolve(textCleaningLevel)
                // The storage blobs are encoded on the background task too —
                // encoding a book-length word array is ~2 MB of work that
                // would otherwise hitch the main thread at import completion.
                let extraction = Task.detached(priority: .userInitiated) {
                    () -> (result: ImportResult, wordsBlob: Data, complexityBlob: Data?, blockEndsBlob: Data?) in
                    let detectedType = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                    let result = try DocumentImportPipeline.extractWordsAndChapters(
                        from: url,
                        detectedContentType: detectedType,
                        cleaningLevel: cleaningLevel
                    )
                    try Task.checkCancellation()
                    let wordsBlob = WordStorage.encode(result.words)
                    let complexityBlob = result.complexityScores.isEmpty
                        ? nil
                        : ComplexityStorage.encode(result.complexityScores)
                    return (result, wordsBlob, complexityBlob, BlockEndStorage.encode(result.blockEnds))
                }
                // Detached tasks don't inherit cancellation — forward the
                // overlay's Cancel to the extraction work explicitly.
                let extracted = try await withTaskCancellationHandler {
                    try await extraction.value
                } onCancel: {
                    extraction.cancel()
                }
                try Task.checkCancellation()

                guard !extracted.result.words.isEmpty else {
                    throw DocumentImportError.noReadableText
                }

                let title = DocumentImportPipeline.resolveTitle(
                    metadataTitle: extracted.result.title,
                    fileName: fileName
                )

                let document = Document(
                    title: title,
                    fileName: fileName,
                    bookmarkData: bookmarkData,
                    wordsBlob: extracted.wordsBlob,
                    wordCount: extracted.result.words.count,
                    complexityBlob: extracted.complexityBlob,
                    chapters: extracted.result.chapters,
                    wordsPerMinute: defaultWPM
                )
                document.blockEndsBlob = extracted.blockEndsBlob
                document.setCover(extracted.result.coverImage)
                document.author = extracted.result.author
                modelContext.insert(document)
                try modelContext.save()
                // Only when it's the batch's one file and the library is
                // still showing.
                if opensAfterImport, importQueue.queuedCount == 1, navigationPath.isEmpty {
                    navigationPath.append(document)
                }
            } catch is CancellationError {
                // User cancelled — no alert.
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                importQueue.record(.failed(fileName: fileName, message: message))
            }
        }
    }

    private func compactLegacyWordStorageIfNeeded() {
        // One-time pass. Touching `wordsBlob`/`words` on every document
        // faults every row (and can pull external blobs) on the main thread —
        // without this flag, every launch paid that for an empty check.
        guard !didCompactLegacyWordStorage else { return }
        var didCompact = false
        for document in documents where document.wordsBlob == nil && !document.words.isEmpty {
            document.compactWordStorageIfNeeded()
            didCompact = true
        }
        if didCompact {
            do {
                try modelContext.save()
            } catch {
                // Leave the flag unset so the next launch retries.
                importError = .init(message: "Could not migrate document storage: \(error.localizedDescription)")
                return
            }
        }
        didCompactLegacyWordStorage = true
    }
}
