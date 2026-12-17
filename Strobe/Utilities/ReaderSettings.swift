import Foundation

/// Single source of truth for the reader's UserDefaults-backed settings:
/// key strings, default values, and a snapshot helper for contexts where
/// `@AppStorage` isn't available (e.g. `View` initializers).
///
/// Every `@AppStorage` declaration for these settings must reference
/// ``Keys`` and ``Defaults`` so a key or default can never drift between
/// the settings UI, the reader, and the engine bootstrap.
enum ReaderSettings {

    enum Keys {
        nonisolated static let defaultWPM = "defaultWPM"
        nonisolated static let fontSize = "fontSize"
        nonisolated static let smartTimingEnabled = "smartTimingEnabled"
        nonisolated static let sentencePauseEnabled = "sentencePauseEnabled"
        nonisolated static let smartTimingPercentPerLetter = "smartTimingPercentPerLetter"
        nonisolated static let smartTimingMinimumWordLength = "smartTimingMinimumWordLength"
        nonisolated static let sentencePauseMultiplier = "sentencePauseMultiplier"
        nonisolated static let complexityTimingEnabled = "complexityTimingEnabled"
        /// How much complexity timing speeds up simple words.
        nonisolated static let complexitySpeedUpIntensity = "complexitySpeedUpIntensity"
        /// How much complexity timing slows down complex words.
        nonisolated static let complexitySlowDownIntensity = "complexitySlowDownIntensity"
        nonisolated static let clausePauseMultiplier = "clausePauseMultiplier"
        nonisolated static let dashPauseMultiplier = "dashPauseMultiplier"
        nonisolated static let ellipsisPauseMultiplier = "ellipsisPauseMultiplier"
        nonisolated static let bracketPauseMultiplier = "bracketPauseMultiplier"
        nonisolated static let holdToReadEnabled = "holdToReadEnabled"
        nonisolated static let holdSpeedAdjustEnabled = "holdSpeedAdjustEnabled"
        nonisolated static let trueBlackBackgroundEnabled = "trueBlackBackgroundEnabled"
        nonisolated static let readingHeaderTitleEnabled = "readingHeaderTitleEnabled"
        nonisolated static let readingHeaderChapterEnabled = "readingHeaderChapterEnabled"
        nonisolated static let sentenceBreakEnabled = "sentenceBreakEnabled"
        nonisolated static let sentenceBreakLength = "sentenceBreakLength"
        nonisolated static let contextWordsEnabled = "contextWordsEnabled"
        nonisolated static let contextWordsOpacity = "contextWordsOpacity"
        nonisolated static let enclosingMarksEnabled = "enclosingMarksEnabled"
        nonisolated static let enclosingMarksSize = "enclosingMarksSize"
        nonisolated static let enclosingMarksOpacity = "enclosingMarksOpacity"
        nonisolated static let wordPopEnabled = "wordPopEnabled"
        /// The guide line's opacity, from 0 (hidden) to 1; see `GuideLine`.
        nonisolated static let guideLineOpacity = "guideLineOpacity"
        /// The guide line's thickness in points.
        nonisolated static let guideLineWidth = "guideLineWidth"
        nonisolated static let keepScreenAwakeEnabled = "keepScreenAwakeEnabled"
        nonisolated static let speedRampEnabled = "speedRampEnabled"
        /// The share of the speed a reading session starts at; see `SpeedRamp`.
        nonisolated static let speedRampStart = "speedRampStart"
        /// The minutes of playing until words run at the speed.
        nonisolated static let speedRampMinutes = "speedRampMinutes"
        nonisolated static let readAloudEnabled = "readAloudEnabled"
        nonisolated static let readAloudVoice = "readAloudVoice"
        nonisolated static let iCloudSyncEnabled = "iCloudSyncEnabled"

        // App-level flags (not reader settings, but registered here so key
        // strings never drift between files).
        nonisolated static let hasSeenTutorial = "hasSeenTutorial"
        nonisolated static let didCompactLegacyWordStorage = "didCompactLegacyWordStorage"
        /// Set when sync turned itself off because Strobe's iCloud data was deleted.
        nonisolated static let iCloudSyncStoppedAfterDeletion = "iCloudSyncStoppedAfterDeletion"
        /// Set when sync turned itself off because a different iCloud account
        /// signed in than the one the library synced with.
        nonisolated static let iCloudSyncStoppedForNewAccount = "iCloudSyncStoppedForNewAccount"
        /// A question about sync waiting for an answer: a `SyncPrompt` raw value.
        nonisolated static let iCloudSyncPrompt = "iCloudSyncPrompt"
        /// Likely duplicates the user chose to keep on this device: a
        /// `KeptLikelyDuplicates` raw value.
        nonisolated static let keptLikelyDuplicates = "keptLikelyDuplicates"
        /// The app version up to which What's New has been seen: a
        /// `MARKETING_VERSION` string (``WhatsNew``).
        nonisolated static let lastSeenWhatsNewVersion = "lastSeenWhatsNewVersion"
        /// The App Store storefront StoreKit last told, an ISO 3166-1
        /// alpha-3 country code (``AppStorefront``).
        nonisolated static let appStoreStorefront = "appStoreStorefront"

        /// Complexity timing's one intensity, before it became
        /// ``complexitySpeedUpIntensity`` and ``complexitySlowDownIntensity``.
        /// Read only to move it (``migrate(_:)``).
        nonisolated static let legacyComplexityIntensity = "complexityIntensity"
    }

    enum Defaults {
        nonisolated static let defaultWPM = 300
        nonisolated static let fontSize = 40
        nonisolated static let smartTimingEnabled = false
        nonisolated static let sentencePauseEnabled = false
        nonisolated static let smartTimingPercentPerLetter = 4.0
        nonisolated static let smartTimingMinimumWordLength = 1
        nonisolated static let sentencePauseMultiplier = 1.5
        nonisolated static let complexityTimingEnabled = false
        nonisolated static let complexitySpeedUpIntensity = 0.5
        nonisolated static let complexitySlowDownIntensity = 0.5
        nonisolated static let clausePauseMultiplier = 1.3
        nonisolated static let dashPauseMultiplier = 1.4
        nonisolated static let ellipsisPauseMultiplier = 1.5
        nonisolated static let bracketPauseMultiplier = 1.2
        nonisolated static let holdToReadEnabled = true
        nonisolated static let holdSpeedAdjustEnabled = true
        nonisolated static let trueBlackBackgroundEnabled = true
        nonisolated static let readingHeaderTitleEnabled = false
        nonisolated static let readingHeaderChapterEnabled = false
        nonisolated static let sentenceBreakEnabled = false
        nonisolated static let sentenceBreakLength = 1.0
        nonisolated static let contextWordsEnabled = false
        /// A level from 0 to 1 for while words play. This one is the tone's
        /// dim text, barely visible; see `ContextWords.opacity(isPlaying:level:tone:)`.
        nonisolated static let contextWordsOpacity = 0.0
        nonisolated static let enclosingMarksEnabled = false
        /// A multiple of the marks' standard size; see `EnclosingMarksLayout.sizeRange`.
        nonisolated static let enclosingMarksSize = 1.0
        /// A level from 0 to 1. This one is the tone's faded text; see
        /// `ReaderTextTone.opacity(level:)`.
        nonisolated static let enclosingMarksOpacity = ReaderTextTone.fadedLevel
        nonisolated static let wordPopEnabled = false
        nonisolated static let guideLineOpacity = 0.12
        nonisolated static let guideLineWidth = 1.5
        nonisolated static let keepScreenAwakeEnabled = true
        nonisolated static let speedRampEnabled = false
        nonisolated static let speedRampStart = 0.8
        nonisolated static let speedRampMinutes = 3.0
        nonisolated static let readAloudEnabled = false
        /// A Kokoro voice name: ``KokoroVoices/defaultVoice``. A stored
        /// name the catalog doesn't offer, such as a voice identifier from
        /// before, reads as this one (``KokoroVoices/chosen(_:)``).
        nonisolated static let readAloudVoice = "af_heart"
        /// Off, so nothing syncs without a stored yes. Launch stores the
        /// real starting choice once: on for a fresh install, off and asked
        /// for anyone who used Strobe before (`SyncConsent.storeLaunchChoice`).
        nonisolated static let iCloudSyncEnabled = false
    }

    /// Shared words-per-minute domain: the reader slider, the settings slider,
    /// and the hold-to-read speed mapping all read these so the range and step
    /// can never drift between call sites.
    nonisolated static let wpmRange: ClosedRange<Double> = 100...1000
    nonisolated static let wpmStep: Double = 10
    /// The speeds reading aloud allows. Speech much past 450 wpm stops
    /// being comfortable to follow, so reading aloud caps the speed there.
    nonisolated static let readAloudWPMRange: ClosedRange<Double> = 100...450

    /// The engine-relevant timing settings, read directly from UserDefaults.
    /// Nonisolated so words can be timed off the main actor (see
    /// ``ReadingPace``), and hashable and codable so it can key a cache.
    nonisolated struct TimingSnapshot: Hashable, Codable, Sendable {
        let smartTimingEnabled: Bool
        let sentencePauseEnabled: Bool
        let smartTimingPercentPerLetter: Double
        let smartTimingMinimumWordLength: Int
        let sentencePauseMultiplier: Double
        let complexityTimingEnabled: Bool
        let complexitySpeedUpIntensity: Double
        let complexitySlowDownIntensity: Double
        let punctuationPauses: PunctuationPauses
        let sentenceBreakEnabled: Bool
        let sentenceBreakLength: Double
    }

    /// Reads the current timing settings for constructing an ``RSVPEngine``
    /// or estimating reading time.
    nonisolated static func timingSnapshot(from defaults: UserDefaults = .standard) -> TimingSnapshot {
        TimingSnapshot(
            smartTimingEnabled: defaults.object(forKey: Keys.smartTimingEnabled) as? Bool
                ?? Defaults.smartTimingEnabled,
            sentencePauseEnabled: defaults.object(forKey: Keys.sentencePauseEnabled) as? Bool
                ?? Defaults.sentencePauseEnabled,
            smartTimingPercentPerLetter: defaults.object(forKey: Keys.smartTimingPercentPerLetter) as? Double
                ?? Defaults.smartTimingPercentPerLetter,
            smartTimingMinimumWordLength: defaults.object(forKey: Keys.smartTimingMinimumWordLength) as? Int
                ?? Defaults.smartTimingMinimumWordLength,
            sentencePauseMultiplier: defaults.object(forKey: Keys.sentencePauseMultiplier) as? Double
                ?? Defaults.sentencePauseMultiplier,
            complexityTimingEnabled: defaults.object(forKey: Keys.complexityTimingEnabled) as? Bool
                ?? Defaults.complexityTimingEnabled,
            complexitySpeedUpIntensity: defaults.object(forKey: Keys.complexitySpeedUpIntensity) as? Double
                ?? Defaults.complexitySpeedUpIntensity,
            complexitySlowDownIntensity: defaults.object(forKey: Keys.complexitySlowDownIntensity) as? Double
                ?? Defaults.complexitySlowDownIntensity,
            punctuationPauses: PunctuationPauses(
                clause: defaults.object(forKey: Keys.clausePauseMultiplier) as? Double
                    ?? Defaults.clausePauseMultiplier,
                dash: defaults.object(forKey: Keys.dashPauseMultiplier) as? Double
                    ?? Defaults.dashPauseMultiplier,
                ellipsis: defaults.object(forKey: Keys.ellipsisPauseMultiplier) as? Double
                    ?? Defaults.ellipsisPauseMultiplier,
                bracket: defaults.object(forKey: Keys.bracketPauseMultiplier) as? Double
                    ?? Defaults.bracketPauseMultiplier
            ),
            sentenceBreakEnabled: defaults.object(forKey: Keys.sentenceBreakEnabled) as? Bool
                ?? Defaults.sentenceBreakEnabled,
            sentenceBreakLength: defaults.object(forKey: Keys.sentenceBreakLength) as? Double
                ?? Defaults.sentenceBreakLength
        )
    }

    /// Reads the current speed ramp settings for constructing an
    /// ``RSVPEngine``.
    nonisolated static func speedRamp(from defaults: UserDefaults = .standard) -> SpeedRamp {
        SpeedRamp(
            isEnabled: defaults.object(forKey: Keys.speedRampEnabled) as? Bool
                ?? Defaults.speedRampEnabled,
            startFraction: defaults.object(forKey: Keys.speedRampStart) as? Double
                ?? Defaults.speedRampStart,
            duration: (defaults.object(forKey: Keys.speedRampMinutes) as? Double
                ?? Defaults.speedRampMinutes) * 60
        )
    }

    /// Moves settings stored under keys a later version replaced. Runs at
    /// launch, before anything reads them.
    nonisolated static func migrate(_ defaults: UserDefaults = .standard) {
        // Complexity timing's one intensity became one for each direction,
        // and both start where it was.
        if let intensity = defaults.object(forKey: Keys.legacyComplexityIntensity) as? Double {
            for key in [Keys.complexitySpeedUpIntensity, Keys.complexitySlowDownIntensity]
            where defaults.object(forKey: key) == nil {
                defaults.set(intensity, forKey: key)
            }
            defaults.removeObject(forKey: Keys.legacyComplexityIntensity)
        }
    }
}
