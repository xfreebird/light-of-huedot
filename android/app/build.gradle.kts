plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.ksp)
}

// Release signing and the build number come from the environment (see fastlane/SIGNING.md). Without them
// "assembleRelease" still builds, unsigned, and debug builds are not affected.
val uploadKeystore: String? = System.getenv("ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val buildNumber: Int = System.getenv("BUILD_NUMBER")?.toIntOrNull() ?: 1

android {
    // Where the code lives. The id the stores and devices know the app by is applicationId below.
    namespace = "com.lightofdot.app"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }

    defaultConfig {
        applicationId = "com.xfreebird.lightofhuedot"
        minSdk = 26
        targetSdk = 36
        versionCode = buildNumber
        versionName = "1.0.0"
    }

    signingConfigs {
        if (uploadKeystore != null) {
            create("release") {
                storeFile = file(uploadKeystore)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Signed with the upload key when ANDROID_KEYSTORE_PATH names it, unsigned otherwise.
            signingConfig = signingConfigs.findByName("release")
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }

    packaging {
        resources.excludes += "/META-INF/{AL2.0,LGPL2.1}"
    }

    // The sounds the built-in shows come with (spec/show-sound.md, section 5) are in the repository once, in
    // sounds/builtin, for every app. That folder's parent is an assets folder here, so the build puts them
    // into the app as builtin/<show id>.mp3 and nothing is copied into android/.
    sourceSets {
        getByName("main") {
            assets.srcDir(rootProject.file("../sounds"))
        }
    }
}

// The Kotlin compiler built into the Android plugin inherits JVM 17 from android.compileOptions.

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.kotlinx.coroutines.android)

    // Lets on-device assistants list, play and stop shows. The compiler writes the service that receives
    // their calls and the description of each function that the system indexes.
    implementation(libs.androidx.appfunctions)
    ksp(libs.androidx.appfunctions.compiler)

    // The player for a show's sound. The media session and the notification around it are the platform's own.
    implementation(libs.androidx.media3.exoplayer)

    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)

    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
    testImplementation(libs.org.json)
}
