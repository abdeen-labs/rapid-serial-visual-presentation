import CoreML
import FluidAudio
import Foundation
import Observation
import os

/// The voice model that reads aloud: Kokoro-82M (Apache-2.0), run on the
/// device through FluidAudio. It isn't in the app. It downloads once, about
/// ``downloadSize`` bytes, into Application Support, and compiles for this
/// device the first time it loads. FluidAudio's original runtime, which it
/// uses, and the models it downloads need iOS 17 or macOS 14, as the app
/// does; only a device with too little memory goes without
/// (``isSupported``). Nor is it offered in China mainland's App Store
/// (``isOffered``).
///
/// The files live in `Voices` in Application Support, kept out of backups
/// since they can always be downloaded again: the model's seven stages, a
/// second vocoder where long lines need it (``needsLongLineVocoder``), the
/// English text frontend (a pronunciation lexicon and a small
/// spelling-to-sound model), and a voice pack for each voice offered
/// (``KokoroVoices/all``), so every one reads offline. A voice offered since
/// the model was installed gets its pack when the model next loads. Builds
/// before FluidAudio 0.18 kept the frontend in a folder of its own, which
/// moves here before the model's first use
/// (``adoptEarlierFrontend(from:into:)``).
///
/// A finished install records which of the model's commits it holds
/// (``Installation``). One from a build that pinned another downloads this
/// build's model before it loads, or only what it lacks when the files it
/// has are the same (``revisionsWithSameFiles``).
///
/// Loading is shared: callers that stop waiting, as a reader does on every
/// pause, leave it running for the next.
@Observable
final class KokoroVoiceModel {
    static let shared = KokoroVoiceModel()

    /// Whether this device can run the model. Reading takes about 300 MB,
    /// and FluidAudio reports a 3 GB iPhone being killed for its memory
    /// while loading the model, so an iPhone or iPad needs about 4 GB. Every
    /// Mac that runs the app has enough.
    nonisolated static var isSupported: Bool {
        #if os(iOS)
        ProcessInfo.processInfo.physicalMemory >= 3_500_000_000
        #else
        true
        #endif
    }

    /// Whether this device's chip garbles the start of long lines with the
    /// model's own vocoder, so they need a second, more precise one
    /// (`KokoroVocoder_v2`).
    ///
    /// The fault is in how Core ML runs the vocoder on a CPU with Arm's
    /// Scalable Matrix Extension (SME). FluidAudio found it on the A19 Pro,
    /// A20, and M5, and not on an M1 Max. The second vocoder is slower and
    /// raised an iPhone 18 Pro's peak memory from about 570 MB to 850, so
    /// other chips, among them every device with 4 GB of memory, go without.
    nonisolated static let needsLongLineVocoder: Bool = {
        var hasSME: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm.FEAT_SME", &hasSME, &size, nil, 0) == 0 && hasSME != 0
    }()

    /// Whether reading aloud is offered here: on a device that can run the
    /// model (``isSupported``), outside China mainland's App Store
    /// (``AppStorefront/offersGeneratedContent``). A view that reads it
    /// follows the storefront.
    static var isOffered: Bool {
        isSupported && AppStorefront.shared.offersGeneratedContent
    }

    enum State: Equatable {
        /// Not downloaded.
        case notInstalled
        /// Downloading: the fraction done, when known.
        case downloading(fraction: Double?)
        /// On disk, not loaded.
        case installed
        /// Loading, including the first load's compile for this device.
        case preparing
        /// Loaded and ready to render.
        case ready
        /// The last download or load failed.
        case failed(message: String)
    }

    nonisolated enum ModelError: LocalizedError {
        /// The model isn't downloaded.
        case notInstalled
        /// The model was removed after the renderer was made.
        case removed
        /// A download failed, as on a bad connection, after trying again.
        case downloadFailed

        var errorDescription: String? {
            switch self {
            case .notInstalled: "The voice isn't downloaded."
            case .removed: "The voice was removed."
            case .downloadFailed: "The voice couldn't download. Check your internet connection and try again."
            }
        }
    }

    private(set) var state: State = .notInstalled

    /// Roughly what the download takes, in bytes, to say before it starts:
    /// ``filesDownloadSize`` and a voice pack for each of the other voices
    /// offered (``KokoroVoices/all``), as measured.
    nonisolated static let downloadSize: Int64 =
        filesDownloadSize + Int64(KokoroVoices.all.count - 1) * voicePackDownloadSize

    /// The model with its default voice (82.8 MB), the text frontend
    /// (12.0 MB), and the vocoder for long lines where it's needed.
    nonisolated static let filesDownloadSize: Int64 =
        94_800_000 + (needsLongLineVocoder ? longLineVocoderDownloadSize : 0)

    /// The vocoder for long lines (``needsLongLineVocoder``).
    nonisolated static let longLineVocoderDownloadSize: Int64 = 49_400_000

    /// One more voice: about 2.7 MB of text, kept as 0.5 MB.
    nonisolated static let voicePackDownloadSize: Int64 = 2_670_000

    /// What the downloaded files take on disk, in bytes: the install's, or
    /// what a download that didn't finish left, so either can be removed;
    /// nil when there's nothing. Core ML also keeps what it compiled for
    /// the device's processors in the app's caches, where the system can
    /// clear it.
    private(set) var installedSize: Int64?

    /// Whether ``installedSize`` is what a download that didn't finish
    /// left, rather than an install's.
    private(set) var isDownloadUnfinished = false

    /// The folder the model goes in.
    @ObservationIgnored let directory: URL
    @ObservationIgnored private let version: KokoroAneVersion
    @ObservationIgnored private var manager: KokoroAneManager
    @ObservationIgnored private var installTask: Task<Void, Never>?
    @ObservationIgnored private var loadTask: Task<Loaded, any Error>?
    /// Voice packs being made ready, by voice.
    @ObservationIgnored private var voiceTasks: [String: Task<Void, any Error>] = [:]
    /// Downloads the packs of voices offered that aren't on disk.
    @ObservationIgnored private var packTask: Task<Void, Never>?
    /// The files being removed, which nothing loads or installs meanwhile.
    @ObservationIgnored private var removal: Task<Void, Never>?
    /// Count installs and loads, so a finished one clears only its own task.
    @ObservationIgnored private var installCount = 0
    @ObservationIgnored private var loadCount = 0
    @ObservationIgnored private var vocabulary: KokoroAneVocab?
    /// Changes whenever the files are removed, so a renderer made before
    /// can tell it mustn't load them again.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var hasLoggedAdvisory = false
    /// Whether an update was cancelled or couldn't download, so the model
    /// already here reads until the next launch.
    @ObservationIgnored private var hasPutOffUpdate = false

    /// A loaded model's manager, and the generation it loaded in.
    nonisolated private struct Loaded: Sendable {
        let manager: KokoroAneManager
        let generation: Int
    }

    /// - Parameters:
    ///   - directory: Where the model goes; `Voices` in Application Support
    ///     unless a test says otherwise.
    ///   - version: FluidAudio's Kokoro runtime. ``KokoroAneVersion/v3``
    ///     needs iOS 18 or macOS 15 and isn't used: with FluidAudio 0.17 on
    ///     macOS 27.0.1 with an M3 Pro, every chunk of 5 seconds or less (200
    ///     or fewer acoustic frames, its fast path) aborted the app in its
    ///     GPU source generator, `MPSRuntime.mm:1519: failed assertion 'shape
    ///     for TensorData is not static'`, with `'mps.expand_dims' op invalid
    ///     axis` logged before it, and longer chunks read slower than with
    ///     the original runtime. FluidAudio 0.18.3 took v3 off the GPU on
    ///     OS 27, as the original is, which hasn't been measured here.
    init(directory: URL = KokoroVoiceModel.defaultDirectory, version: KokoroAneVersion = .legacy) {
        self.directory = directory
        self.version = version
        ModelRegistry.revisionOverrides[Self.modelRepository] = Self.modelRevision
        manager = Self.makeManager(directory: directory, version: version, readsLongLines: true)
        Self.adoptEarlierFrontend(into: directory)
        if let installation = Self.installation(in: directory) {
            state = .installed
            installedSize = Self.measuredSize(of: directory, sharesWeights: installation.sharesCompiledWeights)
        } else {
            Task { await measureUnfinishedDownload() }
        }
    }

    /// The Hugging Face repository the model downloads from.
    nonisolated static let modelRepository = "FluidInference/kokoro-82m-coreml"

    /// The repository's commit the model downloads from, the one it was
    /// measured with, so a change to its `main` can't replace it under a
    /// released app. FluidAudio applies it to the model's stages and to the
    /// spelling-to-sound model, and ``downloadLexicon(into:)`` to the
    /// pronunciation lexicon. Only the voice packs come from `main`, and the
    /// lexicon too should FluidAudio find it missing once the frontend has
    /// downloaded. Each install records the commit it came from, and one
    /// from another updates before it loads, so a change here reaches every
    /// install. It downloads everything again, unless its commit is in
    /// ``revisionsWithSameFiles``.
    nonisolated static let modelRevision = "89102029b6d998c48a76a613805905a9704f1055"

    /// Earlier commits whose files Strobe downloads are the same, byte for
    /// byte, in ``modelRevision``, which only adds to them. An install from
    /// one keeps what it has and downloads what it lacks. Check the files
    /// again whenever ``modelRevision`` changes.
    nonisolated static let revisionsWithSameFiles: Set<String> = [firstModelRevision]

    /// The commit installs came from before they recorded one, which was
    /// the first pinned. Written out, so it stays when ``modelRevision``
    /// moves on.
    nonisolated static let firstModelRevision = "e61d9ee79a01ad4ebf6b3d8bcfe2a03f6b8da105"

    nonisolated static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Voices", directoryHint: .isDirectory)
    }

    /// A manager for the model in `directory`. With `readsLongLines`, where
    /// the chip needs it (``needsLongLineVocoder``), FluidAudio reads lines
    /// of 16 seconds or more with the second vocoder, which loads for the
    /// first such line. It downloads that as the model loads if it isn't
    /// there, so an install without it goes without.
    private static func makeManager(directory: URL, version: KokoroAneVersion, readsLongLines: Bool) -> KokoroAneManager {
        KokoroAneManager(
            variant: .english,
            directory: directory,
            computeUnits: computeUnits,
            version: version,
            vocoderPrecision: needsLongLineVocoder && readsLongLines ? .automatic : .float16
        )
    }

    /// Where Core ML runs each of the model's stages: FluidAudio's choice
    /// for this system, but with the second stage, which predicts each
    /// sound's length, always on the CPU alone.
    ///
    /// FluidAudio does the same since 0.18.5. Before, it split that stage
    /// between the Neural Engine and the CPU. Split so, on macOS 27.2 with
    /// an M3 Pro, Core ML sometimes took the stage's token count from the
    /// wrong buffer: a line in a book
    /// (`“Now I will tell you something very important.`) failed with
    /// `Tile: Shape deduction failed as reps[0]=-1255065905`, and on other
    /// renders asked for so much memory that the system ran out. On the CPU
    /// alone, that line and the whole book (6,495 chunks) rendered without
    /// a failure, the stage taking 3.5 ms a render on average.
    nonisolated static var computeUnits: KokoroAneComputeUnits {
        var units = KokoroAneComputeUnits.default
        units.postAlbert = .cpuOnly
        return units
    }

    /// Whether the voice can read while the app is in the background, as
    /// with the screen off: always on the Mac, and on iOS where no stage
    /// runs on the GPU (``computeUnits``), since iOS refuses GPU work from
    /// an app in the background and Core ML then fails the prediction.
    /// FluidAudio routes its last two stages to the GPU before iOS 27, and
    /// to the CPU from iOS 27 on.
    ///
    /// The Neural Engine is allowed there: before iOS 27 for any app, and
    /// from iOS 27 on for one with the Background Inference entitlement
    /// (`com.apple.developer.background-tasks.continued-processing.inference`),
    /// which Strobe has.
    nonisolated static var rendersInBackground: Bool {
        #if os(iOS)
        let units = computeUnits
        return runsInBackground([units.albert, units.postAlbert, units.alignment, units.prosody, units.noise, units.vocoder, units.tail])
        #else
        true
        #endif
    }

    /// Whether stages routed to `units` all run on the CPU or the Neural
    /// Engine, which iOS lets an app in the background use.
    nonisolated static func runsInBackground(_ units: [MLComputeUnits]) -> Bool {
        units.allSatisfy { $0 == .cpuOnly || $0 == .cpuAndNeuralEngine }
    }

    // MARK: - Installing

    /// Downloads the model if it isn't on disk, or is an older build's,
    /// then loads it. Cancelling the caller stops it waiting, not the
    /// download: ``cancelInstall()`` does that.
    func install() async {
        if let removal {
            await removal.value
        }
        if installTask == nil {
            switch state {
            case .ready:
                return
            case .preparing:
                _ = try? await load()
                return
            case .notInstalled, .downloading, .installed, .failed:
                startInstall()
            }
        }
        if let installTask {
            _ = try? await waitLeavingRunning(for: installTask)
        }
    }

    /// Stops a download under way. What it downloaded is deleted.
    func cancelInstall() {
        // With the original runtime every download runs in the install's
        // task, and FluidAudio's downloader stops when that's cancelled.
        installTask?.cancel()
    }

    private func startInstall() {
        installCount += 1
        let number = installCount
        installTask = Task {
            await performInstall()
            if installCount == number {
                installTask = nil
            }
        }
    }

    private func performInstall() async {
        var updates = false
        if let installation = Self.installation(in: directory), !installation.isCurrent {
            Self.logger.info("Updating the voice from \(installation.modelRevision, privacy: .public)")
            state = .downloading(fraction: 0)
            if installation.hasSameFiles, version == .legacy {
                // The files this build's model has, but for the vocoder for
                // long lines, which downloads beside them: an older
                // build's install, or one moved from another Mac.
                updates = true
                Self.keepFilesForUpdate(in: directory)
                manager = Self.makeManager(directory: directory, version: version, readsLongLines: true)
            } else {
                // FluidAudio only checks that files are there, so it would
                // keep the old ones; they go first, and this build's
                // download in their place, its progress counted from
                // nothing.
                await deleteFiles()
            }
        }
        let wasInstalled = Self.installation(in: directory) != nil
        let downloads = updates || !wasInstalled
        let manager = manager
        let generation = generation
        state = downloads ? .downloading(fraction: 0) : .preparing
        let progress = downloads ? Task { await followDownload(updating: updates) } : nil
        defer { progress?.cancel() }
        logAdvisory()
        let voices = KokoroVoices.all.map(\.id)
        do {
            try Self.prepareFolder(directory)
            // Everything downloads before the compile, so the state only
            // moves forward: the frontend, the model, then the voices.
            // The lexicon follows the spelling-to-sound model, whose
            // download can clear the folder they share.
            try await KokoroAneResourceDownloader.ensureG2PAssets(directory: directory)
            try await Self.downloadLexicon(into: directory)
            try await manager.prepareEnglishFrontend()
            try Task.checkCancellation()
            if version == .legacy {
                if downloads {
                    // Asked for directly, since FluidAudio's own check takes
                    // a stage for downloaded once its folder is there, as
                    // one that was cut short leaves it.
                    try await ModelHub.download(
                        .kokoroAne,
                        to: directory,
                        additionalModelNames: Self.needsLongLineVocoder ? [ModelNames.KokoroAne.vocoderFloat32] : []
                    )
                }
                progress?.cancel()
                try await downloadVoicePacks(voices)
                state = .preparing
                try await Self.loadAndWarmUp(manager)
            } else {
                // The v3 runtime downloads and compiles in one call; the
                // progress estimate sees where one ends.
                try await Self.loadAndWarmUp(manager)
                try Task.checkCancellation()
                progress?.cancel()
                try await manager.initialize(preloadVoices: Set(voices))
            }
            try Task.checkCancellation()
            progress?.cancel()
            state = .preparing
            let directory = directory
            let shares = await Self.tidyUp(directory)
            // Removed meanwhile: the removal finishes up.
            guard generation == self.generation else { return }
            try Self.writeInstallation(Installation(sharesCompiledWeights: shares), in: directory)
            vocabulary = try Self.loadVocabulary(in: directory)
            installedSize = await Self.measuredSizeOffMain(of: directory, sharesWeights: shares)
            isDownloadUnfinished = false
            guard generation == self.generation else { return }
            hasPutOffUpdate = false
            state = .ready
        } catch {
            guard generation == self.generation else { return }
            if updates, Task.isCancelled || Self.isDownloadFailure(error) {
                // The model already here still reads. The update is tried
                // again at the next launch.
                Self.logger.info("Putting off the voice's update: \(error)")
                hasPutOffUpdate = true
                self.manager = Self.makeManager(directory: directory, version: version, readsLongLines: false)
                state = .installed
            } else if Task.isCancelled {
                await manager.cleanup()
                if wasInstalled {
                    state = .installed
                } else {
                    await deleteFiles()
                    state = .notInstalled
                }
            } else {
                Self.logger.error("Installing the voice failed: \(error)")
                state = .failed(message: Self.failureMessage(for: error))
                await measureUnfinishedDownload()
            }
        }
    }

    /// Downloads the packs of `voices` that aren't on disk, so every voice
    /// offered reads offline, moving the progress on after each. The
    /// default voice comes with the model.
    private func downloadVoicePacks(_ voices: [String]) async throws {
        let repository = Self.repositoryDirectory(in: directory)
        var done = Self.filesDownloadSize
        for voice in voices where voice != KokoroAneConstants.defaultVoice {
            try await Self.downloadVoicePack(voice, into: repository)
            done += Self.voicePackDownloadSize
            if case .downloading(let fraction) = state {
                state = .downloading(fraction: max(fraction ?? 0, min(0.99, Double(done) / Double(Self.downloadSize))))
            }
        }
    }

    /// Downloads the packs of voices offered that aren't on disk, as for a
    /// voice offered since the model was installed, so every voice reads
    /// offline. It runs beside a load, which doesn't wait for it. It stops
    /// at a pack that won't download, as when offline: the rest are tried
    /// at the next load, or each when its voice first reads.
    private func downloadMissingVoicePacks() {
        guard packTask == nil, version == .legacy else { return }
        let repository = Self.repositoryDirectory(in: directory)
        let missing = Self.missingVoicePacks(in: repository)
        guard !missing.isEmpty else { return }
        packTask = Task {
            defer { packTask = nil }
            for voice in missing {
                do {
                    try await Self.downloadVoicePack(voice, into: repository)
                } catch {
                    return
                }
            }
        }
    }

    /// Estimates the download's progress from the bytes on disk and those
    /// on their way, about four times a second, until cancelled. An update
    /// counts only what it adds to the files already there.
    private func followDownload(updating updates: Bool) async {
        let directory = directory
        let alreadyThere = updates ? await Self.downloadedBytes(in: directory).bytes : 0
        let total = Double(updates ? Self.longLineVocoderDownloadSize : Self.downloadSize)
        let limit = updates ? 0.99 : Double(Self.filesDownloadSize) / total
        var fraction = 0.0
        while !Task.isCancelled {
            let onDisk = await Self.downloadedBytes(in: directory)
            let tasks = await ModelHub.session.allTasks
            let receiving = tasks.reduce(Int64(0)) { total, task in
                total + (task.state == .running ? max(0, task.countOfBytesReceived) : 0)
            }
            guard !Task.isCancelled, case .downloading = state else { return }
            if onDisk.hasManifest {
                // The v3 runtime compiles for the device next.
                state = .preparing
                return
            }
            fraction = max(fraction, min(limit, Double(onDisk.bytes - alreadyThere + receiving) / total))
            state = .downloading(fraction: fraction)
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Measures, off the main actor, what a download that didn't finish
    /// left, so it can be removed: there's no install to say how much there
    /// is.
    private func measureUnfinishedDownload() async {
        let directory = directory
        let generation = generation
        let size = await Self.unfinishedDownloadSize(in: directory)
        guard generation == self.generation, removal == nil, Self.installation(in: directory) == nil else { return }
        switch state {
        case .notInstalled, .failed:
            installedSize = size
            isDownloadUnfinished = size != nil
        case .downloading, .installed, .preparing, .ready:
            break
        }
    }

    // MARK: - Loading

    /// A renderer reading with `voice`, a Kokoro voice name such as
    /// `af_heart`, loading the model first if needed. Waits for a download
    /// under way. Throws if the model isn't installed or won't load, or if
    /// the voice's pack isn't on disk and can't be downloaded. A cancelled
    /// caller stops waiting at once and leaves the load running.
    func renderer(voice: String) async throws -> any SpeechRendering {
        let loaded = try await load()
        guard loaded.generation == generation else { throw ModelError.removed }
        try await prepareVoice(voice, with: loaded.manager)
        guard loaded.generation == generation else { throw ModelError.removed }
        let vocabulary = try self.vocabulary ?? Self.loadVocabulary(in: directory)
        self.vocabulary = vocabulary
        return KokoroSpeechRenderer(model: self, generation: loaded.generation, voice: voice, vocabulary: vocabulary)
    }

    /// The loaded model's manager for a renderer made at `generation`,
    /// loading it again if it was unloaded since. A cancelled caller stops
    /// waiting at once and leaves the load running.
    func loadedManager(for generation: Int) async throws -> KokoroAneManager {
        guard generation == self.generation else { throw ModelError.removed }
        let loaded = try await load()
        guard loaded.generation == generation, generation == self.generation else { throw ModelError.removed }
        return loaded.manager
    }

    /// Loads the model from disk if it isn't loaded, in a task that outlasts
    /// its callers: the ``State/preparing`` state. The first load compiles
    /// the model for the device's processors, which took 8.5 seconds on an
    /// M3 Pro (FluidAudio measured about 20 on an M1), and again whenever the
    /// system clears that from the caches. A load after that took 0.8
    /// seconds, warming up included. An older build's model updates to this
    /// build's first, as ``install()`` does, unless that was put off.
    ///
    /// Returns the manager the load made ready, which stays loaded for
    /// whoever renders with it even if the model unloads meanwhile.
    private func load() async throws -> Loaded {
        guard removal == nil else { throw ModelError.removed }
        if installTask == nil, loadTask == nil, state != .ready, !hasPutOffUpdate,
           let installation = Self.installation(in: directory), !installation.isCurrent {
            startInstall()
        }
        if let installTask {
            try await waitLeavingRunning(for: installTask)
            guard removal == nil else { throw ModelError.removed }
        }
        let task: Task<Loaded, any Error>
        if let loadTask {
            task = loadTask
        } else {
            switch state {
            case .ready:
                return Loaded(manager: manager, generation: generation)
            case .notInstalled, .downloading:
                throw ModelError.notInstalled
            case .installed, .preparing, .failed:
                guard Self.installation(in: directory) != nil else { throw ModelError.notInstalled }
            }
            task = startLoading()
        }
        return try await waitLeavingRunning(for: task)
    }

    private func startLoading() -> Task<Loaded, any Error> {
        logAdvisory()
        loadCount += 1
        let number = loadCount
        let generation = generation
        let manager = manager
        state = .preparing
        downloadMissingVoicePacks()
        let task = Task<Loaded, any Error> {
            defer {
                if loadCount == number { loadTask = nil }
            }
            do {
                try await Self.loadAndWarmUp(manager)
                if generation == self.generation {
                    state = .ready
                }
                return Loaded(manager: manager, generation: generation)
            } catch {
                if generation == self.generation {
                    Self.logger.error("Loading the voice failed: \(error)")
                    state = .failed(message: Self.failureMessage(for: error))
                }
                // FluidAudio downloads a stage it finds missing.
                if Self.isDownloadFailure(error) { throw ModelError.downloadFailed }
                throw error
            }
        }
        loadTask = task
        return task
    }

    /// Loads the model, its pronunciation lexicon included, then warms it
    /// up, so the first chunk read renders as fast as the rest: the first
    /// render sets up Core ML's predictions.
    nonisolated private static func loadAndWarmUp(_ manager: KokoroAneManager) async throws {
        try await withTaskCancellationHandler {
            try await manager.initialize()
            _ = try await manager.synthesizeFromPhonemesDetailed("həlˈO.")
        } onCancel: {
            // FluidAudio loads the model in a task of its own, which only
            // its cleanup cancels. With the original runtime that only
            // compiles; the v3 runtime downloads there too.
            Task { await manager.cleanup() }
        }
    }

    /// Makes sure `voice`'s pack is on disk and loaded, downloading it if
    /// it isn't, in a task that outlasts its callers.
    func prepareVoice(_ voice: String, with manager: KokoroAneManager) async throws {
        let repository = Self.repositoryDirectory(in: directory)
        let downloadsPack = version == .legacy
        let task = voiceTasks[voice] ?? {
            let task = Task {
                defer { voiceTasks[voice] = nil }
                if downloadsPack {
                    try await Self.downloadVoicePack(voice, into: repository)
                }
                try await manager.initialize(preloadVoices: [voice])
            }
            voiceTasks[voice] = task
            return task
        }()
        try await waitLeavingRunning(for: task)
    }

    /// Frees the loaded model's memory, for when nothing reads with it.
    ///
    /// The manager gives way to a fresh one rather than being cleaned up:
    /// FluidAudio's cleanup keeps the pronunciation lexicon it parsed, some
    /// 40 MB, and a render under way would have it load the model again.
    /// The old manager frees once the last render with it is done, and the
    /// next load reads the lexicon in again. FluidAudio's small
    /// spelling-to-sound model stays loaded: the fresh manager shares it.
    func unload() {
        guard state == .ready, !isBusy, removal == nil else { return }
        manager = Self.makeManager(directory: directory, version: version, readsLongLines: !hasPutOffUpdate)
        state = .installed
    }

    /// Loads the model again if it unloaded, as for a reader that let it
    /// go in the background and has come back, so its next play doesn't
    /// wait for the load. Renders load it on their own otherwise.
    func reload() {
        guard state == .installed, !isBusy, removal == nil else { return }
        Task { _ = try? await load() }
    }

    /// Whether a download, a load, or a voice getting ready is under way,
    /// which the model doesn't unload during.
    var isBusy: Bool {
        installTask != nil || loadTask != nil || !voiceTasks.isEmpty
    }

    // MARK: - Removing

    /// Deletes the downloaded files, unloading the model first.
    func remove() async {
        let task = removal ?? startRemoval()
        await task.value
    }

    private func startRemoval() -> Task<Void, Never> {
        // Before anything else, so that no render under way, and nothing
        // made before, loads the files again or downloads what's gone.
        startOver()
        let task = Task {
            if let installTask {
                cancelInstall()
                await installTask.value
            }
            if let loadTask {
                _ = try? await loadTask.value
            }
            for voiceTask in voiceTasks.values {
                voiceTask.cancel()
                _ = try? await voiceTask.value
            }
            if let packTask {
                packTask.cancel()
                await packTask.value
            }
            await deleteFiles()
            state = .notInstalled
            removal = nil
        }
        removal = task
        return task
    }

    /// Starts over with a fresh manager in a new generation. The old
    /// manager isn't cleaned up, which would have it load again on the next
    /// call: it keeps what it loaded for a render under way, never loading
    /// or downloading, and frees once the last render with it is done.
    private func startOver() {
        generation += 1
        hasPutOffUpdate = false
        manager = Self.makeManager(directory: directory, version: version, readsLongLines: true)
        vocabulary = nil
    }

    /// Deletes every file the model downloaded or compiled, and starts over
    /// with a new manager, which downloads the frontend again too.
    private func deleteFiles() async {
        startOver()
        installedSize = nil
        isDownloadUnfinished = false
        let directory = directory
        await Self.deleteFiles(in: directory)
    }

    // MARK: - System advisory

    /// FluidAudio's warning for this system, when it has one: since iOS
    /// 26.4, Core ML has crashed Kokoro now and then, in ways the app can't
    /// catch, and FluidAudio knows of no setup shown safe for long sessions
    /// on iOS 27. On macOS, only 26.4 and 26.5 are affected.
    private static var systemAdvisory: String? {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        guard version.majorVersion == 26, (4...5).contains(version.minorVersion) else { return nil }
        #else
        guard version.majorVersion > 26 || (version.majorVersion == 26 && version.minorVersion >= 4) else { return nil }
        #endif
        return "FluidAudio reports that Core ML can crash Kokoro on this system "
            + "(\(ProcessInfo.processInfo.operatingSystemVersionString)); "
            + "see https://github.com/FluidInference/FluidAudio/issues/889"
    }

    private func logAdvisory() {
        guard !hasLoggedAdvisory, let advisory = Self.systemAdvisory else { return }
        hasLoggedAdvisory = true
        Self.logger.warning("\(advisory, privacy: .public)")
    }

    nonisolated private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.abdeen.strobe",
        category: "ReadAloud"
    )
}

// MARK: - Downloads

extension KokoroVoiceModel {

    /// How many times the download of a voice pack or the lexicon is tried.
    nonisolated static let downloadAttempts = 4

    /// The pause before a download's second try, which doubles before each
    /// try after it.
    nonisolated static let downloadRetryPause: Duration = .seconds(1)

    /// Downloads `voice`'s pack into `repository` unless it's there.
    /// FluidAudio reports a failure as the voice not being one it has.
    @concurrent
    nonisolated static func downloadVoicePack(_ voice: String, into repository: URL) async throws {
        try await tryingAgain("the \(voice) voice") {
            _ = try await KokoroAneResourceDownloader.ensureVoicePack(voice, repoDirectory: repository)
        }
    }

    /// Downloads the pronunciation lexicon, from ``modelRevision``, to where
    /// FluidAudio looks for it, unless it's there. Left to itself, FluidAudio
    /// takes it from the repository's `main`, and when that fails goes on
    /// without it, sounding out every word from its spelling.
    @concurrent
    nonisolated static func downloadLexicon(into directory: URL) async throws {
        let name = LexiconAssetCache.englishFileName(british: false)
        let lexicon = AssetDownloader.Descriptor(
            description: name,
            remoteURL: try ModelRegistry.resolveModel(modelRepository, name, revision: modelRevision),
            destinationURL: frontendDirectory(in: directory).appending(path: name)
        )
        try await tryingAgain("the lexicon") {
            _ = try await AssetDownloader.ensure(lexicon)
        }
    }

    /// Runs `download`, of what `name` says, and again after a pause when it
    /// fails (``downloadAttempts``): FluidAudio tries these downloads once.
    /// Cancelling stops it. Throws ``ModelError/downloadFailed`` when the
    /// last try fails.
    nonisolated private static func tryingAgain(_ name: String, download: () async throws -> Void) async throws {
        var pause = downloadRetryPause
        for attempt in 1...downloadAttempts {
            do {
                try Task.checkCancellation()
                try await download()
                return
            } catch {
                try Task.checkCancellation()
                guard isDownloadFailure(error) else { throw error }
                guard attempt < downloadAttempts else {
                    logger.error("Downloading \(name, privacy: .public) failed: \(error)")
                    throw ModelError.downloadFailed
                }
                logger.info("Downloading \(name, privacy: .public) failed; trying again: \(error)")
                try await Task.sleep(for: pause)
                pause *= 2
            }
        }
    }

    /// Whether `error` is a download failing, as on a bad connection. For a
    /// voice offered, FluidAudio's voice not found is one: it says so when
    /// both places it looks fail.
    nonisolated static func isDownloadFailure(_ error: any Error) -> Bool {
        if let error = error as? KokoroAneError {
            switch error {
            case .downloadFailed, .voiceNotFound: return true
            default: return false
            }
        }
        return error is URLError || error is DownloadError || error is AssetDownloader.Error
    }

    /// What to say when the model couldn't download or load: a download
    /// that failed says so plainly, whatever FluidAudio called it.
    nonisolated static func failureMessage(for error: any Error) -> String {
        if isDownloadFailure(error) {
            return ModelError.downloadFailed.localizedDescription
        }
        return error.localizedDescription
    }
}

// MARK: - Files

extension KokoroVoiceModel {

    /// What a finished install records, in ``installationFileName``.
    nonisolated struct Installation: Codable, Equatable {
        /// Whether each source package's weights share their storage with
        /// the compiled copy's (``shareCompiledWeights(in:)``).
        var sharesCompiledWeights: Bool
        /// The commit of the model's repository the files came from
        /// (``modelRevision``).
        var modelRevision: String
        /// Whether the vocoder for long lines was downloaded.
        var hasLongLineVocoder: Bool

        init(
            sharesCompiledWeights: Bool,
            modelRevision: String = KokoroVoiceModel.modelRevision,
            hasLongLineVocoder: Bool = KokoroVoiceModel.needsLongLineVocoder
        ) {
            self.sharesCompiledWeights = sharesCompiledWeights
            self.modelRevision = modelRevision
            self.hasLongLineVocoder = hasLongLineVocoder
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sharesCompiledWeights = try container.decode(Bool.self, forKey: .sharesCompiledWeights)
            // Installs from before the commit was recorded came from the
            // first one pinned.
            modelRevision = try container.decodeIfPresent(String.self, forKey: .modelRevision)
                ?? KokoroVoiceModel.firstModelRevision
            hasLongLineVocoder = try container.decodeIfPresent(Bool.self, forKey: .hasLongLineVocoder) ?? false
        }

        /// Whether the install holds all of this build's model that this
        /// device needs.
        var isCurrent: Bool {
            isComplete(needsLongLineVocoder: KokoroVoiceModel.needsLongLineVocoder)
        }

        /// Whether the install holds all of this build's model for a device
        /// that does or doesn't need the vocoder for long lines.
        func isComplete(needsLongLineVocoder: Bool) -> Bool {
            hasSameFiles && (hasLongLineVocoder || !needsLongLineVocoder)
        }

        /// Whether the install's files are the ones in this build's model,
        /// which can have more.
        var hasSameFiles: Bool {
            modelRevision == KokoroVoiceModel.modelRevision
                || KokoroVoiceModel.revisionsWithSameFiles.contains(modelRevision)
        }
    }

    nonisolated static let installationFileName = "Installed.json"

    /// Frontend files FluidAudio before 0.18 downloaded with the ones
    /// English needs, which English never reads: the Spanish and French
    /// lexicons, and British and American English word lists.
    nonisolated static let unusedFrontendFiles = [
        "es_lexicon_cache.json", "fr_lexicon_cache.json",
        "gb_gold.json", "gb_silver.json", "us_gold.json", "us_silver.json",
    ]

    /// The folder in `directory` that FluidAudio keeps the text frontend in.
    nonisolated static func frontendDirectory(in directory: URL) -> URL {
        directory.appending(path: Repo.kokoro.folderName, directoryHint: .isDirectory)
    }

    /// Where FluidAudio before 0.18 kept the text frontend, whatever the
    /// model's folder was.
    nonisolated static var earlierFrontendDirectory: URL {
        #if os(macOS)
        let caches = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache")
        #else
        let caches = URL.applicationSupportDirectory
        #endif
        return caches.appending(path: "fluidaudio/Models/kokoro", directoryHint: .isDirectory)
    }

    /// Moves the text frontend an earlier build downloaded, whole or in
    /// part, into the model's folder, where FluidAudio looks for it now.
    /// Without it, an install from that build would download the frontend
    /// again, and couldn't read offline until it had.
    nonisolated static func adoptEarlierFrontend(from earlier: URL = earlierFrontendDirectory, into directory: URL) {
        let fileManager = FileManager.default
        let frontend = frontendDirectory(in: directory)
        guard fileManager.fileExists(atPath: directory.path),
              fileManager.fileExists(atPath: earlier.path),
              !fileManager.fileExists(atPath: frontend.path) else { return }
        do {
            try fileManager.moveItem(at: earlier, to: frontend)
        } catch {
            logger.error("Moving the voice's text frontend failed: \(error)")
            return
        }
        for name in unusedFrontendFiles {
            try? fileManager.removeItem(at: frontend.appending(path: name))
        }
    }

    /// Where FluidAudio records the commit a folder's files came from. When
    /// that isn't the one asked for, it empties the folder before it
    /// downloads into it.
    nonisolated static let revisionMarkerName = ".fluidaudio-revision"

    /// Marks an install's files as ``modelRevision``'s, so FluidAudio
    /// downloads what's missing beside them, and only that. Only for an
    /// install whose files are the same (``Installation/hasSameFiles``).
    nonisolated static func keepFilesForUpdate(in directory: URL) {
        for folder in [repositoryDirectory(in: directory), frontendDirectory(in: directory)]
        where FileManager.default.fileExists(atPath: folder.path) {
            do {
                try Data("\(modelRevision)\n".utf8).write(to: folder.appending(path: revisionMarkerName), options: .atomic)
            } catch {
                // Everything downloads again.
                logger.error("Keeping the voice's files for its update failed: \(error)")
            }
        }
    }

    /// The folder in `directory` that FluidAudio keeps the model's stages
    /// and voice packs in.
    nonisolated static func repositoryDirectory(in directory: URL) -> URL {
        directory.appending(path: Repo.kokoroAne.folderName, directoryHint: .isDirectory)
    }

    /// The voices offered whose packs aren't in `repository`, where
    /// FluidAudio keeps each as `<voice>.bin`.
    nonisolated static func missingVoicePacks(in repository: URL) -> [String] {
        KokoroVoices.all.map(\.id).filter { voice in
            !FileManager.default.fileExists(atPath: repository.appending(path: "\(voice).bin").path)
        }
    }

    nonisolated static func installation(in directory: URL) -> Installation? {
        let url = directory.appending(path: installationFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Installation.self, from: data)
    }

    nonisolated static func writeInstallation(_ installation: Installation, in directory: URL) throws {
        let data = try JSONEncoder().encode(installation)
        try data.write(to: directory.appending(path: installationFileName), options: .atomic)
    }

    /// Creates the model's folder, out of backups.
    nonisolated static func prepareFolder(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    /// The model's vocabulary, which says what phoneme symbols it reads:
    /// the newest `vocab.json` FluidAudio downloaded.
    nonisolated static func loadVocabulary(in directory: URL) throws -> KokoroAneVocab {
        let files = regularFiles(in: directory).filter { $0.url.lastPathComponent == "vocab.json" }
        guard let newest = files.max(by: { $0.modified < $1.modified }) else {
            throw ModelError.notInstalled
        }
        return try KokoroAneVocab.load(from: newest.url)
    }

    /// The bytes downloaded so far, and whether the v3 runtime's download is
    /// complete: FluidAudio writes its manifest last.
    @concurrent
    nonisolated static func downloadedBytes(in directory: URL) async -> (bytes: Int64, hasManifest: Bool) {
        var bytes: Int64 = 0
        var hasManifest = false
        for file in regularFiles(in: directory) {
            bytes += file.size
            if file.url.lastPathComponent == "manifest.json" {
                hasManifest = true
            }
        }
        return (bytes, hasManifest)
    }

    @concurrent
    nonisolated static func measuredSizeOffMain(of directory: URL, sharesWeights: Bool) async -> Int64 {
        measuredSize(of: directory, sharesWeights: sharesWeights)
    }

    /// What a download that didn't finish left; nil when that's nothing, or
    /// when `directory` isn't there, so no download started: an install
    /// makes it first, and removing deletes it.
    @concurrent
    nonisolated static func unfinishedDownloadSize(in directory: URL) async -> Int64? {
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        let size = measuredSize(of: directory, sharesWeights: false)
        return size > 0 ? size : nil
    }

    /// What the files take on disk. Package weights that share their storage
    /// with a compiled copy count once.
    nonisolated static func measuredSize(of directory: URL, sharesWeights: Bool) -> Int64 {
        var total: Int64 = 0
        let shared = sharesWeights ? Set(weightPairs(in: directory).map(\.source.path)) : []
        for file in regularFiles(in: directory) where !shared.contains(file.url.path) {
            total += file.allocated
        }
        return total
    }

    /// After the first load: shares the weights of any source packages with
    /// their compiled copies.
    /// - Returns: Whether every source package's weights now share their
    ///   storage; true when there are none.
    @concurrent
    nonisolated static func tidyUp(_ directory: URL) async -> Bool {
        shareCompiledWeights(in: directory)
    }

    /// For the v3 runtime, which downloads its stages as source packages and
    /// compiles them on the device: makes each package's weights a clone of
    /// its compiled copy's, which holds the same bytes, so the two share
    /// their storage, about 190 MB. The packages can't simply be deleted:
    /// FluidAudio checks every downloaded file against its checksum each
    /// time the model loads, and downloads any that's missing again. Each
    /// file is replaced in one step, and only when the bytes match, so the
    /// package still passes the check. The package is replaced rather than
    /// the compiled copy, which the loaded model may be reading.
    /// - Returns: Whether every pair now shares its storage.
    nonisolated static func shareCompiledWeights(in directory: URL) -> Bool {
        var sharesAll = true
        for pair in weightPairs(in: directory) {
            guard let source = try? Data(contentsOf: pair.source, options: .alwaysMapped),
                  let compiled = try? Data(contentsOf: pair.compiled, options: .alwaysMapped),
                  source == compiled else {
                sharesAll = false
                continue
            }
            let clone = pair.source.deletingLastPathComponent().appending(path: "weight.bin.clone")
            try? FileManager.default.removeItem(at: clone)
            guard clonefile(pair.compiled.path, clone.path, 0) == 0 else {
                sharesAll = false
                continue
            }
            if rename(clone.path, pair.source.path) != 0 {
                try? FileManager.default.removeItem(at: clone)
                sharesAll = false
            }
        }
        return sharesAll
    }

    /// Each downloaded source package's weights with those of its compiled
    /// copy beside it.
    nonisolated static func weightPairs(in directory: URL) -> [(source: URL, compiled: URL)] {
        let packages = regularFiles(in: directory)
            .map(\.url)
            .filter { $0.lastPathComponent == "weight.bin" && $0.path.contains(".mlpackage/") }
        return packages.compactMap { source in
            var package = source
            while package.pathExtension != "mlpackage", package.pathComponents.count > 1 {
                package = package.deletingLastPathComponent()
            }
            let compiled = package.deletingPathExtension().appendingPathExtension("mlmodelc")
                .appending(path: "weights/weight.bin")
            guard FileManager.default.fileExists(atPath: compiled.path) else { return nil }
            return (source, compiled)
        }
    }

    /// Deletes the model's folder, a frontend that didn't move into it
    /// (``adoptEarlierFrontend(from:into:)``), and what Core ML compiled
    /// from them for the device's processors, which nothing else in the app
    /// uses enough to miss: the system would clear it in time anyway.
    @concurrent
    nonisolated static func deleteFiles(in directory: URL) async {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        try? fileManager.removeItem(at: earlierFrontendDirectory)
        if let bundleID = Bundle.main.bundleIdentifier {
            let compiled = URL.cachesDirectory
                .appending(path: bundleID)
                .appending(path: "com.apple.e5rt.e5bundlecache")
            try? fileManager.removeItem(at: compiled)
        }
    }

    nonisolated private static func regularFiles(in directory: URL) -> [(url: URL, size: Int64, allocated: Int64, modified: Date)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else {
            return []
        }
        var files: [(url: URL, size: Int64, allocated: Int64, modified: Date)] = []
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            files.append((url, size, Int64(values.totalFileAllocatedSize ?? Int(size)), values.contentModificationDate ?? .distantPast))
        }
        return files
    }
}

// MARK: - Waiting

/// `task`'s value, or `CancellationError` as soon as the calling task is
/// cancelled, which leaves `task` running for whoever waits next.
nonisolated func waitLeavingRunning<Success: Sendable, Failure: Error>(
    for task: Task<Success, Failure>
) async throws -> Success {
    let waiter = Waiter<Success>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            waiter.attach(continuation)
            Task {
                let result = await task.result
                waiter.finish(result.mapError { $0 as any Error })
            }
        }
    } onCancel: {
        waiter.finish(.failure(CancellationError()))
    }
}

/// Resumes one waiting continuation once, with whichever comes first: the
/// task's result or the waiter's cancellation.
nonisolated private final class Waiter<Success: Sendable>: Sendable {
    private struct Box: Sendable {
        var continuation: CheckedContinuation<Success, any Error>?
        var outcome: Result<Success, any Error>?
        var isFinished = false
    }

    private let box = OSAllocatedUnfairLock(initialState: Box())

    func attach(_ continuation: CheckedContinuation<Success, any Error>) {
        let outcome = box.withLock { box -> Result<Success, any Error>? in
            guard box.isFinished else {
                box.continuation = continuation
                return nil
            }
            return box.outcome
        }
        if let outcome {
            continuation.resume(with: outcome)
        }
    }

    func finish(_ outcome: Result<Success, any Error>) {
        let continuation = box.withLock { box -> CheckedContinuation<Success, any Error>? in
            guard !box.isFinished else { return nil }
            box.isFinished = true
            box.outcome = outcome
            defer { box.continuation = nil }
            return box.continuation
        }
        continuation?.resume(with: outcome)
    }
}
