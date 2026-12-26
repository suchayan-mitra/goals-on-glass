import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key can stay outside the project. See docs/releasing.md.
val signingFile = rootProject.file(System.getenv("GOALS_KEY_PROPERTIES") ?: "key.properties")
val releaseKeys = Properties()
if (signingFile.isFile) signingFile.inputStream().use { releaseKeys.load(it) }

android {
    namespace = "org.goalsonglass.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }
    defaultConfig {
        applicationId = "org.goalsonglass.app"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    if (signingFile.isFile) {
        signingConfigs {
            create("distribution") {
                keyAlias = releaseKeys.getProperty("keyAlias")
                keyPassword = releaseKeys.getProperty("keyPassword")
                storeFile = rootProject.file(releaseKeys.getProperty("storeFile"))
                storePassword = releaseKeys.getProperty("storePassword")
            }
        }
        buildTypes.getByName("release").signingConfig = signingConfigs.getByName("distribution")
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Reads the TV code on phones, without a camera permission. See BoardScanner.kt.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
}
