package com.abdeen.strobe.speech

import java.io.File
import java.text.Normalizer

class NeuTtsNativeResult(
    val pcm: FloatArray,
    val sampleRate: Int,
    val sourceByteBegins: IntArray,
    val sourceByteEnds: IntArray,
    val startSeconds: DoubleArray,
    val endSeconds: DoubleArray,
)

/**
 * JNI wrapper over neuphonic/neutts C API (`neutts.h`).
 * Active when `core-speech/libs/neutts.aar` is built with `runtime/scripts/build_android.sh`
 * and `-Pstrobe.enableNeuTtsNative=true`.
 */
object NeuTtsNativeBridge {
    val isAvailable: Boolean = if (BuildConfig.HAS_NEUTTS_NATIVE) {
        runCatching {
            System.loadLibrary("neutts")
            System.loadLibrary("strobe_neutts")
            true
        }.getOrDefault(false)
    } else false

    external fun nativeOpenModel(backbonePath: String, decoderPath: String, dataDir: String, nThreads: Int): Long
    external fun nativeCloseModel(handle: Long)
    external fun nativeOpenVoice(modelHandle: Long, voicePath: String, transcript: String, language: String): Long
    external fun nativeCloseVoice(handle: Long)
    external fun nativeSynthesize(modelHandle: Long, voiceHandle: Long, text: String, language: String): NeuTtsNativeResult?
}

class NeuTtsMiniSynthesizer(
    private val modelDir: File,
    private val dataDir: File,
    private val nThreads: Int = Runtime.getRuntime().availableProcessors().coerceIn(2, 4),
) : SpeechSynthesizer {
    override val sampleRate: Int = 24_000

    private var modelHandle: Long = 0L
    private var activeVoiceId: String? = null
    private var voiceHandle: Long = 0L
    @Volatile private var isEnglish = false

    private fun ensureModel(): Long {
        check(NeuTtsNativeBridge.isAvailable) {
            "NeuTTS Mini 1 native library (neutts.aar) is not bundled in this build."
        }
        if (modelHandle == 0L) {
            val backbone = File(modelDir, TtsModelManager.NEUTTS_BACKBONE)
            val decoder = File(modelDir, TtsModelManager.NEUTTS_DECODER)
            check(backbone.exists() && decoder.exists()) { "NeuTTS Mini 1 model files are missing." }
            modelHandle = NeuTtsNativeBridge.nativeOpenModel(
                backbone.absolutePath,
                decoder.absolutePath,
                dataDir.absolutePath,
                nThreads,
            )
        }
        return modelHandle
    }

    private fun ensureVoice(voice: SpeechVoice, language: String): Long {
        val m = ensureModel()
        if (voiceHandle != 0L && activeVoiceId == voice.id) return voiceHandle
        if (voiceHandle != 0L) {
            NeuTtsNativeBridge.nativeCloseVoice(voiceHandle)
            voiceHandle = 0L
        }
        val voiceFile = File(modelDir, "voices/${voice.id}.mtv")
        check(voiceFile.exists()) { "NeuTTS voice file '${voice.id}.mtv' is not downloaded yet." }
        voiceHandle = NeuTtsNativeBridge.nativeOpenVoice(m, voiceFile.absolutePath, voice.transcript, language)
        activeVoiceId = voice.id
        return voiceHandle
    }

    override fun prepare(words: List<String>, language: String) {
        isEnglish = language.startsWith("en")
    }

    override fun spoken(word: String, next: String?): String = if (isEnglish) spokenEnglish(word) else word

    @Synchronized
    override fun synthesize(chunk: SpeechChunk, voice: SpeechVoice, language: String, wpm: Int): SynthesizedChunk {
        // The engine refuses a text with nothing to say
        if (chunk.script.text.none { it.isLetterOrDigit() }) return silentChunk(chunk.script.wordSpans, wpm, sampleRate)
        val m = ensureModel()
        val lang = if (SpeechCatalog.supportsLanguage(voice.engine, language)) language else voice.language
        val v = ensureVoice(voice, lang)
        val res = NeuTtsNativeBridge.nativeSynthesize(m, v, chunk.script.text, lang)
            ?: error("NeuTTS synthesis returned null")

        // Map NeuTTS exact UTF-8 byte spans back to Strobe word indices.
        val timings = ArrayList<WordTimingEvent>(chunk.script.wordSpans.size)
        val firstStartForWord = HashMap<Int, Double>()
        val lastEndForWord = HashMap<Int, Double>()
        for (k in res.sourceByteBegins.indices) {
            val b = res.sourceByteBegins[k]
            val e = res.sourceByteEnds[k]
            val s = res.startSeconds[k]
            val en = res.endSeconds[k]
            for (span in chunk.script.wordSpans) {
                if (b < span.utf8End && e > span.utf8Start) {
                    firstStartForWord[span.wordIndex] = minOf(firstStartForWord[span.wordIndex] ?: s, s)
                    lastEndForWord[span.wordIndex] = maxOf(lastEndForWord[span.wordIndex] ?: en, en)
                }
            }
        }
        val totalDuration = res.pcm.size.toDouble() / res.sampleRate.toDouble()
        for (span in chunk.script.wordSpans) {
            val s = firstStartForWord[span.wordIndex]
            val e = lastEndForWord[span.wordIndex]
            if (s != null && e != null) {
                timings.add(WordTimingEvent(span.wordIndex, s, maxOf(e, s + 0.02)))
            }
        }
        if (timings.isEmpty()) {
            return SynthesizedChunk(
                res.pcm,
                res.sampleRate,
                proportionalTimings(chunk.script.wordSpans, totalDuration),
                exactTimings = false,
                nativeWpm = NATIVE_WPM,
            )
        }
        return SynthesizedChunk(res.pcm, res.sampleRate, timings, exactTimings = true, nativeWpm = NATIVE_WPM)
    }

    internal companion object {
        private const val NATIVE_WPM = 165
        private val UNSPOKEN = Regex("[^\\u0000-\\u024F\\u1E00-\\u1EFF\\u2000-\\u206F\\u20A0-\\u20CF]")
        private const val SANSKRIT_MARKS = "āīūṛṝḷḹṃṁḥṅñṭḍṇśṣ"
        /** Sanskrit words whose `c` carries no mark to tell it from an English one. */
        private val UNMARKED = mapOf("citta" to "chitta", "cit" to "chit", "ca" to "cha", "candra" to "chandra", "cetana" to "chetana")

        /**
         * The engine reads English spellings. Romanized Sanskrit (`mokṣa`, `Kṛṣṇa`) becomes the usual
         * English one (`moksha`, `Krishna`), a heading's capitals aren't spelled out, and other scripts go.
         */
        fun spokenEnglish(word: String): String {
            val s = Normalizer.normalize(word, Normalizer.Form.NFC).replace(UNSPOKEN, "")
            if (s.none { it.isLetterOrDigit() }) return ""
            val letters = s.filter { it.isLetter() }
            val lower = s.lowercase()
            val bare = lower.trim { !it.isLetter() }
            val said = when {
                lower.any { it in SANSKRIT_MARKS } -> romanized(lower)
                bare in UNMARKED -> lower.replace(bare, UNMARKED.getValue(bare))
                letters.length >= 4 && letters.none { it.isLowerCase() } -> lower
                else -> return s
            }
            if (letters[0].isLowerCase()) return said
            val first = said.indexOfFirst { it.isLetter() }
            return said.replaceRange(first, first + 1, said[first].uppercase())
        }

        private fun romanized(lower: String): String {
            val s = lower.replace("jñ", "gy").replace(Regex("c(?!h)"), "ch")
                .replace("ṛ", "ri").replace("ṝ", "ri").replace("ś", "sh").replace("ṣ", "sh")
            return Normalizer.normalize(s, Normalizer.Form.NFD).filter { it.category != CharCategory.NON_SPACING_MARK }
        }
    }

    @Synchronized
    override fun release() {
        if (voiceHandle != 0L) {
            NeuTtsNativeBridge.nativeCloseVoice(voiceHandle)
            voiceHandle = 0L
        }
        if (modelHandle != 0L) {
            NeuTtsNativeBridge.nativeCloseModel(modelHandle)
            modelHandle = 0L
        }
        activeVoiceId = null
    }
}

/** Words a voice has no sounds for, such as a verse in Devanagari, show at the reading speed instead. */
internal fun silentChunk(spans: List<SpeechWordSpan>, wpm: Int, sampleRate: Int): SynthesizedChunk {
    val interval = 60.0 / wpm.coerceAtLeast(1)
    return SynthesizedChunk(
        pcmSamples = FloatArray((spans.size * interval * sampleRate).toInt()),
        sampleRate = sampleRate,
        wordTimings = spans.mapIndexed { i, s -> WordTimingEvent(s.wordIndex, i * interval, (i + 1) * interval) },
        exactTimings = true,
        nativeWpm = wpm,
    )
}

/** Fallback proportional word timing estimator (weighted by character length). */
internal fun proportionalTimings(
    spans: List<SpeechWordSpan>,
    totalSeconds: Double,
    startSeconds: Double = 0.0,
): List<WordTimingEvent> {
    if (spans.isEmpty() || totalSeconds <= 0.0) return emptyList()
    val weights = spans.map { (it.utf8End - it.utf8Start).coerceAtLeast(1).toDouble() }
    val sum = weights.sum().coerceAtLeast(1.0)
    var t = startSeconds
    return spans.mapIndexed { idx, span ->
        val dur = totalSeconds * (weights[idx] / sum)
        WordTimingEvent(span.wordIndex, t, t + dur).also { t += dur }
    }
}
