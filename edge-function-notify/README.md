# VendorConnect v2.2 — Push notification setup (parent steps, in order)

Code is ready. These are the account/dashboard steps only, all free.
Accounts: dedicated `vendorconnet4@gmail.com` everywhere. Never paste
the Firebase service-account key or webhook secret into chat/repo.

## 1. Firebase project + google-services.json (before GitHub push)
1. console.firebase.google.com (signed in as vendorconnet4@gmail.com)
   → Add project → name `VendorConnect` → Google Analytics OFF → Create.
2. Add app → Android → package name exactly
   `com.akashrahman.vendorconnect` → Register → download
   **google-services.json** → place at
   `repo/android/app/google-services.json` (commit it — it is not a
   secret; CI needs it). The Gradle plugin activates automatically
   when the file exists.
3. Project settings → Service accounts → Generate new private key →
   downloads a JSON. Keep it private; it becomes a Supabase secret
   in step 3. Do NOT commit it.

## 2. SQL patch (before web deploy)
Supabase Dashboard → SQL Editor → run
`patch-v2.2-push-notifications.sql`.
Verify row: `device_tokens_rows = 0`, `device_tokens_policies = 4`.

## 3. Edge Function "notify"
1. Supabase Dashboard → Edge Functions → Deploy a new function →
   name exactly `notify` → paste `edge-function-notify/index.ts`.
2. Function settings: **Verify JWT = OFF** (the shared-secret header
   below is the authentication).
3. Edge Functions → Secrets → add:
   - `FCM_SERVICE_ACCOUNT` = full service-account JSON from step 1.3
     (paste as one value).
   - `WEBHOOK_SECRET` = a long random string you generate; reuse the
     same value in both webhooks below.

## 4. Database Webhooks (two)
Supabase Dashboard → Database → Webhooks → Create:
- Name `notify-access-requests`, table `access_requests`,
  event **Insert** only, type HTTP Request, method POST,
  URL = the `notify` function URL
  (`https://cdarzlhegnhmogilhmhk.supabase.co/functions/v1/notify`),
  header `x-webhook-secret` = the WEBHOOK_SECRET value,
  header `Content-Type` = `application/json`.
- Same again: name `notify-delete-requests`, table `delete_requests`.

## 5. Deploy web + sync GitHub
- Cloudflare Pages `vendorconnect`: upload `vendorconnect-app.zip`
  (v2.2). Verify https://vendorconnect.pages.dev shows Version 2.2.
- GitHub sync repo zip as usual (tmp branch → Codespace). Push to
  main triggers Build Android APK because `android/**` changed;
  wait for Actions success → new APK (versionCode 2 / 2.2) at
  https://github.com/akash-vendorconnect/vendorconnect/releases/download/apk-latest/VendorConnect.apk

## 6. Owner phone test (the real proof)
1. Install the new APK over the old one, open it, allow the
   notification permission prompt, log in as Super Admin
   (this registers the phone in device_tokens — check the table
   has 1 row).
2. From another browser/phone (logged out), submit Request Access.
3. Super Admin phone should get "New Access Request" push within
   seconds, app closed. Tap it → app opens Admin Panel →
   Access Requests tab, badge count visible on Profile.
4. Optional: Admin requests a delete → Super Admin gets
   "Delete Request Waiting", tap → Delete Requests tab.

Notes:
- Signing is still the temporary debug key (unchanged), so the new
  APK installs over the old one.
- Push only reaches Admin/Super Admin phones that have logged in
  from the new APK at least once. Web/PWA gets the in-app badge only.
- A pending *sign-up* (no Request Access form) does not push yet —
  only access_requests and delete_requests inserts do.
