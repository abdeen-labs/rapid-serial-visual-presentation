import SwiftUI
import SwiftData
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The RSVP reading interface — displays words one at a time.
///
/// Gesture-driven: hold to play (or tap to toggle, when `holdToReadEnabled`
/// is off or a voice reads aloud), release to pause, swipe to scrub (reading
/// that no finger holds goes on afterwards), two fingers to read hands-free
/// (see ``ReaderTouch``). Paused, a top bar holds
/// Back, the title, Read Aloud, View Text, Settings, and the speed slider, and a
/// bottom panel holds chapter navigation (when chapters exist) and the
/// progress bar with the time left, between Reread and Look Up; both fade
/// out while reading. With
/// reading aloud on, a voice paces the words (``ReadAloudController``).
/// Shows a completion card at the end, lit in the book's color
/// (``FinishedLight``). Persists reading state on disappear and scene phase
/// changes.
struct ReaderView: View {
    private let navFadeDuration: Double = 0.3
    private let playIntentDelay: TimeInterval = 0.12

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ReaderSettings.Keys.fontSize) private var fontSize: Int = ReaderSettings.Defaults.fontSize
    @AppStorage(ReaderSettings.Keys.smartTimingEnabled) private var smartTimingEnabled: Bool = ReaderSettings.Defaults.smartTimingEnabled
    @AppStorage(ReaderSettings.Keys.sentencePauseEnabled) private var sentencePauseEnabled: Bool = ReaderSettings.Defaults.sentencePauseEnabled
    @AppStorage(ReaderSettings.Keys.smartTimingPercentPerLetter) private var smartTimingPercentPerLetter: Double = ReaderSettings.Defaults.smartTimingPercentPerLetter
    @AppStorage(ReaderSettings.Keys.smartTimingMinimumWordLength) private var smartTimingMinimumWordLength: Int = ReaderSettings.Defaults.smartTimingMinimumWordLength
    @AppStorage(ReaderSettings.Keys.sentencePauseMultiplier) private var sentencePauseMultiplierValue: Double = ReaderSettings.Defaults.sentencePauseMultiplier
    @AppStorage(ReaderSettings.Keys.complexityTimingEnabled) private var complexityTimingEnabled: Bool = ReaderSettings.Defaults.complexityTimingEnabled
    @AppStorage(ReaderSettings.Keys.complexitySpeedUpIntensity) private var complexitySpeedUpIntensity: Double = ReaderSettings.Defaults.complexitySpeedUpIntensity
    @AppStorage(ReaderSettings.Keys.complexitySlowDownIntensity) private var complexitySlowDownIntensity: Double = ReaderSettings.Defaults.complexitySlowDownIntensity
    @AppStorage(ReaderSettings.Keys.clausePauseMultiplier) private var clausePauseMultiplier: Double = ReaderSettings.Defaults.clausePauseMultiplier
    @AppStorage(ReaderSettings.Keys.dashPauseMultiplier) private var dashPauseMultiplier: Double = ReaderSettings.Defaults.dashPauseMultiplier
    @AppStorage(ReaderSettings.Keys.ellipsisPauseMultiplier) private var ellipsisPauseMultiplier: Double = ReaderSettings.Defaults.ellipsisPauseMultiplier
    @AppStorage(ReaderSettings.Keys.bracketPauseMultiplier) private var bracketPauseMultiplier: Double = ReaderSettings.Defaults.bracketPauseMultiplier
    @AppStorage(ReaderSettings.Keys.sentenceBreakEnabled) private var sentenceBreakEnabled: Bool = ReaderSettings.Defaults.sentenceBreakEnabled
    @AppStorage(ReaderSettings.Keys.sentenceBreakLength) private var sentenceBreakLength: Double = ReaderSettings.Defaults.sentenceBreakLength
    @AppStorage(ReaderSettings.Keys.holdToReadEnabled) private var holdToReadEnabled: Bool = ReaderSettings.Defaults.holdToReadEnabled
    @AppStorage(ReaderSettings.Keys.holdSpeedAdjustEnabled) private var holdSpeedAdjustEnabled: Bool = ReaderSettings.Defaults.holdSpeedAdjustEnabled
    @AppStorage(ReaderSettings.Keys.contextWordsEnabled) private var contextWordsEnabled: Bool = ReaderSettings.Defaults.contextWordsEnabled
    @AppStorage(ContextWords.Sides.storageKey) private var contextWordsSides = ContextWords.Sides.defaultValue.rawValue
    @AppStorage(ReaderSettings.Keys.contextWordsOpacity) private var contextWordsOpacity: Double = ReaderSettings.Defaults.contextWordsOpacity
    @AppStorage(ReaderSettings.Keys.enclosingMarksEnabled) private var enclosingMarksEnabled: Bool = ReaderSettings.Defaults.enclosingMarksEnabled
    @AppStorage(ReaderSettings.Keys.wordPopEnabled) private var wordPopEnabled: Bool = ReaderSettings.Defaults.wordPopEnabled
    @AppStorage(ReaderSettings.Keys.speedRampEnabled) private var speedRampEnabled: Bool = ReaderSettings.Defaults.speedRampEnabled
    @AppStorage(ReaderSettings.Keys.speedRampStart) private var speedRampStart: Double = ReaderSettings.Defaults.speedRampStart
    @AppStorage(ReaderSettings.Keys.speedRampMinutes) private var speedRampMinutes: Double = ReaderSettings.Defaults.speedRampMinutes
    @AppStorage(ReaderSettings.Keys.keepScreenAwakeEnabled) private var keepScreenAwakeEnabled: Bool = ReaderSettings.Defaults.keepScreenAwakeEnabled
    @AppStorage(ReaderSettings.Keys.readAloudEnabled) private var readAloudEnabled: Bool = ReaderSettings.Defaults.readAloudEnabled
    @AppStorage(ReaderSettings.Keys.readAloudVoice) private var readAloudVoice: String = ReaderSettings.Defaults.readAloudVoice
    @Bindable var document: Document
    @State private var engine: RSVPEngine
    @State private var readAloud = ReadAloudController()
    @State private var readAloudPrompt: ReadAloudPrompt?
    @State private var isTouching = false
    @State private var scrubAccumulator: CGFloat = 0
    @State private var touchMode: ReaderTouch.Mode = .undecided
    /// Whether words were already playing when the touch came down: reading
    /// no finger holds, which a swipe steps through and then lets go on.
    @State private var touchLandedOnReading = false
    @State private var pendingPlayWorkItem: DispatchWorkItem?
    /// Reading started by a second finger with Hold to Read on: it goes on
    /// with nothing touching the screen, until any pause.
    @State private var isHandsFree = false
    /// Counts the times hands-free reading started, so its note shows once
    /// for each start and never comes back for the same one.
    @State private var handsFreeStarts = 0
    /// True while the reader's drag is under way. It resets however the
    /// drag finishes, but only a drag that ends normally reaches `onEnded`,
    /// so a reset while `isTouching` is still set means SwiftUI cancelled it.
    @GestureState private var isDragActive = false
    @State private var wpmSliderValue: Double
    @State private var isAdjustingWPM = false
    @State private var showCompletion = false
    /// The bars' heights, which the completion card fits itself between.
    /// They change only with the layout, never as words play.
    @State private var topBarHeight: CGFloat = 0
    @State private var bottomBarHeight: CGFloat = 0
    /// Times reading for the Statistics sheet.
    @State private var sessionRecorder: ReadingSessionRecorder
    @State private var showChapterPicker = false
    @State private var showPassage = false
    #if os(iOS)
    @State private var showSettings = false
    /// The word the dictionary sheet shows (``DictionaryLookup``).
    @State private var lookUpTerm: DictionaryLookup.Term?
    #elseif os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var persistenceError: String?
    @State private var isLoaded = false
    @State private var isBackfillingComplexity = false
    @State private var enclosingMarks: EnclosingMarks?
    @State private var isRightToLeftDocument = false
    /// The engine position last written to the document. Persisting leaves
    /// the document's position alone while the reader hasn't moved from it,
    /// so a newer position synced from another device while this reader
    /// sat open isn't overwritten by a stale one.
    @State private var savedEngineIndex: Int?
    @FocusState private var readerFocused: Bool

    private let startingWordIndex: Int?

    /// The four per-type pause settings as the single value the engine takes,
    /// so one `onChange` forwards a change to any of them.
    private var punctuationPauses: PunctuationPauses {
        PunctuationPauses(
            clause: clausePauseMultiplier,
            dash: dashPauseMultiplier,
            ellipsis: ellipsisPauseMultiplier,
            bracket: bracketPauseMultiplier
        )
    }

    /// The three speed ramp settings as the single value the engine takes.
    private var speedRamp: SpeedRamp {
        SpeedRamp(
            isEnabled: speedRampEnabled,
            startFraction: speedRampStart,
            duration: speedRampMinutes * 60
        )
    }

    /// On iPad and Mac the bottom panel keeps to a comfortable column so its
    /// sliders don't stretch the full width of a 13" display. A landscape
    /// iPhone uses its width: its bars put side by side what they stack
    /// elsewhere.
    private var controlsMaxWidth: CGFloat {
        #if os(macOS)
        560
        #else
        horizontalSizeClass == .regular && !isCompactHeight ? 560 : .infinity
        #endif
    }

    /// A landscape iPhone, too short for the bars as they stack in
    /// portrait: the word would run into them, and they would leave the
    /// gestures a thin strip. There each bar takes fewer rows: the speed's
    /// label and value share its slider's row, the chapters and the progress
    /// share another, and the hint goes.
    private var isCompactHeight: Bool {
        #if os(iOS)
        verticalSizeClass == .compact
        #else
        false
        #endif
    }

    init(document: Document, startingWordIndex: Int? = nil) {
        self.document = document
        self.startingWordIndex = startingWordIndex
        // Read settings via the shared snapshot because @AppStorage properties
        // aren't accessible before `self` is fully initialized. ReaderSettings
        // owns the keys and defaults the @AppStorage declarations above use.
        let timing = ReaderSettings.timingSnapshot()
        // The engine starts empty; words are decoded off the main actor in
        // `.task` so opening a large document doesn't hitch navigation.
        self._engine = State(initialValue: RSVPEngine(
            words: [],
            wordsPerMinute: document.wordsPerMinute,
            smartTimingEnabled: timing.smartTimingEnabled,
            sentencePauseEnabled: timing.sentencePauseEnabled,
            smartTimingPercentPerLetter: timing.smartTimingPercentPerLetter,
            smartTimingMinimumWordLength: timing.smartTimingMinimumWordLength,
            sentencePauseMultiplier: timing.sentencePauseMultiplier,
            punctuationPauses: timing.punctuationPauses,
            sentenceBreakEnabled: timing.sentenceBreakEnabled,
            sentenceBreakLength: timing.sentenceBreakLength,
            complexityTimingEnabled: timing.complexityTimingEnabled,
            complexitySpeedUpIntensity: timing.complexitySpeedUpIntensity,
            complexitySlowDownIntensity: timing.complexitySlowDownIntensity,
            speedRamp: ReaderSettings.speedRamp()
        ))
        self._wpmSliderValue = State(initialValue: Double(document.wordsPerMinute))
        self._sessionRecorder = State(initialValue: ReadingSessionRecorder(documentID: document.id))
    }

    /// Decodes the word and complexity blobs (off-main) and hands them to the
    /// engine. Runs once; `isLoaded` gates persistence so a reader closed
    /// mid-load can't overwrite the saved position with the empty state.
    private func loadDocumentIfNeeded() async {
        guard !isLoaded else { return }
        let (words, scores, blockEnds) = await document.loadAllReadingDataAsync()
        let effectiveIndex = startingWordIndex ?? document.currentWordIndex
        // The saved position, not the starting one: opening at a chapter
        // counts as moving there.
        savedEngineIndex = document.currentWordIndex
        engine.load(
            words: words, currentIndex: effectiveIndex, complexityScores: scores,
            chapters: document.chapters, blockEnds: blockEnds
        )
        isRightToLeftDocument = PassageView.isRTLDominant(words)
        isLoaded = true
        // A document resumed at its last word (with more than one word) opens
        // onto the completion card; single-word documents show their word.
        if engine.isAtEnd && engine.words.count > 1 {
            showCompletion = true
        }
        if scores == nil && complexityTimingEnabled {
            backfillComplexityScores()
        }
    }

    /// Gives Now Playing the document's title, author, and cover, as they
    /// stand.
    private func updateNowPlayingItem() {
        readAloud.nowPlayingItem = ReadAloudNowPlaying.Item(
            id: document.id,
            title: document.title,
            author: document.author,
            cover: DocumentCover(document: document),
            coverFingerprint: document.coverFingerprint
        )
    }

    /// Pairs the document's quotation and bracket marks for the enclosing
    /// marks display, once the words are loaded and the setting is on. Runs
    /// off-main: it scans every word of the document.
    private func pairEnclosingMarksIfNeeded() async {
        guard enclosingMarksEnabled, isLoaded, enclosingMarks == nil else { return }
        let words = engine.words
        let chapters = document.chapters
        enclosingMarks = await Task.detached(priority: .userInitiated) {
            EnclosingMarks(words: words, chapters: chapters)
        }.value
    }

    /// Computes and stores complexity scores for documents imported before
    /// complexity timing existed — without this, the setting is a silent
    /// no-op for them. Runs off-main; playback works normally meanwhile.
    private func backfillComplexityScores() {
        guard !isBackfillingComplexity else { return }
        let words = engine.words
        guard !words.isEmpty else { return }
        isBackfillingComplexity = true
        Task {
            defer { isBackfillingComplexity = false }
            let scores = await Task.detached(priority: .utility) {
                WordComplexityAnalyzer.analyzeComplexity(words)
            }.value
            document.storeComplexityScores(scores)
            engine.updateComplexityScores(scores)
            // Benign if this fails — the scores are recomputed next open.
            try? modelContext.save()
        }
    }

    var body: some View {
        ZStack {
            // Immersive Background
            ReaderBackdrop()
                .ignoresSafeArea()

            // The book's light, only once it's finished. Words never play
            // over it.
            FinishedLight(document: document, isLit: showCompletion)

            // Gesture Layer
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .gesture(unifiedGesture)
                #if os(iOS)
                .modifier(SecondFingerDetector { secondFingerLanded() })
                #endif

            // The reader sits inside the safe area; the proxy's insets tell
            // the layout how far the screen extends beyond it.
            GeometryReader { geo in
                let fold = ReaderFold(geo)
                ReaderStageLayout(
                    topInset: geo.safeAreaInsets.top,
                    bottomInset: geo.safeAreaInsets.bottom,
                    foldBand: fold.band,
                    wordHeight: CGFloat(fontSize) * WordView.guideLineHeightRatio
                ) {
                    topBar
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            topBarHeight = height
                        }
                        .readerStageRole(.topBar)

                    if showCompletion {
                        completionView(in: CGSize(
                            width: fold.pageWidth ?? geo.size.width,
                            height: geo.size.height - topBarHeight - bottomBarHeight
                        ))
                            .transition(.opacity)
                            .readerStageRole(.betweenBars)
                    } else {
                        CurrentWordView(
                            engine: engine,
                            fontSize: CGFloat(fontSize),
                            contextSides: contextWordsEnabled ? ContextWords.Sides.resolve(contextWordsSides) : nil,
                            contextOpacityLevel: contextWordsOpacity,
                            contextIsRightToLeft: isRightToLeftDocument,
                            popsWords: wordPopEnabled
                        )
                        .id("wordview") // stabilize identity
                        .transition(.opacity)
                        // Overlay (not a sibling) so the word never shifts when
                        // the readout appears.
                        .overlay {
                            HoldSpeedReadoutView(engine: engine)
                                .offset(y: CGFloat(fontSize) * 1.4)
                                .accessibilityHidden(true)
                        }
                        // Shown when hands-free reading starts. A finger
                        // coming down (a hold, or the tap that stops reading)
                        // or reading stopping puts it away for good.
                        .overlay {
                            HandsFreeLabelView(
                                engine: engine,
                                start: handsFreeStarts,
                                isHandsFree: isHandsFree,
                                isDismissed: !isHandsFree || isTouching
                            )
                                .offset(y: CGFloat(fontSize) * 1.4)
                                .accessibilityHidden(true)
                        }
                        // The word display sits above the gesture layer; without
                        // this, holding directly on the word would swallow the
                        // hold-to-read gesture.
                        .allowsHitTesting(false)
                        .accessibilityAction(named: engine.isPlaying ? "Pause" : "Play") {
                            togglePlayback()
                        }
                        .accessibilityAction(named: "Increase speed") {
                            nudgeSpeed(by: Int(ReaderSettings.wpmStep))
                        }
                        .accessibilityAction(named: "Decrease speed") {
                            nudgeSpeed(by: -Int(ReaderSettings.wpmStep))
                        }

                        EnclosingMarksView(
                            engine: engine,
                            marks: enclosingMarks,
                            fontSize: CGFloat(fontSize),
                            isEnabled: enclosingMarksEnabled
                        )
                        .transition(.opacity)
                        .readerStageRole(.fixationSurround)
                    }

                    bottomBar
                        .opacity(engine.isPlaying ? 0.0 : 1.0)
                        .allowsHitTesting(!engine.isPlaying)
                        .animation(.easeInOut(duration: 0.2), value: engine.isPlaying)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.size.height
                        } action: { height in
                            bottomBarHeight = height
                        }
                        .readerStageRole(.bottomBar)
                }
                .animation(.easeInOut(duration: 0.2), value: engine.isPlaying)
                // Overlay (not a stage subview) so the word never shifts
                // whether the header is on or off.
                .overlay(alignment: .top) {
                    ReaderHeaderView(
                        title: document.title,
                        chapters: document.chapters,
                        engine: engine,
                        fadeDuration: navFadeDuration
                    )
                }
                // Half open with the fold down the middle, the reader keeps
                // to the leading page. The gesture layer still spans both.
                .frame(width: fold.pageWidth)
            }
            // The reader never hosts a keyboard; one dismissing from the
            // passage view's search must not move the fixation line.
            .ignoresSafeArea(.keyboard)
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(true)
        .modifier(HorizontalSystemBars())
        #elseif os(macOS)
        // The window toolbar's back button would sit beside the top bar's.
        // The toolbar stays, empty and transparent, so the window keeps its
        // traffic lights.
        .navigationBarBackButtonHidden(true)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .navigationTitle(document.title)
        .modifier(HidesWindowTitle())
        #endif
        .task {
            await loadDocumentIfNeeded()
        }
        .task(id: enclosingMarksEnabled && isLoaded) {
            await pairEnclosingMarksIfNeeded()
        }
        // The speed counts every pause once the document's pace is worked
        // out, and again after the timing settings change. Until the new
        // factor is known, the last one stands.
        .task(id: ReadingPace.shared.key(for: document)) {
            ReadingPace.shared.prepare(document)
        }
        .onChange(of: ReadingPace.shared.factor(for: document), initial: true) { _, factor in
            if let factor { engine.paceFactor = factor }
        }
        // Reading aloud follows its settings and the voice model's download
        // while the reader is open. Where it stops being offered, a voice
        // under way stops.
        .task(id: readAloudSetup) {
            if KokoroVoiceModel.isOffered || readAloud.usesVoiceModel {
                await readAloud.update(readAloudSetup, engine: engine)
            }
        }
        // A voice that stopped working while it read says why at once:
        // reading paused on its own.
        .onChange(of: readAloud.failureAlerts) {
            if let message = readAloud.failure {
                readAloudPrompt = .failure(message: message)
            }
        }
        .onAppear {
            readerFocused = true
            AppRouter.shared.readerDidAppear(documentID: document.id)
        }
        // What Now Playing shows while a voice reads, renamed or not.
        .onChange(of: document.title, initial: true) {
            updateNowPlayingItem()
        }
        // Its author can change too, as from another device.
        .onChange(of: document.author) {
            updateNowPlayingItem()
        }
        // Now Playing draws the cover once, so it waits for the book's own
        // cover to decode.
        .task(id: document.id) {
            _ = await CoverImageCache.shared.load(document)
            updateNowPlayingItem()
        }
        .marksDocumentOpen(document.id)
        .onscreenDocument(document.id)
        .keepsVoiceModelLoaded(holdsVoiceModel)
        // Only while the words can be seen: a voice reading on in an
        // inactive scene, as on a Mac behind another app, lets the screen
        // sleep.
        .keepsScreenAwake(keepScreenAwakeEnabled && engine.isPlaying && scenePhase == .active)
        .hidesPointerWhileReading(engine.isPlaying && scenePhase == .active && !isPresentingOverlay)
        // Re-assert keyboard focus whenever any overlay (passage view, chapter
        // picker, settings, save-error or read-aloud alert) closes, so Space/arrow
        // shortcuts keep working on macOS. One derived flag covers all
        // presentations — adding a new one only requires extending
        // `isPresentingOverlay`.
        .onChange(of: isPresentingOverlay) { _, isPresenting in
            if !isPresenting { readerFocused = true }
        }
        .onDisappear {
            persistState(pauseEngine: true, touchLastReadDate: true)
            sessionRecorder.finish(playedWords: engine.playedWordTotal, in: modelContext)
            readAloud.readerDidClose()
            AppRouter.shared.readerDidDisappear(documentID: document.id)
        }
        .onChange(of: scenePhase) { _, newPhase in
            readAloud.scenePhase = newPhase
            if newPhase == .inactive || newPhase == .background {
                // Pause as well as persist — words advancing while the app is
                // covered (Notification Center, app switcher, a call) are
                // words the user never saw. A voice reads on, heard if not
                // seen, in the background too where it can.
                persistState(pauseEngine: !readsOnUnseen(in: newPhase), touchLastReadDate: false)
            }
        }
        // A voice can read on for hours behind the lock screen or another app
        // with nothing else to save its place, and the system can close the
        // app meanwhile without a word.
        .task(id: engine.isPlaying && scenePhase != .active) {
            guard engine.isPlaying, scenePhase != .active else { return }
            while (try? await Task.sleep(for: Self.unseenSaveInterval)) != nil {
                persistState(pauseEngine: false, touchLastReadDate: true)
            }
        }
        .onChange(of: showPassage) { _, isShowing in
            // Tapping a word in the passage view seeks the engine — if the
            // completion overlay was up, it's stale once the position left
            // the end. (Deliberately keyed on the sheet, not on
            // `engine.currentIndex`: reading the index here would subscribe
            // the whole reader body to every word tick.)
            if !isShowing && showCompletion && !engine.isAtEnd {
                withAnimation { showCompletion = false }
            }
        }
        .onChange(of: isDragActive) { _, isActive in
            // The drag finished without reaching `onEnded`, which clears
            // `isTouching`: SwiftUI cancelled it.
            if !isActive && isTouching { touchWasCancelled() }
        }
        .onChange(of: engine.isPlaying) { wasPlaying, isNowPlaying in
            // First, while the voice that paced this playing is still the
            // one set: a pause can hand over to a voice that just got ready.
            sessionRecorder.playbackChanged(
                isPlaying: isNowPlaying,
                playedWords: engine.playedWordTotal,
                isVoiced: readAloud.isReadingAloud,
                in: modelContext
            )
            // Any pause ends hands-free reading: a tap, Space, the scene
            // going inactive, the last word. A voice that got ready while
            // the words played reads from here, and one chosen that
            // wouldn't load says so.
            if !isNowPlaying {
                isHandsFree = false
                readAloud.playbackDidPause()
                // A voice paused in the background, as from the lock
                // screen: the app can be suspended, and then ended, before
                // the reader shows again.
                if scenePhase == .background {
                    persistState(pauseEngine: false, touchLastReadDate: true)
                }
            }
            if wasPlaying && !isNowPlaying && engine.isAtEnd {
                HapticManager.shared.completedReading()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    // The user may have scrubbed away or resumed during the
                    // delay — re-check before showing the overlay.
                    guard engine.isAtEnd, !engine.isPlaying else { return }
                    showCompletionOverlay()
                }
            }
        }
        .onChange(of: engine.effectiveWordsPerMinute) { _, newValue in
            // A speed set another way (VoiceOver's adjust actions, reading
            // aloud's cap) moves the slider with it.
            if !isAdjustingWPM { wpmSliderValue = Double(newValue) }
        }
        .onChange(of: smartTimingEnabled) { _, newValue in
            engine.smartTimingEnabled = newValue
        }
        .onChange(of: sentencePauseEnabled) { _, newValue in
            engine.sentencePauseEnabled = newValue
        }
        .onChange(of: smartTimingPercentPerLetter) { _, newValue in
            engine.smartTimingPercentPerLetter = newValue
        }
        .onChange(of: smartTimingMinimumWordLength) { _, newValue in
            engine.smartTimingMinimumWordLength = newValue
        }
        .onChange(of: sentencePauseMultiplierValue) { _, newValue in
            engine.sentencePauseMultiplier = newValue
        }
        .onChange(of: complexityTimingEnabled) { _, newValue in
            engine.complexityTimingEnabled = newValue
            // The setting can be flipped on mid-session (macOS Settings
            // window) for a legacy document with no stored scores.
            if newValue && isLoaded && engine.complexityScores == nil {
                backfillComplexityScores()
            }
        }
        .onChange(of: complexitySpeedUpIntensity) { _, newValue in
            engine.complexitySpeedUpIntensity = newValue
        }
        .onChange(of: complexitySlowDownIntensity) { _, newValue in
            engine.complexitySlowDownIntensity = newValue
        }
        .onChange(of: punctuationPauses) { _, newValue in
            engine.punctuationPauses = newValue
        }
        .onChange(of: sentenceBreakEnabled) { _, newValue in
            engine.sentenceBreakEnabled = newValue
        }
        .onChange(of: sentenceBreakLength) { _, newValue in
            engine.sentenceBreakLength = newValue
        }
        .onChange(of: speedRamp) { _, newValue in
            engine.speedRamp = newValue
        }
        .alert("Save Error", isPresented: .init(isPresent: $persistenceError)) {
            Button("OK") { persistenceError = nil }
        } message: {
            Text(persistenceError ?? "")
        }
        .readAloudPrompts($readAloudPrompt, isEnabled: $readAloudEnabled, controller: readAloud)
        #if os(iOS)
        .fullScreenCover(isPresented: $showPassage) {
            // The cover hides the reader, which counts as closing it.
            PassageView(document: document, engine: engine)
                .marksDocumentOpen(document.id)
                .onscreenDocument(document.id)
                .keepsVoiceModelLoaded(holdsVoiceModel)
        }
        // A sheet leaves the reader open beneath it, and the settings
        // observers above pass each change to the engine as it's made.
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(item: $lookUpTerm) { term in
            DictionaryLookupSheet(term: term.text)
                .ignoresSafeArea()
                .presentationDetents([.medium, .large])
        }
        #elseif os(macOS)
        .sheet(isPresented: $showPassage) {
            PassageView(document: document, engine: engine)
                .frame(minWidth: 600, minHeight: 700)
        }
        #endif
        .preferredColorScheme(.dark)
        .focusable()
        .focusEffectDisabled()
        .focused($readerFocused)
        .onKeyPress(.space) {
            guard !showCompletion else { return .ignored }
            togglePlayback()
            return .handled
        }
        // With Option, back a sentence rather than a word.
        .onKeyPress(keys: [.leftArrow]) { press in
            if press.modifiers.contains(.option) {
                rereadSentence()
            } else {
                scrubWithFeedback(by: -1)
            }
            return .handled
        }
        .onKeyPress(.rightArrow) {
            scrubWithFeedback(by: 1)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        #if os(macOS)
        // Cmd+Q doesn't reliably trigger onDisappear/scenePhase on macOS —
        // without this hook, quitting mid-read loses the session's position.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            persistState(pauseEngine: true, touchLastReadDate: true)
        }
        #elseif os(iOS)
        // Swiping the app away while a voice reads in the background ends
        // it without leaving the background first.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            persistState(pauseEngine: true, touchLastReadDate: true)
        }
        #endif
    }

    /// Shared pause + scrub + haptic used by both arrow keys.
    private func scrubWithFeedback(by delta: Int) {
        if engine.isPlaying { engine.pause() }
        if showCompletion {
            withAnimation { showCompletion = false }
        }
        if engine.scrub(by: delta) {
            HapticManager.shared.scrubBoundary()
        } else {
            HapticManager.shared.scrubTick()
        }
    }

    /// Goes back to reread the sentence (``RSVPEngine/rereadSentence()``),
    /// from the Reread button or Option-Left. Reading that was playing goes
    /// on from there.
    private func rereadSentence() {
        if showCompletion {
            withAnimation { showCompletion = false }
        }
        if engine.rereadSentence() {
            HapticManager.shared.scrubTick()
        } else {
            HapticManager.shared.scrubBoundary()
        }
    }

    /// True while any focus-stealing presentation is up. Used to restore
    /// keyboard focus when the last one closes.
    private var isPresentingOverlay: Bool {
        #if os(iOS)
        if showSettings || lookUpTerm != nil { return true }
        #endif
        return showPassage || showChapterPicker || persistenceError != nil || readAloudPrompt != nil
    }

    // MARK: - Unified gesture

    private var unifiedGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isDragActive) { _, isActive, _ in isActive = true }
            .onChanged { value in
                guard !showCompletion else { return }
                let horizontal = abs(value.translation.width)

                if !isTouching {
                    isTouching = true
                    touchMode = .undecided
                    touchLandedOnReading = engine.isPlaying
                    scrubAccumulator = 0
                    if holdsToRead {
                        schedulePlayIntent()
                    }
                }

                // A sideways swipe steps through the words. On reading the
                // touch landed on (hands-free, Tap to Read, a voice), the
                // reading goes on when the finger lifts.
                if horizontal > 20,
                   let swipe = ReaderTouch.swipe(
                       of: touchMode,
                       in: touchSituation,
                       landedOnReading: touchLandedOnReading,
                       isAdjustingSpeed: engine.wpmOverride != nil
                   ) {
                    touchMode = swipe
                    cancelPlayIntent()
                    if engine.isPlaying {
                        engine.pause()
                        HapticManager.shared.playPause()
                    }
                }

                if touchMode == .reading, holdSpeedAdjustEnabled {
                    // Vertical drag while holding adjusts speed live. The
                    // override is nil inside the dead zone so the readout
                    // only appears once the finger commits to adjusting.
                    guard engine.isPlaying else { return }
                    let base = engine.wordsPerMinute
                    let mapped = RSVPEngine.holdSpeedWPM(
                        baseWPM: base,
                        verticalTranslation: value.translation.height
                    )
                    if mapped != engine.effectiveWordsPerMinute {
                        engine.wpmOverride = mapped == base ? nil : mapped
                        // A distinct cue at the 100/1000 rail; otherwise the
                        // per-step selection tick the WPM slider uses.
                        if mapped == Int(ReaderSettings.wpmRange.lowerBound)
                            || mapped == Int(ReaderSettings.wpmRange.upperBound) {
                            HapticManager.shared.scrubBoundary()
                        } else {
                            HapticManager.shared.selectionTick()
                        }
                    }
                }

                if touchMode.isScrubbing {
                    // Scrubbing is a paused-only interaction.
                    guard !engine.isPlaying else { return }

                    let threshold: CGFloat = 30
                    let newAccumulator = value.translation.width
                    let delta = Int(newAccumulator / threshold) - Int(scrubAccumulator / threshold)
                    if delta != 0 {
                        if engine.scrub(by: delta) {
                            HapticManager.shared.scrubBoundary()
                        } else {
                            HapticManager.shared.scrubTick()
                        }
                        scrubAccumulator = newAccumulator
                    }
                }
            }
            .onEnded { _ in
                let endedMode = touchMode
                endTouch()
                apply(ReaderTouch.release(of: endedMode, in: touchSituation))
            }
    }

    /// Clears what a touch set up, however it finished.
    private func endTouch() {
        isTouching = false
        cancelPlayIntent()
        // pause() clears the override; this covers the not-playing
        // edge case (e.g. the document ended mid-hold).
        engine.wpmOverride = nil
        scrubAccumulator = 0
        touchMode = .undecided
        touchLandedOnReading = false
    }

    /// A drag SwiftUI cancelled, which it does when a second finger lands
    /// or the system takes the touch over, never reaches `onEnded`. Without
    /// this, its state stays behind for the next touch to trip on.
    private func touchWasCancelled() {
        let cancelledMode = touchMode
        endTouch()
        apply(ReaderTouch.cancellation(
            of: cancelledMode,
            in: touchSituation,
            detection: secondFingerDetection
        ))
    }

    /// A second finger joined the touch: hands-free reading starts or
    /// stops, or with Hold to Read off, the touch counts as a tap.
    private func secondFingerLanded() {
        let outcome = ReaderTouch.secondFinger(in: touchSituation)
        guard outcome != .unchanged else { return }
        cancelPlayIntent()
        // The drag may carry on with the fingers. The rest of it changes
        // nothing: no swipe or speed drag, and lifting doesn't pause.
        if isTouching { touchMode = .twoFinger }
        apply(outcome)
    }

    /// Whether a touch holds to read. Reading aloud, a tap plays and pauses.
    private var holdsToRead: Bool {
        ReaderTouch.holdsToRead(setting: holdToReadEnabled, readsAloud: readAloud.isReadingAloud)
    }

    private var touchSituation: ReaderTouch.Situation {
        ReaderTouch.Situation(
            holdToRead: holdsToRead,
            isPlaying: engine.isPlaying,
            isAtEnd: engine.isAtEnd,
            isHandsFree: isHandsFree,
            showsCompletion: showCompletion
        )
    }

    private var secondFingerDetection: ReaderTouch.SecondFingerDetection {
        #if os(iOS)
        if #available(iOS 18.0, *) { return .counted }
        return .inferredFromCancellation
        #else
        return .unavailable
        #endif
    }

    private func apply(_ outcome: ReaderTouch.Outcome) {
        switch outcome {
        case .unchanged:
            break
        case .play:
            engine.play()
            HapticManager.shared.playPause()
        case .pause:
            engine.pause()
            HapticManager.shared.playPause()
        case .showCompletion:
            showCompletionOverlay()
        case .readHandsFree:
            readHandsFree(announcing: true)
        case .resumeHandsFree:
            readHandsFree(announcing: false)
        }
    }

    /// Starts reading with nothing holding the screen, or lets a hold's
    /// reading carry on that way, until a tap or any other pause. Reading
    /// that goes on hands-free after a swipe through the words isn't
    /// announced again: no note, and nothing for VoiceOver to say.
    private func readHandsFree(announcing: Bool) {
        // pause() clears a hold's speed drag; reading on, it's cleared here.
        engine.wpmOverride = nil
        engine.play()
        // Nothing to read yet while the document loads.
        guard engine.isPlaying else { return }
        isHandsFree = true
        HapticManager.shared.playPause()
        guard announcing else { return }
        handsFreeStarts += 1
        #if os(iOS)
        AccessibilityNotification.Announcement("Reading hands-free. Tap to stop.").post()
        #endif
    }

    private func schedulePlayIntent() {
        cancelPlayIntent()

        let workItem = DispatchWorkItem {
            guard isTouching, touchMode == .undecided, !showCompletion else { return }
            touchMode = .reading
            if !engine.isPlaying {
                if engine.isAtEnd {
                    showCompletionOverlay()
                } else {
                    engine.play()
                    HapticManager.shared.playPause()
                }
            }
        }
        pendingPlayWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + playIntentDelay, execute: workItem)
    }

    private func cancelPlayIntent() {
        pendingPlayWorkItem?.cancel()
        pendingPlayWorkItem = nil
    }

    /// Shared play/pause toggle used by the Space key and the VoiceOver
    /// custom action, so playback isn't gesture-only.
    private func togglePlayback() {
        if engine.isPlaying {
            engine.pause()
        } else if engine.isAtEnd {
            // Playing at the end is impossible — surface the completion card
            // instead of doing nothing (or worse, a false "playing" haptic).
            showCompletionOverlay()
            return
        } else {
            engine.play()
        }
        HapticManager.shared.playPause()
    }

    /// Presents the completion overlay, respecting Reduce Motion.
    private func showCompletionOverlay() {
        guard !showCompletion else { return }
        if reduceMotion {
            showCompletion = true
        } else {
            withAnimation(.spring(duration: 0.6)) {
                showCompletion = true
            }
        }
    }

    // MARK: - Top bar

    /// Back, the title, Read Aloud, View Text, and Settings, laid out like a
    /// navigation bar, over the speed. Speed sits up here rather than in
    /// the bottom panel so the two bars stay about the same height: the
    /// word's line has to clear both on the smallest screens, and the marks
    /// above the word get the room to the nearer bar.
    private var topBar: some View {
        VStack(spacing: 0) {
            navigationRow
            speedControl
                .padding(.horizontal, 24)
                .padding(.top, isCompactHeight ? 4 : 16)
                .constrainedAndCentered(maxWidth: controlsMaxWidth)
        }
        .opacity(engine.isPlaying ? 0.0 : 1.0)
        // Zero opacity does not disable hit testing — without this, taps
        // during playback land on the invisible controls instead of the
        // gesture layer (and can silently change the reading speed).
        .allowsHitTesting(!engine.isPlaying)
        .animation(.easeInOut(duration: navFadeDuration), value: engine.isPlaying)
    }

    private var navigationRow: some View {
        ReaderTitleRow() {
            ReaderGlassButton(systemImage: "chevron.left", accessibilityLabel: "Back") {
                dismiss()
            }

            Text(document.title)
                .displayType(17, relativeTo: .headline)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                // The completion card shows the title itself.
                .opacity(showCompletion ? 0 : 1)
                .accessibilityAddTraits(.isHeader)

            // One piece of glass for the three, as a system bar groups its
            // buttons, which also leaves the title more room.
            HStack(spacing: 0) {
                // Only where reading aloud is offered.
                if KokoroVoiceModel.isOffered {
                    ReadAloudButton(controller: readAloud, isEnabled: readAloudEnabled) { tap in
                        readAloudButtonTapped(tap)
                    }
                }

                ReaderGlassButton(systemImage: "text.alignleft", accessibilityLabel: "View Text", isGrouped: true) {
                    showPassage = true
                }
                .accessibilityHint("Shows the full passage with your current word highlighted")

                // On macOS, the standard Settings window.
                ReaderGlassButton(systemImage: "gearshape", accessibilityLabel: "Settings", isGrouped: true) {
                    #if os(iOS)
                    showSettings = true
                    #elseif os(macOS)
                    openSettings()
                    #endif
                }
            }
            .readerGlass(in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        // One layout either way, so turning the phone keeps the chapter
        // picker and a press on the progress bar where they are.
        let rows = isCompactHeight
            ? AnyLayout(HStackLayout(spacing: 20))
            : AnyLayout(VStackLayout(spacing: 0))

        return VStack(spacing: 0) {
            rows {
                if !document.chapters.isEmpty {
                    ChapterNavigationView(
                        chapters: document.chapters,
                        engine: engine,
                        wordsPerMinute: displayedWPM,
                        furthestWordIndex: document.displayedFurthestWordIndex,
                        showChapterPicker: $showChapterPicker
                    ) {
                        if showCompletion {
                            withAnimation { showCompletion = false }
                        }
                    }
                    .frame(maxWidth: isCompactHeight ? 320 : .infinity)
                    .padding(.bottom, isCompactHeight ? 0 : 22)
                }

                HStack(spacing: 16) {
                    RereadButton(engine: engine) {
                        rereadSentence()
                    }

                    ReaderProgressView(
                        engine: engine,
                        wordsPerMinute: displayedWPM,
                        showCompletion: $showCompletion
                    )

                    // The word showing, in the system dictionary: a sheet
                    // on iOS, the Dictionary app on macOS. Down here with
                    // Reread, not in the top bar, where a fifth button left
                    // the title little room on an iPhone.
                    LookUpButton(engine: engine, showsWord: !showCompletion) { term in
                        #if os(iOS)
                        lookUpTerm = DictionaryLookup.Term(text: term)
                        #elseif os(macOS)
                        DictionaryLookup.open(term)
                        #endif
                    }
                }
            }

            if !isCompactHeight {
                Text(hintText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    #if os(iOS)
                    .multilineTextAlignment(.center)
                    // Hold to Read's hint takes two lines, kept while the
                    // completion card hides it so nothing above it moves.
                    .lineLimit(2, reservesSpace: holdToReadEnabled)
                    #endif
                    .opacity(showCompletion ? 0 : 1)
                    .padding(.top, 20)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .constrainedAndCentered(maxWidth: controlsMaxWidth)
    }

    /// The reading speed: the value over a slider from slow to fast, or
    /// beside it on a short screen. Neutral, so the red stays with the
    /// progress bar and the word.
    private var speedControl: some View {
        let rows = isCompactHeight
            ? AnyLayout(HStackLayout(spacing: 16))
            : AnyLayout(VStackLayout(spacing: 2))

        return rows {
            HStack(alignment: .firstTextBaseline) {
                Text("Speed")
                    // Legible over the finished book's light too.
                    .foregroundStyle(.white.opacity(0.72))
                Spacer(minLength: 12)
                // Sized for the widest speed, so the slider beside it holds
                // still as the digits change under a drag. The figure that
                // shows is larger and reaches up into the padding above, so
                // the bar keeps its height.
                Text("\(Int(ReaderSettings.wpmRange.upperBound)) wpm")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .hidden()
                    .overlay(alignment: .trailingFirstTextBaseline) {
                        speedFigure
                    }
            }
            .font(StrobeTheme.metadataFont)
            // Beside the slider, only as wide as its text.
            .fixedSize(horizontal: isCompactHeight, vertical: false)
            .accessibilityHidden(true)

            // Continuous, rounding to steps itself: a stepped slider marks
            // each of the 91 steps with a tick on iOS 26 and later.
            Slider(value: steppedWPMSliderValue, in: speedRange) {
                Text("Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } maximumValueLabel: {
                Image(systemName: "hare.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            } onEditingChanged: { editing in
                isAdjustingWPM = editing
                if !editing {
                    applyWPM(Int(wpmSliderValue), withHaptic: true)
                }
            }
            // The row above names it; macOS would show "Speed" again beside
            // the slider.
            .labelsHidden()
            .tint(.white)
            .frame(minHeight: 44)
            .accessibilityLabel("Speed")
            .accessibilityValue("\(displayedWPM) words per minute")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    nudgeSpeed(by: Int(ReaderSettings.wpmStep))
                case .decrement:
                    nudgeSpeed(by: -Int(ReaderSettings.wpmStep))
                @unknown default:
                    break
                }
            }
        }
    }

    /// The speed as a figure with its unit. The digits roll to a speed set
    /// some other way, but follow a drag at once.
    private var speedFigure: some View {
        let rolls = !isAdjustingWPM && !engine.isPlaying && !reduceMotion

        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(displayedWPM)")
                // Beside the slider there's no padding for it to reach into.
                .font((isCompactHeight ? StrobeTheme.metadataFont : .title3).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .contentTransition(.numericText(value: Double(displayedWPM)))
                .animation(rolls ? .snappy(duration: 0.3) : nil, value: displayedWPM)
            Text("wpm")
                .foregroundStyle(.white.opacity(0.72))
        }
        .fixedSize()
    }

    /// The speeds the slider offers: up to reading aloud's cap while a
    /// voice reads.
    private var speedRange: ClosedRange<Double> {
        readAloud.isReadingAloud ? ReaderSettings.readAloudWPMRange : ReaderSettings.wpmRange
    }

    /// The speed slider's value, held to whole `wpmStep`s.
    private var steppedWPMSliderValue: Binding<Double> {
        Binding(
            get: { wpmSliderValue },
            set: { wpmSliderValue = ($0 / ReaderSettings.wpmStep).rounded() * ReaderSettings.wpmStep }
        )
    }

    // MARK: - Completion view

    /// The end of the document (``FinishedCard``), in the room the bars leave.
    private func completionView(in room: CGSize) -> some View {
        FinishedCard(
            document: document,
            wordCount: engine.words.count,
            room: room,
            isCompactHeight: isCompactHeight,
            onDone: { dismiss() },
            onReadAgain: {
                // Back to the first word before the card leaves: the
                // word view that replaces it is made while the card's
                // animated change is applied, and one made before the
                // engine moved kept showing the last word.
                engine.restart()
                withAnimation(.easeInOut(duration: 0.3)) {
                    showCompletion = false
                }
            }
        )
    }

    // MARK: - Hint text

    // The hint lives in the bottom bar, which is hidden during playback —
    // so only paused-state hints exist.
    private var hintText: String {
        #if os(macOS)
        return holdSpeedAdjustEnabled && !readAloud.isReadingAloud
            ? "Press Space to read, arrows to scrub · click-drag up/down for speed"
            : "Press Space to read, arrows to scrub"
        #else
        guard holdsToRead else { return "Tap to read" }
        let hold = holdSpeedAdjustEnabled ? "Hold to read · drag up/down for speed" : "Hold to read"
        return hold + "\nTwo-finger tap to read hands-free"
        #endif
    }

    /// The speed shown: the slider's while it's dragged, else the speed
    /// playback runs at, held to reading aloud's cap.
    private var displayedWPM: Int {
        isAdjustingWPM ? Int(wpmSliderValue) : engine.effectiveWordsPerMinute
    }

    // MARK: - Reading aloud

    private var readAloudSetup: ReadAloudController.Setup {
        readAloud.setup(
            isEnabled: readAloudEnabled && KokoroVoiceModel.isOffered,
            isLoaded: isLoaded,
            voice: KokoroVoices.chosen(readAloudVoice).id
        )
    }

    /// Whether the reader keeps the voice model loaded: while it reads
    /// aloud, except paused in the background on iOS, which can end an app
    /// there that holds on to hundreds of megabytes. Playing again, as from
    /// the lock screen, loads it again; the Mac keeps it.
    private var holdsVoiceModel: Bool {
        #if os(iOS)
        readAloud.usesVoiceModel && (scenePhase != .background || engine.isPlaying)
        #else
        readAloud.usesVoiceModel
        #endif
    }

    /// Whether reading goes on in `phase`, out of sight: while a voice
    /// plays, and in the background only where it can read there
    /// (``KokoroVoiceModel/rendersInBackground``).
    private func readsOnUnseen(in phase: ScenePhase) -> Bool {
        guard readAloud.isPlaying else { return false }
        return phase != .background || KokoroVoiceModel.rendersInBackground
    }

    private func readAloudButtonTapped(_ tap: ReadAloudAvailability.Tap) {
        switch tap {
        case .turnOn:
            readAloudEnabled = true
        case .turnOff:
            readAloudEnabled = false
        case .offerDownload:
            readAloudPrompt = .download
        case .retry:
            readAloudEnabled = true
            readAloud.retry()
        case .explainEnglishOnly:
            readAloudPrompt = .englishOnly
        case .explainFailure(let message):
            readAloudPrompt = .failure(message: message)
        }
    }

    // MARK: - Persistence

    /// How often the place is saved while a voice reads on unseen.
    private static let unseenSaveInterval: Duration = .seconds(60)

    private func persistState(pauseEngine: Bool, touchLastReadDate: Bool) {
        // Before the async load completes the engine holds no words and index
        // 0 — persisting that would erase the real saved position.
        guard isLoaded else { return }
        if isAdjustingWPM {
            isAdjustingWPM = false
            applyWPM(Int(wpmSliderValue), withHaptic: false)
        }
        if pauseEngine {
            cancelPlayIntent()
            engine.pause()
        }
        // Stored with the position, so a session survives the app closing.
        sessionRecorder.save(isPlaying: engine.isPlaying, playedWords: engine.playedWordTotal, in: modelContext)
        let engineIndex = engine.currentIndex
        document.recordPosition(
            currentIndex: engineIndex == savedEngineIndex ? document.currentWordIndex : engineIndex,
            furthestIndex: engine.furthestPlayedIndex,
            // `applyWPM` writes speed changes to the document as they're
            // made; the document's value also keeps a speed synced from
            // another device while this reader was open.
            wordsPerMinute: document.wordsPerMinute,
            touchLastReadDate: touchLastReadDate
        )
        savedEngineIndex = engineIndex
        // Counted here, where every exit path passes, so words read before
        // the app is backgrounded and closed still count toward a reading day.
        let playedWords = engine.takePlayedWordCount()
        if playedWords > 0 {
            ReviewPrompt.update { $0.recordWordsRead(playedWords, at: .now) }
        }
        do {
            try modelContext.save()
        } catch {
            persistenceError = "Could not save reading progress: \(error.localizedDescription)"
        }
    }

    private func applyWPM(_ value: Int, withHaptic: Bool) {
        let clamped = max(1, value)
        // Against the speed shown, so leaving the slider at reading aloud's
        // cap keeps a faster speed saved for reading without a voice.
        guard clamped != engine.effectiveWordsPerMinute else { return }
        engine.wordsPerMinute = clamped
        document.wordsPerMinute = value
        if withHaptic {
            HapticManager.shared.selectionTick()
        }
    }

    /// Steps the speed shown by ±`wpmStep`, clamped to the slider's range. The
    /// accessible, touch-mode-independent equivalent of the hold-to-read speed
    /// drag — the WPM slider is hidden during playback, so VoiceOver / Switch
    /// Control users and tap-to-read users otherwise have no in-playback path.
    private func nudgeSpeed(by delta: Int) {
        let lower = Int(speedRange.lowerBound)
        let upper = Int(speedRange.upperBound)
        let target = min(upper, max(lower, engine.effectiveWordsPerMinute + delta))
        applyWPM(target, withHaptic: true)
    }
}

#if os(macOS)
/// Leaves the reader's title bar empty on macOS 15 and later.
private struct HidesWindowTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .title)
        } else {
            content
        }
    }
}
#endif

#if os(iOS)
/// Keeps the system bars horizontal where they would otherwise run down a
/// screen's edge (the folded iPhone Duo's outer screen). The reader and the
/// passage view hide the status bar and draw their own bars, so a vertical
/// bar would only reserve an empty column beside the text and push the word
/// off center.
struct HorizontalSystemBars: ViewModifier {
    func body(content: Content) -> some View {
        // Vertical bars arrived in the iOS 27.1 SDK.
        #if canImport(SwiftUI, _version: 8.0.85.29)
        if #available(iOS 27.1, *) {
            content.toolbarVerticalBehavior(.disabled)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Calls `action` when a second finger joins a touch on the view. Counts
/// the fingers with a `SpatialEventGesture` beside the view's own gestures,
/// which needs iOS 18. Before that nothing counts them, and the reader
/// takes a cancelled touch for a second finger instead (see
/// ``ReaderTouch/SecondFingerDetection``).
private struct SecondFingerDetector: ViewModifier {
    let action: () -> Void
    /// The most fingers down at once since the touch began. A gesture
    /// state, so it goes back to zero however the touch finishes, and
    /// passes two once per touch.
    @GestureState private var peakTouchCount = 0

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .simultaneousGesture(
                    SpatialEventGesture()
                        .updating($peakTouchCount) { events, peak, _ in
                            peak = max(peak, events.filter { $0.phase == .active }.count)
                        }
                )
                .onChange(of: peakTouchCount) { old, new in
                    if old < 2 && new >= 2 { action() }
                }
        } else {
            content
        }
    }
}
#endif

// MARK: - Finished

/// The light a finished book throws on the reader, in its cover's color,
/// from above as on the app's other screens (``AmbientBackdrop``). It only
/// adds light: `ReaderBackdrop` stays the canvas, so True Black stays black
/// where the light doesn't reach. A fade moves nothing, so Reduce Motion
/// keeps it rather than have the whole screen change at once.
private struct FinishedLight: View {
    let document: Document
    let isLit: Bool

    var body: some View {
        // Asked for only once it shows, and nil while the cover decodes.
        let tone = isLit ? CoverImageCache.shared.tone(for: document) : nil

        ZStack {
            if let tone {
                ZStack {
                    AmbientLight(tone: tone, reach: 0.8)
                    // Breaks up the bands a dark gradient shows, and ends
                    // with it.
                    Grain()
                        .mask {
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: isLit ? 1.1 : 0.4), value: tone)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The end of the document: its cover, its title, the words read, and what
/// to do next, arriving one after another. Fills `room`, the space between
/// the bars, giving the cover whatever height the rest leaves.
private struct FinishedCard: View {
    let document: Document
    let wordCount: Int
    let room: CGSize
    let isCompactHeight: Bool
    let onDone: () -> Void
    let onReadAgain: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var hasArrived = false

    /// On a short screen or window the cover sits beside the rest, which
    /// wouldn't fit between the bars under it.
    private var isBeside: Bool {
        isCompactHeight || (room.height < 320 && room.width >= 560)
    }

    private var isRoomy: Bool {
        room.width >= 600 && room.height >= 600
    }

    var body: some View {
        // At the largest text sizes the cover goes first, and then the rest
        // scrolls.
        ViewThatFits(in: .vertical) {
            detailsWithCover
            details
            ScrollView {
                details
                    .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, isBeside ? 8 : 14)
        .frame(width: max(0, room.width), height: max(0, room.height))
        .onAppear { hasArrived = true }
    }

    private var detailsWithCover: some View {
        // One layout either way, so turning the phone keeps the views.
        let sides = isBeside
            ? AnyLayout(HStackLayout(spacing: 28))
            : AnyLayout(VStackLayout(spacing: 22))

        return sides {
            DocumentCover(document: document)
                .coverShadow(tone: CoverImageCache.shared.tone(for: document), radius: 18)
                // The ideal height is the least worth showing, which is
                // what decides whether the card fits with a cover.
                .frame(minHeight: 88, idealHeight: 88, maxHeight: isRoomy ? 380 : 320)
                .modifier(FinishedEntrance(hasArrived: hasArrived, order: 0, scale: 0.86))
                .accessibilityHidden(true)
                // Beside the text, the cover takes its width first. Above
                // it, the text takes its height first.
                .layoutPriority(isBeside ? 1 : 0)

            details
                .layoutPriority(isBeside ? 0 : 1)
        }
    }

    private var details: some View {
        VStack(alignment: isBeside ? .leading : .center, spacing: 0) {
            Text(document.title)
                .displayType(isBeside ? 26 : (isRoomy ? 44 : 32), relativeTo: .largeTitle)
                .foregroundStyle(.white)
                .multilineTextAlignment(isBeside ? .leading : .center)
                .lineLimit(isBeside ? 2 : 3)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
                .modifier(FinishedEntrance(hasArrived: hasArrived, order: 1))

            tally
                .padding(.top, isBeside ? 6 : 10)
                .modifier(FinishedEntrance(hasArrived: hasArrived, order: 2))

            actions
                .padding(.top, isBeside ? 14 : 20)
                .modifier(FinishedEntrance(hasArrived: hasArrived, order: 3))
        }
        .frame(maxWidth: isBeside ? 400 : 560, alignment: isBeside ? .leading : .center)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// "Finished 27,431 words", with the count as the figure.
    private var tally: some View {
        let parts = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: isBeside ? .leading : .center, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))

        return parts {
            Text("Finished")
            Text(verbatim: wordCount.formatted())
                .displayType(isBeside ? 28 : (isRoomy ? 44 : 34), relativeTo: .title)
                .foregroundStyle(.white)
                .minimumScaleFactor(0.6)
            Text(wordCount == 1 ? "word" : "words")
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white.opacity(0.72))
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(wordCount == 1 ? "Finished, 1 word" : "Finished, \(wordCount.formatted()) words")
    }

    private var actions: some View {
        let buttons = dynamicTypeSize.isAccessibilitySize && !isBeside
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))

        return buttons {
            Button(action: onDone) {
                Text("Done")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .accessibilityHint("Return to the previous screen")

            Button(action: onReadAgain) {
                Label("Read Again", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .font(.body.weight(.semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .frame(maxWidth: 400)
    }
}

/// Brings one part of the finished card in: up into place on a spring, each
/// part a little after the one before. At rest from the start under Reduce
/// Motion.
private struct FinishedEntrance: ViewModifier {
    let hasArrived: Bool
    let order: Int
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isAtRest = hasArrived || reduceMotion
        content
            .scaleEffect(isAtRest ? 1 : scale)
            .offset(y: isAtRest ? 0 : 20)
            .opacity(isAtRest ? 1 : 0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.76).delay(Double(order) * 0.09),
                value: hasArrived
            )
    }
}

// MARK: - Per-tick child views
//
// These read `engine.currentIndex`/`currentWord`/`progress` in their own
// bodies so @Observable tracking invalidates only these small subtrees on
// every word tick (16×/sec at 1000 WPM) — not the entire reader.

/// The word display. Isolates the per-tick `currentWord` read, and the
/// neighbours' while context words are on.
private struct CurrentWordView: View {
    let engine: RSVPEngine
    let fontSize: CGFloat
    /// The neighbours that show, or nil while context words are off.
    let contextSides: ContextWords.Sides?
    /// The context words' opacity setting while words play.
    let contextOpacityLevel: Double
    let contextIsRightToLeft: Bool
    /// Whether each new word pops in while playing (see ``WordPop``).
    let popsWords: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isWordShown = engine.chapterAnnouncement == nil && !engine.isInSentenceBreak
        WordView(
            word: engine.currentWord,
            fontSize: fontSize,
            context: contextSides.map { ContextWords.neighbors(of: engine.currentIndex, in: engine.words, sides: $0) },
            contextIsRightToLeft: contextIsRightToLeft,
            contextIsPlaying: contextSides != nil && engine.isPlaying,
            contextOpacityLevel: contextOpacityLevel,
            pop: popsWords ? WordPop.readerCue(
                index: engine.currentIndex,
                isShown: isWordShown,
                isPlaying: engine.isPlaying,
                reduceMotion: reduceMotion,
                wordsPerMinute: engine.effectiveWordsPerMinute,
                wordInterval: engine.currentWordInterval
            ) : nil
        )
            .equatable()
            .opacity(isWordShown ? 1 : 0)
            .animation(nil, value: engine.chapterAnnouncement != nil)
            .animation(nil, value: engine.isInSentenceBreak)
            // A sentence break leaves the word in the accessibility tree so
            // VoiceOver focus doesn't move at every sentence.
            .accessibilityHidden(engine.chapterAnnouncement != nil)
            .overlay {
                if let chapter = engine.chapterAnnouncement {
                    ChapterAnnouncementView(title: chapter.title)
                        .opacity(engine.isChapterTitleVisible ? 1 : 0)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: RSVPEngine.chapterFadeDuration),
                       value: engine.isChapterTitleVisible)
    }
}

/// The reader's Reread button, beside the progress bar: back to the start
/// of the sentence, and from there a sentence at a time. Dimmed at the
/// document's first word. Isolates the position read, and makes it only
/// while paused: the button is hidden with its bar while words play.
private struct RereadButton: View {
    let engine: RSVPEngine
    let action: () -> Void

    var body: some View {
        let canGoBack = !engine.isPlaying && engine.currentIndex > 0
        ReaderGlassButton(
            systemImage: "arrow.uturn.backward",
            accessibilityLabel: "Reread Sentence",
            action: action
        )
        .disabled(!canGoBack)
    }
}

/// The transient speed readout shown while a hold-to-read vertical drag
/// has an active WPM override. Isolates the per-change speed read.
/// Every speed step restarts a 2s idle window; once idle, the readout
/// fades out over 1s. Release (nil override) fades it quickly.
private struct HoldSpeedReadoutView: View {
    let engine: RSVPEngine
    @State private var isVisible = false
    // Latched so the fade-out keeps showing the last held value instead of
    // flicking to the base WPM when the override clears.
    @State private var shownWPM = 0

    var body: some View {
        Text("\(shownWPM) wpm")
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .opacity(isVisible ? 1 : 0)
            .task(id: engine.wpmOverride) {
                guard let override = engine.wpmOverride else {
                    // Release: fade out quickly, keep the last shown number.
                    withAnimation(.easeInOut(duration: 0.2)) { isVisible = false }
                    return
                }
                shownWPM = override
                withAnimation(.easeInOut(duration: 0.2)) { isVisible = true }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 1)) { isVisible = false }
            }
    }
}

/// The note that reading has gone hands-free and how to stop it, so the
/// two-finger touch explains itself. Shows once when hands-free reading
/// starts and fades out 2s later; dismissing it fades it quickly, and it
/// doesn't return until the next start. Steps aside for a chapter title,
/// which it would run into. Isolates the announcement read.
private struct HandsFreeLabelView: View {
    let engine: RSVPEngine
    /// Changes each time hands-free reading starts; 0 before the first.
    let start: Int
    /// Whether reading is hands-free now. The note's task also runs when
    /// this view comes back with the word after the finished card, long
    /// after the last start.
    let isHandsFree: Bool
    let isDismissed: Bool
    @State private var isVisible = false

    var body: some View {
        Text("Hands-free · tap to stop")
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .opacity(isVisible && engine.chapterAnnouncement == nil ? 1 : 0)
            .task(id: start) {
                guard start > 0, isHandsFree else { return }
                withAnimation(.easeInOut(duration: 0.2)) { isVisible = true }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 1)) { isVisible = false }
            }
            .onChange(of: isDismissed) { _, dismissed in
                guard dismissed else { return }
                withAnimation(.easeInOut(duration: 0.2)) { isVisible = false }
            }
    }
}

/// The reading position on the library's progress bar, with the share read
/// and the time left under it. Pressing anywhere on it seeks there, and the
/// bar thickens while it's held. VoiceOver adjusts it in 1% steps.
///
/// Reads `engine.progress` and `engine.currentIndex` only while paused so the
/// hidden bottom bar isn't re-evaluated on every word tick during playback.
private struct ReaderProgressView: View {
    private final class PausedSnapshot {
        var progress: Double = 0
        var remainingWords: Int = 0
        var currentIndex: Int = 0
        var wordCount: Int = 0
    }

    let engine: RSVPEngine
    /// The speed the time left is worked out at: the slider's while it's
    /// dragged, so the time follows it.
    let wordsPerMinute: Int
    @Binding var showCompletion: Bool
    @State private var isScrubbing = false
    @State private var width: CGFloat = 0
    @State private var pausedSnapshot = PausedSnapshot()

    private func displayState() -> (progress: Double, remainingWords: Int, currentIndex: Int, wordCount: Int) {
        if engine.isPlaying {
            return (
                pausedSnapshot.progress,
                pausedSnapshot.remainingWords,
                pausedSnapshot.currentIndex,
                pausedSnapshot.wordCount
            )
        }
        let progress = engine.progress
        let wordCount = engine.words.count
        let currentIndex = engine.currentIndex
        let remainingWords = max(0, wordCount - 1 - currentIndex)
        pausedSnapshot.progress = progress
        pausedSnapshot.remainingWords = remainingWords
        pausedSnapshot.currentIndex = currentIndex
        pausedSnapshot.wordCount = wordCount
        return (progress, remainingWords, currentIndex, wordCount)
    }

    var body: some View {
        let state = displayState()
        let progress = state.progress
        let remainingWords = state.remainingWords
        // As in the library, past the first word it never reads 0%.
        let percent = progress > 0 ? max(1, Int(progress * 100)) : 0
        let minutesLeft = remainingWords > 0
            ? ReadingTime.minutes(words: remainingWords, wordsPerMinute: wordsPerMinute)
            : nil

        VStack(spacing: 10) {
            ReadingProgressBar(progress: progress, height: isScrubbing ? 8 : 4)
                // Don't sweep the bar from the last paused position during the
                // bottom bar's play/pause fade-in, while keeping scrub/press
                // animations intact.
                .animation(nil, value: engine.isPlaying)
                .frame(height: 8)

            ReaderProgressLabels(percent: percent, minutesLeft: minutesLeft)
        }
        // The labels take presses too, which makes a target taller than the
        // bar alone.
        .padding(.top, 8)
        .contentShape(Rectangle())
        .background {
            GeometryReader { geo in
                Color.clear.onChange(of: geo.size.width, initial: true) { _, newWidth in
                    width = newWidth
                }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard width > 0 else { return }
                    if engine.isPlaying { engine.pause() }
                    isScrubbing = true
                    if showCompletion {
                        withAnimation { showCompletion = false }
                    }
                    let fraction = max(0, min(value.location.x / width, 1))
                    engine.seek(to: Int(fraction * Double(engine.words.count - 1)))
                }
                .onEnded { _ in
                    isScrubbing = false
                }
        )
        .animation(.easeOut(duration: 0.15), value: isScrubbing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading progress")
        .accessibilityValue(accessibilityValue(
            percent: percent,
            minutesLeft: minutesLeft,
            currentIndex: state.currentIndex,
            wordCount: state.wordCount
        ))
        .accessibilityAdjustableAction { direction in
            // Step ~1% per adjustment — single-word steps made the scrubber
            // unusable with VoiceOver on book-length documents.
            let step = max(1, engine.words.count / 100)
            switch direction {
            case .increment:
                _ = engine.scrub(by: step)
            case .decrement:
                _ = engine.scrub(by: -step)
            @unknown default:
                break
            }
            if showCompletion && !engine.isAtEnd {
                showCompletion = false
            }
        }
    }

    private func accessibilityValue(percent: Int, minutesLeft: Int?, currentIndex: Int, wordCount: Int) -> String {
        var parts = ["\(percent) percent", "word \(currentIndex + 1) of \(wordCount)"]
        if let minutesLeft {
            parts.append("\(ReadingTime.spokenLabel(minutes: minutesLeft)) left")
        }
        return parts.joined(separator: ", ")
    }
}

/// The share read and the time left under the progress bar. A view of
/// plain values, so the time is formatted when one of them changes rather
/// than on every word.
private struct ReaderProgressLabels: View {
    let percent: Int
    let minutesLeft: Int?

    var body: some View {
        HStack {
            Text(verbatim: "\(percent)%")
                .fontWeight(.semibold)
                .foregroundStyle(.primary)
            Spacer(minLength: 12)
            if let minutesLeft {
                Text("\(ReadingTime.label(minutes: minutesLeft)) left")
            }
        }
        .font(StrobeTheme.metadataFont)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}
