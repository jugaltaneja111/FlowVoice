import java.net.URI
import java.security.MessageDigest

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

// The speech engine is not on a Maven repository. Downloaded once, checked, and kept out of git.
val engine = layout.projectDirectory.file("libs/sherpa-onnx.aar").asFile
val getSpeechEngine by tasks.registering {
    val url = "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/sherpa-onnx-static-link-onnxruntime-1.13.8.aar"
    val want = "b22c3fc1b6a45666d28892bb2f7694beeb77a8362d7ebd77c1a5431ec9435471"
    val target = engine
    outputs.file(target)
    doLast {
        fun hash() = MessageDigest.getInstance("SHA-256").digest(target.readBytes()).joinToString("") { "%02x".format(it) }
        if (target.exists() && hash() == want) return@doLast
        target.parentFile.mkdirs()
        URI(url).toURL().openStream().use { input -> target.outputStream().use { input.copyTo(it) } }
        if (hash() != want) { target.delete(); error("The speech engine does not match its checksum.") }
    }
}

// A lasting signing key comes from the build environment only. Without one the build is signed with a throwaway test key.
val keyFile: String? = System.getenv("ANDROID_KEYSTORE_FILE")?.takeIf { it.isNotBlank() }

android {
    namespace = "com.jugaltaneja.flowvoice"
    compileSdk = 36
    ndkVersion = System.getenv("ANDROID_NDK_VERSION") ?: "28.2.13676358"
    defaultConfig {
        applicationId = "com.jugaltaneja.flowvoice"
        minSdk = 30
        targetSdk = 36
        versionCode = 6
        versionName = "0.4.0"
        // The account server. The emulator checks use a stand-in on their own computer, which has no https.
        val cloud = project.findProperty("cloud") as String? ?: "https://oarhlbcioaaqxbndrfff.supabase.co"
        buildConfigField("String", "CLOUD", "\"$cloud\"")
        // Empty for the real speech and text services. The same checks use a stand-in for those too.
        buildConfigField("String", "SPEECH", "\"${project.findProperty("speech") ?: ""}\"")
        manifestPlaceholders["cleartext"] = (cloud == "http://10.0.2.2:8787").toString()
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        externalNativeBuild { cmake { arguments += "-DANDROID_STL=none" } }
        // Phones use arm64. The emulator checks add x86_64.
        ndk { abiFilters += (project.findProperty("abis") as String? ?: "arm64-v8a").split(",") }
    }
    signingConfigs {
        if (keyFile != null) create("lasting") {
            storeFile = file(keyFile)
            storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("ANDROID_KEY_ALIAS")
            keyPassword = System.getenv("ANDROID_KEY_PASSWORD")?.takeIf { it.isNotBlank() } ?: System.getenv("ANDROID_KEYSTORE_PASSWORD")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("lasting") ?: signingConfigs.getByName("debug")
        }
    }
    externalNativeBuild { cmake { path = file("src/main/cpp/CMakeLists.txt") } }
    buildFeatures { compose = true; aidl = true; buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    // The same word list as the iPhone app.
    sourceSets["main"].assets.srcDir(layout.buildDirectory.dir("shared-words"))
    // The paragraph model, which get-tinyasr.sh leaves beside the engine.
    sourceSets["main"].assets.srcDir("libs/tinyasr/assets")
    lint { warningsAsErrors = false; abortOnError = true }
    packaging { jniLibs.useLegacyPackaging = false }
}
kotlin { compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) } }

val copyWords by tasks.registering(Copy::class) {
    from(rootProject.file("../Packages/FlowVoiceCore/Sources/FlowVoiceCore/Resources/Words.tsv"))
    into(layout.buildDirectory.dir("shared-words"))
}
tasks.named("preBuild") { dependsOn(getSpeechEngine, copyWords) }

dependencies {
    implementation(files(engine))
    implementation(platform("androidx.compose:compose-bom:2025.09.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.core:core:1.17.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    // For the live connection to ElevenLabs. Android has none of its own.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}
