import java.util.Base64

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Binary assets (launcher PNGs and the jump3r JAR) are stored as base64 text in
// `bundled_assets/` so the public source repository stays text-only. This task
// decodes them into the build directory before Android resources and Kotlin sources are compiled.
val bundledAssetsRoot = layout.projectDirectory.dir("bundled_assets")
val generatedBundledRoot = layout.buildDirectory.dir("generated/bundled")

val decodeBundledAssets by tasks.registering {
    group = "build"
    description = "Decodes bundled base64 resources and libraries into the build directory"
    inputs.dir(bundledAssetsRoot)
    outputs.dir(generatedBundledRoot)
    doLast {
        val src = bundledAssetsRoot.asFile
        val out = generatedBundledRoot.get().asFile
        if (out.exists()) out.deleteRecursively()
        out.mkdirs()
        if (src.exists()) {
            src.walkTopDown()
                .filter { it.isFile && it.name.endsWith(".b64") }
                .forEach { file ->
                    val rel = file.relativeTo(src).path.removeSuffix(".b64")
                    val dest = File(out, rel)
                    dest.parentFile.mkdirs()
                    dest.writeBytes(Base64.getDecoder().decode(file.readText(Charsets.US_ASCII)))
                }
        }
    }
}

android {
    namespace = "com.chenglu.recorder"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.chenglu.recorder"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Signed with the debug key for local installation; see README for release signing.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    sourceSets {
        getByName("main") {
            res.srcDir(File(generatedBundledRoot.get().asFile, "res"))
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

tasks.named("preBuild") {
    dependsOn(decodeBundledAssets)
}

dependencies {
    // Pure Java LAME (jump3r) MP3 encoder — only its mp3/mpg core is used, no javax.sound.
    implementation(files(File(generatedBundledRoot.get().asFile, "libs/jump3r-1.0.5.jar")))
}