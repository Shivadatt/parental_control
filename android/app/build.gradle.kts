import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing is opt-in: android/key.properties is gitignored and never
// committed. Release builds fail closed when signing properties or the keystore
// file are absent — release builds must never fall back to the debug keystore.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasKeystoreFile = keystorePropertiesFile.exists()
if (hasKeystoreFile) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val signingPropertyNames = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val missingSigningProperties =
    signingPropertyNames.filter { keystoreProperties.getProperty(it).isNullOrBlank() }
val configuredStoreFilePath = keystoreProperties.getProperty("storeFile")?.trim()
val configuredKeystoreFile =
    if (!configuredStoreFilePath.isNullOrBlank()) file(configuredStoreFilePath) else null
val hasReleaseKeystoreFile = configuredKeystoreFile?.exists() == true
val hasReleaseSigning =
    hasKeystoreFile && missingSigningProperties.isEmpty() && hasReleaseKeystoreFile

val releaseSigningFailureReason: String? = when {
    !hasKeystoreFile ->
        "android/key.properties not found (copy android/key.properties.example and provision android/app/upload-keystore.jks)."
    missingSigningProperties.isNotEmpty() ->
        "android/key.properties is missing ${missingSigningProperties.joinToString(", ")}."
    !hasReleaseKeystoreFile ->
        "Configured release keystore file was not found at '$configuredStoreFilePath'."
    else -> null
}

if (releaseSigningFailureReason != null) {
    logger.warn(
        "WARNING: release signing is not configured ($releaseSigningFailureReason) " +
            "Release builds will fail closed."
    )
}

android {
    namespace = "com.parentcontrol.parent_control"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.parentcontrol.parent_control"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildFeatures {
        buildConfig = true
    }

    buildTypes {
        debug {
            buildConfigField("long", "USAGE_UPLOAD_INTERVAL_MS", "120000L")
        }
        release {
            buildConfigField("long", "USAGE_UPLOAD_INTERVAL_MS", "3600000L")
            // Fail closed: never fall back to debug signing for release builds.
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                null
            }
        }
    }
}

gradle.taskGraph.whenReady {
    val requiresReleaseSigning = allTasks.any { task ->
        task.project == project &&
            task.name.contains("Release") &&
            (task.name.startsWith("assemble") ||
                task.name.startsWith("bundle") ||
                task.name.startsWith("package") ||
                task.name.startsWith("sign") ||
                task.name.startsWith("validateSigning"))
    }
    if (requiresReleaseSigning && !hasReleaseSigning) {
        throw GradleException(
            "Release signing is not configured and debug-signing fallback is disabled. " +
                (releaseSigningFailureReason ?: "Provision android/key.properties and keystore.")
        )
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
    implementation("androidx.security:security-crypto:1.1.0")
    implementation("androidx.core:core-ktx:1.17.0")
    testImplementation("junit:junit:4.13.2")
}
