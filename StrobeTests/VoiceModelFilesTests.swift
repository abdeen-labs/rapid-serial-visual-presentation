import Foundation
import Testing
@testable import Strobe

/// What the voice model keeps on disk: the record of a finished install and
/// the model's commit it holds, the voice packs it's missing, what a
/// download that didn't finish left, and how a failed download is told.
struct VoiceModelFilesTests {

    private typealias Installation = KokoroVoiceModel.Installation

    /// A folder of its own, made empty.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "VoiceModelFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - Installed.json

    /// What the first builds wrote, with no commit: they all downloaded the
    /// first one pinned.
    @Test func anInstallFromBeforeRevisionsCameFromTheFirstPin() throws {
        let data = Data(#"{"sharesCompiledWeights":true}"#.utf8)
        let installation = try JSONDecoder().decode(Installation.self, from: data)
        #expect(installation.sharesCompiledWeights)
        #expect(installation.modelRevision == KokoroVoiceModel.firstModelRevision)
    }

    /// Written out rather than taken from the current pin, so moving the
    /// pin on still updates those installs.
    @Test func theFirstPinStaysPut() {
        #expect(KokoroVoiceModel.firstModelRevision == "e61d9ee79a01ad4ebf6b3d8bcfe2a03f6b8da105")
    }

    @Test func aNewInstallRecordsThisBuildsCommit() throws {
        let data = try JSONEncoder().encode(Installation(sharesCompiledWeights: false))
        let installation = try JSONDecoder().decode(Installation.self, from: data)
        #expect(installation == Installation(sharesCompiledWeights: false, modelRevision: KokoroVoiceModel.modelRevision))
        #expect(installation.isCurrent)
    }

    @Test func anInstallFromAnotherCommitIsOutdated() throws {
        let data = Data(#"{"sharesCompiledWeights":true,"modelRevision":"0123456789abcdef0123456789abcdef01234567"}"#.utf8)
        let installation = try JSONDecoder().decode(Installation.self, from: data)
        #expect(!installation.isCurrent)
    }

    /// The first pin's files are all in this build's model, so an install
    /// from it is whole where long lines need no second vocoder, and
    /// elsewhere keeps its files and downloads only that.
    @Test func anInstallFromTheFirstPinLacksOnlyTheLongLineVocoder() throws {
        let data = Data(#"{"sharesCompiledWeights":true}"#.utf8)
        let first = try JSONDecoder().decode(Installation.self, from: data)
        #expect(first.hasSameFiles)
        #expect(!first.hasLongLineVocoder)
        #expect(first.isComplete(needsLongLineVocoder: false))
        #expect(!first.isComplete(needsLongLineVocoder: true))
    }

    /// As when a Mac's files move to one with a newer chip.
    @Test(arguments: [true, false])
    func anInstallWithTheLongLineVocoderIsWholeAnywhere(needsLongLineVocoder: Bool) {
        let installation = Installation(sharesCompiledWeights: true, hasLongLineVocoder: true)
        #expect(installation.isComplete(needsLongLineVocoder: needsLongLineVocoder))
    }

    @Test func anInstallFromAnUnknownCommitDownloadsAgain() {
        let unknown = Installation(sharesCompiledWeights: true, modelRevision: "0123456789abcdef0123456789abcdef01234567")
        #expect(!unknown.hasSameFiles)
        #expect(!unknown.isComplete(needsLongLineVocoder: false))
    }

    /// FluidAudio empties a folder marked with another commit before it
    /// downloads into it, so both folders are marked with this build's.
    @Test func anUpdateMarksTheFilesItKeeps() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let repository = KokoroVoiceModel.repositoryDirectory(in: folder)
        let frontend = KokoroVoiceModel.frontendDirectory(in: folder)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        try Data("heart".utf8).write(to: repository.appending(path: "af_heart.bin"))
        try Data(KokoroVoiceModel.firstModelRevision.utf8)
            .write(to: repository.appending(path: KokoroVoiceModel.revisionMarkerName))

        KokoroVoiceModel.keepFilesForUpdate(in: folder)

        let marker = try String(contentsOf: repository.appending(path: KokoroVoiceModel.revisionMarkerName), encoding: .utf8)
        #expect(marker == "\(KokoroVoiceModel.modelRevision)\n")
        #expect(try Data(contentsOf: repository.appending(path: "af_heart.bin")) == Data("heart".utf8))
        // A folder that isn't there isn't made.
        #expect(!FileManager.default.fileExists(atPath: frontend.path))
    }

    @Test func theRecordIsKeptInTheModelsFolder() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(KokoroVoiceModel.installation(in: folder) == nil)

        try KokoroVoiceModel.writeInstallation(Installation(sharesCompiledWeights: true), in: folder)
        #expect(KokoroVoiceModel.installation(in: folder) == Installation(sharesCompiledWeights: true))
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: KokoroVoiceModel.installationFileName).path))
    }

    // MARK: - Voice packs

    @Test func anEmptyFolderMissesEveryPack() throws {
        let repository = try makeFolder()
        defer { try? FileManager.default.removeItem(at: repository) }
        #expect(KokoroVoiceModel.missingVoicePacks(in: repository) == KokoroVoices.all.map(\.id))
    }

    /// As when a build offers voices the install didn't download.
    @Test func onlyPacksNotOnDiskAreMissing() throws {
        let repository = try makeFolder()
        defer { try? FileManager.default.removeItem(at: repository) }
        let onDisk = KokoroVoices.all.dropLast(2)
        for voice in onDisk {
            try Data(count: 16).write(to: repository.appending(path: "\(voice.id).bin"))
        }
        #expect(KokoroVoiceModel.missingVoicePacks(in: repository) == KokoroVoices.all.suffix(2).map(\.id))
    }

    /// FluidAudio keeps the stages and packs a level down, in the
    /// repository's own folders.
    @Test func packsAreInTheRepositoryFolder() {
        let folder = URL(filePath: "/Voices", directoryHint: .isDirectory)
        #expect(KokoroVoiceModel.repositoryDirectory(in: folder).path == "/Voices/kokoro-82m-coreml/ANE")
    }

    // MARK: - The text frontend

    /// Builds before FluidAudio 0.18 kept it elsewhere: it moves into the
    /// model's folder, without the files English never reads.
    @Test func anEarlierBuildsFrontendMovesIn() throws {
        let folder = try makeFolder()
        let earlier = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: earlier)
        }
        for name in ["us_lexicon_cache.json", "g2p_vocab.json", "fr_lexicon_cache.json"] {
            try Data(name.utf8).write(to: earlier.appending(path: name))
        }

        KokoroVoiceModel.adoptEarlierFrontend(from: earlier, into: folder)

        let frontend = KokoroVoiceModel.frontendDirectory(in: folder)
        #expect(frontend.path == folder.appending(path: "kokoro").path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: frontend.path).sorted() == ["g2p_vocab.json", "us_lexicon_cache.json"])
        #expect(!FileManager.default.fileExists(atPath: earlier.path))
    }

    /// One already there stays, as does an earlier one with no model to
    /// move in with.
    @Test func aFrontendMovesInOnlyWhereItsMissing() throws {
        let folder = try makeFolder()
        let earlier = try makeFolder()
        defer {
            try? FileManager.default.removeItem(at: folder)
            try? FileManager.default.removeItem(at: earlier)
        }
        try Data("old".utf8).write(to: earlier.appending(path: "g2p_vocab.json"))
        let frontend = KokoroVoiceModel.frontendDirectory(in: folder)
        try FileManager.default.createDirectory(at: frontend, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: frontend.appending(path: "g2p_vocab.json"))

        KokoroVoiceModel.adoptEarlierFrontend(from: earlier, into: folder)
        KokoroVoiceModel.adoptEarlierFrontend(from: earlier, into: folder.appending(path: "Missing"))

        #expect(try Data(contentsOf: frontend.appending(path: "g2p_vocab.json")) == Data("new".utf8))
        #expect(FileManager.default.fileExists(atPath: earlier.appending(path: "g2p_vocab.json").path))
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "Missing").path))
    }

    // MARK: - Unfinished downloads

    /// Nothing to remove, and nothing made by looking.
    @Test func noDownloadLeavesNothing() async {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "VoiceModelFilesTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        #expect(await KokoroVoiceModel.unfinishedDownloadSize(in: folder) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func whatADownloadLeftCanBeRemoved() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let stage = KokoroVoiceModel.repositoryDirectory(in: folder).appending(path: "KokoroAlbert.mlmodelc/weights")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data((0..<100_000).map { UInt8($0 % 251) }).write(to: stage.appending(path: "weight.bin"))

        let size = try #require(await KokoroVoiceModel.unfinishedDownloadSize(in: folder))
        #expect(size >= 100_000)
    }

    // MARK: - Failures

    @Test func aFailedDownloadSaysToCheckTheConnection() {
        let message = KokoroVoiceModel.ModelError.downloadFailed.localizedDescription
        for error in [URLError(.notConnectedToInternet), URLError(.timedOut), URLError(.networkConnectionLost)] {
            #expect(KokoroVoiceModel.isDownloadFailure(error), "\(error.code)")
            #expect(KokoroVoiceModel.failureMessage(for: error) == message)
        }
        #expect(message.contains("internet connection"))
    }

    @Test func otherFailuresKeepTheirOwnWords() {
        let error = KokoroVoiceModel.ModelError.notInstalled
        #expect(!KokoroVoiceModel.isDownloadFailure(error))
        #expect(KokoroVoiceModel.failureMessage(for: error) == error.localizedDescription)
        #expect(!KokoroVoiceModel.isDownloadFailure(CancellationError()))
    }
}
