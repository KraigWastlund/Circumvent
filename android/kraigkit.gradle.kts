// Builds the shared kit in kraigkit/ (a git submodule) for this app. The kit's own build.gradle.kts sets
// kotlinOptions.jvmTarget, which this app's Kotlin version no longer accepts. Once the kit uses
// compilerOptions, delete this file and its line in settings.gradle.kts. Until then, keep the
// dependencies the same as the kit's.
plugins {
    id("com.android.library")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.ktw.kraigkit"
    compileSdk = 36

    defaultConfig {
        minSdk = 26
        consumerProguardFiles("consumer-rules.pro")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.foundation:foundation")
    // [A25] FileProvider for share cards; IntentCompat.
    implementation("androidx.core:core-ktx:1.15.0")

    // [A23] Play Billing (KraigStoreKit stand-in); only PlayBillingGateway touches it. Play requires
    // Billing Library 8+ for new apps and updates from 31 Aug 2026.
    implementation("com.android.billingclient:billing:9.1.0")

    // [A26] KraigAppCheck: Firebase App Check with the Play Integrity provider (release). The debug
    // provider is the host's debug-only dependency, so it never ships in a release build.
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-appcheck")
    implementation("com.google.firebase:firebase-appcheck-playintegrity")
    // [A27] KraigCrashlytics: only LiveCrashlytics touches it (no user id, collection from the host).
    implementation("com.google.firebase:firebase-crashlytics")
    // [A28] KraigRating: Play In-App Review (the requestReview stand-in); only PlayReviewGateway touches it.
    implementation("com.google.android.play:review:2.0.2")

    testImplementation("junit:junit:4.13.2")
    // [A29] the real org.json for JVM tests (android.jar's is a stub); the App Store lookup + cache parse JSON.
    testImplementation("org.json:json:20240303")
}
