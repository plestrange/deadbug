plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.plestrange.deadbug"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.plestrange.deadbug"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Health Connect's client library needs 26.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Release builds are signed with the upload key in ~/.config/deadbug/ (CI fetches it
    // from Secret Manager into the same place; see infra/phone.tf). Without it, they fall
    // back to the debug key, so `flutter run --release` still works on another machine.
    val keyDir = file("${System.getProperty("user.home")}/.config/deadbug")
    val uploadKey = keyDir.resolve("android-upload.p12")
    val uploadPassword = keyDir.resolve("android-upload.password")
    signingConfigs {
        if (uploadKey.exists() && uploadPassword.exists()) {
            create("upload") {
                storeFile = uploadKey
                storeType = "PKCS12"
                storePassword = uploadPassword.readText().trim()
                keyAlias = "upload"
                keyPassword = storePassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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
    // Reading runs that Garmin Connect writes to Health Connect.
    implementation("androidx.health.connect:connect-client:1.1.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    // The import every 15 minutes with the app closed.
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    // Making Firebase's default app once per process (FirebaseSetup.kt). The BoM is
    // firebase_core's own, from its android/gradle.properties: keep them in step.
    implementation(platform("com.google.firebase:firebase-bom:35.1.0"))
    implementation("com.google.firebase:firebase-common")
    // Unit tests of the plain logic (./gradlew :app:testDebugUnitTest).
    testImplementation("junit:junit:4.13.2")
}
