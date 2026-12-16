# VendorConnect

**Find • Compare • Trust**

VendorConnect is a vendor-profile app for Android, iPhone and Windows. It keeps
each vendor's full details in one place — products, goods, materials, services
and sources — together with visiting-card photos, ratings and reviews.

- **Guest rule:** guests see only categories with vendor counts and an
  anonymized category overview (average rating, rating distribution,
  per-vendor ratings without names, anonymized reviews). Vendor names and
  details are never shown to guests.
- **Approved users** can enter and edit vendor data.
- **Delete is Super Admin only**, enforced in the database.

## Platforms

| Platform | How to get it |
| --- | --- |
| Android | Download the APK from the [download portal](portal/) or from [GitHub Releases](https://github.com/akash-vendorconnect/vendorconnect/releases/download/apk-latest/VendorConnect.apk) |
| iPhone | Open the web app in Safari → Share → **Add to Home Screen** (PWA, no App Store needed) |
| Windows | Open the web app in Edge/Chrome → **Install app** |

Web app: <!-- TODO: replace with the final Cloudflare URL -->
https://vendorconnect.pages.dev *(placeholder — final Cloudflare URL to be set at deploy)*

## Repository layout

- `web/` — the web app (static HTML/CSS/JS PWA, deployed to Cloudflare).
- `portal/` — the free download portal page (Android / iPhone / Windows).
- `android/` — Android app (Kotlin WebView wrapper around the live web app),
  built by GitHub Actions into an installable APK.
- `.github/workflows/build-apk.yml` — builds the APK on every push to `main`
  and publishes it to the `apk-latest` GitHub Release as `VendorConnect.apk`.

## Stack (completely free / open-source)

- Hosting: Cloudflare (free tier)
- Database, login, visiting-card storage: Supabase (free tier)
- Android APK: GitHub Actions + GitHub Releases (free)
- iPhone / Windows: the same web app installed as a PWA

No paid Apple Developer, Play Store, hosting or database tiers are used.

## Android signing note

The APK is currently built with **debug signing** so it is installable right
away. Before public distribution, add a release keystore (kept outside this
repository, supplied to GitHub Actions via secrets) and switch the workflow to
the release build. Once users install a build, **every update must keep the
same signing identity**, otherwise Android will refuse to install the update
over the existing app. No keystore or passwords are committed to this repo.

---

Developed By **Akash Rahman**
