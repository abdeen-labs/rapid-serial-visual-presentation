package com.abdeen.strobe.data

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.doublePreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.stringSetPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.abdeen.strobe.engine.ContextWordsSides
import com.abdeen.strobe.engine.GuideLineStyle
import com.abdeen.strobe.engine.PunctuationPauses
import com.abdeen.strobe.engine.ReaderFont
import com.abdeen.strobe.engine.ReaderHighlightColor
import com.abdeen.strobe.engine.ReaderLimits
import com.abdeen.strobe.engine.ReaderTextTone
import com.abdeen.strobe.engine.SpeedRamp
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.TimingSnapshot
import com.abdeen.strobe.engine.TtsEngineKind
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map

private val Context.strobeSettingsDataStore by preferencesDataStore(name = "strobe_settings")

data class ReaderPreferences(
    val defaultWpm: Int = ReaderLimits.DEFAULT_WPM,
    val fontSizeSp: Int = ReaderLimits.DEFAULT_FONT_SIZE_SP,
    val readerFont: ReaderFont = ReaderFont.DEFAULT,
    val readerTextTone: ReaderTextTone = ReaderTextTone.DEFAULT,
    val readerHighlightColor: ReaderHighlightColor = ReaderHighlightColor.DEFAULT,
    val trueBlackBackground: Boolean = true,
    val readingHeaderTitle: Boolean = false,
    val readingHeaderChapter: Boolean = false,
    val holdToRead: Boolean = true,
    val holdSpeedAdjust: Boolean = true,
    val keepScreenAwake: Boolean = true,
    val wordPopEnabled: Boolean = false,
    val contextWordsEnabled: Boolean = false,
    val contextWordsSides: ContextWordsSides = ContextWordsSides.DEFAULT,
    val contextWordsOpacity: Double = 0.0,
    val enclosingMarksEnabled: Boolean = false,
    val enclosingMarksSize: Double = 1.0,
    val enclosingMarksOpacity: Double = ReaderTextTone.FADED_LEVEL,
    val guideLineStyle: GuideLineStyle = GuideLineStyle.DEFAULT,
    val guideLineOpacity: Double = 0.12,
    val guideLineWidthDp: Double = 1.5,
    val textCleaningLevel: TextCleaningLevel = TextCleaningLevel.DEFAULT,
    val timing: TimingSnapshot = TimingSnapshot(),
    val speedRamp: SpeedRamp = SpeedRamp(),
    // Read Aloud (UI-selectable: NeuTTS Mini 1 vs Kokoro-82M)
    val readAloudEnabled: Boolean = false,
    val ttsEngine: TtsEngineKind = TtsEngineKind.DEFAULT,
    val neuTtsVoiceId: String = "arthur",
    val kokoroVoiceId: String = "af_heart",
    // Hugging Face token is user-supplied only and never embedded in the app.
    val huggingFaceToken: String = "",
    // KOReader Sync
    val koReaderSyncEnabled: Boolean = false,
    val koReaderServerUrl: String = "https://kosync.koreader.rocks",
    val koReaderUsername: String = "",
    val koReaderPasswordMd5: String = "",
    // App flags
    val hasSeenTutorial: Boolean = false,
    val keptLikelyDuplicatePairs: Set<String> = emptySet(),
)

class SettingsRepository(
    private val context: Context,
    /** What reads aloud until the reader chooses, which depends on what the build carries. */
    private val defaultTtsEngine: TtsEngineKind = TtsEngineKind.DEFAULT,
    private val defaultNeuTtsVoiceId: String = "arthur",
) {
    private object Keys {
        val defaultWpm = intPreferencesKey("defaultWPM")
        val fontSize = intPreferencesKey("fontSize")
        val readerFont = stringPreferencesKey("readerFontSelection")
        val readerTextTone = stringPreferencesKey("readerTextTone")
        val readerHighlightColor = stringPreferencesKey("readerHighlightColor")
        val trueBlack = booleanPreferencesKey("trueBlackBackgroundEnabled")
        val headerTitle = booleanPreferencesKey("readingHeaderTitleEnabled")
        val headerChapter = booleanPreferencesKey("readingHeaderChapterEnabled")
        val holdToRead = booleanPreferencesKey("holdToReadEnabled")
        val holdSpeedAdjust = booleanPreferencesKey("holdSpeedAdjustEnabled")
        val keepScreenAwake = booleanPreferencesKey("keepScreenAwakeEnabled")
        val wordPop = booleanPreferencesKey("wordPopEnabled")
        val contextWords = booleanPreferencesKey("contextWordsEnabled")
        val contextWordsSides = stringPreferencesKey("contextWordsSides")
        val contextWordsOpacity = doublePreferencesKey("contextWordsOpacity")
        val enclosingMarks = booleanPreferencesKey("enclosingMarksEnabled")
        val enclosingMarksSize = doublePreferencesKey("enclosingMarksSize")
        val enclosingMarksOpacity = doublePreferencesKey("enclosingMarksOpacity")
        val guideLineStyle = stringPreferencesKey("guideLineStyle")
        val guideLineOpacity = doublePreferencesKey("guideLineOpacity")
        val guideLineWidth = doublePreferencesKey("guideLineWidth")
        val textCleaningLevel = stringPreferencesKey("textCleaningLevel")
        val smartTiming = booleanPreferencesKey("smartTimingEnabled")
        val sentencePause = booleanPreferencesKey("sentencePauseEnabled")
        val smartPct = doublePreferencesKey("smartTimingPercentPerLetter")
        val smartMinLen = intPreferencesKey("smartTimingMinimumWordLength")
        val sentencePauseMult = doublePreferencesKey("sentencePauseMultiplier")
        val complexityTiming = booleanPreferencesKey("complexityTimingEnabled")
        val complexitySpeedUp = doublePreferencesKey("complexitySpeedUpIntensity")
        val complexitySlowDown = doublePreferencesKey("complexitySlowDownIntensity")
        val clauseMult = doublePreferencesKey("clausePauseMultiplier")
        val dashMult = doublePreferencesKey("dashPauseMultiplier")
        val ellipsisMult = doublePreferencesKey("ellipsisPauseMultiplier")
        val bracketMult = doublePreferencesKey("bracketPauseMultiplier")
        val sentenceBreak = booleanPreferencesKey("sentenceBreakEnabled")
        val sentenceBreakLen = doublePreferencesKey("sentenceBreakLength")
        val speedRamp = booleanPreferencesKey("speedRampEnabled")
        val speedRampStart = doublePreferencesKey("speedRampStart")
        val speedRampMinutes = doublePreferencesKey("speedRampMinutes")
        val readAloudEnabled = booleanPreferencesKey("readAloudEnabled")
        val ttsEngine = stringPreferencesKey("ttsEngine")
        val neuTtsVoice = stringPreferencesKey("neuTtsVoice")
        val kokoroVoice = stringPreferencesKey("readAloudVoice")
        val hfToken = stringPreferencesKey("huggingFaceToken")
        val koSyncEnabled = booleanPreferencesKey("koReaderSyncEnabled")
        val koSyncUrl = stringPreferencesKey("koReaderServerUrl")
        val koSyncUser = stringPreferencesKey("koReaderUsername")
        val koSyncPassMd5 = stringPreferencesKey("koReaderPasswordMd5")
        val hasSeenTutorial = booleanPreferencesKey("hasSeenTutorial")
        val keptDuplicates = stringSetPreferencesKey("keptLikelyDuplicates")
    }

    val preferences: Flow<ReaderPreferences> = context.strobeSettingsDataStore.data.map { p ->
        ReaderPreferences(
            defaultWpm = p[Keys.defaultWpm] ?: ReaderLimits.DEFAULT_WPM,
            fontSizeSp = p[Keys.fontSize] ?: ReaderLimits.DEFAULT_FONT_SIZE_SP,
            readerFont = ReaderFont.resolve(p[Keys.readerFont]),
            readerTextTone = ReaderTextTone.resolve(p[Keys.readerTextTone]),
            readerHighlightColor = ReaderHighlightColor.resolve(p[Keys.readerHighlightColor]),
            trueBlackBackground = p[Keys.trueBlack] ?: true,
            readingHeaderTitle = p[Keys.headerTitle] ?: false,
            readingHeaderChapter = p[Keys.headerChapter] ?: false,
            holdToRead = p[Keys.holdToRead] ?: true,
            holdSpeedAdjust = p[Keys.holdSpeedAdjust] ?: true,
            keepScreenAwake = p[Keys.keepScreenAwake] ?: true,
            wordPopEnabled = p[Keys.wordPop] ?: false,
            contextWordsEnabled = p[Keys.contextWords] ?: false,
            contextWordsSides = ContextWordsSides.resolve(p[Keys.contextWordsSides]),
            contextWordsOpacity = p[Keys.contextWordsOpacity] ?: 0.0,
            enclosingMarksEnabled = p[Keys.enclosingMarks] ?: false,
            enclosingMarksSize = p[Keys.enclosingMarksSize] ?: 1.0,
            enclosingMarksOpacity = p[Keys.enclosingMarksOpacity] ?: ReaderTextTone.FADED_LEVEL,
            guideLineStyle = GuideLineStyle.resolve(p[Keys.guideLineStyle]),
            guideLineOpacity = p[Keys.guideLineOpacity] ?: 0.12,
            guideLineWidthDp = p[Keys.guideLineWidth] ?: 1.5,
            textCleaningLevel = TextCleaningLevel.resolve(p[Keys.textCleaningLevel]),
            timing = TimingSnapshot(
                smartTimingEnabled = p[Keys.smartTiming] ?: false,
                sentencePauseEnabled = p[Keys.sentencePause] ?: false,
                smartTimingPercentPerLetter = p[Keys.smartPct] ?: 4.0,
                smartTimingMinimumWordLength = p[Keys.smartMinLen] ?: 1,
                sentencePauseMultiplier = p[Keys.sentencePauseMult] ?: 1.5,
                complexityTimingEnabled = p[Keys.complexityTiming] ?: false,
                complexitySpeedUpIntensity = p[Keys.complexitySpeedUp] ?: 0.5,
                complexitySlowDownIntensity = p[Keys.complexitySlowDown] ?: 0.5,
                punctuationPauses = PunctuationPauses(
                    clause = p[Keys.clauseMult] ?: 1.3,
                    dash = p[Keys.dashMult] ?: 1.4,
                    ellipsis = p[Keys.ellipsisMult] ?: 1.5,
                    bracket = p[Keys.bracketMult] ?: 1.2,
                ),
                sentenceBreakEnabled = p[Keys.sentenceBreak] ?: false,
                sentenceBreakLength = p[Keys.sentenceBreakLen] ?: 1.0,
            ),
            speedRamp = SpeedRamp(
                isEnabled = p[Keys.speedRamp] ?: false,
                startFraction = p[Keys.speedRampStart] ?: 0.8,
                durationSeconds = (p[Keys.speedRampMinutes] ?: 3.0) * 60.0,
            ),
            readAloudEnabled = p[Keys.readAloudEnabled] ?: false,
            ttsEngine = p[Keys.ttsEngine]?.let(TtsEngineKind::resolve) ?: defaultTtsEngine,
            neuTtsVoiceId = p[Keys.neuTtsVoice] ?: defaultNeuTtsVoiceId,
            kokoroVoiceId = p[Keys.kokoroVoice] ?: "af_heart",
            huggingFaceToken = p[Keys.hfToken] ?: "",
            koReaderSyncEnabled = p[Keys.koSyncEnabled] ?: false,
            koReaderServerUrl = p[Keys.koSyncUrl] ?: "https://kosync.koreader.rocks",
            koReaderUsername = p[Keys.koSyncUser] ?: "",
            koReaderPasswordMd5 = p[Keys.koSyncPassMd5] ?: "",
            hasSeenTutorial = p[Keys.hasSeenTutorial] ?: false,
            keptLikelyDuplicatePairs = p[Keys.keptDuplicates] ?: emptySet(),
        )
    }

    suspend fun update(transform: (ReaderPreferences) -> ReaderPreferences) {
        context.strobeSettingsDataStore.edit { p ->
            val current = ReaderPreferences(
                defaultWpm = p[Keys.defaultWpm] ?: ReaderLimits.DEFAULT_WPM,
                fontSizeSp = p[Keys.fontSize] ?: ReaderLimits.DEFAULT_FONT_SIZE_SP,
                readerFont = ReaderFont.resolve(p[Keys.readerFont]),
                readerTextTone = ReaderTextTone.resolve(p[Keys.readerTextTone]),
                readerHighlightColor = ReaderHighlightColor.resolve(p[Keys.readerHighlightColor]),
                trueBlackBackground = p[Keys.trueBlack] ?: true,
                readingHeaderTitle = p[Keys.headerTitle] ?: false,
                readingHeaderChapter = p[Keys.headerChapter] ?: false,
                holdToRead = p[Keys.holdToRead] ?: true,
                holdSpeedAdjust = p[Keys.holdSpeedAdjust] ?: true,
                keepScreenAwake = p[Keys.keepScreenAwake] ?: true,
                wordPopEnabled = p[Keys.wordPop] ?: false,
                contextWordsEnabled = p[Keys.contextWords] ?: false,
                contextWordsSides = ContextWordsSides.resolve(p[Keys.contextWordsSides]),
                contextWordsOpacity = p[Keys.contextWordsOpacity] ?: 0.0,
                enclosingMarksEnabled = p[Keys.enclosingMarks] ?: false,
                enclosingMarksSize = p[Keys.enclosingMarksSize] ?: 1.0,
                enclosingMarksOpacity = p[Keys.enclosingMarksOpacity] ?: ReaderTextTone.FADED_LEVEL,
                guideLineStyle = GuideLineStyle.resolve(p[Keys.guideLineStyle]),
                guideLineOpacity = p[Keys.guideLineOpacity] ?: 0.12,
                guideLineWidthDp = p[Keys.guideLineWidth] ?: 1.5,
                textCleaningLevel = TextCleaningLevel.resolve(p[Keys.textCleaningLevel]),
                timing = TimingSnapshot(
                    smartTimingEnabled = p[Keys.smartTiming] ?: false,
                    sentencePauseEnabled = p[Keys.sentencePause] ?: false,
                    smartTimingPercentPerLetter = p[Keys.smartPct] ?: 4.0,
                    smartTimingMinimumWordLength = p[Keys.smartMinLen] ?: 1,
                    sentencePauseMultiplier = p[Keys.sentencePauseMult] ?: 1.5,
                    complexityTimingEnabled = p[Keys.complexityTiming] ?: false,
                    complexitySpeedUpIntensity = p[Keys.complexitySpeedUp] ?: 0.5,
                    complexitySlowDownIntensity = p[Keys.complexitySlowDown] ?: 0.5,
                    punctuationPauses = PunctuationPauses(
                        clause = p[Keys.clauseMult] ?: 1.3,
                        dash = p[Keys.dashMult] ?: 1.4,
                        ellipsis = p[Keys.ellipsisMult] ?: 1.5,
                        bracket = p[Keys.bracketMult] ?: 1.2,
                    ),
                    sentenceBreakEnabled = p[Keys.sentenceBreak] ?: false,
                    sentenceBreakLength = p[Keys.sentenceBreakLen] ?: 1.0,
                ),
                speedRamp = SpeedRamp(
                    isEnabled = p[Keys.speedRamp] ?: false,
                    startFraction = p[Keys.speedRampStart] ?: 0.8,
                    durationSeconds = (p[Keys.speedRampMinutes] ?: 3.0) * 60.0,
                ),
                readAloudEnabled = p[Keys.readAloudEnabled] ?: false,
                ttsEngine = p[Keys.ttsEngine]?.let(TtsEngineKind::resolve) ?: defaultTtsEngine,
                neuTtsVoiceId = p[Keys.neuTtsVoice] ?: defaultNeuTtsVoiceId,
                kokoroVoiceId = p[Keys.kokoroVoice] ?: "af_heart",
                huggingFaceToken = p[Keys.hfToken] ?: "",
                koReaderSyncEnabled = p[Keys.koSyncEnabled] ?: false,
                koReaderServerUrl = p[Keys.koSyncUrl] ?: "https://kosync.koreader.rocks",
                koReaderUsername = p[Keys.koSyncUser] ?: "",
                koReaderPasswordMd5 = p[Keys.koSyncPassMd5] ?: "",
                hasSeenTutorial = p[Keys.hasSeenTutorial] ?: false,
                keptLikelyDuplicatePairs = p[Keys.keptDuplicates] ?: emptySet(),
            )
            val next = transform(current)
            p[Keys.defaultWpm] = next.defaultWpm.coerceIn(ReaderLimits.MIN_WPM, ReaderLimits.MAX_WPM)
            p[Keys.fontSize] = next.fontSizeSp.coerceIn(ReaderLimits.MIN_FONT_SIZE_SP, ReaderLimits.MAX_FONT_SIZE_SP)
            p[Keys.readerFont] = next.readerFont.storageKey
            p[Keys.readerTextTone] = next.readerTextTone.storageKey
            p[Keys.readerHighlightColor] = next.readerHighlightColor.storageKey
            p[Keys.trueBlack] = next.trueBlackBackground
            p[Keys.headerTitle] = next.readingHeaderTitle
            p[Keys.headerChapter] = next.readingHeaderChapter
            p[Keys.holdToRead] = next.holdToRead
            p[Keys.holdSpeedAdjust] = next.holdSpeedAdjust
            p[Keys.keepScreenAwake] = next.keepScreenAwake
            p[Keys.wordPop] = next.wordPopEnabled
            p[Keys.contextWords] = next.contextWordsEnabled
            p[Keys.contextWordsSides] = next.contextWordsSides.storageKey
            p[Keys.contextWordsOpacity] = next.contextWordsOpacity.coerceIn(0.0, 1.0)
            p[Keys.enclosingMarks] = next.enclosingMarksEnabled
            p[Keys.enclosingMarksSize] = next.enclosingMarksSize.coerceIn(0.5, 2.0)
            p[Keys.enclosingMarksOpacity] = next.enclosingMarksOpacity.coerceIn(0.0, 1.0)
            p[Keys.guideLineStyle] = next.guideLineStyle.storageKey
            p[Keys.guideLineOpacity] = next.guideLineOpacity.coerceIn(0.0, 1.0)
            p[Keys.guideLineWidth] = next.guideLineWidthDp.coerceIn(0.5, 6.0)
            p[Keys.textCleaningLevel] = next.textCleaningLevel.storageKey
            p[Keys.smartTiming] = next.timing.smartTimingEnabled
            p[Keys.sentencePause] = next.timing.sentencePauseEnabled
            p[Keys.smartPct] = next.timing.smartTimingPercentPerLetter
            p[Keys.smartMinLen] = next.timing.smartTimingMinimumWordLength
            p[Keys.sentencePauseMult] = next.timing.sentencePauseMultiplier
            p[Keys.complexityTiming] = next.timing.complexityTimingEnabled
            p[Keys.complexitySpeedUp] = next.timing.complexitySpeedUpIntensity
            p[Keys.complexitySlowDown] = next.timing.complexitySlowDownIntensity
            p[Keys.clauseMult] = next.timing.punctuationPauses.clause
            p[Keys.dashMult] = next.timing.punctuationPauses.dash
            p[Keys.ellipsisMult] = next.timing.punctuationPauses.ellipsis
            p[Keys.bracketMult] = next.timing.punctuationPauses.bracket
            p[Keys.sentenceBreak] = next.timing.sentenceBreakEnabled
            p[Keys.sentenceBreakLen] = next.timing.sentenceBreakLength
            p[Keys.speedRamp] = next.speedRamp.isEnabled
            p[Keys.speedRampStart] = next.speedRamp.startFraction
            p[Keys.speedRampMinutes] = next.speedRamp.durationSeconds / 60.0
            p[Keys.readAloudEnabled] = next.readAloudEnabled
            p[Keys.ttsEngine] = next.ttsEngine.storageKey
            p[Keys.neuTtsVoice] = next.neuTtsVoiceId
            p[Keys.kokoroVoice] = next.kokoroVoiceId
            p[Keys.hfToken] = next.huggingFaceToken
            p[Keys.koSyncEnabled] = next.koReaderSyncEnabled
            p[Keys.koSyncUrl] = next.koReaderServerUrl
            p[Keys.koSyncUser] = next.koReaderUsername
            p[Keys.koSyncPassMd5] = next.koReaderPasswordMd5
            p[Keys.hasSeenTutorial] = next.hasSeenTutorial
            p[Keys.keptDuplicates] = next.keptLikelyDuplicatePairs
        }
    }
}
