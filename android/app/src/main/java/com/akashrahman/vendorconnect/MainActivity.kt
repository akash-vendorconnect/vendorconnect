package com.akashrahman.vendorconnect

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.view.View
import android.webkit.CookieManager
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.JavascriptInterface
import android.webkit.WebViewClient
import android.widget.ProgressBar
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.swiperefreshlayout.widget.SwipeRefreshLayout
import com.google.firebase.messaging.FirebaseMessaging
import java.io.File
import java.io.IOException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * VendorConnect Android app: a thin WebView wrapper around the live web app,
 * so Android, iPhone (PWA) and Windows all share one codebase and database.
 */
class MainActivity : Activity() {

    companion object {
        // ================================================================
        // TODO: set the final Cloudflare web app URL here (one line only).
        // ================================================================
        const val APP_URL = "https://vendorconnect.pages.dev"

        private const val FILE_CHOOSER_REQUEST = 1001
        private const val CAMERA_PERMISSION_REQUEST = 1002
        private const val NOTIFICATION_PERMISSION_REQUEST = 1003
    }

    private lateinit var webView: WebView
    private lateinit var swipeRefresh: SwipeRefreshLayout
    private lateinit var loading: ProgressBar

    private var filePathCallback: ValueCallback<Array<Uri>>? = null
    private var cameraPhotoUri: Uri? = null
    private var showingErrorPage = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        webView = findViewById(R.id.webView)
        swipeRefresh = findViewById(R.id.swipeRefresh)
        loading = findViewById(R.id.loading)

        swipeRefresh.setColorSchemeResources(R.color.brand_neon)
        swipeRefresh.setOnRefreshListener {
            showingErrorPage = false
            webView.reload()
        }

        with(webView.settings) {
            javaScriptEnabled = true
            domStorageEnabled = true
            databaseEnabled = true
            cacheMode = WebSettings.LOAD_DEFAULT
            loadWithOverviewMode = true
            useWideViewPort = true
            builtInZoomControls = false
            displayZoomControls = false
            mediaPlaybackRequiresUserGesture = false
            // The web app is HTTPS-only; never allow mixed content.
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(webView, true)

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView,
                request: WebResourceRequest
            ): Boolean {
                val url = request.url.toString()
                return if (isExternalScheme(url)) {
                    openExternal(url)
                    true
                } else {
                    false // load inside the WebView
                }
            }

            override fun onPageFinished(view: WebView, url: String) {
                loading.visibility = View.GONE
                swipeRefresh.isRefreshing = false
            }

            override fun onReceivedError(
                view: WebView,
                request: WebResourceRequest,
                error: WebResourceError
            ) {
                // Only replace the whole page when the main document fails
                // (e.g. no internet), not for a single failed image/script.
                if (request.isForMainFrame && !showingErrorPage) {
                    showingErrorPage = true
                    loading.visibility = View.GONE
                    swipeRefresh.isRefreshing = false
                    view.loadDataWithBaseURL(
                        APP_URL,
                        errorPageHtml(),
                        "text/html",
                        "UTF-8",
                        null
                    )
                }
            }
        }

        webView.webChromeClient = object : WebChromeClient() {
            // Visiting-card upload: gallery picker + camera capture.
            override fun onShowFileChooser(
                webView: WebView,
                filePathCallback: ValueCallback<Array<Uri>>,
                fileChooserParams: FileChooserParams
            ): Boolean {
                // Cancel any previous pending callback first.
                this@MainActivity.filePathCallback?.onReceiveValue(null)
                this@MainActivity.filePathCallback = filePathCallback

                if (ContextCompat.checkSelfPermission(
                        this@MainActivity, Manifest.permission.CAMERA
                    ) != PackageManager.PERMISSION_GRANTED
                ) {
                    // Ask once; the chooser still opens afterwards either way
                    // (gallery works without camera permission).
                    ActivityCompat.requestPermissions(
                        this@MainActivity,
                        arrayOf(Manifest.permission.CAMERA),
                        CAMERA_PERMISSION_REQUEST
                    )
                }
                launchFileChooser(fileChooserParams)
                return true
            }

            // Allow the web app to use the camera (e.g. in-page card scan).
            override fun onPermissionRequest(request: PermissionRequest) {
                val wanted = request.resources.filter {
                    it == PermissionRequest.RESOURCE_VIDEO_CAPTURE ||
                        it == PermissionRequest.RESOURCE_AUDIO_CAPTURE
                }.toTypedArray()
                if (wanted.isNotEmpty()) request.grant(wanted) else request.deny()
            }
        }

        // Downloads (e.g. backup export) open in the system browser/downloader.
        webView.setDownloadListener { url, _, _, _, _ -> openExternal(url) }

        // Push (v2.2): the web app reads the FCM token through this
        // bridge after an Admin / Super Admin logs in and registers it
        // in Supabase device_tokens.
        webView.addJavascriptInterface(AndroidBridge(), "AndroidBridge")
        setupPush()

        val deepLink = PushSupport.deepLinkUrl(intent?.getStringExtra(PushSupport.EXTRA_TARGET))
        if (deepLink != null) {
            // Opened by tapping a push alert: land on the right panel tab.
            webView.loadUrl(deepLink)
        } else if (savedInstanceState != null) {
            webView.restoreState(savedInstanceState)
        } else {
            webView.loadUrl(APP_URL)
        }
    }

    /** JS bridge exposed to the web app as window.AndroidBridge. */
    inner class AndroidBridge {
        @JavascriptInterface
        fun getFcmToken(): String = PushSupport.savedToken(this@MainActivity)

        @JavascriptInterface
        fun getPlatform(): String = "android"
    }

    private fun setupPush() {
        PushSupport.ensureChannel(this)
        // Android 13+ needs runtime permission before alerts can show.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(
                this, Manifest.permission.POST_NOTIFICATIONS
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST
            )
        }
        // Forward token refreshes into the loaded page (web app upserts).
        PushSupport.tokenListener = { token ->
            runOnUiThread {
                webView.evaluateJavascript(
                    "window.__vcOnFcmToken && window.__vcOnFcmToken(" +
                        org.json.JSONObject.quote(token) + ")",
                    null
                )
            }
        }
        // Fetch the current token. Guarded: before google-services.json
        // is added Firebase is not initialised and this simply no-ops,
        // so the app keeps working without push.
        try {
            FirebaseMessaging.getInstance().token.addOnCompleteListener { task ->
                if (task.isSuccessful && !task.result.isNullOrBlank()) {
                    PushSupport.saveToken(this, task.result)
                }
            }
        } catch (e: Exception) {
            // Firebase not configured yet — push stays off, app unaffected.
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // App was already running when the alert was tapped.
        PushSupport.deepLinkUrl(intent.getStringExtra(PushSupport.EXTRA_TARGET))
            ?.let { webView.loadUrl(it) }
    }

    private fun launchFileChooser(params: WebChromeClient.FileChooserParams) {
        val acceptTypes = params.acceptTypes.filter { it.isNotBlank() }
        val mimeType = when {
            acceptTypes.isEmpty() -> "image/*"
            acceptTypes.size == 1 -> acceptTypes[0]
            else -> "*/*"
        }

        val galleryIntent = Intent(Intent.ACTION_GET_CONTENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mimeType
            if (acceptTypes.size > 1) {
                putExtra(Intent.EXTRA_MIME_TYPES, acceptTypes.toTypedArray())
            }
            if (params.mode == WebChromeClient.FileChooserParams.MODE_OPEN_MULTIPLE) {
                putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            }
        }

        // Offer the camera as an extra choice when images are accepted.
        val extraIntents = mutableListOf<Intent>()
        if (mimeType.startsWith("image") || mimeType == "*/*") {
            createCameraIntent()?.let { extraIntents.add(it) }
        }

        val chooser = Intent(Intent.ACTION_CHOOSER).apply {
            putExtra(Intent.EXTRA_INTENT, galleryIntent)
            putExtra(Intent.EXTRA_TITLE, "Select visiting card")
            if (extraIntents.isNotEmpty()) {
                putExtra(Intent.EXTRA_INITIAL_INTENTS, extraIntents.toTypedArray())
            }
        }

        try {
            @Suppress("DEPRECATION")
            startActivityForResult(chooser, FILE_CHOOSER_REQUEST)
        } catch (e: ActivityNotFoundException) {
            filePathCallback?.onReceiveValue(null)
            filePathCallback = null
            Toast.makeText(this, "No app found to pick a file", Toast.LENGTH_SHORT).show()
        }
    }

    private fun createCameraIntent(): Intent? {
        val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
        if (intent.resolveActivity(packageManager) == null) return null
        val photoFile = try {
            val dir = File(cacheDir, "camera").apply { mkdirs() }
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            File.createTempFile("card_$stamp", ".jpg", dir)
        } catch (e: IOException) {
            return null
        }
        cameraPhotoUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            photoFile
        )
        intent.putExtra(MediaStore.EXTRA_OUTPUT, cameraPhotoUri)
        intent.addFlags(
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_READ_URI_PERMISSION
        )
        return intent
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != FILE_CHOOSER_REQUEST) return

        val callback = filePathCallback ?: return
        filePathCallback = null

        if (resultCode != RESULT_OK) {
            callback.onReceiveValue(null)
            return
        }

        val results = mutableListOf<Uri>()
        val clipData = data?.clipData
        if (clipData != null) {
            for (i in 0 until clipData.itemCount) {
                clipData.getItemAt(i).uri?.let { results.add(it) }
            }
        }
        data?.data?.let { results.add(it) }

        // No data back usually means the camera wrote to EXTRA_OUTPUT.
        if (results.isEmpty()) {
            cameraPhotoUri?.let { results.add(it) }
        }
        callback.onReceiveValue(
            if (results.isEmpty()) null else results.toTypedArray()
        )
    }

    /** Links that must leave the WebView: calls, email, WhatsApp, etc. */
    private fun isExternalScheme(url: String): Boolean {
        val lower = url.lowercase(Locale.US)
        return lower.startsWith("tel:") ||
            lower.startsWith("mailto:") ||
            lower.startsWith("sms:") ||
            lower.startsWith("geo:") ||
            lower.startsWith("intent:") ||
            lower.startsWith("https://wa.me/") ||
            lower.startsWith("https://api.whatsapp.com/")
    }

    private fun openExternal(url: String) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
        } catch (e: ActivityNotFoundException) {
            Toast.makeText(this, "No app found to open this link", Toast.LENGTH_SHORT).show()
        }
    }

    private fun errorPageHtml(): String = """
        <!DOCTYPE html>
        <html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          body{background:#061d16;color:#eafff3;font-family:sans-serif;
               display:flex;flex-direction:column;align-items:center;
               justify-content:center;min-height:100vh;margin:0;padding:24px;
               text-align:center;box-sizing:border-box}
          h1{font-size:22px;margin:0 0 8px}
          p{color:#9fd8bb;margin:0 0 24px;line-height:1.5}
          a{background:#2dff8f;color:#061d16;text-decoration:none;
            font-weight:bold;padding:14px 36px;border-radius:999px}
        </style></head>
        <body>
          <h1>No internet connection</h1>
          <p>VendorConnect could not load. Check your connection and try again.</p>
          <a href="$APP_URL">Retry</a>
        </body></html>
    """.trimIndent()

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (webView.canGoBack()) {
            webView.goBack()
        } else {
            @Suppress("DEPRECATION")
            super.onBackPressed()
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        webView.saveState(outState)
    }

    override fun onPause() {
        webView.onPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        webView.onResume()
    }

    override fun onDestroy() {
        PushSupport.tokenListener = null
        webView.destroy()
        super.onDestroy()
    }
}
