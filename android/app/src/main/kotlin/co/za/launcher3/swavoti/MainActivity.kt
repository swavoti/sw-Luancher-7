package co.za.launcher3.swavoti

import android.app.Activity
import android.app.ActivityOptions
import android.content.Context
import android.appwidget.AppWidgetHost
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.EventChannel
import java.io.ByteArrayOutputStream
import android.os.Handler
import android.os.Looper
import android.graphics.RectF
import android.os.Message
import android.os.Messenger
import android.os.Parcelable
import android.view.Choreographer
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val WIDGET_CHANNEL = "co.za.launcher3.swavoti/widgets"
    private val SYSTEM_CHANNEL = "co.za.launcher3.swavoti/system"
    private val NOTIFICATION_CHANNEL = "co.za.launcher3.swavoti/notifications"
    private val MEDIA_CHANNEL = "co.za.launcher3.swavoti/media"
    private val HOME_EVENT_CHANNEL = "co.za.launcher3.swavoti/home_events"

    // Sink for firing events to Dart the instant we resume to foreground
    private var homeEventSink: EventChannel.EventSink? = null

    private val appWidgetManager: AppWidgetManager
        get() = goApp.appWidgetManager
    private val appWidgetHost: AppWidgetHost
        get() = goApp.appWidgetHost

    private val goApp: GoLauncherApplication
        get() = application as GoLauncherApplication

    private val REQUEST_BIND_APPWIDGET = 100
    private val REQUEST_CONFIGURE_APPWIDGET = 101
    private val REQUEST_PICK_WALLPAPER = 102
    private val REQUEST_AUDIO_PERMISSION = 104
    private val REQUEST_DELETE_AUDIO = 105

    private var pendingWidgetIdToBind: Int = -1
    private var pendingWidgetMethodResult: MethodChannel.Result? = null
    private var pendingWallpaperPickerResult: MethodChannel.Result? = null
    private var pendingAudioPermissionResult: MethodChannel.Result? = null
    private var pendingDeleteAudioResult: MethodChannel.Result? = null
    private var pendingDeleteAudioTrackId: Long = -1L
    // lastLaunchedAppRect lives in GoLauncherApplication.Companion so that
    // MyAccessibilityService (same process, different class) can also read it.
    private val backgroundExecutor = Executors.newSingleThreadExecutor()
    // Icon work is a mix of PackageManager I/O (cold APK resource reads) and
    // CPU (rasterise + WEBP encode). 2–4 workers throttled a 200-app batch to
    // several seconds, so allow up to 8 and keep a decoded-bytes LRU so a
    // re-request never re-rasterises an icon we already produced.
    private val iconExecutor = Executors.newFixedThreadPool(
        Runtime.getRuntime().availableProcessors().coerceIn(4, 8)
    )
    private val iconBytesCache = android.util.LruCache<String, ByteArray>(384)
    private lateinit var iconPackManager: IconPackManager
    private val mainUiHandler = Handler(Looper.getMainLooper())
    private var pendingSubActivityReload = false
    private var wasStoppedInBackground = false

    override fun getRenderMode(): RenderMode {
        return RenderMode.texture
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        iconPackManager = IconPackManager(this)
        NotificationDotService.ensureGlobalLegacyReceiver(this)
    }

    override fun shouldDispatchAppLifecycleState(): Boolean = true

    private fun getNavBoolPref(key: String, defaultValue: Boolean): Boolean {
        return getSharedPreferences("swavoti_nav_prefs", Context.MODE_PRIVATE)
            .getBoolean(key, defaultValue)
    }

    private fun prepareNativeHomeEnterState() {
        val fv = findViewById<View>(FLUTTER_VIEW_ID) ?: return
        val prefs = getSharedPreferences("swavoti_nav_prefs", Context.MODE_PRIVATE)
        val durationMs = prefs.getInt("nav_duration_ms", 240)
        fv.animate().cancel()
        if (durationMs <= 0) {
            fv.alpha = 1f
            fv.scaleX = 1f
            fv.scaleY = 1f
            fv.translationY = 0f
            return
        }
        val beginAlpha = prefs.getFloat("nav_begin_alpha", 0.0f)
        val beginScale = prefs.getFloat("nav_begin_scale", 0.93f)
        val beginOffsetYDp = prefs.getFloat("nav_begin_offset_y", 0.0f)
        val pivotXRatio = prefs.getFloat("nav_pivot_x", 0.5f)
        val pivotYRatio = prefs.getFloat("nav_pivot_y", 0.5f)
        if (fv.width > 0 && fv.height > 0) {
            fv.pivotX = fv.width * pivotXRatio
            fv.pivotY = fv.height * pivotYRatio
        }
        fv.alpha = beginAlpha
        fv.scaleX = beginScale
        fv.scaleY = beginScale
        fv.translationY = beginOffsetYDp * resources.displayMetrics.density
    }

    private fun runNativeHomeEnterAnimation() {
        val fv = findViewById<View>(FLUTTER_VIEW_ID) ?: return
        val prefs = getSharedPreferences("swavoti_nav_prefs", Context.MODE_PRIVATE)
        val durationMs = prefs.getInt("nav_duration_ms", 240)
        fv.animate().cancel()
        if (durationMs <= 0) {
            fv.alpha = 1f
            fv.scaleX = 1f
            fv.scaleY = 1f
            fv.translationY = 0f
            return
        }
        val beginAlpha = prefs.getFloat("nav_begin_alpha", 0.0f)
        val beginScale = prefs.getFloat("nav_begin_scale", 0.93f)
        val beginOffsetYDp = prefs.getFloat("nav_begin_offset_y", 0.0f)
        val pivotXRatio = prefs.getFloat("nav_pivot_x", 0.5f)
        val pivotYRatio = prefs.getFloat("nav_pivot_y", 0.5f)
        if (fv.width > 0 && fv.height > 0) {
            fv.pivotX = fv.width * pivotXRatio
            fv.pivotY = fv.height * pivotYRatio
        }
        fv.alpha = beginAlpha
        fv.scaleX = beginScale
        fv.scaleY = beginScale
        fv.translationY = beginOffsetYDp * resources.displayMetrics.density
        fv.animate()
            .alpha(1f)
            .scaleX(1f)
            .scaleY(1f)
            .translationY(0f)
            .setDuration(durationMs.toLong())
            .setInterpolator(android.view.animation.DecelerateInterpolator(1.8f))
            .start()
    }

    private fun keepFlutterSurfaceAliveAndHot(resumeLifecycle: Boolean) {
        findViewById<View>(FLUTTER_VIEW_ID)?.let { fv ->
            if (fv.visibility != View.VISIBLE) {
                fv.visibility = View.VISIBLE
            }
        }
        flutterEngine?.renderer?.restoreSurfaceProducers()
        if (resumeLifecycle) {
            flutterEngine?.lifecycleChannel?.appIsResumed()
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
    }

    override fun onPause() {
        super.onPause()
    }

    override fun onStop() {
        wasStoppedInBackground = true
        if (!pendingSubActivityReload) {
            prepareNativeHomeEnterState()
            homeEventSink?.success("onHomeLeave")
        }
        super.onStop()
        keepFlutterSurfaceAliveAndHot(resumeLifecycle = false)
    }

    override fun onResume() {
        super.onResume()
        val returningFromApp = wasStoppedInBackground && !pendingSubActivityReload
        wasStoppedInBackground = false
        val needsReload = pendingSubActivityReload
        pendingSubActivityReload = false
        keepFlutterSurfaceAliveAndHot(resumeLifecycle = true)
        NotificationDotService.refreshCurrentMedia()
        if (returningFromApp) {
            runNativeHomeEnterAnimation()
            homeEventSink?.success("onHomeEnter")
        } else {
            findViewById<View>(FLUTTER_VIEW_ID)?.let { fv ->
                fv.animate().cancel()
                fv.alpha = 1f
                fv.scaleX = 1f
                fv.scaleY = 1f
                fv.translationY = 0f
            }
            if (needsReload) {
                homeEventSink?.success("onSubActivityReturn")
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            keepFlutterSurfaceAliveAndHot(resumeLifecycle = false)
        }
    }

    override fun onNewIntent(intent: Intent) {
        setIntent(intent)
        super.onNewIntent(intent)
        if (getNavBoolPref("gesture_nav_contract", false)) {
            fulfillGestureNavContract(intent)
        }
        // Keep wasStoppedInBackground intact so onResume() runs the native
        // entrance animation once the window is active.
    }

    private fun captureHomeUiSnapshotIfReady(force: Boolean = false) {
        // No-op: extra snapshot overlay windows removed so only a single clean
        // MainActivity window is composited by SurfaceFlinger.
    }

    /**
     * Quickstep sends `gesture_nav_contract_v1` with a Message callback. The
     * callback's replyTo Messenger must receive the destination bounds or the
     * system may abort the Home transition.
     */
    @Suppress("DEPRECATION")
    private fun fulfillGestureNavContract(intent: Intent) {
        try {
            val contractKey = "gesture_nav_contract_v1"
            val extras = intent.getBundleExtra(contractKey) ?: return
            intent.removeExtra(contractKey)

            val callback = extras.getParcelable<Parcelable>(
                "android.intent.extra.REMOTE_CALLBACK"
            )
            val closingComponent = extras.getParcelable<ComponentName>(
                Intent.EXTRA_COMPONENT_NAME
            )
            val closingPkg = closingComponent?.packageName?.takeIf { it.isNotEmpty() }
                ?: LauncherSceneStore.activeForegroundPackage

            val metrics = resources.displayMetrics
            val decor = window.decorView
            val location = IntArray(2)
            decor.getLocationOnScreen(location)
            val width = decor.width.takeIf { it > 0 } ?: metrics.widthPixels
            val height = decor.height.takeIf { it > 0 } ?: metrics.heightPixels
            val resolvedTarget = LauncherSceneStore
                .resolveReturnTarget(closingPkg)
                ?.screenRect
            val iconPosition = resolvedTarget ?: GoLauncherApplication.lastLaunchedAppRect ?: RectF(
                location[0].toFloat() + width * 0.35f,
                location[1].toFloat() + height * 0.45f,
                location[0].toFloat() + width * 0.65f,
                location[1].toFloat() + height * 0.55f
            )
            val result = Bundle().apply {
                putParcelable("gesture_nav_contract_surface_control", null)
                putParcelable("gesture_nav_contract_icon_position", iconPosition)
            }

            when (callback) {
                is Message -> {
                    val messenger = callback.replyTo
                    if (messenger == null) {
                        android.util.Log.w(
                            "MainActivity",
                            "Gesture navigation contract Message has no reply Messenger"
                        )
                        return
                    }
                    val reply = Message.obtain().apply {
                        copyFrom(callback)
                        data = result
                    }
                    messenger.send(reply)
                }
                is Messenger -> {
                    callback.send(Message.obtain(null, 0).apply { data = result })
                }
                else -> android.util.Log.w(
                    "MainActivity",
                    "Unsupported gesture navigation callback: ${callback?.javaClass?.name}"
                )
            }
        } catch (e: Exception) {
            android.util.Log.w("MainActivity", "Failed to reply to gesture navigation contract", e)
        }
    }

    override fun getCachedEngineId(): String = GoLauncherApplication.ENGINE_ID

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode {
        return FlutterActivityLaunchConfigs.BackgroundMode.transparent
    }

    override fun onDestroy() {
        LauncherSceneStore.onHomeSwipeTouchDownCallback = null
        LauncherSceneStore.onHomeSwipeCancelledCallback = null
        // Do not destroy the cached Flutter engine — android:persistent keeps
        // this process alive so the engine survives lock/unlock naturally.
        super.onDestroy()
    }


    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        try {
            flutterEngine.platformViewsController.registry.registerViewFactory(
                "widget_view",
                WidgetViewFactory(appWidgetHost)
            )
        } catch (_: Exception) {
            // Already registered on the cached engine.
        }

        // Home events channel — fires 'onHomeResumed' to Dart every time the
        // OS routes a swipe-home gesture to this Activity.
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, HOME_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    homeEventSink = events
                }
                override fun onCancel(arguments: Any?) {
                    homeEventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WIDGET_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAllWidgets" -> {
                    val includePreviews = call.argument<Boolean>("includePreviews") ?: true
                    backgroundExecutor.execute {
                        val widgetList = mutableListOf<Map<String, Any>>()
                        val appNameCache = HashMap<String, String?>()
                        try {
                            val density = resources.displayMetrics.density.coerceAtLeast(1f)
                            val providers = appWidgetManager.installedProviders
                            if (providers != null) {
                                for (info in providers) {
                                    val pkg = info.provider.packageName
                                    val map = mutableMapOf<String, Any>()
                                    map["providerPackage"] = pkg
                                    map["providerClass"] = info.provider.className
                                    map["label"] = info.loadLabel(packageManager)?.toString() ?: "Widget"

                                    val appName = appNameCache.getOrPut(pkg) {
                                        try {
                                            val appInfo = packageManager.getApplicationInfo(pkg, 0)
                                            packageManager.getApplicationLabel(appInfo)?.toString()
                                        } catch (_: Throwable) {
                                            null
                                        }
                                    }
                                    if (!appName.isNullOrBlank()) {
                                        map["appName"] = appName
                                    }

                                    val minWidthDp = kotlin.math.round(info.minWidth / density).toInt().coerceAtLeast(40)
                                    val minHeightDp = kotlin.math.round(info.minHeight / density).toInt().coerceAtLeast(40)
                                    val minResizeWidthDp = kotlin.math.round(info.minResizeWidth / density).toInt().coerceAtLeast(0)
                                    val minResizeHeightDp = kotlin.math.round(info.minResizeHeight / density).toInt().coerceAtLeast(0)

                                    val targetW = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                        info.targetCellWidth
                                    } else {
                                        0
                                    }
                                    val targetH = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                        info.targetCellHeight
                                    } else {
                                        0
                                    }

                                    val defaultSpanX = if (targetW > 0) {
                                        targetW.coerceIn(1, 4)
                                    } else {
                                        ((minWidthDp + 30) / 70).coerceIn(1, 4)
                                    }
                                    val defaultSpanY = if (targetH > 0) {
                                        targetH.coerceIn(1, 5)
                                    } else {
                                        ((minHeightDp + 30) / 70).coerceIn(1, 5)
                                    }

                                    val resizeMode = info.resizeMode
                                    map["defaultSpanX"] = defaultSpanX
                                    map["defaultSpanY"] = defaultSpanY
                                    map["minWidthDp"] = minWidthDp
                                    map["minHeightDp"] = minHeightDp
                                    map["minResizeWidthDp"] = minResizeWidthDp
                                    map["minResizeHeightDp"] = minResizeHeightDp
                                    map["configurable"] = (info.configure != null)
                                    map["resizeHorizontal"] =
                                        (resizeMode and android.appwidget.AppWidgetProviderInfo.RESIZE_HORIZONTAL) != 0
                                    map["resizeVertical"] =
                                        (resizeMode and android.appwidget.AppWidgetProviderInfo.RESIZE_VERTICAL) != 0

                                    if (includePreviews) {
                                        val previewImage = try { info.loadPreviewImage(context, 0) } catch (_: Throwable) { null }
                                        val iconImage = try { info.loadIcon(context, 0) } catch (_: Throwable) { null }

                                        val drawableToConvert = previewImage ?: iconImage
                                        if (drawableToConvert != null) {
                                            try {
                                                val bytes = drawableToByteArray(drawableToConvert, maxSize = 260)
                                                map["preview"] = bytes
                                            } catch (_: Throwable) {}
                                        }
                                    }
                                    widgetList.add(map)
                                }
                            }
                        } catch (_: Throwable) {}
                        Handler(Looper.getMainLooper()).post { result.success(widgetList) }
                    }
                }
                "getWidgetPreviewsForPackage" -> {
                    val targetPackage = call.argument<String>("packageName") ?: ""
                    val maxSize = (call.argument<Int>("maxSize") ?: 340).coerceIn(96, 512)
                    backgroundExecutor.execute {
                        val previews = mutableMapOf<String, ByteArray>()
                        try {
                            if (targetPackage.isNotEmpty()) {
                                val providers = appWidgetManager.installedProviders
                                if (providers != null) {
                                    for (info in providers) {
                                        if (info.provider.packageName != targetPackage) continue
                                        val previewImage = try { info.loadPreviewImage(context, 0) } catch (_: Throwable) { null }
                                        val iconImage = try { info.loadIcon(context, 0) } catch (_: Throwable) { null }
                                        val drawableToConvert = previewImage ?: iconImage
                                        if (drawableToConvert != null) {
                                            try {
                                                previews[info.provider.className] =
                                                    drawableToByteArray(drawableToConvert, maxSize = maxSize)
                                            } catch (_: Throwable) {}
                                        }
                                    }
                                }
                            }
                        } catch (_: Throwable) {}
                        Handler(Looper.getMainLooper()).post { result.success(previews) }
                    }
                }
                "allocateWidgetId" -> {
                    val id = appWidgetHost.allocateAppWidgetId()
                    result.success(id)
                }
                "bindWidget" -> {
                    val appWidgetId = call.argument<Int>("appWidgetId") ?: -1
                    val providerPackage = call.argument<String>("providerPackage") ?: ""
                    val providerClass = call.argument<String>("providerClass") ?: ""

                    if (appWidgetId != -1 && providerPackage.isNotEmpty()) {
                        val provider = ComponentName(providerPackage, providerClass)
                        val success = appWidgetManager.bindAppWidgetIdIfAllowed(appWidgetId, provider)
                        if (success) {
                            result.success(true)
                        } else {
                            // Request permission
                            pendingWidgetIdToBind = appWidgetId
                            pendingWidgetMethodResult = result
                            val intent = Intent(AppWidgetManager.ACTION_APPWIDGET_BIND)
                            intent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
                            intent.putExtra(AppWidgetManager.EXTRA_APPWIDGET_PROVIDER, provider)
                            startActivityForResult(intent, REQUEST_BIND_APPWIDGET)
                        }
                    } else {
                        result.error("INVALID_ARGS", "Missing arguments", null)
                    }
                }
                "deleteWidgetId" -> {
                    val appWidgetId = call.argument<Int>("appWidgetId") ?: -1
                    if (appWidgetId != -1) {
                        appWidgetHost.deleteAppWidgetId(appWidgetId)
                    }
                    result.success(null)
                }
                "widgetCapabilities" -> {
                    val appWidgetId = call.argument<Int>("appWidgetId") ?: -1
                    val info = if (appWidgetId != -1) {
                        appWidgetManager.getAppWidgetInfo(appWidgetId)
                    } else {
                        null
                    }
                    val density = resources.displayMetrics.density.coerceAtLeast(1f)
                    val resizeMode = info?.resizeMode ?: 0
                    val minWidthDp = if (info != null) {
                        kotlin.math.round(info.minWidth / density).toInt().coerceAtLeast(40)
                    } else {
                        40
                    }
                    val minHeightDp = if (info != null) {
                        kotlin.math.round(info.minHeight / density).toInt().coerceAtLeast(40)
                    } else {
                        40
                    }
                    val minResizeWidthDp = if (info != null) {
                        kotlin.math.round(info.minResizeWidth / density).toInt().coerceAtLeast(0)
                    } else {
                        0
                    }
                    val minResizeHeightDp = if (info != null) {
                        kotlin.math.round(info.minResizeHeight / density).toInt().coerceAtLeast(0)
                    } else {
                        0
                    }
                    val maxResizeWidthDp = if (info != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && info.maxResizeWidth > 0) {
                        kotlin.math.round(info.maxResizeWidth / density).toInt()
                    } else {
                        0
                    }
                    val maxResizeHeightDp = if (info != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && info.maxResizeHeight > 0) {
                        kotlin.math.round(info.maxResizeHeight / density).toInt()
                    } else {
                        0
                    }
                    val targetW = if (info != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        info.targetCellWidth
                    } else {
                        0
                    }
                    val targetH = if (info != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        info.targetCellHeight
                    } else {
                        0
                    }
                    val defaultSpanX = if (targetW > 0) targetW.coerceIn(1, 4) else ((minWidthDp + 30) / 70).coerceIn(1, 4)
                    val defaultSpanY = if (targetH > 0) targetH.coerceIn(1, 5) else ((minHeightDp + 30) / 70).coerceIn(1, 5)

                    result.success(
                        mapOf(
                            "configurable" to (info?.configure != null),
                            "resizeHorizontal" to (
                                (resizeMode and android.appwidget.AppWidgetProviderInfo.RESIZE_HORIZONTAL) != 0
                            ),
                            "resizeVertical" to (
                                (resizeMode and android.appwidget.AppWidgetProviderInfo.RESIZE_VERTICAL) != 0
                            ),
                            "minWidthDp" to minWidthDp,
                            "minHeightDp" to minHeightDp,
                            "minResizeWidthDp" to minResizeWidthDp,
                            "minResizeHeightDp" to minResizeHeightDp,
                            "maxResizeWidthDp" to maxResizeWidthDp,
                            "maxResizeHeightDp" to maxResizeHeightDp,
                            "defaultSpanX" to defaultSpanX,
                            "defaultSpanY" to defaultSpanY
                        )
                    )
                }
                "updateWidgetSize" -> {
                    val appWidgetId = call.argument<Number>("appWidgetId")?.toInt() ?: -1
                    val minWidthDp = call.argument<Number>("minWidthDp")?.toInt() ?: 80
                    val minHeightDp = call.argument<Number>("minHeightDp")?.toInt() ?: 80
                    val maxWidthDp = call.argument<Number>("maxWidthDp")?.toInt() ?: minWidthDp
                    val maxHeightDp = call.argument<Number>("maxHeightDp")?.toInt() ?: minHeightDp
                    val updated = WidgetViewFactory.updateWidgetSize(
                        this,
                        appWidgetId,
                        minWidthDp,
                        minHeightDp,
                        maxWidthDp,
                        maxHeightDp
                    )
                    result.success(updated)
                }
                "captureWidgetSnapshot" -> {
                    val appWidgetId = call.argument<Number>("appWidgetId")?.toInt() ?: -1
                    val maxSidePx = call.argument<Number>("maxSidePx")?.toInt() ?: 320
                    val bytes = WidgetViewFactory.captureSnapshotBytes(appWidgetId, maxSidePx)
                    result.success(bytes)
                }
                "configureWidget" -> {
                    val appWidgetId = call.argument<Int>("appWidgetId") ?: -1
                    val info = if (appWidgetId != -1) {
                        appWidgetManager.getAppWidgetInfo(appWidgetId)
                    } else {
                        null
                    }
                    if (info?.configure != null) {
                        appWidgetHost.startAppWidgetConfigureActivityForResult(
                            this,
                            appWidgetId,
                            0,
                            REQUEST_CONFIGURE_APPWIDGET,
                            Bundle()
                        )
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "supportsSplitScreen" -> {
                    result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.N)
                }
                "isBiometricAvailable" -> {
                    result.success(isBiometricAvailable())
                }
                "authenticateBiometric" -> {
                    val title = call.argument<String>("title") ?: "Unlock"
                    val subtitle = call.argument<String>("subtitle")
                    val negative = call.argument<String>("negativeText") ?: "Use PIN"
                    authenticateBiometric(title, subtitle, negative, result)
                }
                "getDeviceTotalMemoryBytes" -> {
                    val activityManager =
                        getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
                    val memoryInfo = android.app.ActivityManager.MemoryInfo()
                    activityManager.getMemoryInfo(memoryInfo)
                    result.success(memoryInfo.totalMem)
                }
                "getDeviceMemoryInfo" -> {
                    val activityManager =
                        getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
                    val memoryInfo = android.app.ActivityManager.MemoryInfo()
                    activityManager.getMemoryInfo(memoryInfo)
                    result.success(
                        mapOf(
                            "totalRamBytes" to memoryInfo.totalMem,
                            "isLowRamDevice" to activityManager.isLowRamDevice
                        )
                    )
                }
                "getAvailableIconPacks" -> {
                    backgroundExecutor.execute {
                        val packs = iconPackManager.getAvailableIconPacks()
                        Handler(Looper.getMainLooper()).post { result.success(packs) }
                    }
                }
                "getThemedIcon" -> {
                    val appPackage = call.argument<String>("appPackage") ?: ""
                    val iconPackPackage = call.argument<String>("iconPackPackage") ?: ""
                    iconExecutor.execute {
                        try {
                            val bytes = iconPackManager.getThemedIcon(appPackage, iconPackPackage)
                            Handler(Looper.getMainLooper()).post { result.success(bytes) }
                        } catch (e: Throwable) {
                            Handler(Looper.getMainLooper()).post { result.success(null) }
                        }
                    }
                }
                "getOsIcon" -> {
                    val packageName = call.argument<String>("packageName") ?: ""
                    iconExecutor.execute {
                        try {
                            val appInfo = packageManager.getApplicationInfo(packageName, 0)
                            val drawable = packageManager.getApplicationIcon(appInfo)
                            val bytes = drawableToByteArray(drawable)
                            Handler(Looper.getMainLooper()).post { result.success(bytes) }
                        } catch (e: Throwable) {
                            Handler(Looper.getMainLooper()).post { result.success(null) }
                        }
                    }
                }
                "getMonochromeIcon" -> {
                    val packageName = call.argument<String>("packageName") ?: ""
                    iconExecutor.execute {
                        try {
                            var monoDrawable: Drawable? = null
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                val launcherApps = getSystemService(Context.LAUNCHER_APPS_SERVICE) as? android.content.pm.LauncherApps
                                val activities = launcherApps?.getActivityList(packageName, android.os.Process.myUserHandle())
                                val rawDrawable = if (!activities.isNullOrEmpty()) {
                                    activities[0].getIcon(resources.displayMetrics.densityDpi)
                                } else {
                                    val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
                                    val activityComponent = launchIntent?.component
                                    if (activityComponent != null) {
                                        try {
                                            packageManager.getActivityIcon(activityComponent)
                                        } catch (e: Throwable) {
                                            val appInfo = packageManager.getApplicationInfo(packageName, 0)
                                            packageManager.getApplicationIcon(appInfo)
                                        }
                                    } else {
                                        val appInfo = packageManager.getApplicationInfo(packageName, 0)
                                        packageManager.getApplicationIcon(appInfo)
                                    }
                                }

                                if (rawDrawable is android.graphics.drawable.AdaptiveIconDrawable) {
                                    monoDrawable = rawDrawable.monochrome
                                }
                            }

                            if (monoDrawable != null) {
                                val bytes = drawableToByteArray(monoDrawable)
                                Handler(Looper.getMainLooper()).post { result.success(bytes) }
                            } else {
                                Handler(Looper.getMainLooper()).post { result.success(null) }
                            }
                        } catch (e: Throwable) {
                            Handler(Looper.getMainLooper()).post { result.success(null) }
                        }
                    }
                }
                "uninstallApp" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        val intent = Intent(Intent.ACTION_DELETE)
                        intent.data = Uri.parse("package:$packageName")
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "syncHomeScene" -> {
                    result.success(null)
                }
                "invalidateCompositorIcons" -> {
                    result.success(null)
                }
                "startApp" -> {
                    val packageName = call.argument<String>("packageName")
                    val splitScreen = call.argument<Boolean>("splitScreen") ?: false
                    val sourceLeft = (call.argument<Number>("sourceLeft") ?: call.argument<Number>("sourceX"))?.toFloat()
                    val sourceTop = (call.argument<Number>("sourceTop") ?: call.argument<Number>("sourceY"))?.toFloat()
                    val sourceWidth = call.argument<Number>("sourceWidth")?.toFloat()
                    val sourceHeight = call.argument<Number>("sourceHeight")?.toFloat()

                    if (packageName != null) {
                        try {
                            val intent = packageManager.getLaunchIntentForPackage(packageName)
                            if (intent != null) {
                                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                                if (splitScreen && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                                    intent.addFlags(Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT)
                                    intent.addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
                                }

                                val density = resources.displayMetrics.density
                                val decorLoc = IntArray(2)
                                window.decorView.getLocationOnScreen(decorLoc)

                                val options = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                                    sourceLeft != null && sourceTop != null &&
                                    sourceWidth != null && sourceHeight != null &&
                                    sourceWidth > 0f && sourceHeight > 0f
                                ) {
                                    val relX = kotlin.math.round(sourceLeft * density).toInt()
                                    val relY = kotlin.math.round(sourceTop * density).toInt()
                                    val pxW = kotlin.math.round(sourceWidth * density).toInt().coerceAtLeast(1)
                                    val pxH = kotlin.math.round(sourceHeight * density).toInt().coerceAtLeast(1)
                                    val absX = decorLoc[0] + relX
                                    val absY = decorLoc[1] + relY

                                    intent.sourceBounds = android.graphics.Rect(
                                        absX,
                                        absY,
                                        absX + pxW,
                                        absY + pxH
                                    )

                                    ActivityOptions.makeClipRevealAnimation(
                                        window.decorView,
                                        relX,
                                        relY,
                                        pxW,
                                        pxH
                                    )
                                } else {
                                    LauncherSceneStore.lastLaunchedPackage = packageName
                                    LauncherSceneStore.lastLaunchedFromDrawer = false
                                    LauncherSceneStore.lastLaunchedReturnRect = null
                                    GoLauncherApplication.lastLaunchedAppRect = null
                                    ActivityOptions.makeBasic()
                                }

                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                                    try {
                                        options.setSplashScreenStyle(android.window.SplashScreen.SPLASH_SCREEN_STYLE_ICON)
                                    } catch (_: Throwable) {
                                        try {
                                            val method = options.javaClass.getMethod(
                                                "setSplashScreenStyle",
                                                Int::class.javaPrimitiveType
                                            )
                                            method.invoke(options, 1)
                                        } catch (_: Throwable) {}
                                    }
                                }

                                LauncherSceneStore.activeForegroundPackage = packageName
                                LauncherSceneStore.markHomeTransitionStarting()
                                startActivity(intent, options.toBundle())
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "setNavigationSettings" -> {
                    val contractEnabled = call.argument<Boolean>("gestureNavContractEnabled") ?: false
                    val warmEnabled = call.argument<Boolean>("keepLauncherWarmEnabled") ?: true
                    val durationMs = call.argument<Number>("durationMs")?.toInt() ?: 240
                    val beginAlpha = call.argument<Number>("beginAlpha")?.toFloat() ?: 0.0f
                    val beginScale = call.argument<Number>("beginScale")?.toFloat() ?: 0.93f
                    val beginOffsetY = call.argument<Number>("beginOffsetY")?.toFloat() ?: 0.0f
                    val pivotX = call.argument<Number>("pivotX")?.toFloat() ?: 0.5f
                    val pivotY = call.argument<Number>("pivotY")?.toFloat() ?: 0.5f
                    getSharedPreferences("swavoti_nav_prefs", Context.MODE_PRIVATE)
                        .edit()
                        .putBoolean("gesture_nav_contract", contractEnabled)
                        .putBoolean("keep_launcher_warm", warmEnabled)
                        .putInt("nav_duration_ms", durationMs)
                        .putFloat("nav_begin_alpha", beginAlpha)
                        .putFloat("nav_begin_scale", beginScale)
                        .putFloat("nav_begin_offset_y", beginOffsetY)
                        .putFloat("nav_pivot_x", pivotX)
                        .putFloat("nav_pivot_y", pivotY)
                        .apply()
                    result.success(null)
                }
                "appInfo" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        intent.data = Uri.parse("package:$packageName")
                        startActivity(intent)
                    }
                    result.success(null)
                }
                "changeWallpaper" -> {
                    val intent = Intent(Intent.ACTION_SET_WALLPAPER)
                    startActivity(Intent.createChooser(intent, "Select Wallpaper"))
                    result.success(null)
                }
                "setWallpaper" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val type = call.argument<Int>("type") ?: 3
                    if (bytes != null) {
                        try {
                            val bitmap = android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                            val wm = android.app.WallpaperManager.getInstance(context)
                            var flags = 0
                            if (type == 1 || type == 3) {
                                flags = flags or android.app.WallpaperManager.FLAG_SYSTEM
                                if (bitmap != null) {
                                    LauncherSceneStore.updateWallpaperSource(this, bitmap)
                                }
                            }
                            if (type == 2 || type == 3) flags = flags or android.app.WallpaperManager.FLAG_LOCK
                            wm.setBitmap(bitmap, null, true, flags)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    } else {
                        result.success(false)
                    }
                }
                "pickWallpaperImage" -> {
                    if (pendingWallpaperPickerResult != null) {
                        result.error(
                            "PICKER_ALREADY_OPEN",
                            "A wallpaper image picker is already open.",
                            null
                        )
                    } else {
                        pendingWallpaperPickerResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "image/*"
                        }
                        try {
                            startActivityForResult(intent, REQUEST_PICK_WALLPAPER)
                        } catch (e: Exception) {
                            pendingWallpaperPickerResult = null
                            result.error("PICKER_FAILED", e.message, null)
                        }
                    }
                }
                "controlMedia" -> {
                    val action = call.argument<String>("action") ?: ""
                    val position = call.argument<Number>("positionMs")?.toLong()
                    result.success(NotificationDotService.controlMedia(action, position, this))
                }
                "hasAudioPermission" -> {
                    result.success(LocalMusicManager.hasAudioPermission(this))
                }
                "requestAudioPermission" -> {
                    if (LocalMusicManager.hasAudioPermission(this)) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        pendingAudioPermissionResult = result
                        requestPermissions(
                            arrayOf(LocalMusicManager.requiredPermission()),
                            REQUEST_AUDIO_PERMISSION
                        )
                    } else {
                        result.success(true)
                    }
                }
                "getLocalMusicTracks" -> {
                    backgroundExecutor.execute {
                        val tracks = LocalMusicManager.queryLocalTracks(this)
                        Handler(Looper.getMainLooper()).post {
                            result.success(tracks)
                        }
                    }
                }
                "getLocalAlbumArt" -> {
                    val albumId = call.argument<Number>("albumId")?.toLong() ?: 0L
                    val trackId = call.argument<Number>("trackId")?.toLong() ?: 0L
                    iconExecutor.execute {
                        val bytes = LocalMusicManager.loadAlbumArtBytes(this, albumId, trackId)
                        Handler(Looper.getMainLooper()).post {
                            result.success(bytes)
                        }
                    }
                }
                "playLocalTrack" -> {
                    val trackId = call.argument<Number>("trackId")?.toLong() ?: -1L
                    val rawQueue = call.argument<List<*>>("queueIds")
                    val queueIds = rawQueue?.mapNotNull { (it as? Number)?.toLong() }
                    if (trackId <= 0L) {
                        result.success(false)
                    } else {
                        val started = LocalMusicManager.playTrack(this, trackId, queueIds)
                        result.success(started)
                    }
                }
                "queueLocalTrackNext" -> {
                    val trackId = call.argument<Number>("trackId")?.toLong() ?: -1L
                    result.success(
                        if (trackId > 0L) LocalMusicManager.queueTrackNext(trackId) else false
                    )
                }
                "shareLocalTrack" -> {
                    val contentUri = call.argument<String>("contentUri") ?: ""
                    val title = call.argument<String>("title") ?: "Audio"
                    result.success(
                        if (contentUri.isNotEmpty()) {
                            LocalMusicManager.shareTrack(this, contentUri, title)
                        } else {
                            false
                        }
                    )
                }
                "deleteLocalTrack" -> {
                    val trackId = call.argument<Number>("trackId")?.toLong() ?: -1L
                    val contentUri = call.argument<String>("contentUri") ?: ""
                    if (trackId <= 0L || contentUri.isEmpty()) {
                        result.success(false)
                    } else {
                        try {
                            val uri = Uri.parse(contentUri)
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                val pendingIntent = android.provider.MediaStore.createDeleteRequest(
                                    contentResolver,
                                    listOf(uri)
                                )
                                pendingDeleteAudioResult = result
                                pendingDeleteAudioTrackId = trackId
                                startIntentSenderForResult(
                                    pendingIntent.intentSender,
                                    REQUEST_DELETE_AUDIO,
                                    null,
                                    0,
                                    0,
                                    0,
                                    null
                                )
                            } else {
                                val rows = contentResolver.delete(uri, null, null)
                                if (rows > 0) {
                                    LocalMusicManager.onTrackDeletedFromDevice(trackId)
                                }
                                result.success(rows > 0)
                            }
                        } catch (e: Exception) {
                            pendingDeleteAudioResult = null
                            pendingDeleteAudioTrackId = -1L
                            result.success(false)
                        }
                    }
                }
                "launchMediaApp" -> {
                    val packageName = call.argument<String>("packageName")
                    val launchIntent = packageName?.let {
                        packageManager.getLaunchIntentForPackage(it)
                    }
                    if (launchIntent == null) {
                        result.success(false)
                    } else {
                        try {
                            startActivity(launchIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("MEDIA_APP_LAUNCH_FAILED", e.message, null)
                        }
                    }
                }
                "showMediaOutputSwitcher" -> {
                    try {
                        val mediaOutputIntent = Intent(
                            "com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG"
                        ).setPackage("com.android.systemui")
                        startActivity(mediaOutputIntent)
                    } catch (_: Exception) {
                        try {
                            startActivity(Intent("android.settings.panel.action.VOLUME"))
                        } catch (_: Exception) {
                            try {
                                startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                            } catch (e: Exception) {
                                result.error("MEDIA_OUTPUT_UNAVAILABLE", e.message, null)
                                return@setMethodCallHandler
                            }
                        }
                    }
                    result.success(true)
                }
                "setWallpaperOffset" -> {
                    val offset = call.argument<Double>("offset")?.toFloat() ?: 0f
                    try {
                        val windowToken = window.decorView.windowToken
                        if (windowToken != null) {
                            android.app.WallpaperManager.getInstance(context).setWallpaperOffsets(windowToken, offset, 0f)
                        }
                        LauncherSceneStore.updateWallpaperOffset(this, offset)
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "openGoogleDiscover" -> {
                    try {
                        val intent = Intent(Intent.ACTION_MAIN)
                        intent.setClassName("com.google.android.googlequicksearchbox", "com.google.android.apps.gsa.staticplugins.opa.OpaActivity")
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                    } catch (e: Exception) {
                        try {
                            val intent2 = Intent(Intent.ACTION_MAIN)
                            intent2.setPackage("com.google.android.googlequicksearchbox")
                            startActivity(intent2)
                        } catch (e2: Exception) {}
                    }
                    result.success(null)
                }
                "openNotificationSettings" -> {
                    try {
                        val intent = Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS")
                        startActivity(intent)
                    } catch (e: Exception) {}
                    result.success(null)
                }
                "openAccessibilitySettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("ACCESSIBILITY_SETTINGS_FAILED", e.message, null)
                    }
                }
                "isDefaultLauncher" -> {
                    try {
                        val intent = Intent(Intent.ACTION_MAIN)
                        intent.addCategory(Intent.CATEGORY_HOME)
                        val resolveInfo = packageManager.resolveActivity(
                            intent, android.content.pm.PackageManager.MATCH_DEFAULT_ONLY
                        )
                        val isDefault = resolveInfo?.activityInfo?.packageName == packageName
                        result.success(isDefault)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "openDefaultLauncherSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            val roleManager = getSystemService(android.app.role.RoleManager::class.java)
                            if (roleManager != null && !roleManager.isRoleHeld(android.app.role.RoleManager.ROLE_HOME)) {
                                val roleIntent = roleManager.createRequestRoleIntent(android.app.role.RoleManager.ROLE_HOME)
                                startActivityForResult(roleIntent, 999)
                            }
                        } else {
                            val intent = Intent(Settings.ACTION_HOME_SETTINGS)
                            startActivity(intent)
                        }
                    } catch (e: Exception) {
                        try {
                            startActivity(Intent(Settings.ACTION_HOME_SETTINGS))
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                "launchGoogleWeather" -> {
                    try {
                        // Method 1: Exported Activity
                        val intent = Intent(Intent.ACTION_MAIN)
                        intent.setClassName("com.google.android.googlequicksearchbox", "com.google.android.apps.search.weather.WeatherExportedActivity")
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                    } catch (e: Exception) {
                        try {
                            // Method 2: Deep Link
                            val intent2 = Intent(Intent.ACTION_VIEW)
                            intent2.data = Uri.parse("dynact://velour/weather/ProxyActivity")
                            intent2.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent2)
                        } catch (e2: Exception) {
                            try {
                                // Method 3: Deep Shortcut
                                val intent3 = Intent(Intent.ACTION_MAIN)
                                intent3.setPackage("com.google.android.googlequicksearchbox")
                                intent3.putExtra("s.shortcut_id", "Weather")
                                intent3.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent3)
                            } catch (e3: Exception) {
                                // Fallback fails
                            }
                        }
                    }
                    result.success(null)
                }
                "shareApp" -> {
                    val packageName = call.argument<String>("packageName")
                    if (packageName != null) {
                        val sendIntent: Intent = Intent().apply {
                            action = Intent.ACTION_SEND
                            putExtra(Intent.EXTRA_TEXT, "Check out this app: https://play.google.com/store/apps/details?id=$packageName")
                            type = "text/plain"
                        }
                        val shareIntent = Intent.createChooser(sendIntent, null)
                        shareIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(shareIntent)
                    }
                    result.success(null)
                }
                "openUrlInBrowser" -> {
                    val url = call.argument<String>("url")
                    val packageName = call.argument<String>("packageName")
                    if (url != null) {
                        try {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            if (packageName != null && packageName.isNotEmpty()) {
                                intent.setPackage(packageName)
                            }
                            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(intent)
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                "getInstalledBrowsers" -> {
                    val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse("http://www.google.com"))
                    val resolveInfos = packageManager.queryIntentActivities(browserIntent, android.content.pm.PackageManager.MATCH_ALL)
                    val browsers = mutableListOf<Map<String, Any>>()
                    for (info in resolveInfos) {
                        try {
                            val appInfo = packageManager.getApplicationInfo(info.activityInfo.packageName, 0)
                            val label = packageManager.getApplicationLabel(appInfo).toString()
                            val icon = packageManager.getApplicationIcon(appInfo)
                            val iconBytes = drawableToByteArray(icon)
                            
                            val map = mapOf(
                                "packageName" to info.activityInfo.packageName,
                                "label" to label,
                                "icon" to iconBytes
                            )
                            if (browsers.none { it["packageName"] == info.activityInfo.packageName }) {
                                browsers.add(map)
                            }
                        } catch (e: Throwable) { }
                    }
                    result.success(browsers)
                }
                "expandNotifications" -> {
                    try {
                        @Suppress("DEPRECATION")
                        val sbService = getSystemService("statusbar")
                        val sbClass = Class.forName("android.app.StatusBarManager")
                        val expandMethod = sbClass.getMethod("expandNotificationsPanel")
                        expandMethod.invoke(sbService)
                    } catch (_: Exception) {}
                    result.success(null)
                }
                "openGoogleVoiceSearch" -> {
                    val launched = tryStartAnyIntent(
                        listOf(
                            Intent("android.speech.action.WEB_SEARCH").apply {
                                setPackage("com.google.android.googlequicksearchbox")
                            },
                            Intent(Intent.ACTION_VOICE_COMMAND).apply {
                                setPackage("com.google.android.googlequicksearchbox")
                            },
                            Intent(Intent.ACTION_VOICE_COMMAND),
                            Intent("android.speech.action.VOICE_SEARCH_HANDS_FREE")
                        )
                    )
                    result.success(launched)
                }
                "openGoogleAiMode" -> {
                    try {
                        val geminiIntent = packageManager.getLaunchIntentForPackage("com.google.android.apps.bard")
                        if (geminiIntent != null) {
                            geminiIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            startActivity(geminiIntent)
                        } else {
                            try {
                                val assistIntent = Intent(Intent.ACTION_ASSIST).apply {
                                    setPackage("com.google.android.googlequicksearchbox")
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(assistIntent)
                            } catch (_: Exception) {
                                val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com/search?udm=24")).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(webIntent)
                            }
                        }
                    } catch (_: Exception) {
                        try {
                            val intent = Intent(Intent.ACTION_WEB_SEARCH).apply {
                                setPackage("com.google.android.googlequicksearchbox")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        } catch (_: Exception) {}
                    }
                    result.success(null)
                }
                "openWeatherActivity" -> {
                    val intent = Intent(this, WeatherActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    }
                    startActivity(intent)
                    result.success(true)
                }
                "openHomeSettingsActivity" -> {
                    pendingSubActivityReload = true
                    val intent = Intent(this, HomeSettingsActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    }
                    startActivity(intent)
                    result.success(true)
                }
                "openEditIconsActivity" -> {
                    pendingSubActivityReload = true
                    val intent = Intent(this, EditIconsActivity::class.java).apply {
                        addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    }
                    startActivity(intent)
                    result.success(true)
                }
                "getDeviceManufacturer" -> {
                    val manufacturer = (Build.MANUFACTURER ?: "").trim().lowercase()
                    val brand = (Build.BRAND ?: "").trim().lowercase()
                    result.success(if (manufacturer.isNotEmpty()) manufacturer else brand)
                }
                "getSystemWallpapers" -> {
                    backgroundExecutor.execute {
                        val paths = try {
                            SystemWallpaperHelper.collectSystemWallpapers(this)
                        } catch (_: Throwable) {
                            emptyList()
                        }
                        runOnUiThread { result.success(paths) }
                    }
                }
                "getAppShortcuts" -> {
                    val targetPkg = call.argument<String>("packageName") ?: ""
                    backgroundExecutor.execute {
                        val shortcutsList = mutableListOf<Map<String, Any>>()
                        try {
                            if (targetPkg.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                                val launcherApps = getSystemService(Context.LAUNCHER_APPS_SERVICE) as? android.content.pm.LauncherApps
                                if (launcherApps != null && launcherApps.hasShortcutHostPermission()) {
                                    val query = android.content.pm.LauncherApps.ShortcutQuery().apply {
                                        setPackage(targetPkg)
                                        setQueryFlags(
                                            android.content.pm.LauncherApps.ShortcutQuery.FLAG_MATCH_DYNAMIC or
                                                android.content.pm.LauncherApps.ShortcutQuery.FLAG_MATCH_MANIFEST or
                                                android.content.pm.LauncherApps.ShortcutQuery.FLAG_MATCH_PINNED
                                        )
                                    }
                                    val shortcuts = launcherApps.getShortcuts(query, android.os.Process.myUserHandle())
                                    if (shortcuts != null) {
                                        val sorted = shortcuts
                                            .filter { it.isEnabled }
                                            .sortedWith(compareBy<android.content.pm.ShortcutInfo> { !it.isDeclaredInManifest }.thenBy { it.rank })
                                            .take(4)
                                        for (sc in sorted) {
                                            val scMap = mutableMapOf<String, Any>()
                                            scMap["id"] = sc.id
                                            scMap["packageName"] = sc.`package`
                                            scMap["shortLabel"] = (sc.shortLabel ?: sc.longLabel ?: sc.id).toString()
                                            scMap["longLabel"] = (sc.longLabel ?: sc.shortLabel ?: sc.id).toString()
                                            val iconDrawable = try {
                                                launcherApps.getShortcutIconDrawable(sc, resources.displayMetrics.densityDpi)
                                            } catch (_: Throwable) { null }
                                            if (iconDrawable != null) {
                                                try {
                                                    scMap["icon"] = drawableToByteArray(iconDrawable, maxSize = 96)
                                                } catch (_: Throwable) {}
                                            }
                                            shortcutsList.add(scMap)
                                        }
                                    }
                                }
                            }
                        } catch (_: Throwable) {}
                        runOnUiThread { result.success(shortcutsList) }
                    }
                }
                "launchAppShortcut" -> {
                    val pkg = call.argument<String>("packageName") ?: ""
                    val shortcutId = call.argument<String>("shortcutId") ?: ""
                    var launched = false
                    try {
                        if (pkg.isNotEmpty() && shortcutId.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                            val launcherApps = getSystemService(Context.LAUNCHER_APPS_SERVICE) as? android.content.pm.LauncherApps
                            if (launcherApps != null && launcherApps.hasShortcutHostPermission()) {
                                launcherApps.startShortcut(pkg, shortcutId, null, null, android.os.Process.myUserHandle())
                                launched = true
                            }
                        }
                    } catch (_: Throwable) {}
                    result.success(launched)
                }
                "openGoogleLens" -> {
                    val candidates = mutableListOf<Intent>()
                    candidates.add(
                        Intent(Intent.ACTION_VIEW, Uri.parse("googleapp://lens")).apply {
                            setPackage("com.google.android.googlequicksearchbox")
                        }
                    )
                    packageManager.getLaunchIntentForPackage("com.google.ar.lens")?.let {
                        candidates.add(it)
                    }
                    candidates.add(
                        Intent().apply {
                            component = ComponentName(
                                "com.google.android.googlequicksearchbox",
                                "com.google.android.apps.search.lens.LensExportedActivity"
                            )
                        }
                    )
                    candidates.add(
                        Intent().apply {
                            component = ComponentName(
                                "com.google.android.googlequicksearchbox",
                                "com.google.android.apps.search.lens.LensActivity"
                            )
                        }
                    )
                    candidates.add(Intent(Intent.ACTION_VIEW, Uri.parse("googleapp://lens")))
                    candidates.add(Intent(Intent.ACTION_VIEW, Uri.parse("https://lens.google.com")))
                    val launched = tryStartAnyIntent(candidates)
                    result.success(launched)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATION_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    NotificationDotService.listener = { map ->
                        Handler(Looper.getMainLooper()).post {
                            events?.success(map)
                        }
                    }
                    // Trigger initial
                    NotificationDotService.listener?.invoke(NotificationDotService.notificationCounts)
                }

                override fun onCancel(arguments: Any?) {
                    NotificationDotService.listener = null
                }
            }
        )

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    NotificationDotService.mediaListener = { media ->
                        Handler(Looper.getMainLooper()).post {
                            events?.success(media)
                        }
                    }
                    NotificationDotService.mediaListener?.invoke(
                        NotificationDotService.mediaSnapshot
                    )
                    NotificationDotService.refreshCurrentMedia()
                }

                override fun onCancel(arguments: Any?) {
                    NotificationDotService.mediaListener = null
                }
            }
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST_PICK_WALLPAPER) {
            val pickerResult = pendingWallpaperPickerResult
            pendingWallpaperPickerResult = null
            if (pickerResult == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                pickerResult.success(null)
                return
            }
            try {
                val uri = data.data!!
                val bounds = BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                }
                contentResolver.openInputStream(uri)?.use { input ->
                    BitmapFactory.decodeStream(input, null, bounds)
                }
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                    throw IllegalArgumentException("Selected file is not a supported image.")
                }
                var sampleSize = 1
                while (bounds.outWidth / sampleSize > 2400 ||
                    bounds.outHeight / sampleSize > 2400
                ) {
                    sampleSize *= 2
                }
                val bitmap = contentResolver.openInputStream(uri)?.use { input ->
                    BitmapFactory.decodeStream(
                        input,
                        null,
                        BitmapFactory.Options().apply { inSampleSize = sampleSize }
                    )
                } ?: throw IllegalArgumentException("Could not read the selected image.")
                val bytes = ByteArrayOutputStream().use { output ->
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 90, output)
                    output.toByteArray()
                }
                pickerResult.success(bytes)
            } catch (e: Exception) {
                pickerResult.error("WALLPAPER_READ_FAILED", e.message, null)
            }
            return
        }
        if (requestCode == REQUEST_BIND_APPWIDGET) {
            if (resultCode == Activity.RESULT_OK) {
                pendingWidgetMethodResult?.success(true)
            } else {
                if (pendingWidgetIdToBind != -1) {
                    appWidgetHost.deleteAppWidgetId(pendingWidgetIdToBind)
                }
                pendingWidgetMethodResult?.success(false)
            }
            pendingWidgetIdToBind = -1
            pendingWidgetMethodResult = null
            return
        }
        if (requestCode == REQUEST_DELETE_AUDIO) {
            val delResult = pendingDeleteAudioResult
            val trackId = pendingDeleteAudioTrackId
            pendingDeleteAudioResult = null
            pendingDeleteAudioTrackId = -1L
            if (resultCode == Activity.RESULT_OK) {
                if (trackId > 0L) {
                    LocalMusicManager.onTrackDeletedFromDevice(trackId)
                }
                delResult?.success(true)
            } else {
                delResult?.success(false)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_AUDIO_PERMISSION) {
            val permResult = pendingAudioPermissionResult
            pendingAudioPermissionResult = null
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED
            permResult?.success(granted)
        }
    }

    private var biometricCancellation: android.os.CancellationSignal? = null

    /** True when the device has enrolled biometrics the platform prompt can use. */
    @android.annotation.SuppressLint("NewApi")
    private fun isBiometricAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val manager = getSystemService(android.hardware.biometrics.BiometricManager::class.java)
                    ?: return false
                val status = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    manager.canAuthenticate(
                        android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
                    )
                } else {
                    @Suppress("DEPRECATION")
                    manager.canAuthenticate()
                }
                status == android.hardware.biometrics.BiometricManager.BIOMETRIC_SUCCESS
            } else {
                packageManager.hasSystemFeature(android.content.pm.PackageManager.FEATURE_FINGERPRINT)
            }
        } catch (_: Exception) {
            false
        }
    }

    /** Shows the system biometric prompt. Replies true on success, false otherwise. */
    @android.annotation.SuppressLint("NewApi")
    private fun authenticateBiometric(
        title: String,
        subtitle: String?,
        negativeText: String,
        result: MethodChannel.Result
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || !isBiometricAvailable()) {
            result.success(false)
            return
        }
        biometricCancellation?.cancel()
        val cancellation = android.os.CancellationSignal()
        biometricCancellation = cancellation
        var replied = false
        fun reply(success: Boolean) {
            if (replied) return
            replied = true
            if (biometricCancellation === cancellation) biometricCancellation = null
            result.success(success)
        }
        try {
            val builder = android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle(title)
                .setNegativeButton(negativeText, mainExecutor) { _, _ -> reply(false) }
            if (!subtitle.isNullOrEmpty()) builder.setSubtitle(subtitle)
            builder.build().authenticate(
                cancellation,
                mainExecutor,
                object : android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(
                        authResult: android.hardware.biometrics.BiometricPrompt.AuthenticationResult?
                    ) = reply(true)

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence?) =
                        reply(false)
                }
            )
        } catch (e: Exception) {
            android.util.Log.w("MainActivity", "Biometric prompt failed", e)
            reply(false)
        }
    }

    private fun drawableToByteArray(drawable: Drawable, maxSize: Int = 150): ByteArray {
        var width = Math.max(1, drawable.intrinsicWidth)
        var height = Math.max(1, drawable.intrinsicHeight)

        // Scale down large drawables to prevent OOM / TransactionTooLargeException
        if (width > maxSize || height > maxSize) {
            val ratio = Math.min(maxSize.toFloat() / width, maxSize.toFloat() / height)
            width = Math.max(1, (width * ratio).toInt())
            height = Math.max(1, (height * ratio).toInt())
        }

        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        drawable.setBounds(0, 0, canvas.width, canvas.height)
        drawable.draw(canvas)
        
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.WEBP, 80, stream)
        bitmap.recycle()
        return stream.toByteArray()
    }

    private fun tryStartAnyIntent(intents: List<Intent>): Boolean {
        for (intent in intents) {
            try {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(intent)
                return true
            } catch (_: Throwable) {
            }
        }
        return false
    }
}
