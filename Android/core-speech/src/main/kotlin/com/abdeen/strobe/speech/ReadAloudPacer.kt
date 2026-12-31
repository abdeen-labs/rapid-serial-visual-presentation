package com.abdeen.strobe.speech

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.AudioTrack
import android.media.PlaybackParams
import android.os.PowerManager
import com.abdeen.strobe.engine.PacerContext
import com.abdeen.strobe.engine.PacerEvent
import com.abdeen.strobe.engine.TimingSnapshot
import com.abdeen.strobe.engine.TtsEngineKind
import com.abdeen.strobe.engine.WordPacer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.produce
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/**
 * Shared WordPacer driving either **NeuTTS Mini 1** or **Kokoro-82M** (UI-selectable).
 * Handles AudioFocus, Bluetooth disconnect pausing, live PlaybackParams speed changes,
 * sentence-break silences, and word-by-word visual synchronization.
 */
class ReadAloudPacer(
    private val context: Context,
    private val modelManager: TtsModelManager,
    private val scope: CoroutineScope,
    private val engineProvider: () -> TtsEngineKind,
    private val voiceIdProvider: (TtsEngineKind) -> String,
    private val onFailureUi: (String) -> Unit,
) : WordPacer {
    override var onEvent: ((PacerEvent) -> Unit)? = null

    private var job: Job? = null
    private var synthesizer: SpeechSynthesizer? = null
    private var loadedKind: TtsEngineKind? = null
    @Volatile private var activeTrack: AudioTrack? = null
    @Volatile private var activeNativeWpm: Int = 205
    @Volatile private var currentWpm: Int = 180
    @Volatile private var currentTiming: TimingSnapshot = TimingSnapshot()
    private val running = AtomicBoolean(false)

    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var focusRequest: AudioFocusRequest? = null
    private var noisyReceiverRegistered = false

    /** Keeps lines rendering between chunks with the screen off. */
    private val wakeLock = (context.getSystemService(Context.POWER_SERVICE) as PowerManager)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "strobe:read-aloud")
        .apply { setReferenceCounted(false) }

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY && running.get()) {
                onEvent?.invoke(PacerEvent.Failed("Audio output disconnected"))
            }
        }
    }

    override fun start(context: PacerContext) {
        stop()
        running.set(true)
        currentWpm = context.wordsPerMinute
        currentTiming = context.timing

        if (!requestAudioFocus()) {
            running.set(false)
            val msg = "Could not acquire audio focus."
            onFailureUi(msg)
            onEvent?.invoke(PacerEvent.Failed(msg))
            return
        }
        registerNoisyReceiver()

        val selectedEngine = engineProvider()
        val voice = SpeechCatalog.resolveVoice(selectedEngine, voiceIdProvider(selectedEngine))

        wakeLock.acquire()
        job = scope.launch(Dispatchers.Default) {
            try {
                if (selectedEngine == TtsEngineKind.NEUTTS_MINI_1) {
                    modelManager.downloadNeuTtsVoice(voice.id)
                }
                read(context, getOrCreateSynthesizer(selectedEngine), voice)
                withContext(Dispatchers.Main) { onEvent?.invoke(PacerEvent.Finished) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fail(e.message ?: "Read Aloud failed")
            }
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun read(context: PacerContext, synth: SpeechSynthesizer, voice: SpeechVoice) = coroutineScope {
        synth.prepare(context.words, context.languageHint)
        val chunks = SpeechChunker.chunk(
            words = context.words,
            startIndex = context.startIndex,
            limitExclusive = context.words.size,
            blockEnds = context.blockEnds,
            enableSentenceBreaks = true,
            chapterStarts = context.chapters.keys,
            speak = synth::spoken,
        )
        // Render ahead of what's heard, so sentences follow each other without a wait
        val rendered = produce(capacity = CHUNKS_AHEAD) {
            for (chunk in chunks) {
                send(chunk to runCatching { synth.synthesize(chunk, voice, context.languageHint, currentWpm) })
            }
        }

        var failures = 0
        for ((chunk, result) in rendered) {
            // Announce chapter if this chunk starts at one
            val opensChapter = chunk.startWordIndex in context.chapters
            if (opensChapter && (chunk.startWordIndex != context.startIndex || context.announcesChapterAtStart)) {
                send(PacerEvent.ChapterTitle(chunk.startWordIndex, true))
                delay(1200L)
                send(PacerEvent.ChapterTitle(chunk.startWordIndex, false))
                delay(250L)
            }

            val speech = result.getOrNull()
            if (speech != null) {
                failures = 0
                playChunkWithTimings(speech)
            } else {
                // One line that can't be rendered shows its words in silence; a second stops the voice
                if (++failures >= 2) {
                    fail(result.exceptionOrNull()?.message ?: "Speech synthesis failed")
                    rendered.cancel()
                    return@coroutineScope
                }
                val wordMs = 60_000L / currentWpm.coerceAtLeast(1)
                for (idx in chunk.startWordIndex until chunk.endWordIndexExclusive) {
                    send(PacerEvent.Word(idx, wordMs / 1000.0))
                    delay(wordMs)
                }
            }

            if (chunk.endsWithSentenceBreak && currentTiming.sentenceBreakEnabled) {
                send(PacerEvent.SentenceBreak)
                delay(((60_000.0 / currentWpm.coerceAtLeast(1)) * currentTiming.sentenceBreakLength).toLong().coerceAtLeast(0L))
            }
        }
    }

    private suspend fun send(event: PacerEvent) = withContext(Dispatchers.Main) { onEvent?.invoke(event) }

    private suspend fun fail(message: String) = withContext(Dispatchers.Main) {
        onFailureUi(message)
        onEvent?.invoke(PacerEvent.Failed(message))
    }

    private suspend fun playChunkWithTimings(rendered: SynthesizedChunk) {
        val pcm = rendered.pcmSamples
        val sr = rendered.sampleRate
        if (pcm.isEmpty() || sr <= 0) return

        val minBuf = AudioTrack.getMinBufferSize(
            sr,
            android.media.AudioFormat.CHANNEL_OUT_MONO,
            android.media.AudioFormat.ENCODING_PCM_FLOAT,
        )
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                android.media.AudioFormat.Builder()
                    .setEncoding(android.media.AudioFormat.ENCODING_PCM_FLOAT)
                    .setSampleRate(sr)
                    .setChannelMask(android.media.AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(maxOf(minBuf, pcm.size * 4))
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()

        activeTrack = track
        activeNativeWpm = rendered.nativeWpm
        try {
            track.write(pcm, 0, pcm.size, AudioTrack.WRITE_BLOCKING)
            applySpeedToTrack(track, currentWpm)
            track.play()

            var lastHead = 0L
            var lastMoveNanos = System.nanoTime()
            val timings = rendered.wordTimings
            var nextWordIdx = 0

            while (true) {
                val headFrames = track.playbackHeadPosition.toLong() and 0xFFFFFFFFL
                val heardSeconds = headFrames.toDouble() / sr.toDouble()
                while (nextWordIdx < timings.size && timings[nextWordIdx].startSeconds <= heardSeconds) {
                    val ev = timings[nextWordIdx]
                    val nextStart = timings.getOrNull(nextWordIdx + 1)?.startSeconds ?: ev.endSeconds
                    val interval = (nextStart - ev.startSeconds).coerceAtLeast(0.03)
                    send(PacerEvent.Word(ev.wordIndex, interval))
                    nextWordIdx++
                }
                if (headFrames >= pcm.size.toLong()) break
                // An output that stops moving is over, with more patience while it starts (Bluetooth)
                val now = System.nanoTime()
                if (headFrames != lastHead) {
                    lastHead = headFrames
                    lastMoveNanos = now
                } else if (now - lastMoveNanos > (if (headFrames == 0L) 3_000_000_000L else 400_000_000L)) {
                    break
                }
                delay(16L)
            }
        } finally {
            runCatching {
                track.stop()
                track.release()
            }
            if (activeTrack === track) activeTrack = null
        }
    }

    private fun applySpeedToTrack(track: AudioTrack, wpm: Int) {
        val factor = (wpm.toFloat() / activeNativeWpm.coerceAtLeast(1)).coerceIn(0.5f, 3f)
        runCatching {
            track.playbackParams = PlaybackParams().setSpeed(factor).setPitch(1.0f)
        }
    }

    private fun getOrCreateSynthesizer(kind: TtsEngineKind): SpeechSynthesizer {
        val existing = synthesizer
        if (existing != null && loadedKind == kind) return existing
        existing?.let(::releaseInBackground)
        val created = modelManager.createSynthesizer(kind)
        synthesizer = created
        loadedKind = kind
        return created
    }

    override fun stop() {
        running.set(false)
        job?.cancel()
        job = null
        activeTrack?.let {
            runCatching { it.pause(); it.flush() }
        }
        abandonAudioFocus()
        unregisterNoisyReceiver()
        if (wakeLock.isHeld) wakeLock.release()
    }

    override fun speedDidChange(wordsPerMinute: Int) {
        currentWpm = wordsPerMinute
        activeTrack?.let { track ->
            applySpeedToTrack(track, wordsPerMinute)
        }
    }

    override fun timingDidChange(timing: TimingSnapshot) {
        currentTiming = timing
    }

    fun release() {
        stop()
        synthesizer?.let(::releaseInBackground)
        synthesizer = null
        loadedKind = null
    }

    /** A line still rendering holds the voice, and freeing it waits for that. */
    private fun releaseInBackground(synth: SpeechSynthesizer) {
        thread(name = "strobe-voice-release") { synth.release() }
    }

    private fun requestAudioFocus(): Boolean {
        val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setOnAudioFocusChangeListener { change ->
                if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    onEvent?.invoke(PacerEvent.Failed("Paused for audio interruption"))
                }
            }
            .build()
        focusRequest = req
        return audioManager.requestAudioFocus(req) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonAudioFocus() {
        focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
        focusRequest = null
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        context.registerReceiver(noisyReceiver, IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        noisyReceiverRegistered = true
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        runCatching { context.unregisterReceiver(noisyReceiver) }
        noisyReceiverRegistered = false
    }

    private companion object {
        const val CHUNKS_AHEAD = 8
    }
}
