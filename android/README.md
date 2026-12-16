# VendorConnect — Android

Kotlin single-Activity WebView wrapper around the live VendorConnect web app.

- Package id: `com.akashrahman.vendorconnect`
- App name: VendorConnect
- Version: versionCode 1, versionName 1.0
- Min SDK 23 (Android 6.0), target/compile SDK 35

## Change the web app URL

The live URL is one constant in
`app/src/main/java/com/akashrahman/vendorconnect/MainActivity.kt`:

```kotlin
const val APP_URL = "https://vendorconnect.pages.dev" // TODO: final Cloudflare URL
```

Change that one line when the final Cloudflare address is known.

## Features

- JavaScript + DOM storage enabled (login session persists)
- Visiting-card upload: gallery picker and camera capture
  (`onShowFileChooser`, runtime camera permission, FileProvider)
- `tel:`, `mailto:`, `sms:`, `https://wa.me` links open in external apps
- Back button walks WebView history first
- Pull-to-refresh
- Dark-green (#061d16) splash/loading screen and an offline error page
  with a Retry button

## Build

```bash
cd android
./gradlew assembleDebug
# APK: app/build/outputs/apk/debug/app-debug.apk
```

GitHub Actions (`.github/workflows/build-apk.yml`) builds this on every push
to `main` and publishes it to the `apk-latest` release as `VendorConnect.apk`.

## Signing — read before distributing

Builds currently use **debug signing**. That makes the APK installable, but:

1. Before public distribution, create a release keystore, store it outside
   this repo, pass it to GitHub Actions through secrets, and sign release
   builds with it.
2. Once a user installs any build, **all future updates must use the same
   signing identity** or Android will block the update and the user would
   have to uninstall first (losing local app data).

No keystore or passwords are committed to this repository.
