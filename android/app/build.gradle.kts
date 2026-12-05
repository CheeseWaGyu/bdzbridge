import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "jp.hiroaki.bdbridge"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    // Named so that a release build strips the Swift libraries' symbols: about half of what they weigh.
    ndkVersion = "30.0.16248370"

    defaultConfig {
        applicationId = "jp.hiroaki.bdbridge"
        // The Swift SDK for Android's floor.
        minSdk = 28
        targetSdk = 36
        versionCode = 1
        // The iOS app's version, which the same model goes out in on both. Raised by 1 for every upload to Play.
        versionName = "0.5.1"
        // The Swift side is built for arm64 alone for now (core/build.gradle).
        ndk { abiFilters += "arm64-v8a" }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildFeatures { compose = true }

    // The upload key lives outside the repository, as the helper's does: a properties file named by
    // RECBRIDGE_ANDROID_KEYS, or ~/.config/recbridge-android/key.properties, with storeFile, storePassword, keyAlias
    // and keyPassword. Google Play signs what it hands out with a key of its own (Play App Signing); this one only
    // tells Play that the upload is the developer's. Without one a release build comes out unsigned.
    val keys = (System.getenv("RECBRIDGE_ANDROID_KEYS")
        ?: "${System.getProperty("user.home")}/.config/recbridge-android/key.properties").let { file(it) }
    if (keys.isFile) {
        val properties = Properties().also { loaded -> keys.inputStream().use(loaded::load) }
        signingConfigs {
            create("release") {
                storeFile = keys.parentFile.resolve(properties.getProperty("storeFile"))
                storePassword = properties.getProperty("storePassword")
                keyAlias = properties.getProperty("keyAlias")
                keyPassword = properties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // `-PsignWithDebugKey` signs a release build with the debug key, to try one on a device without the
            // upload key.
            signingConfig = if (project.hasProperty("signWithDebugKey")) signingConfigs.getByName("debug")
                else signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

dependencies {
    implementation(project(":core"))
    implementation(platform("androidx.compose:compose-bom:2024.09.03"))
    implementation("androidx.compose.material3:material3")
    // The Material icons the screens draw beyond the few in material3 itself; a release build keeps only those used.
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.activity:activity-compose:1.9.2")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.6")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.8.1")
    // The overnight run (Night.kt). 2.9 builds against API 34; 2.11 asks for 35.
    implementation("androidx.work:work-runtime-ktx:2.9.1")

    androidTestImplementation(platform("androidx.compose:compose-bom:2024.09.03"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.work:work-testing:2.9.1")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
