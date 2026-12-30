package com.abdeen.strobe.engine

import kotlinx.serialization.Serializable
import kotlin.math.pow

@Serializable
data class Chapter(
    val title: String,
    val wordIndex: Int,
)

enum class DocumentKind(val label: String) {
    EPUB("EPUB"),
    PDF("PDF"),
    DOCX("DOCX"),
    RTF("RTF"),
    HTML("HTML"),
    MARKDOWN("MD"),
    TEXT("TEXT"),
    WEB("WEB");

    companion object {
        fun fromFileName(fileName: String): DocumentKind {
            val lower = fileName.lowercase()
            if (lower.startsWith("http://") || lower.startsWith("https://") || lower.endsWith(".webarchive")) {
                return WEB
            }
            val ext = lower.substringAfterLast('.', "")
            return when (ext) {
                "epub" -> EPUB
                "pdf" -> PDF
                "docx" -> DOCX
                "rtf", "rtfd" -> RTF
                "html", "htm", "xhtml", "xht", "xhtm" -> HTML
                "md", "markdown", "mdown", "mkd", "mkdn", "mdwn" -> MARKDOWN
                else -> TEXT
            }
        }
    }
}

enum class ReadingStatus(val label: String) {
    UNSTARTED("Not started"),
    READING("Reading"),
    FINISHED("Finished");

    companion object {
        fun of(progress: Double, lastReadEpochMs: Long?): ReadingStatus = when {
            progress >= 1.0 -> FINISHED
            lastReadEpochMs != null || progress > 0.0 -> READING
            else -> UNSTARTED
        }
    }
}

object ReadingTime {
    fun minutes(words: Int, wordsPerMinute: Int): Double {
        if (words <= 0) return 0.0
        return words.toDouble() / wordsPerMinute.coerceAtLeast(1).toDouble()
    }

    fun formatted(words: Int, wordsPerMinute: Int): String {
        val totalMinutes = minutes(words, wordsPerMinute)
        return when {
            words <= 0 -> "0 min"
            totalMinutes < 1.0 -> "< 1 min"
            totalMinutes < 60.0 -> "${totalMinutes.toInt().coerceAtLeast(1)} min"
            else -> {
                val hrs = (totalMinutes / 60.0).toInt()
                val mins = (totalMinutes % 60.0).toInt()
                if (mins == 0) "${hrs}h" else "${hrs}h ${mins}m"
            }
        }
    }
}

@Serializable
enum class ReaderFont(val storageKey: String, val displayName: String) {
    FRAUNCES("fraunces", "Fraunces"),
    INTER("inter", "Inter"),
    SPACE_GROTESK("spaceGrotesk", "Space Grotesk"),
    PT_SANS("ptSans", "PT Sans"),
    PT_SERIF("ptSerif", "PT Serif"),
    PT_MONO("ptMono", "PT Mono"),
    JET_BRAINS_MONO("jetBrainsMono", "JetBrains Mono");

    companion object {
        val DEFAULT = FRAUNCES
        fun resolve(raw: String?): ReaderFont =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
enum class ReaderTextTone(
    val storageKey: String,
    val displayName: String,
    val textRgb: Int,
    val fadedTextOpacity: Float,
    val dimTextOpacity: Float,
) {
    BRIGHT("bright", "Bright", 0xFFFFFF, 0.35f, 0.13f),
    SOFT("soft", "Soft", 0xB4B4B4, 0.50f, 0.18f),
    SEPIA("sepia", "Sepia", 0xD6C2A1, 0.45f, 0.17f),
    NIGHT("night", "Night", 0x9C8466, 0.65f, 0.24f);

    fun opacity(level: Double): Float {
        val l = level.coerceIn(0.0, 1.0)
        val mid = FADED_LEVEL
        val result = if (l <= mid) {
            val t = l / mid
            dimTextOpacity * (1.0 - t) + fadedTextOpacity * t
        } else {
            val t = (l - mid) / (1.0 - mid)
            fadedTextOpacity * (1.0 - t) + t
        }
        return result.toFloat()
    }

    companion object {
        const val FADED_LEVEL = 0.5
        val DEFAULT = BRIGHT
        fun resolve(raw: String?): ReaderTextTone =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
enum class ReaderHighlightColor(
    val storageKey: String,
    val displayName: String,
    private val brightRgb: Int,
    private val softRgb: Int,
    private val sepiaRgb: Int,
    private val nightRgb: Int,
) {
    RED("red", "Red", 0xFF453A, 0xC8554D, 0xCC5A45, 0xA8402F),
    ORANGE("orange", "Orange", 0xFF9F0A, 0xBD7221, 0xC1711F, 0x9C5301),
    GREEN("green", "Green", 0x30D158, 0x3B944B, 0x3E984E, 0x247A36),
    TEAL("teal", "Teal", 0x40C8E0, 0x22909E, 0x2793A1, 0x027582),
    BLUE("blue", "Blue", 0x409CFF, 0x4B82C0, 0x4E85C4, 0x3669A2),
    PURPLE("purple", "Purple", 0xBF5AF2, 0x9D60BF, 0xA163C3, 0x824AA0),
    PINK("pink", "Pink", 0xFF6AC1, 0xB75A8E, 0xBB5D92, 0x994474);

    fun rgb(on: ReaderTextTone): Int = when (on) {
        ReaderTextTone.BRIGHT -> brightRgb
        ReaderTextTone.SOFT -> softRgb
        ReaderTextTone.SEPIA -> sepiaRgb
        ReaderTextTone.NIGHT -> nightRgb
    }

    fun prefersDarkText(on: ReaderTextTone): Boolean = relativeLuminance(rgb(on)) > 0.3

    companion object {
        val DEFAULT = RED
        fun resolve(raw: String?): ReaderHighlightColor =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT

        private fun relativeLuminance(rgb: Int): Double {
            fun linear(ch: Int): Double {
                val v = (ch and 0xFF) / 255.0
                return if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)
            }
            return 0.2126 * linear(rgb ushr 16) + 0.7152 * linear(rgb ushr 8) + 0.0722 * linear(rgb)
        }
    }
}

@Serializable
enum class GuideLineStyle(val storageKey: String, val displayName: String) {
    TICKS("ticks", "Ticks"),
    LINE("line", "Line");

    companion object {
        val DEFAULT = TICKS
        fun resolve(raw: String?): GuideLineStyle =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
enum class ContextWordsSides(val storageKey: String, val displayName: String) {
    BOTH("both", "Both"),
    PREVIOUS("previous", "Previous"),
    NEXT("next", "Next");

    companion object {
        val DEFAULT = BOTH
        fun resolve(raw: String?): ContextWordsSides =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
enum class TextCleaningLevel(val storageKey: String, val displayName: String) {
    NONE("none", "Off"),
    LIGHT("light", "Light"),
    STANDARD("standard", "Standard"),
    AGGRESSIVE("aggressive", "Aggressive");

    companion object {
        val DEFAULT = STANDARD
        fun resolve(raw: String?): TextCleaningLevel =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
enum class TtsEngineKind(val storageKey: String, val displayName: String) {
    NEUTTS_MINI_1("neutts_mini_1", "NeuTTS Mini 1"),
    KOKORO_82M("kokoro_82m", "Kokoro-82M");

    companion object {
        // The one every build can run: NeuTTS needs a native library built separately.
        val DEFAULT = KOKORO_82M
        fun resolve(raw: String?): TtsEngineKind =
            entries.firstOrNull { it.storageKey == raw } ?: DEFAULT
    }
}

@Serializable
data class TimingSnapshot(
    val smartTimingEnabled: Boolean = false,
    val sentencePauseEnabled: Boolean = false,
    val smartTimingPercentPerLetter: Double = 4.0,
    val smartTimingMinimumWordLength: Int = 1,
    val sentencePauseMultiplier: Double = 1.5,
    val complexityTimingEnabled: Boolean = false,
    val complexitySpeedUpIntensity: Double = 0.5,
    val complexitySlowDownIntensity: Double = 0.5,
    val punctuationPauses: PunctuationPauses = PunctuationPauses(),
    val sentenceBreakEnabled: Boolean = false,
    val sentenceBreakLength: Double = 1.0,
)

object ReaderLimits {
    const val MIN_WPM = 100
    const val MAX_WPM = 1000
    const val WPM_STEP = 10
    const val READ_ALOUD_MAX_WPM = 450
    const val MIN_FONT_SIZE_SP = 24
    const val MAX_FONT_SIZE_SP = 72
    const val DEFAULT_WPM = 300
    const val DEFAULT_FONT_SIZE_SP = 40
    const val GUIDE_LINE_HEIGHT_RATIO = 1.6f
}

object ContextWords {
    data class Neighbors(val previous: String?, val next: String?)

    fun neighbors(at: Int, inWords: List<String>, sides: ContextWordsSides): Neighbors = Neighbors(
        previous = if (sides == ContextWordsSides.BOTH || sides == ContextWordsSides.PREVIOUS) {
            inWords.getOrNull(at - 1)
        } else null,
        next = if (sides == ContextWordsSides.BOTH || sides == ContextWordsSides.NEXT) {
            inWords.getOrNull(at + 1)
        } else null,
    )

    fun opacity(isPlaying: Boolean, level: Double, tone: ReaderTextTone): Float {
        val playingOpacity = tone.opacity(level)
        return if (isPlaying) playingOpacity else maxOf(playingOpacity, tone.fadedTextOpacity)
    }
}
