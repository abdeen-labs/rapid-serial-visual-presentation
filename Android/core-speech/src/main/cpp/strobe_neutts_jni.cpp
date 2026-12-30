#include <jni.h>
#include <neutts.h>
#include <string>
#include <vector>

namespace {
std::string jstringToStd(JNIEnv* env, jstring s) {
    if (!s) return {};
    const char* utf = env->GetStringUTFChars(s, nullptr);
    std::string out(utf ? utf : "");
    if (utf) env->ReleaseStringUTFChars(s, utf);
    return out;
}

void throwRuntime(JNIEnv* env, const char* fallback) {
    const char* err = neutts_last_error();
    jclass cls = env->FindClass("java/lang/IllegalStateException");
    if (cls) env->ThrowNew(cls, (err && err[0]) ? err : fallback);
}
} // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_abdeen_strobe_speech_NeuTtsNativeBridge_nativeOpenModel(
    JNIEnv* env, jobject, jstring backbonePath, jstring decoderPath, jstring dataDir, jint nThreads
) {
    neutts_options opts = neutts_options_default();
    opts.n_threads = nThreads;
    // Privacy: telemetry is unconditionally disabled inside Strobe.
    opts.telemetry = 0;
    opts.neural_engine = NEUTTS_NEURAL_ENGINE_OFF;
    std::string data = jstringToStd(env, dataDir);
    if (!data.empty()) opts.data_dir = data.c_str();

    std::string backbone = jstringToStd(env, backbonePath);
    std::string decoder = jstringToStd(env, decoderPath);
    neutts_model* model = nullptr;
    if (neutts_model_open(backbone.c_str(), decoder.c_str(), &opts, &model) != NEUTTS_OK) {
        throwRuntime(env, "Failed to open NeuTTS Mini 1 model");
        return 0;
    }
    return reinterpret_cast<jlong>(model);
}

JNIEXPORT void JNICALL
Java_com_abdeen_strobe_speech_NeuTtsNativeBridge_nativeCloseModel(JNIEnv*, jobject, jlong handle) {
    if (handle != 0) neutts_model_close(reinterpret_cast<neutts_model*>(handle));
}

JNIEXPORT jlong JNICALL
Java_com_abdeen_strobe_speech_NeuTtsNativeBridge_nativeOpenVoice(
    JNIEnv* env, jobject, jlong modelHandle, jstring voicePath, jstring transcript, jstring language
) {
    auto* model = reinterpret_cast<neutts_model*>(modelHandle);
    std::string path = jstringToStd(env, voicePath);
    std::string text = jstringToStd(env, transcript);
    std::string lang = jstringToStd(env, language);
    neutts_voice* voice = nullptr;
    if (neutts_voice_open(model, path.c_str(), text.c_str(), lang.c_str(), &voice) != NEUTTS_OK) {
        throwRuntime(env, "Failed to open NeuTTS voice");
        return 0;
    }
    return reinterpret_cast<jlong>(voice);
}

JNIEXPORT void JNICALL
Java_com_abdeen_strobe_speech_NeuTtsNativeBridge_nativeCloseVoice(JNIEnv*, jobject, jlong handle) {
    if (handle != 0) neutts_voice_close(reinterpret_cast<neutts_voice*>(handle));
}

JNIEXPORT jobject JNICALL
Java_com_abdeen_strobe_speech_NeuTtsNativeBridge_nativeSynthesize(
    JNIEnv* env, jobject, jlong modelHandle, jlong voiceHandle, jstring text, jstring language
) {
    auto* model = reinterpret_cast<neutts_model*>(modelHandle);
    auto* voice = reinterpret_cast<neutts_voice*>(voiceHandle);
    std::string input = jstringToStd(env, text);
    std::string lang = jstringToStd(env, language);

    neutts_audio* audio = nullptr;
    if (neutts_synthesize(model, voice, input.c_str(), lang.c_str(), 0, &audio) != NEUTTS_OK || !audio) {
        throwRuntime(env, "NeuTTS synthesis failed");
        return nullptr;
    }

    size_t nSamples = 0;
    const float* samples = neutts_audio_samples(audio, &nSamples);
    jfloatArray pcmArr = env->NewFloatArray(static_cast<jsize>(nSamples));
    if (samples && nSamples > 0) {
        env->SetFloatArrayRegion(pcmArr, 0, static_cast<jsize>(nSamples), samples);
    }

    const int wc = neutts_audio_word_count(audio);
    jintArray srcBegins = env->NewIntArray(wc);
    jintArray srcEnds = env->NewIntArray(wc);
    jdoubleArray starts = env->NewDoubleArray(wc);
    jdoubleArray ends = env->NewDoubleArray(wc);

    std::vector<jint> vBegin(wc), vEnd(wc);
    std::vector<jdouble> vStart(wc), vStop(wc);
    for (int i = 0; i < wc; ++i) {
        double s = 0.0, e = 0.0;
        size_t b = 0, en = 0;
        neutts_audio_word(audio, i, nullptr, &s, &e);
        neutts_audio_word_source(model, audio, i, &b, &en);
        vBegin[i] = static_cast<jint>(b);
        vEnd[i] = static_cast<jint>(en);
        vStart[i] = s;
        vStop[i] = e;
    }
    if (wc > 0) {
        env->SetIntArrayRegion(srcBegins, 0, wc, vBegin.data());
        env->SetIntArrayRegion(srcEnds, 0, wc, vEnd.data());
        env->SetDoubleArrayRegion(starts, 0, wc, vStart.data());
        env->SetDoubleArrayRegion(ends, 0, wc, vStop.data());
    }
    neutts_audio_free(audio);

    jclass resultCls = env->FindClass("com/abdeen/strobe/speech/NeuTtsNativeResult");
    jmethodID ctor = env->GetMethodID(resultCls, "<init>", "([FI[I[I[D[D)V");
    return env->NewObject(resultCls, ctor, pcmArr, NEUTTS_SAMPLE_RATE, srcBegins, srcEnds, starts, ends);
}

} // extern "C"
