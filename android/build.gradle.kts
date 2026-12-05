// The newest 8.x plugin and the Kotlin whose tested range reaches it (kotlinlang.org's compatibility table:
// Kotlin 2.3.0 with AGP up to 8.13.0, Gradle up to 9.0.0), and the Gradle AGP 8.13 asks for at least (8.13), in
// the wrapper. AGP 8.13 builds for API 36, which Google Play asks a new app to target. The helper's build has the
// same three.
plugins {
    id("com.android.application") version "8.13.0" apply false
    id("com.android.library") version "8.13.0" apply false
    id("org.jetbrains.kotlin.android") version "2.3.0" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.0" apply false
}
