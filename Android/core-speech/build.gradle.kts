plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.serialization)
}

val neuTtsAar = file("libs/neutts.aar")
val hasNeuTtsAar = neuTtsAar.exists() &&
    (providers.gradleProperty("strobe.enableNeuTtsNative").orNull?.toBoolean() == true)

android {
    namespace = "com.abdeen.strobe.speech"
    compileSdk = libs.versions.compileSdk.get().toInt()
    ndkVersion = "28.2.13676358"

    defaultConfig {
        minSdk = libs.versions.minSdk.get().toInt()
        buildConfigField("boolean", "HAS_NEUTTS_NATIVE", hasNeuTtsAar.toString())
        if (hasNeuTtsAar) {
            externalNativeBuild {
                cmake {
                    arguments += listOf("-DANDROID_STL=c++_shared")
                }
            }
            ndk {
                abiFilters += listOf("arm64-v8a", "x86_64")
            }
        }
    }

    buildFeatures {
        buildConfig = true
        prefab = hasNeuTtsAar
    }

    if (hasNeuTtsAar) {
        externalNativeBuild {
            cmake {
                path = file("src/main/cpp/CMakeLists.txt")
                version = "3.22.1"
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    kotlinOptions {
        jvmTarget = "21"
    }
}

dependencies {
    api(project(":core-engine"))
    api(project(":core-data"))
    api(libs.androidx.media3.common)
    api(libs.androidx.media3.session)
    implementation(libs.androidx.core.ktx)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)
    implementation(libs.commons.compress)
    implementation(libs.tukaani.xz)
    // Local AARs: compileOnly in library module so :core-speech:bundleDebugAar stays clean;
    // :app packages the AARs directly at runtime.
    compileOnly(fileTree(mapOf("dir" to "libs", "include" to listOf("*.aar", "*.jar"))))
    testImplementation(fileTree(mapOf("dir" to "libs", "include" to listOf("*.aar", "*.jar"))))
    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
}
