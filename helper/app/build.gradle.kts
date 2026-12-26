import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "jp.hiroaki.bdbridge.helper"
    // Built against the same API and build-tools as the Android app, and targets it too. Play Protect warns of an app
    // put on a television by hand whose target is well behind the television's own Android, and a 2026 Google TV
    // BRAVIA was reported to refuse the helper at 33. What the target asks for in turn is in the manifest: the type
    // of the service, and the packages the helper may see.
    compileSdk = 36
    buildToolsVersion = "36.0.0"

    defaultConfig {
        applicationId = "jp.hiroaki.bdbridge.helper"
        // Android 7.0, the last version a 2015 BRAVIA was given (#213). Its guide store already shows an app holding
        // READ_TV_LISTINGS the searchable rows; what came later is asked for by version (Build.VERSION.SDK_INT).
        // Not lower: Android 6.0's store has the same rule but not recording_prohibited, which the helper read when this
        // was set, and before 6.0 the store shows an app its own rows alone.
        minSdk = 24
        targetSdk = 36
        versionCode = 3
        versionName = "0.1.2"
    }

    buildFeatures {
        buildConfig = true
    }

    // The release key lives outside the repository (README.md, ビルド): a properties file named by
    // RECBRIDGE_HELPER_KEYS, or ~/.config/recbridge-helper/key.properties, with storeFile, storePassword,
    // keyAlias and keyPassword. Without one the release build comes out unsigned, for anyone to sign with
    // a key of their own.
    val keys = (System.getenv("RECBRIDGE_HELPER_KEYS")
        ?: "${System.getProperty("user.home")}/.config/recbridge-helper/key.properties").let { file(it) }
    if (keys.isFile) {
        val properties = Properties().also { loaded -> keys.inputStream().use(loaded::load) }
        signingConfigs {
            create("release") {
                storeFile = keys.parentFile.resolve(properties.getProperty("storeFile"))
                storePassword = properties.getProperty("storePassword")
                keyAlias = properties.getProperty("keyAlias")
                keyPassword = properties.getProperty("keyPassword")
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            // Not shrunk: the APK is to read as the source does, and there is nothing to shrink away.
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("release")
        }
    }

    // One name for the file whatever the version: what the release is published as, so that the address of
    // the latest release (README.md, 入れ方) stays the same from one version to the next.
    applicationVariants.all {
        outputs.all {
            (this as com.android.build.gradle.internal.api.BaseVariantOutputImpl).outputFileName =
                if (buildType.name == "debug") "recbridge-helper-debug.apk" else "recbridge-helper.apk"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
}

// Nothing goes into the APK, on purpose: the platform's own HTTP, JSON and content APIs are enough, and a helper
// that a reader can audit in one sitting is part of what it promises (see README.md). The tests alone use JUnit, and
// org.json's own implementation, which stands in on the computer for the one Android has: they run on the computer
// (./gradlew test) over the parts that are plain Kotlin (app/src/test), all but what reaches the television.
dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}

// The samples of the helper's answers, which the app's tests read too (docs/port/helper.json): ContractTest makes each
// of them from its inputs. An input of the tests, so that a change to the file alone runs them again.
tasks.withType<Test>().configureEach {
    val samples = rootProject.file("../docs/port/helper.json")
    inputs.file(samples).withPropertyName("helperSamples").withPathSensitivity(PathSensitivity.NONE)
    systemProperty("recbridge.contract", samples.absolutePath)
}
