package com.abdeen.strobe

import android.app.Application
import androidx.room.Room
import com.abdeen.strobe.data.DocumentBlobStore
import com.abdeen.strobe.data.LibraryRepository
import com.abdeen.strobe.data.SettingsRepository
import com.abdeen.strobe.data.StrobeDatabase
import com.abdeen.strobe.speech.SpeechCatalog
import com.abdeen.strobe.speech.TtsModelManager
import com.abdeen.strobe.sync.KoReaderSyncClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

class AppContainer(app: Application) {
    val database: StrobeDatabase = Room.databaseBuilder(
        app,
        StrobeDatabase::class.java,
        "strobe.db",
    ).fallbackToDestructiveMigration().build()

    val blobStore = DocumentBlobStore(app.filesDir)
    val library = LibraryRepository(database, blobStore)
    val ttsModels = TtsModelManager(app)
    private val bundledVoice = SpeechCatalog.bundledVoices.firstOrNull()
    val settings = if (bundledVoice == null) SettingsRepository(app)
    else SettingsRepository(app, bundledVoice.engine, bundledVoice.id)
    val koReaderSync = KoReaderSyncClient()

    /** For saves that must outlast the screen that makes them. */
    val saveScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
}

class StrobeApplication : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
    }
}
