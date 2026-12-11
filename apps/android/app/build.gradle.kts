plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("org.jetbrains.kotlin.plugin.serialization")
    id("com.google.gms.google-services")
}

android {
    namespace = "app.veil.mobile"
    compileSdk = 35

    defaultConfig {
        applicationId = "app.veil.mobile"
        minSdk = 26
        targetSdk = 35
        versionCode = 3234
        versionName = "3.2.34"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        // Sideload builds use the standard debug key unless a real keystore is
        // supplied. Empty GitHub secrets must fall back to the defaults rather
        // than an empty alias/password.
        fun envOr(name: String, fallback: String): String =
            System.getenv(name)?.takeIf { it.isNotBlank() } ?: fallback
        create("release") {
            storeFile = file(envOr("VEIL_KEYSTORE", "${System.getProperty("user.home")}/.android/debug.keystore"))
            storePassword = envOr("VEIL_KEYSTORE_PASSWORD", "android")
            keyAlias = envOr("VEIL_KEY_ALIAS", "androiddebugkey")
            keyPassword = envOr("VEIL_KEY_PASSWORD", "android")
        }
    }

    val verboseLogs = (project.findProperty("veilVerboseLogs") as String?)?.toBoolean() ?: false
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName("release")
            // Production APK targets 64-bit ARM phones; the debug build keeps
            // all four ABIs for emulators.
            ndk { abiFilters += listOf("arm64-v8a") }
            buildConfigField("boolean", "VEIL_VERBOSE_LOGS", verboseLogs.toString())
        }
        // Keep the production application id for debug builds too. Firebase's
        // google-services.json only registers app.veil.mobile, and a ".debug"
        // suffix made processDebugGoogleServices fail the whole CI build.
        debug {
            isMinifyEnabled = false
            buildConfigField("boolean", "VEIL_VERBOSE_LOGS", "true")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.systemProperty(
                    "robolectric.dependency.repo.url",
                    "https://maven-central.storage-download.googleapis.com/maven2/",
                )
                it.systemProperty("robolectric.dependency.repo.id", "google-maven-central")
                it.systemProperty("roborazzi.test.record", "true")
            }
        }
    }
}

kotlin {
    jvmToolchain(17)
}

dependencies {
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.security:security-crypto:1.1.0-alpha06")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.7.3")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("io.coil-kt:coil-video:2.7.0")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-ui:1.5.1")
    implementation("androidx.browser:browser:1.8.0")
    implementation("com.google.firebase:firebase-messaging:24.1.0")
    implementation("io.github.webrtc-sdk:android-prefixed:125.6422.07")
    debugImplementation("androidx.compose.ui:ui-tooling")
    androidTestImplementation(platform("androidx.compose:compose-bom:2024.12.01"))
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.uiautomator:uiautomator:2.3.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    testImplementation(platform("androidx.compose:compose-bom:2024.12.01"))
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("androidx.test:core:1.6.1")
    testImplementation("androidx.test.ext:junit:1.2.1")
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation("io.github.takahirom.roborazzi:roborazzi:1.26.0")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-compose:1.26.0")
    testImplementation("io.github.takahirom.roborazzi:roborazzi-junit-rule:1.26.0")
}
