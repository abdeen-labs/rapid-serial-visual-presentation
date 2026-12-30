plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

val generatedFontsResDir = layout.buildDirectory.dir("generated/strobe-fonts/res")
val copyStrobeFonts by tasks.registering(Copy::class) {
    from(rootProject.file("../Strobe/Fonts")) {
        include("*.ttf")
    }
    into(generatedFontsResDir.map { it.dir("font") })
    rename { fileName ->
        when (fileName) {
            "Fraunces-Variable.ttf" -> "fraunces_variable.ttf"
            "Inter-Regular.ttf" -> "inter_regular.ttf"
            "Inter-Bold.ttf" -> "inter_bold.ttf"
            "JetBrainsMono-Regular.ttf" -> "jetbrains_mono_regular.ttf"
            "JetBrainsMono-Bold.ttf" -> "jetbrains_mono_bold.ttf"
            "PTMono-Regular.ttf" -> "pt_mono_regular.ttf"
            "PTMono-Bold.ttf" -> "pt_mono_bold.ttf"
            "PTSans-Regular.ttf" -> "pt_sans_regular.ttf"
            "PTSans-Bold.ttf" -> "pt_sans_bold.ttf"
            "PTSerif-Regular.ttf" -> "pt_serif_regular.ttf"
            "PTSerif-Bold.ttf" -> "pt_serif_bold.ttf"
            "SpaceGrotesk-Variable.ttf" -> "space_grotesk_variable.ttf"
            else -> fileName.lowercase().replace('-', '_')
        }
    }
}

android {
    namespace = "com.abdeen.strobe.design"
    compileSdk = libs.versions.compileSdk.get().toInt()

    defaultConfig {
        minSdk = libs.versions.minSdk.get().toInt()
    }

    buildFeatures {
        compose = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    kotlinOptions {
        jvmTarget = "21"
    }

    sourceSets["main"].res.srcDir(generatedFontsResDir)
}

tasks.named("preBuild") {
    dependsOn(copyStrobeFonts)
}

dependencies {
    api(project(":core-engine"))
    api(platform(libs.androidx.compose.bom))
    api(libs.androidx.compose.ui)
    api(libs.androidx.compose.ui.graphics)
    api(libs.androidx.compose.foundation)
    api(libs.androidx.compose.material3)
    api(libs.androidx.compose.material.icons)
    api(libs.androidx.compose.animation)
    api(libs.androidx.compose.ui.tooling.preview)
    debugImplementation(libs.androidx.compose.ui.tooling)
}
