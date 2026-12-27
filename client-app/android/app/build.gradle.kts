import java.util.Properties
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val hosted = providers.gradleProperty("dart-defines").orNull.orEmpty()
    .split(",").any { String(Base64.getDecoder().decode(it), Charsets.UTF_8) == "APP_BRAND=saysoh" }

// Run the same preflight as Xcode, before compiling any public binary.
val releaseDefines = providers.gradleProperty("dart-defines").orElse("")
val flutterProperties = Properties().apply {
    rootProject.file("local.properties").inputStream().use { load(it) }
}
val checkRelease = tasks.register<Exec>("checkReleaseSettings") {
    val sdk = flutterProperties.getProperty("flutter.sdk")
    workingDir(rootProject.projectDir.parentFile)
    environment("DART_DEFINES", releaseDefines.get())
    commandLine("$sdk/bin/dart", "tool/release.dart")
}
tasks.matching { it.name == "preReleaseBuild" || it.name == "compileFlutterBuildRelease" }
    .configureEach { dependsOn(checkRelease) }

android {
    namespace = "dev.ohpp.ohpp_client"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        manifestPlaceholders["clientName"] = if (hosted) "Saysoh" else "Participation"
        manifestPlaceholders["clientIcon"] = if (hosted) "@mipmap/ic_saysoh" else "@mipmap/ic_launcher"
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.ohpp.ohpp_client"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 29
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
