package com.abdeen.strobe.sync

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

@Serializable
data class KoReaderProgressPayload(
    val document: String,
    val progress: String,
    val percentage: Double,
    val device: String = "StrobeAndroid",
    val device_id: String = "strobe-android",
    val timestamp: Long = System.currentTimeMillis() / 1000L,
)

@Serializable
data class KoReaderCredentials(
    val serverUrl: String,
    val username: String,
    val passwordMd5: String,
)

/**
 * REST client for KOReader Sync (addresses upstream Issue #12).
 * Compatible with public servers (e.g., kosync.koreader.rocks) and self-hosted
 * Docker instances, CrossPoint Sync, and BookBridge.
 */
class KoReaderSyncClient(
    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build(),
) {
    private val json = Json { ignoreUnknownKeys = true }
    private val jsonMedia = "application/json; charset=utf-8".toMediaType()

    suspend fun verifyAuth(creds: KoReaderCredentials): Result<Unit> = withContext(Dispatchers.IO) {
        runCatching {
            val url = "${creds.serverUrl.trimEnd('/')}/users/auth"
            val req = Request.Builder()
                .url(url)
                .header("x-auth-user", creds.username)
                .header("x-auth-key", creds.passwordMd5)
                .header("Accept", "application/vnd.koreader.v1+json")
                .get()
                .build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) error("Auth failed (HTTP ${resp.code})")
            }
        }
    }

    suspend fun pushProgress(
        creds: KoReaderCredentials,
        documentDigest: String,
        wordIndex: Int,
        totalWords: Int,
    ): Result<Unit> = withContext(Dispatchers.IO) {
        runCatching {
            val pct = if (totalWords > 1) wordIndex.toDouble() / (totalWords - 1).toDouble() else 0.0
            val payload = KoReaderProgressPayload(
                document = documentDigest,
                progress = "strobe:word:$wordIndex",
                percentage = pct.coerceIn(0.0, 1.0),
            )
            val url = "${creds.serverUrl.trimEnd('/')}/syncs/progress"
            val req = Request.Builder()
                .url(url)
                .header("x-auth-user", creds.username)
                .header("x-auth-key", creds.passwordMd5)
                .header("Accept", "application/vnd.koreader.v1+json")
                .put(json.encodeToString(payload).toRequestBody(jsonMedia))
                .build()
            client.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) error("Push progress failed (HTTP ${resp.code})")
            }
        }
    }

    suspend fun pullProgress(
        creds: KoReaderCredentials,
        documentDigest: String,
    ): Result<KoReaderProgressPayload?> = withContext(Dispatchers.IO) {
        runCatching {
            val url = "${creds.serverUrl.trimEnd('/')}/syncs/progress/$documentDigest"
            val req = Request.Builder()
                .url(url)
                .header("x-auth-user", creds.username)
                .header("x-auth-key", creds.passwordMd5)
                .header("Accept", "application/vnd.koreader.v1+json")
                .get()
                .build()
            client.newCall(req).execute().use { resp ->
                if (resp.code == 404) return@runCatching null
                if (!resp.isSuccessful) error("Pull progress failed (HTTP ${resp.code})")
                val body = resp.body?.string().orEmpty()
                if (body.isBlank() || body == "{}") return@runCatching null
                json.decodeFromString<KoReaderProgressPayload>(body)
            }
        }
    }

    companion object {
        fun md5Hex(input: String): String {
            val digest = MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8))
            return digest.joinToString("") { "%02x".format(it) }
        }

        /** Resolves a remote KOReader payload to a local word index without ever regressing furthest. */
        fun resolveWordIndex(payload: KoReaderProgressPayload, totalWords: Int): Int {
            if (totalWords <= 0) return 0
            if (payload.progress.startsWith("strobe:word:")) {
                val exact = payload.progress.removePrefix("strobe:word:").toIntOrNull()
                if (exact != null) return exact.coerceIn(0, totalWords - 1)
            }
            return (payload.percentage.coerceIn(0.0, 1.0) * (totalWords - 1)).toInt()
        }
    }
}
