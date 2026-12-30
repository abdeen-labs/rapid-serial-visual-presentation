plugins {
    alias(libs.plugins.android.library)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.serialization)
}

val generatedAssetsDir = layout.buildDirectory.dir("generated/strobe-assets/assets")
val copyArticleExtractor by tasks.registering(Copy::class) {
    from(rootProject.file("../Strobe/Import/ArticleExtractor.js"))
    into(generatedAssetsDir)
}

android {
    namespace = "com.abdeen.strobe.importing"
    compileSdk = libs.versions.compileSdk.get().toInt()

    defaultConfig {
        minSdk = libs.versions.minSdk.get().toInt()
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    kotlinOptions {
        jvmTarget = "21"
    }

    sourceSets["main"].assets.srcDir(generatedAssetsDir)

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }
}

tasks.named("preBuild") {
    dependsOn(copyArticleExtractor)
}

dependencies {
    api(project(":core-engine"))
    api(project(":core-data"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.okhttp)
    implementation(libs.jsoup)
    implementation(libs.commonmark)
    implementation(libs.commonmark.ext.gfm.tables)
    implementation(libs.commonmark.ext.gfm.strikethrough)
    implementation(libs.commonmark.ext.task.list.items)
    implementation(libs.commonmark.ext.footnotes)
    implementation(libs.pdfbox.android)
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.kotlinx.coroutines.test)
}
