plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Firebase config: parent drops google-services.json into android/app/
// (from the Firebase console) before pushing. Applying the plugin only
// when the file exists keeps local/CI builds green until then; push
// notifications activate automatically once the file is present.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.akashrahman.vendorconnect"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.akashrahman.vendorconnect"
        minSdk = 23
        targetSdk = 35
        versionCode = 2
        versionName = "2.2"
    }

    buildTypes {
        release {
            // TODO(signing): debug signing for now so the APK is installable.
            // Add a release keystore (outside the repo, via CI secrets) before
            // public distribution, and keep the same signing identity for
            // every update. See ../README.md.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.13.1")
    implementation("androidx.swiperefreshlayout:swiperefreshlayout:1.1.0")
    // Push notifications (FCM). BOM pins matching Firebase versions.
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-messaging")
}
