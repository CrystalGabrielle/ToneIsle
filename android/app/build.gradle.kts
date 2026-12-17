plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// ffmpeg-kit 官方产物已从 Maven Central 下架，LGPL 版经阿里云公共镜像获取。
// 参见 docs/PRD.md §8.2 备注：正式版迁移到自编译 FFmpeg 或 MediaCodec 方案。
repositories {
    maven { url = uri("https://maven.aliyun.com/repository/public") }
    maven { url = uri("https://maven.aliyun.com/repository/google") }
    google()
    mavenCentral()
}

android {
    namespace = "com.toneisle.toneisle"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.toneisle.toneisle"
        // 音屿 PRD §7.3：Android 8.0+（分区存储 / SAF 覆盖写回）
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // 首版仅保留主流 ABI，控制含 FFmpeg so 的包体积。
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }
    }

    buildTypes {
        release {
            // TODO(M4): 配置正式签名，当前使用 debug 签名以便 `flutter run --release`。
            signingConfig = signingConfigs.getByName("debug")
        }
    }

}

dependencies {
    // FFmpeg 音频引擎（LGPL，含 libmp3lame / aac / flac / vorbis），支持 SAF URI 读写。
    implementation("com.arthenica:ffmpeg-kit-audio:6.0-2")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
