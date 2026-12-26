plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.compose.compiler)
    alias(libs.plugins.google.services)
    alias(libs.plugins.firebase.crashlytics)
}

// Both apps use the KLIPY key in the iPhone app's Info.plist. Without one there is no GIF in the + menu.
val klipyApiKey: String = providers
    .fileContents(rootProject.layout.projectDirectory.file("../ios/Circumvent/Info.plist"))
    .asText
    .map { Regex("<key>KlipyAPIKey</key>\\s*<string>([^<]*)</string>").find(it)?.groupValues?.get(1)?.trim().orEmpty() }
    .getOrElse("")

android {
    namespace = "com.ktw.circumvent"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.ktw.circumvent"
        minSdk = 26
        targetSdk = 36
        // Raise versionCode for every build that gets installed, and add it to ReleaseNotes.kt.
        versionCode = 6
        versionName = "1.1"
        buildConfigField("String", "KLIPY_API_KEY", "\"$klipyApiKey\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    // The dictionary of Word Hunt, the same file the functions use.
    sourceSets.getByName("main").assets.srcDir("../../firebase/functions/words")

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        // Firebase exceptions call android.text.TextUtils, which plain unit tests don't have.
        unitTests.isReturnDefaultValues = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation(project(":kraigkit"))

    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.navigation.compose)
    implementation(libs.androidx.activity.compose)

    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.graphics)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons)
    debugImplementation(libs.androidx.compose.ui.tooling)
    implementation(libs.androidx.emoji2)
    implementation(libs.androidx.emoji2.emojipicker)
    implementation(libs.androidx.media3.exoplayer)
    implementation(libs.androidx.media3.ui)
    implementation(libs.androidx.media3.transformer)
    implementation(libs.androidx.media3.effect)
    implementation(libs.androidx.camera.camera2)
    implementation(libs.androidx.camera.lifecycle)
    implementation(libs.androidx.camera.video)
    implementation(libs.androidx.camera.view)
    // The voice chat of Doodle Guess.
    implementation(libs.webrtc)

    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.coroutines.play.services)

    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.auth)
    implementation(libs.firebase.firestore)
    implementation(libs.firebase.functions)
    implementation(libs.firebase.storage)
    implementation(libs.firebase.messaging)
    implementation(libs.firebase.crashlytics)
    implementation(libs.firebase.appcheck)
    debugImplementation(libs.firebase.appcheck.debug)

    testImplementation(libs.junit)
    // Android's own org.json only works on a phone.
    testImplementation(libs.json)
    testImplementation(libs.kotlinx.coroutines.test)
}
