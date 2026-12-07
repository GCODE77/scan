import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 구글 플레이 빌드 표시: `flutter build appbundle --dart-define=PLAY=true` 는 이 값을 gradle 속성
// "dart-defines"(base64, 쉼표 구분)로 넘겨 준다. 표시가 없으면 아래 모두 기존(GitHub 배포용 APK) 그대로.
val isPlayBuild: Boolean = (project.findProperty("dart-defines") as String?)
    ?.split(",")
    ?.any { String(Base64.getDecoder().decode(it), Charsets.UTF_8) == "PLAY=true" } == true
val keyPropsFile = rootProject.file("key.properties")
val keyProps = Properties()
if (keyPropsFile.exists()) keyPropsFile.reader(Charsets.UTF_8).use { keyProps.load(it) }
val usePlayKey = isPlayBuild && keyPropsFile.exists()
if (isPlayBuild && !keyPropsFile.exists()) {
    throw GradleException("PLAY=true 빌드에는 android/key.properties(업로드 키 정보)가 필요합니다. docs/play_release.md 참고")
}
android {
    namespace = "com.ygkim.book_scan"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // ota_update(앱 내 업데이트)에 필요
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // 이 앱은 arm64 폰용으로만 배포한다(--target-platform android-arm64). 번역 라이브러리 등 AAR 이
    // 다른 CPU용 .so(약 29MB)를 함께 넣지 않게 패키징에서 뺀다. (ndk.abiFilters 는 Flutter 설정에 덮여 효과 없었음)
    packaging {
        jniLibs {
            excludes += listOf("lib/x86_64/**", "lib/x86/**", "lib/armeabi-v7a/**")
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ygkim.book_scan"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (usePlayKey) {
            create("playUpload") {
                storeFile = file(keyProps.getProperty("storeFile"))
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
            }
        }
    }

    // 플레이판은 REQUEST_INSTALL_PACKAGES 를 manifest 병합에서 제거한다 (src/play/AndroidManifest.xml)
    if (isPlayBuild) {
        sourceSets.getByName("release").manifest.srcFile("src/play/AndroidManifest.xml")
    }

    buildTypes {
        release {
            // 기본(GitHub 배포용 APK)은 debug 키: 이전 릴리스와 서명이 같아야 앱 안 업데이트가 덮어쓰기로 설치된다.
            // 플레이 빌드(PLAY=true + key.properties)만 업로드 키로 서명한다.
            signingConfig = if (usePlayKey) signingConfigs.getByName("playUpload") else signingConfigs.getByName("debug")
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
    // 한국어 OCR 모델 (영어 등 라틴 문자도 함께 인식)
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    // 문서별 OCR 언어(중국어·일본어·데바나가리)는 앱에 묶지 않는다. 앱이 Google Play 서비스에 요청해 받는 비묶음 모듈
    // (클래스 이름은 묶음판과 같고 모델은 Play 서비스가 따로 받아 둔다). OcrModules.kt 참고.
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-chinese:16.0.1")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-japanese:16.0.1")
    implementation("com.google.android.gms:play-services-mlkit-text-recognition-devanagari:16.0.1")
    implementation("com.google.android.gms:play-services-base:18.5.0")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
