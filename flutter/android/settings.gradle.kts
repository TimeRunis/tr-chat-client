pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")

// Flutter 3.50.2 scans Gradle text and counts the AGP 8 fallback even on AGP 9.
// Backport fluttercandies/flutter_photo_manager#1451 to both published scripts.
// Keep the Pub cache untouched and use newer packages directly.
fun useBuiltInKotlinScript(name: String, version: String) {
    val plugin = findProject(":$name") ?: return
    val pkg = plugin.projectDir.parentFile
    if (pkg.name != "$name-$version") return

    val local = file(".gradle/built-in-kotlin/${pkg.name}")
    copy {
        from(pkg)
        into(local)
        include("pubspec.yaml", "android/src/**", "android/gradle.properties", "android/build.gradle")
        filesMatching("android/build.gradle") {
            filter { line: String ->
                line.replace("apply plugin: 'kotlin-android'", "project.pluginManager.apply('kotlin-android')")
            }
        }
    }
    plugin.projectDir = local.resolve("android")
}

if (providers.gradleProperty("android.builtInKotlin").orNull.toBoolean()) {
    useBuiltInKotlinScript("flutter_file_dialog", "3.3.6")
    useBuiltInKotlinScript("photo_manager", "3.12.0")
}
