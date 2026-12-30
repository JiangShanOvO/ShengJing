plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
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
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    // Pure Java LAME (jump3r) MP3 encoder — only its mp3/mpg core is used, no javax.sound.
    implementation(files("libs/jump3r-1.0.5.jar"))
    // 哼作 V0.1 本地 Transformer 推理（模型随 assets 打包，离线运行）
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    // 原生层纯函数单测（采样器 / 解码），跑在 JVM 上不依赖设备。
    testImplementation("junit:junit:4.13.2")
}