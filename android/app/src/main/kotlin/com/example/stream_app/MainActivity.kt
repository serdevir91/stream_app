package com.example.stream_app

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Parcelable
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Rational
import java.io.File
import android.webkit.WebView
import androidx.core.content.FileProvider
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import org.json.JSONObject

class MainActivity : FlutterActivity() {
    private val androidWebViewChannel = "stream_app/android_webview"
    private val appUpdaterChannel = "stream_app/app_updater"
    private val externalPlayerChannel = "stream_app/external_player"
    private val playerDeviceChannel = "stream_app/player_device"
    private var playerDevice: MethodChannel? = null
    private var androidWebView: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val webViewActiveProxies = mutableMapOf<Long, JavaScriptReplyProxy>()
    private val webViewAllProxies = mutableMapOf<Long, MutableMap<String, JavaScriptReplyProxy>>()
    private val externalPlayerRequest = 4711
    private val pickVideoRequest = 4712
    private var pendingPick: MethodChannel.Result? = null
    private var pendingPlayerResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, appUpdaterChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("bad_args", "path is required", null)
                            return@setMethodCallHandler
                        }

                        try {
                            result.success(openApkInstaller(path))
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }

                    "supportedAbis" -> result.success(android.os.Build.SUPPORTED_ABIS.toList())

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, externalPlayerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listPlayers" -> result.success(listVideoPlayers())
                    "launch" -> launchExternalPlayer(call.arguments as? Map<*, *>, result)
                    else -> result.notImplemented()
                }
            }

        playerDevice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, playerDeviceChannel).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "volume" -> result.success(volume())
                    "setVolume" -> result.success(setVolume((call.arguments as Number).toDouble()))
                    "brightness" -> result.success(brightness())
                    "setBrightness" -> {
                        val v = (call.arguments as Number).toFloat()
                        // Negative gives the window back to the system setting.
                        window.attributes = window.attributes.apply {
                            screenBrightness = if (v < 0) -1f else v.coerceIn(0.01f, 1f)
                        }
                        result.success(null)
                    }
                    "metered" -> result.success(
                        (getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager)
                            .isActiveNetworkMetered,
                    )
                    "pickVideo" -> pickVideo(result)
                    "canPip" -> result.success(canPip())
                    "pip" -> result.success(
                        enterPip(
                            call.argument<Int>("width") ?: 16,
                            call.argument<Int>("height") ?: 9,
                        ),
                    )
                    else -> result.notImplemented()
                }
            }
        }

        androidWebView = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, androidWebViewChannel).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "addDocumentStartScript" -> {
                        val identifier = call.argument<Number>("webViewIdentifier")?.toLong()
                        val script = call.argument<String>("script")

                        if (identifier == null || script.isNullOrBlank()) {
                            result.error(
                                "bad_args",
                                "webViewIdentifier and script are required",
                                null,
                            )
                            return@setMethodCallHandler
                        }

                        val webView: WebView? =
                            WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, identifier)
                        if (webView == null) {
                            result.error("webview_not_found", "WebView not found", null)
                            return@setMethodCallHandler
                        }

                        if (!WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        WebViewCompat.addDocumentStartJavaScript(webView, script, setOf("*"))
                        result.success(true)
                    }

                    "attachWebViewPlayer" -> {
                        val identifier = call.argument<Number>("webViewIdentifier")?.toLong()
                        val script = call.argument<String>("script")

                        if (identifier == null || script.isNullOrBlank()) {
                            result.error(
                                "bad_args",
                                "webViewIdentifier and script are required",
                                null,
                            )
                            return@setMethodCallHandler
                        }

                        val webView: WebView? =
                            WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, identifier)
                        if (webView == null) {
                            result.error("webview_not_found", "WebView not found", null)
                            return@setMethodCallHandler
                        }

                        var listenerAttached = false
                        if (WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                            try {
                                WebViewCompat.removeWebMessageListener(webView, "__streamAppPlayer")
                            } catch (_: Exception) {
                            }
                            WebViewCompat.addWebMessageListener(
                                webView,
                                "__streamAppPlayer",
                                setOf("*"),
                            ) { _, message, _, _, replyProxy ->
                                val payload = message.data ?: return@addWebMessageListener
                                var frameId = "main"
                                var msgType = ""
                                try {
                                    val json = JSONObject(payload)
                                    frameId = json.optString("frameId", "main")
                                    msgType = json.optString("type", "")
                                } catch (_: Exception) {
                                }
                                mainHandler.post {
                                    val proxies = webViewAllProxies.getOrPut(identifier) { mutableMapOf() }
                                    proxies[frameId] = replyProxy
                                    if (msgType == "state" || msgType == "referenceCues") {
                                        webViewActiveProxies[identifier] = replyProxy
                                    }
                                    androidWebView?.invokeMethod(
                                        "onPlayerMessage",
                                        mapOf(
                                            "webViewIdentifier" to identifier,
                                            "payload" to payload,
                                        ),
                                    )
                                }
                            }
                            listenerAttached = true
                        }

                        var docStartAttached = false
                        if (WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
                            WebViewCompat.addDocumentStartJavaScript(webView, script, setOf("*"))
                            docStartAttached = true
                        }

                        result.success(
                            mapOf(
                                "docStart" to docStartAttached,
                                "webMessageListener" to listenerAttached,
                            ),
                        )
                    }

                    "sendWebViewCommand" -> {
                        val identifier = call.argument<Number>("webViewIdentifier")?.toLong()
                        val command = call.argument<String>("command")
                        val broadcast = call.argument<Boolean>("broadcast") ?: false

                        if (identifier == null || command.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }

                        var sent = false
                        if (broadcast) {
                            val proxies = webViewAllProxies[identifier]?.values?.toList().orEmpty()
                            for (proxy in proxies) {
                                try {
                                    proxy.postMessage(command)
                                    sent = true
                                } catch (_: Exception) {
                                }
                            }
                        } else {
                            val active = webViewActiveProxies[identifier]
                            if (active != null) {
                                try {
                                    active.postMessage(command)
                                    sent = true
                                } catch (_: Exception) {
                                    webViewActiveProxies.remove(identifier)
                                }
                            }
                            if (!sent) {
                                val proxies = webViewAllProxies[identifier]?.values?.toList().orEmpty()
                                for (proxy in proxies) {
                                    try {
                                        proxy.postMessage(command)
                                        sent = true
                                    } catch (_: Exception) {
                                    }
                                }
                            }
                        }
                        result.success(sent)
                    }

                    "detachWebViewPlayer" -> {
                        val identifier = call.argument<Number>("webViewIdentifier")?.toLong()
                        if (identifier != null) {
                            webViewActiveProxies.remove(identifier)
                            webViewAllProxies.remove(identifier)
                        }
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    private val audio get() = getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun volume(): Double {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        return if (max == 0) 0.0 else audio.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    private fun setVolume(level: Double): Double {
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val step = Math.round(level.coerceIn(0.0, 1.0) * max).toInt()
        try {
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, step, 0)
        } catch (_: SecurityException) {
            // Do not disturb may refuse the change.
        }
        return volume()
    }

    private fun brightness(): Double {
        val own = window.attributes.screenBrightness
        if (own >= 0) return own.toDouble()
        return Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128) / 255.0
    }

    /// The file is played where it lies: copying a film first would take
    /// minutes and twice the space.
    private fun pickVideo(result: MethodChannel.Result) {
        pendingPick?.success(null)
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "video/*"
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, pickVideoRequest)
        } catch (_: ActivityNotFoundException) {
            pendingPick = null
            result.success(null)
        }
    }

    private fun videoPicked(data: Intent?) {
        val pending = pendingPick ?: return
        pendingPick = null
        val uri = data?.data ?: return pending.success(null)
        val name = contentResolver
            .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        pending.success(mapOf("uri" to uri.toString(), "name" to name))
    }

    private fun canPip() = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun enterPip(width: Int, height: Int): Boolean {
        if (!canPip()) return false
        // Android refuses shapes beyond 2.39:1.
        val ratio = (width.toDouble() / height.coerceAtLeast(1)).coerceIn(0.42, 2.38)
        return try {
            enterPictureInPictureMode(
                PictureInPictureParams.Builder()
                    .setAspectRatio(Rational((ratio * 1000).toInt(), 1000))
                    .build(),
            )
        } catch (_: IllegalStateException) {
            false
        }
    }

    override fun onPictureInPictureModeChanged(inPip: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(inPip, newConfig)
        playerDevice?.invokeMethod("pipChanged", inPip)
    }

    @Suppress("DEPRECATION")
    private fun listVideoPlayers(): List<Map<String, String>> {
        val probe = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(Uri.parse("http://127.0.0.1/video.mp4"), "video/*")
        }
        val seen = mutableSetOf<String>()
        val players = mutableListOf<Map<String, String>>()
        for (info in packageManager.queryIntentActivities(probe, 0)) {
            val pkg = info.activityInfo?.packageName ?: continue
            if (pkg == packageName || !seen.add(pkg)) continue
            players.add(
                mapOf(
                    "package" to pkg,
                    "label" to info.loadLabel(packageManager).toString(),
                ),
            )
        }
        return players
    }

    /**
     * Opens a stream in another app. Extras cover VLC (subtitles_location,
     * long position) and the MX Player API that Just Player and mpv-android
     * also read (subs, subs.enable, int position, return_result).
     */
    private fun launchExternalPlayer(args: Map<*, *>?, result: MethodChannel.Result) {
        val url = args?.get("url") as? String
        if (url.isNullOrBlank()) {
            result.error("bad_args", "url is required", null)
            return
        }
        val pkg = (args["package"] as? String)?.takeIf { it.isNotBlank() }
        val title = args["title"] as? String
        val positionMs = (args["positionMs"] as? Number)?.toLong() ?: 0L
        val subtitles = (args["subtitles"] as? List<*>)?.mapNotNull { it as? Map<*, *> } ?: emptyList()
        val headers = (args["headers"] as? Map<*, *>) ?: emptyMap<Any, Any>()
        val isVlc = pkg?.startsWith("org.videolan.vlc") == true

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(Uri.parse(url), "video/*")
            if (pkg != null) setPackage(pkg)
            if (title != null) {
                putExtra("title", title)
                putExtra("forcename", title)
            }
            if (isVlc) {
                putExtra("position", positionMs)
                putExtra("from_start", positionMs <= 0L)
            } else {
                putExtra("position", positionMs.toInt())
            }
            putExtra("return_result", true)
            putExtra("secure_uri", true)
            if (subtitles.isNotEmpty()) {
                val uris = subtitles.mapNotNull { (it["url"] as? String)?.let(Uri::parse) }
                val names = subtitles.map { (it["name"] as? String) ?: "Subtitle" }
                putExtra("subtitles_location", uris.first().toString())
                putExtra("subs", uris.toTypedArray<Parcelable>())
                putExtra("subs.name", names.toTypedArray())
                putExtra("subs.enable", arrayOf<Parcelable>(uris.first()))
            }
            if (headers.isNotEmpty()) {
                val flat = headers.flatMap { (k, v) -> listOf(k.toString(), v.toString()) }
                putExtra("headers", flat.toTypedArray())
            }
        }

        try {
            pendingPlayerResult?.success(null)
            pendingPlayerResult = result
            if (pkg == null) {
                startActivityForResult(Intent.createChooser(intent, title ?: "Open with"), externalPlayerRequest)
            } else {
                startActivityForResult(intent, externalPlayerRequest)
            }
        } catch (e: ActivityNotFoundException) {
            pendingPlayerResult = null
            result.error("not_found", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == pickVideoRequest) {
            videoPicked(if (resultCode == Activity.RESULT_OK) data else null)
            return
        }
        if (requestCode != externalPlayerRequest) return
        val pending = pendingPlayerResult ?: return
        pendingPlayerResult = null
        val extras = data?.extras
        fun number(vararg keys: String): Long? {
            for (key in keys) {
                @Suppress("DEPRECATION")
                val value = extras?.get(key)
                if (value is Number) return value.toLong()
            }
            return null
        }
        pending.success(
            mapOf(
                "ok" to (resultCode == Activity.RESULT_OK),
                "positionMs" to number("extra_position", "position"),
                "durationMs" to number("extra_duration", "duration"),
                "endBy" to extras?.getString("end_by"),
            ),
        )
    }

    private fun openApkInstaller(path: String): Boolean {
        val apkFile = File(path)
        if (!apkFile.exists()) {
            return false
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "${applicationContext.packageName}.fileprovider",
            apkFile,
        )

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(intent)
        return true
    }
}
