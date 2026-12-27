// Root build: plugin versions live in gradle/libs.versions.toml; the app module applies them.
plugins {
    alias(libs.plugins.android.application) apply false
    // Not applied anywhere: it only puts this Kotlin Gradle plugin version on the build classpath, so the
    // Kotlin compiler built into the Android plugin matches the Compose compiler plugin below.
    alias(libs.plugins.kotlin.jvm) apply false
    alias(libs.plugins.kotlin.compose) apply false
    alias(libs.plugins.ksp) apply false
}
