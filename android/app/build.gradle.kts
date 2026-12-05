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
        versionName = "0.1"
        // The Swift side is built for arm64 alone for now (core/build.gradle).
        ndk { abiFilters += "arm64-v8a" }
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    buildFeatures { compose = true }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            // No release key yet: `-PsignWithDebugKey` signs a release build with the debug key to try it on a device.
            if (project.hasProperty("signWithDebugKey")) signingConfig = signingConfigs.getByName("debug")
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
