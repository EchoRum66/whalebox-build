package io.github.echorum66.whalebox

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * 鲸盒的原生活动。
 *
 * 只做一件 Flutter 侧做不到的事：查询两类「不是 Android 运行时权限」的授权状态。
 *  - 悬浮窗（SYSTEM_ALERT_WINDOW）：Settings.canDrawOverlays()
 *  - 无障碍（Accessibility Service）：读 Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
 *
 * 这两样没有 requestPermissions 这一步，只能引导用户去系统设置页里手动开，
 * permission_handler 对前者的 grant 也只是跳转，后者干脆没有对应枚举，
 * 所以这里用一个 MethodChannel 把真实状态读出来。
 */
class MainActivity : FlutterActivity() {

    private val channelName = "io.github.echorum66.whalebox/capability"

    /**
     * 手机操控通道（照 dsh-go 的 PhoneBridge 形态）。
     *
     * 无障碍服务没有 FlutterEngine，所以通道必须挂在 Activity 上，再由这里
     * 转发到服务实例。服务没连上时统一返回 connected=false，不抛异常。
     */
    private val phoneChannelName = "io.github.echorum66.whalebox/phone"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canDrawOverlays" -> result.success(canDrawOverlays())
                    // Dart 侧解析 Android 版本字符串并不可靠（部分 ROM 不带
                    // "(API 35)"），这里直接给权威值，权限分支才不会走错。
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "openOverlaySettings" -> {
                        openOverlaySettings()
                        result.success(true)
                    }
                    "isAccessibilityEnabled" -> {
                        val service = call.argument<String>("service")
                        result.success(isAccessibilityEnabled(service))
                    }
                    "openAccessibilitySettings" -> {
                        openSettings(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                        result.success(true)
                    }
                    "openAppDetailsSettings" -> {
                        openSettings(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri())
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, phoneChannelName)
            .setMethodCallHandler { call, result ->
                val service = WhaleAccessibilityService.instance
                when (call.method) {
                    "status" -> result.success(
                        mapOf(
                            "connected" to (service != null),
                            "enabled" to WhaleAccessibilityService.isEnabled(this),
                            // 三态：connected / enabled_not_connected / disabled（照 dsh-go 的 a11yState）
                            "state" to WhaleAccessibilityService.state(this),
                        ),
                    )
                    "keeperStatus" -> result.success(
                        mapOf(
                            "expected" to A11yKeeper.expected,
                            "mode" to A11yKeeper.mode,
                            "lastResult" to A11yKeeper.lastResult,
                            "enabled" to A11yKeeper.isEnabled(this),
                            "bound" to A11yKeeper.isBound(),
                            "root" to A11yKeeper.hasRoot(),
                            "command" to A11yKeeper.grantCommand(this),
                        ),
                    )
                    "keeperSet" -> {
                        A11yKeeper.expected = call.argument<Boolean>("expected") ?: false
                        A11yKeeper.mode = call.argument<String>("mode") ?: "self"
                        A11yKeeper.start(applicationContext)
                        result.success(
                            mapOf(
                                "expected" to A11yKeeper.expected,
                                "mode" to A11yKeeper.mode,
                                "lastResult" to A11yKeeper.lastResult,
                                "enabled" to A11yKeeper.isEnabled(this),
                                "bound" to A11yKeeper.isBound(),
                                "root" to A11yKeeper.hasRoot(),
                                "command" to A11yKeeper.grantCommand(this),
                            ),
                        )
                    }
                    "tree" -> {
                        if (service == null) {
                            result.success("[]")
                        } else {
                            result.success(service.dumpTree())
                        }
                    }
                    "texts" -> result.success(service?.recentEventTexts() ?: "[]")
                    "overlayStatus" -> result.success(
                        mapOf(
                            "state" to (service?.overlayState ?: "hidden"),
                            "connected" to (service != null),
                        ),
                    )
                    "overlayShow" -> {
                        val show = call.argument<Boolean>("show") ?: true
                        // 三道闸：服务没连上 / 没有悬浮窗权限 / 真的加窗失败。
                        // 每一种都要把原因带回去，UI 才能说人话（0.1.15 是三者皆无提示）。
                        var reason: String? = when {
                            service == null -> "service-not-connected"
                            show && !canDrawOverlays() -> "no-overlay-permission"
                            else -> null
                        }
                        var detail: String? = null
                        if (reason == null) {
                            try {
                                if (show) service?.showOverlay() else service?.hideOverlay()
                            } catch (error: Throwable) {
                                reason = "overlay-failed"
                                detail = error.message ?: error.javaClass.simpleName
                            }
                        }
                        result.success(
                            mapOf(
                                "state" to (service?.overlayState ?: "hidden"),
                                "connected" to (service != null),
                                "reason" to reason,
                                "detail" to detail,
                            ),
                        )
                    }
                    "overlayState" -> {
                        val state = call.argument<String>("state") ?: "running"
                        service?.setOverlayState(state)
                        result.success(mapOf("state" to (service?.overlayState ?: "hidden")))
                    }
                    "tap" -> {
                        val x = call.argument<Int>("x") ?: 0
                        val y = call.argument<Int>("y") ?: 0
                        result.success(service?.tap(x, y) ?: false)
                    }
                    "swipe" -> {
                        val x1 = call.argument<Int>("x1") ?: 0
                        val y1 = call.argument<Int>("y1") ?: 0
                        val x2 = call.argument<Int>("x2") ?: 0
                        val y2 = call.argument<Int>("y2") ?: 0
                        val ms = (call.argument<Int>("durationMs") ?: 300).toLong()
                        result.success(service?.swipe(x1, y1, x2, y2, ms) ?: false)
                    }
                    "global" -> {
                        val action = call.argument<String>("action") ?: ""
                        result.success(service?.global(action) ?: false)
                    }
                    "screenshot" -> {
                        val png = service?.screenshotPng()
                        if (png == null) {
                            result.success(null)
                        } else {
                            result.success(android.util.Base64.encodeToString(png, android.util.Base64.NO_WRAP))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun canDrawOverlays(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(this)
        } else {
            // Android 6 以前没有这套开关，装了就当作允许。
            true
        }
    }

    private fun openOverlaySettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            openSettings(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, packageUri())
        }
    }

    /**
     * 无障碍服务是否已被用户在系统设置里勾选。
     *
     * 用 AccessibilityManager.getEnabledAccessibilityServiceList 而不是读
     * Settings.Secure 的字符串：前者是系统维护的权威列表（已经过服务存活
     * 校验），字符串只是它的持久化副本，Rom 不同步时会出现「显示已开、
     * 实际没跑」的假状态。传 null 时只判断「本包有没有任何无障碍服务被启用」。
     */
    private fun isAccessibilityEnabled(service: String?): Boolean {
        val manager = getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager
            ?: return false
        val enabled = manager.getEnabledAccessibilityServiceList(
            AccessibilityServiceInfo.FEEDBACK_ALL_MASK,
        )
        for (info in enabled) {
            val serviceInfo = info?.resolveInfo?.serviceInfo ?: continue
            if (serviceInfo.packageName != packageName) continue
            if (service.isNullOrEmpty() || serviceInfo.name.endsWith(service)) return true
        }
        return false
    }

    private fun openSettings(action: String, data: Uri? = null) {
        val intent = Intent(action).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (data != null) this.data = data
        }
        try {
            startActivity(intent)
        } catch (_: Exception) {
            // 某些 ROM 缺这两个设置页，退回到应用详情页，别把用户卡在原地。
            try {
                startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        .setData(packageUri())
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
            } catch (_: Exception) {
                // 放弃：界面侧会提示「请到系统设置手动开启」。
            }
        }
    }

    private fun packageUri(): Uri = Uri.fromParts("package", packageName, null)

    @Suppress("unused")
    private fun appContext(): Context = applicationContext
}
