plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.q_pro"
    compileSdk = flutter.compileSdkVersion
    // The Cactus engine wrapper (src/main/cpp) is built with this NDK;
    // flutter.ndkVersion defaults lower.
    //
    // 30, not 29: Cactus' armeabi-v7a archive is compiled against a newer
    // libc++ than NDK 29 ships, so linking it there fails on
    // `std::__ndk1::__hash_memory`. NDK 30 links both ABIs.
    ndkVersion = "30.0.14904198"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Turns Cactus' prebuilt libcactus.a into the libcactus_engine.so that
    // core/services/cactus_engine.dart opens over FFI. See
    // src/main/cpp/CMakeLists.txt for why the wrapper is needed at all.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.q_pro"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // The Cactus engine requires API 24+.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion

        // Only the two ABIs Cactus publishes a prebuilt archive for. Both
        // filters are needed and they do different jobs: `ndk.abiFilters`
        // picks what goes in the APK, while the CMake one picks what is
        // compiled — without the latter the NDK still configures x86_64 (the
        // emulator) and fails with no libs/x86_64/libcactus.a to find.
        //
        // The practical cost is that the app no longer runs on an x86_64
        // emulator; dictation has to be tested on a real phone, which it did
        // anyway for the microphone.
        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a")
        }

        externalNativeBuild {
            cmake {
                abiFilters += listOf("arm64-v8a", "armeabi-v7a")
                // The engine throws, so it needs a C++ runtime; static keeps
                // it inside libcactus_engine.so rather than adding a second
                // .so to the APK.
                arguments += listOf("-DANDROID_STL=c++_static")
                cppFlags += "-std=c++17"
            }
        }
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
