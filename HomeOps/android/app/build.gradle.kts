import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing. android/key.properties is not part of the source tree
// (see android/.gitignore); it points at the release keystore. Without it the
// release build falls back to the debug key, which is only suitable for local
// testing because such an APK cannot be updated by a properly signed one.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
} else {
    logger.warn("HomeOps: android/key.properties not found; release build is signed with the DEBUG key.")
}

// Package native code only for the CPU types Flutter was asked to build for.
// "flutter build apk --target-platform android-arm,android-arm64" reaches
// Gradle as the property "target-platform"; without this filter the jni
// plugin's own library (libdartjni.so) was still packaged for x86_64 in the
// ARM-only release APK. Without the property (plain IDE builds) nothing is
// filtered.
val flutterTargetAbis: List<String> =
    (findProperty("target-platform") as String?)
        ?.split(",")
        ?.mapNotNull {
            when (it.trim()) {
                "android-arm" -> "armeabi-v7a"
                "android-arm64" -> "arm64-v8a"
                "android-x64" -> "x86_64"
                "android-x86" -> "x86"
                else -> null
            }
        }
        ?: emptyList()

android {
    namespace = "com.homeops.homeops"
    // flutter_local_notifications (messages and reminders) needs at least 37.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Needed by flutter_local_notifications for planned notifications on
        // older Android versions.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.homeops.homeops"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Version code and name come from pubspec.yaml.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        if (flutterTargetAbis.isNotEmpty()) {
            // The Flutter Gradle plugin has already filled this list with all
            // of its CPU types (including x86_64), so replace it, don't add.
            ndk {
                abiFilters.clear()
                abiFilters.addAll(flutterTargetAbis)
            }
        }
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // 1.8.0 updates: FileProvider hands the downloaded APK to the installer
    // (the plugins already bring this library; Gradle takes the newest).
    implementation("androidx.core:core:1.13.1")
}
