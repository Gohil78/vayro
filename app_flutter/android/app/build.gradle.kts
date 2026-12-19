plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Push notifications: the Firebase config is added at build time (GitHub secret
// GOOGLE_SERVICES_JSON → android/app/google-services.json). Without it the app
// still builds; notifications then only show while Vayro is running.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
} else {
    logger.warn("google-services.json not found: building without push notifications")
}

// Release signing from the same secrets as the old Capacitor workflow
// (ANDROID_KEYSTORE_FILE is the decoded ANDROID_KEYSTORE_BASE64). Use the SAME
// keystore as the current vayro.apk, or phones must uninstall the old app first.
val keystoreFile: String? = System.getenv("ANDROID_KEYSTORE_FILE")?.takeIf { it.isNotBlank() }

android {
    namespace = "com.gohil78.vayro"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true // needed by flutter_local_notifications
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Same id as the Capacitor app, so this installs as an update of it.
        applicationId = "com.gohil78.vayro"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Set from CI with --build-number / --build-name (see flutter-android.yml).
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystoreFile != null) {
            create("release") {
                storeFile = file(keystoreFile)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            // Signed when the keystore secrets exist; otherwise CI publishes an
            // unsigned APK artifact (debug keys locally so `flutter run --release` works).
            signingConfig = if (keystoreFile != null) signingConfigs.getByName("release") else if (System.getenv("CI") == "true") null else signingConfigs.getByName("debug")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
