import java.util.Properties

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

// Release signing, first match wins:
// 1. GitHub secrets ANDROID_KEYSTORE_BASE64 / KEYSTORE_PASSWORD / KEY_ALIAS / KEY_PASSWORD
//    (the workflow decodes the keystore and sets ANDROID_KEYSTORE_FILE).
// 2. android/ci-signing/signing.properties + its .jks (committed so CI can sign
//    while the secrets are not set; see README-FLUTTER.md "Signing").
// 3. Otherwise: debug keys locally, unsigned on CI.
// Always sign with the SAME key, or phones must uninstall the app before updating.
val keystoreFile: String? = System.getenv("ANDROID_KEYSTORE_FILE")?.takeIf { it.isNotBlank() }
val ciSigningProps = Properties().apply {
    val f = rootProject.file("ci-signing/signing.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val ciStoreFile: File? = ciSigningProps.getProperty("storeFile")?.let { rootProject.file("ci-signing/$it") }?.takeIf { it.exists() }
val hasReleaseKey = keystoreFile != null || ciStoreFile != null

android {
    namespace = "com.gohil78.vayro"
    compileSdk = 37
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
        // Phones only (1.0.14): drop the x86 64-bit build (emulators / Chromebooks), which made
        // vayro.apk ~40 MB bigger. 32-bit armeabi-v7a stays for older phones.
        ndk { abiFilters += listOf("armeabi-v7a", "arm64-v8a") }
    }

    // Native libraries compressed inside the APK (extractNativeLibs=true), the
    // classic layout every Android installer and file manager handles. The
    // uncompressed/page-aligned layout (extractNativeLibs=false) made the APK
    // ~115 MB and is a known cause of "App not installed as package appears to
    // be invalid" when the APK is opened from a browser download / file manager.
    packaging {
        jniLibs { useLegacyPackaging = true }
    }

    signingConfigs {
        if (keystoreFile != null) {
            create("release") {
                storeFile = file(keystoreFile)
                storePassword = System.getenv("KEYSTORE_PASSWORD")
                keyAlias = System.getenv("KEY_ALIAS")
                keyPassword = System.getenv("KEY_PASSWORD")
                // v1 (JAR) + v2 + v3, same key as before: some installers and
                // file managers still check the v1 signature on a fresh install.
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        } else if (ciStoreFile != null) {
            create("release") {
                storeFile = ciStoreFile
                storePassword = ciSigningProps.getProperty("storePassword")
                keyAlias = ciSigningProps.getProperty("keyAlias")
                keyPassword = ciSigningProps.getProperty("keyPassword")
                // v1 (JAR) + v2 + v3, same key as before: some installers and
                // file managers still check the v1 signature on a fresh install.
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            // Release key when there is one (see above); otherwise CI makes an
            // unsigned APK artifact (debug keys locally so `flutter run --release` works).
            signingConfig = if (hasReleaseKey) signingConfigs.getByName("release") else if (System.getenv("CI") == "true") null else signingConfigs.getByName("debug")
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
    // local_auth: the biometric prompt needs an AppCompat LaunchTheme (Android 8 and below)
    implementation("androidx.appcompat:appcompat:1.7.1")
}

flutter {
    source = "../.."
}
