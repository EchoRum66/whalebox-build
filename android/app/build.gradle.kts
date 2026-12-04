import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 签名：仓库里只放 key.properties 的模板，真实密码与 keystore 由 CI Secrets
// 或本地 tooling/gen-keystore.sh 生成后注入（两者都在 .gitignore 里）。
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
val hasReleaseKeystore = keystorePropertiesFile.exists() &&
    keystoreProperties.getProperty("storeFile") != null &&
    rootProject.file(keystoreProperties.getProperty("storeFile")!!).exists()

android {
    namespace = "io.github.echorum66.whalebox"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications 用了 java.time 等 Java 8+ API，
        // 在 minSdk 24 上必须开 core library desugaring，否则 AAR 元数据检查直接失败。
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.echorum66.whalebox"
        // permission_handler / mobile_scanner / webview_flutter 的实际下限。
        // 用 24 而不是 flutter 默认值，是为了和 CI 上验证过的一致。
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // 只编目标 ABI 的 native 代码。
        //
        // `flutter build --target-platform` 只决定 Dart AOT 的 ABI，插件自己的
        // CMake（这里的 jni 来自 mobile_scanner）默认会把四个 ABI 全编一遍：
        // 时间翻倍，而且任何一个 ABI 失败整个包就出不来。
        //
        // 两条互斥的路：
        //  * 带 --split-per-abi 时，Flutter 会传 -Psplit-per-abi=true 并让 AGP
        //    自己开 splits；此时**不能**再写 ndk.abiFilters，AGP 会直接报
        //    "Conflicting configuration : 'arm64-v8a' in ndk abiFilters cannot be
        //    present when splits abi filters are set"。
        //  * 不带时走 abiFilters 单 ABI 单包。
        val requestedAbi = when (project.findProperty("target-platform")?.toString()) {
            "android-arm64" -> "arm64-v8a"
            "android-arm" -> "armeabi-v7a"
            "android-x64" -> "x86_64"
            "android-x86" -> "x86"
            else -> null
        }
        val splitPerAbi = project.findProperty("split-per-abi")?.toString() == "true"
        if (requestedAbi != null) {
            if (splitPerAbi) {
                splits {
                    abi {
                        isEnable = true
                        reset()
                        include(requestedAbi)
                        isUniversalApk = false
                    }
                }
            } else {
                ndk {
                    abiFilters += listOf(requestedAbi)
                }
            }
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile")!!)
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // 没有 keystore 时退回 debug 签名：日常 `flutter run --release`
            // 仍然可用，但产物不能上架——CI 里由 Secrets 提供真签名。
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    packaging {
        // 内置中文字体子集与 sherpa 之类的 so 不要被重复压缩影响启动。
        jniLibs {
            useLegacyPackaging = false
        }
    }

    lint {
        // assembleRelease 默认会跑 lintVitalRelease；本机 JDK 17 + AGP 9.3.1 下
        // LintDriver 在 ScanResult 阶段抛 RuntimeException 直接把构建打掉。
        // 静态检查交给 CI 单独跑，不挡出包。
        checkReleaseBuilds = false
        abortOnError = false
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // 配合 isCoreLibraryDesugaringEnabled：把 java.time / java.util.stream
    // 之类的 API 在低版本 Android 上补出来。
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

flutter {
    source = "../.."
}
