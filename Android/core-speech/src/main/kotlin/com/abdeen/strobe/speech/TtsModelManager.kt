package com.abdeen.strobe.speech

import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import com.abdeen.strobe.engine.TtsEngineKind
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import org.apache.commons.compress.archivers.tar.TarArchiveInputStream
import org.apache.commons.compress.compressors.bzip2.BZip2CompressorInputStream
import java.io.File
import java.util.concurrent.TimeUnit

sealed interface ModelInstallState {
    data object NotInstalled : ModelInstallState
    data class Downloading(val progress: Float, val status: String) : ModelInstallState
    data object Installed : ModelInstallState
    data class RuntimeMissing(val detail: String) : ModelInstallState
    data class Error(val message: String) : ModelInstallState
}

/**
 * Manages on-device weights for both selectable TTS engines inside `noBackupFilesDir/voices/`:
 * - **NeuTTS Mini 1**: `neutts-backbone-q8_0.gguf` (~54 MB) + `neutts-decoder-q8_0.gguf` (~25 MB)
 *   + per-voice `.mtv` clips (downloaded with user-supplied HF token OR imported locally).
 * - **Kokoro-82M**: `kokoro-int8-multi-lang-v1_0.tar.bz2` (~132 MB, Apache-2.0, public GitHub release).
 */
class TtsModelManager(private val context: Context) {
    private val http = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    private val downloads = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val voicesRoot: File = File(context.noBackupFilesDir, "voices").apply { mkdirs() }
    val neuTtsDir: File = File(voicesRoot, "neutts-mini-1").apply { mkdirs() }
    val neuTtsDataDir: File = File(voicesRoot, "neutts-data").apply { mkdirs() }
    val kokoroDir: File = File(voicesRoot, "kokoro-int8-multi-lang-v1_0")

    private val _neuTtsState = MutableStateFlow(computeNeuTtsState())
    val neuTtsState: StateFlow<ModelInstallState> = _neuTtsState.asStateFlow()

    private val _kokoroState = MutableStateFlow(computeKokoroState())
    val kokoroState: StateFlow<ModelInstallState> = _kokoroState.asStateFlow()

    init {
        if (NeuTtsNativeBridge.isAvailable) installBundledVoices()
    }

    /**
     * A personal build can carry NeuTTS and cloned voices in its assets, under `neutts-bundled`: the two
     * model files, and a `voices/<name>.mtv` beside a `voices/<name>.txt` of what its clip says.
     */
    private fun installBundledVoices() {
        val assets = context.assets
        val clips = assets.list("$BUNDLED/voices").orEmpty().filter { it.endsWith(".mtv") }
        SpeechCatalog.bundledVoices = clips.map { clip ->
            val id = clip.removeSuffix(".mtv")
            SpeechVoice(
                id, id.replaceFirstChar { it.uppercase() }, "en", "Cloned", "", TtsEngineKind.NEUTTS_MINI_1,
                transcript = assets.open("$BUNDLED/voices/$id.txt").bufferedReader().use { it.readText().trim() },
            )
        }
        val models = assets.list(BUNDLED).orEmpty().filter { it == NEUTTS_BACKBONE || it == NEUTTS_DECODER }
        val missing = (clips.map { "voices/$it" } + models).filter { name ->
            File(neuTtsDir, name).length() != assets.openFd("$BUNDLED/$name").use { it.length }
        }
        if (missing.isEmpty()) return
        _neuTtsState.value = ModelInstallState.Downloading(0f, "Preparing the voice…")
        downloads.launch {
            runCatching {
                File(neuTtsDir, "voices").mkdirs()
                for (name in missing) {
                    val part = File(neuTtsDir, "$name.part")
                    assets.open("$BUNDLED/$name").use { inp -> part.outputStream().use { out -> inp.copyTo(out) } }
                    check(part.renameTo(File(neuTtsDir, name))) { "Could not save $name" }
                }
            }.onSuccess { _neuTtsState.value = computeNeuTtsState() }
                .onFailure { _neuTtsState.value = ModelInstallState.Error(it.message ?: "Could not prepare the voice") }
        }
    }

    fun stateFlow(engine: TtsEngineKind): StateFlow<ModelInstallState> = when (engine) {
        TtsEngineKind.NEUTTS_MINI_1 -> neuTtsState
        TtsEngineKind.KOKORO_82M -> kokoroState
    }

    fun hasRecommendedRam(): Boolean {
        val am = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager ?: return true
        val info = ActivityManager.MemoryInfo()
        am.getMemoryInfo(info)
        // Require ~3.5 GiB total RAM (matches Strobe's ~4 GB memory guideline)
        return info.totalMem >= 3_500_000_000L
    }

    fun refreshStates() {
        _neuTtsState.value = computeNeuTtsState()
        _kokoroState.value = computeKokoroState()
    }

    private fun computeNeuTtsState(): ModelInstallState {
        if (!NeuTtsNativeBridge.isAvailable) {
            return ModelInstallState.RuntimeMissing(
                "Build neutts.aar via neuphonic/neutts/runtime/scripts/build_android.sh and enable strobe.enableNeuTtsNative=true."
            )
        }
        val backbone = File(neuTtsDir, NEUTTS_BACKBONE)
        val decoder = File(neuTtsDir, NEUTTS_DECODER)
        return if (backbone.exists() && decoder.exists()) {
            ModelInstallState.Installed
        } else {
            ModelInstallState.NotInstalled
        }
    }

    private fun computeKokoroState(): ModelInstallState {
        return if (Kokoro82mSynthesizer.isInstalled(kokoroDir)) {
            ModelInstallState.Installed
        } else {
            ModelInstallState.NotInstalled
        }
    }

    fun ensureNeuTtsAssetsCopied() {
        copyAssets("neutts-data", neuTtsDataDir)
    }

    /** The data comes in a folder per language; only a folder lists anything. */
    private fun copyAssets(path: String, target: File) {
        val children = context.assets.list(path).orEmpty()
        if (children.isNotEmpty()) {
            target.mkdirs()
            children.forEach { copyAssets("$path/$it", File(target, it)) }
            return
        }
        if (target.length() > 0L) return
        val part = File(target.path + ".part")
        context.assets.open(path).use { inp -> part.outputStream().use { out -> inp.copyTo(out) } }
        check(part.renameTo(target)) { "Could not save ${target.name}" }
    }

    /** Downloads in the background, so leaving Settings doesn't stop it. */
    fun startKokoroDownload() {
        if (_kokoroState.value is ModelInstallState.Downloading) return
        _kokoroState.value = ModelInstallState.Downloading(0.0f, "Downloading Kokoro-82M…")
        downloads.launch { downloadKokoro() }
    }

    private fun downloadKokoro() {
        val archive = File(context.cacheDir, "kokoro.tar.bz2")
        // Files move into place only once all are whole
        val unpacked = File(voicesRoot, "kokoro-unpacking")
        try {
            downloadFile(KOKORO_TAR_URL, archive, bearerToken = null) { p ->
                _kokoroState.value = ModelInstallState.Downloading(p * 0.8f, "Downloading Kokoro-82M (${(p * 100).toInt()}%)")
            }
            _kokoroState.value = ModelInstallState.Downloading(0.85f, "Extracting model files…")
            unpacked.deleteRecursively()
            unpacked.mkdirs()
            extractTarBz2Flat(archive, unpacked, Kokoro82mSynthesizer.MODEL_FILES)
            check(Kokoro82mSynthesizer.isInstalled(unpacked)) { "The Kokoro-82M download is incomplete." }
            kokoroDir.deleteRecursively()
            check(unpacked.renameTo(kokoroDir)) { "Could not save Kokoro-82M." }
            _kokoroState.value = computeKokoroState()
        } catch (e: Exception) {
            _kokoroState.value = ModelInstallState.Error(e.message ?: "Kokoro download failed")
        } finally {
            archive.delete()
            unpacked.deleteRecursively()
        }
    }

    suspend fun downloadNeuTts(huggingFaceToken: String, voiceId: String = "arthur"): Unit = withContext(Dispatchers.IO) {
        val token = huggingFaceToken.trim()
        if (token.isEmpty()) {
            _neuTtsState.value = ModelInstallState.Error(
                "Enter your Hugging Face token (accept terms on neuphonic/neutts-mini-1 first) or import model files locally."
            )
            return@withContext
        }
        try {
            neuTtsDir.mkdirs()
            File(neuTtsDir, "voices").mkdirs()
            val files = listOf(NEUTTS_BACKBONE, NEUTTS_DECODER, "config.json")
            files.forEachIndexed { idx, name ->
                val target = File(neuTtsDir, name)
                val url = "https://huggingface.co/neuphonic/neutts-mini-1/resolve/main/$name"
                downloadFile(url, target, bearerToken = token) { p ->
                    val overall = (idx + p) / (files.size + 1).toFloat()
                    _neuTtsState.value = ModelInstallState.Downloading(overall, "Downloading $name…")
                }
            }
            downloadNeuTtsVoice(voiceId)
            _neuTtsState.value = computeNeuTtsState()
        } catch (e: Exception) {
            _neuTtsState.value = ModelInstallState.Error(e.message ?: "NeuTTS Mini 1 download failed")
        }
    }

    suspend fun downloadNeuTtsVoice(voiceId: String): File = withContext(Dispatchers.IO) {
        val target = File(neuTtsDir, "voices/$voiceId.mtv")
        target.parentFile?.mkdirs()
        if (target.exists() && target.length() > 0L) return@withContext target
        val url = "https://raw.githubusercontent.com/neuphonic/neutts/main/neutts/voices/$voiceId.mtv"
        downloadFile(url, target, bearerToken = null) {}
        target
    }

    suspend fun importNeuTtsFile(uri: Uri, targetFileName: String): Unit = withContext(Dispatchers.IO) {
        val dest = if (targetFileName.endsWith(".mtv")) {
            File(neuTtsDir, "voices/$targetFileName")
        } else {
            File(neuTtsDir, targetFileName)
        }
        dest.parentFile?.mkdirs()
        context.contentResolver.openInputStream(uri)?.use { inp ->
            dest.outputStream().use { out -> inp.copyTo(out) }
        } ?: error("Could not read selected file")
        _neuTtsState.value = computeNeuTtsState()
    }

    fun removeModel(engine: TtsEngineKind) {
        when (engine) {
            TtsEngineKind.NEUTTS_MINI_1 -> neuTtsDir.deleteRecursively().also { neuTtsDir.mkdirs() }
            TtsEngineKind.KOKORO_82M -> kokoroDir.deleteRecursively()
        }
        refreshStates()
    }

    fun createSynthesizer(engine: TtsEngineKind): SpeechSynthesizer = when (engine) {
        TtsEngineKind.NEUTTS_MINI_1 -> {
            ensureNeuTtsAssetsCopied()
            NeuTtsMiniSynthesizer(neuTtsDir, neuTtsDataDir)
        }
        TtsEngineKind.KOKORO_82M -> Kokoro82mSynthesizer(kokoroDir)
    }

    private fun downloadFile(url: String, dest: File, bearerToken: String?, onProgress: (Float) -> Unit) {
        var lastError: Exception? = null
        repeat(4) { attempt ->
            try {
                val reqBuilder = Request.Builder().url(url)
                if (!bearerToken.isNullOrEmpty()) {
                    reqBuilder.header("Authorization", "Bearer $bearerToken")
                }
                http.newCall(reqBuilder.build()).execute().use { resp ->
                    if (!resp.isSuccessful) {
                        if (resp.code == 401 || resp.code == 403) {
                            throw IllegalStateException("Access denied (HTTP ${resp.code}). Verify your Hugging Face token and license acceptance.")
                        }
                        throw IllegalStateException("Download failed (HTTP ${resp.code})")
                    }
                    val body = resp.body ?: throw IllegalStateException("Empty response")
                    val total = body.contentLength()
                    val tmp = File(dest.parentFile, "${dest.name}.part")
                    body.byteStream().use { inp ->
                        tmp.outputStream().buffered().use { out ->
                            val buf = ByteArray(32 * 1024)
                            var done = 0L
                            while (true) {
                                val n = inp.read(buf)
                                if (n <= 0) break
                                out.write(buf, 0, n)
                                done += n
                                if (total > 0L) onProgress((done.toFloat() / total.toFloat()).coerceIn(0f, 1f))
                            }
                        }
                    }
                    if (dest.exists()) dest.delete()
                    tmp.renameTo(dest)
                }
                return
            } catch (e: Exception) {
                lastError = e
                if (e.message?.contains("Access denied") == true) throw e
                Thread.sleep((500L shl attempt))
            }
        }
        throw lastError ?: IllegalStateException("Download failed")
    }

    private fun extractTarBz2Flat(archive: File, destDir: File, names: Set<String>) {
        TarArchiveInputStream(BZip2CompressorInputStream(archive.inputStream().buffered()).buffered()).use { tar ->
            var entry = tar.nextEntry
            while (entry != null) {
                val name = entry.name.substringAfterLast('/')
                if (!entry.isDirectory && name in names) {
                    File(destDir, name).outputStream().use { out -> tar.copyTo(out) }
                }
                entry = tar.nextEntry
            }
        }
    }

    companion object {
        private const val BUNDLED = "neutts-bundled"
        const val NEUTTS_BACKBONE = "neutts-backbone-q8_0.gguf"
        const val NEUTTS_DECODER = "neutts-decoder-q8_0.gguf"
        const val KOKORO_TAR_URL =
            "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2"
    }
}
