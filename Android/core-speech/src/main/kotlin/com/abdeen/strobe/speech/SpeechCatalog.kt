package com.abdeen.strobe.speech

import com.abdeen.strobe.engine.TtsEngineKind

data class SpeechVoice(
    val id: String,
    val displayName: String,
    val language: String,
    val accent: String,
    val gender: String,
    val engine: TtsEngineKind,
    /** NeuTTS transcript of the reference .mtv clip, or Kokoro speaker index string. */
    val transcript: String = "",
    val kokoroSpeakerId: Int = 0,
)

object SpeechCatalog {
    // All 20 active built-in NeuTTS Mini 1 voices (neuphonic/neutts voices.json)
    val neuTtsVoices: List<SpeechVoice> = listOf(
        SpeechVoice("arthur", "Arthur", "en", "British", "Male", TtsEngineKind.NEUTTS_MINI_1, "People look, but no one ever finds it."),
        SpeechVoice("nora", "Nora", "en", "American", "Female", TtsEngineKind.NEUTTS_MINI_1, "The cell is the basic unit of all living things, and all organisms are"),
        SpeechVoice("jonas", "Jonas", "de", "German", "Male", TtsEngineKind.NEUTTS_MINI_1, "jeden, vom König bis zum einfachen Bürger."),
        SpeechVoice("lena", "Lena", "de", "German", "Female", TtsEngineKind.NEUTTS_MINI_1, "Partikeln – Neutronen und Protonen."),
        SpeechVoice("javier", "Javier", "es", "Spanish", "Male", TtsEngineKind.NEUTTS_MINI_1, "Calificó de «habladuría política y boberías»"),
        SpeechVoice("valeria", "Valeria", "es", "Spanish", "Female", TtsEngineKind.NEUTTS_MINI_1, "cella, que quiere decir cuarto pequeño."),
        SpeechVoice("camille", "Camille", "fr", "French", "Female", TtsEngineKind.NEUTTS_MINI_1, "Il peut être tiré en fil fin, qui peut être tordu"),
        SpeechVoice("louis", "Louis", "fr", "French", "Male", TtsEngineKind.NEUTTS_MINI_1, "très vivante des penchants spirituels de Muhammad."),
        SpeechVoice("elise", "Elise", "fr", "French", "Female", TtsEngineKind.NEUTTS_MINI_1, "permet également de mieux comprendre l'évolution des plumes"),
        SpeechVoice("giulia", "Giulia", "it", "Italian", "Female", TtsEngineKind.NEUTTS_MINI_1, "Il termine acaro è usato formalmente dagli entomologi"),
        SpeechVoice("luca", "Luca", "it", "Italian", "Male", TtsEngineKind.NEUTTS_MINI_1, "Non appena usciti dalla corrente, tornare a nuoto non risulterà"),
        SpeechVoice("haruka", "Haruka", "ja", "Japanese", "Female", TtsEngineKind.NEUTTS_MINI_1, "この共鳴では、磁場と電波の作用で"),
        SpeechVoice("ren", "Ren", "ja", "Japanese", "Male", TtsEngineKind.NEUTTS_MINI_1, "そのため、単にラベルとして表記が追加されがちです"),
        SpeechVoice("minji", "Minji", "ko", "Korean", "Female", TtsEngineKind.NEUTTS_MINI_1, "잠수함은 물밑에서 움직이도록 설계된 배이며,"),
        SpeechVoice("junho", "Junho", "ko", "Korean", "Male", TtsEngineKind.NEUTTS_MINI_1, "이십 세기의 연구에 따르면 숨겨지거나 나타나는 두 가지 유전적"),
        SpeechVoice("rafael", "Rafael", "pt", "Portuguese", "Male", TtsEngineKind.NEUTTS_MINI_1, "quilômetros de espessura no lado visível"),
        SpeechVoice("sofia", "Sofia", "pt", "Portuguese", "Female", TtsEngineKind.NEUTTS_MINI_1, "Os fótons são ainda menores do que as partículas"),
        SpeechVoice("wei", "Wei", "zh", "Chinese", "Male", TtsEngineKind.NEUTTS_MINI_1, "原子如此微小,以至于这句话末尾的句号处可以"),
        SpeechVoice("lin", "Lin", "zh", "Chinese", "Female", TtsEngineKind.NEUTTS_MINI_1, "征服菲律宾时的战争开支是由菲律宾人民自己"),
        SpeechVoice("jun", "Jun", "zh", "Chinese", "Male", TtsEngineKind.NEUTTS_MINI_1, "这些夫妇可能会为他们的孩子制定收养计划。"),
    )

    // Standard Kokoro-82M English voices matching sherpa-onnx kokoro-int8-multi-lang-v1_0 speaker order
    val kokoroVoices: List<SpeechVoice> = listOf(
        SpeechVoice("af_alloy", "Alloy", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 0),
        SpeechVoice("af_aoede", "Aoede", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 1),
        SpeechVoice("af_bella", "Bella", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 2),
        SpeechVoice("af_heart", "Heart", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 3),
        SpeechVoice("af_jessica", "Jessica", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 4),
        SpeechVoice("af_kore", "Kore", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 5),
        SpeechVoice("af_nicole", "Nicole", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 6),
        SpeechVoice("af_nova", "Nova", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 7),
        SpeechVoice("af_river", "River", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 8),
        SpeechVoice("af_sarah", "Sarah", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 9),
        SpeechVoice("af_sky", "Sky", "en", "American", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 10),
        SpeechVoice("am_adam", "Adam", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 11),
        SpeechVoice("am_echo", "Echo", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 12),
        SpeechVoice("am_eric", "Eric", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 13),
        SpeechVoice("am_fenrir", "Fenrir", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 14),
        SpeechVoice("am_liam", "Liam", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 15),
        SpeechVoice("am_michael", "Michael", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 16),
        SpeechVoice("am_onyx", "Onyx", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 17),
        SpeechVoice("am_puck", "Puck", "en", "American", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 18),
        SpeechVoice("bf_emma", "Emma", "en", "British", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 21),
        SpeechVoice("bf_isabella", "Isabella", "en", "British", "Female", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 22),
        SpeechVoice("bm_george", "George", "en", "British", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 26),
        SpeechVoice("bm_lewis", "Lewis", "en", "British", "Male", TtsEngineKind.KOKORO_82M, kokoroSpeakerId = 27),
    )

    /** Cloned NeuTTS voices this build carries (`Android/personal-assets`), found by [TtsModelManager]. */
    @Volatile var bundledVoices: List<SpeechVoice> = emptyList()
        internal set

    fun voicesFor(engine: TtsEngineKind): List<SpeechVoice> = when (engine) {
        TtsEngineKind.NEUTTS_MINI_1 -> bundledVoices + neuTtsVoices
        TtsEngineKind.KOKORO_82M -> kokoroVoices
    }

    fun resolveVoice(engine: TtsEngineKind, id: String): SpeechVoice {
        val list = voicesFor(engine)
        return list.firstOrNull { it.id == id } ?: when (engine) {
            TtsEngineKind.NEUTTS_MINI_1 -> neuTtsVoices.first()
            TtsEngineKind.KOKORO_82M -> kokoroVoices.first { it.id == "af_heart" }
        }
    }

    fun supportsLanguage(engine: TtsEngineKind, lang: String): Boolean = when (engine) {
        TtsEngineKind.NEUTTS_MINI_1 -> lang in setOf("en", "fr", "de", "es", "pt", "it", "ko", "zh", "ja")
        TtsEngineKind.KOKORO_82M -> lang == "en"
    }
}
