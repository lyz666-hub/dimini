import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.dimini.dimini_app"
    // permission_handler / receive_sharing_intent 要求 compileSdk ≥ 37
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    // 按 CPU 架构拆分 APK：每个包只带一套 FFmpeg 核心，体积约为总包的 1/3
    splits {
        abi {
            isEnable = true
            reset()
            include("arm64-v8a", "armeabi-v7a", "x86_64")
            isUniversalApk = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.dimini.dimini_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = (keystoreProperties["storeFile"] as String?)?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // 没有签名配置时退回 debug 签名，保证 flutter run --release 仍可用
            signingConfig = if (keystorePropertiesFile.exists())
                signingConfigs.getByName("release")
            else
                signingConfigs.getByName("debug")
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
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    // PDF 文字坐标（用于 PDF→Word 表格重建），Maven Central 上的 PDFBox Android 移植版
    implementation("com.tom-roush:pdfbox-android:2.0.27.0")

    // ---- 7z / rar 原生解压（ArchiveBridge.kt，通道 dimini/archive）----
    // 7z 解码：选 1.21 而不是更高版本，因为 1.26+ 的 SevenZFile 依赖 commons-io 2.16
    // 与大量 java.nio.file，在 minSdk 24 上会崩；1.21 已足够解 LZMA/LZMA2/BCJ/PPMd。
    implementation("org.apache.commons:commons-compress:1.21")
    // commons-compress 1.21 的 pom 把 xz 标成 optional，但 7z 的 LZMA/LZMA2 解码
    // 在 1.21 里仍走 org.tukaani.xz，必须显式带上，否则解 7z 会 NoClassDefFoundError。
    implementation("org.tukaani:xz:1.9")
    // rar 解压（纯 Java，RAR4 + 部分 RAR5）
    implementation("com.github.junrar:junrar:7.5.5")
}
