package io.github.echorum66.whalebox

import android.accessibilityservice.AccessibilityServiceInfo
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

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
                    // ── 引导里「想让鲸盒帮你做哪些事」要用的几项 ──────────
                    // 厂商（vivo / 小米 / 华为 / 荣耀 / OPPO / 三星）决定
                    // walk 上多不多「后台 / 自启动 / 浮窗」这几个换页开关。
                    "vendor" -> result.success(vendorKey())
                    "appLabel" -> result.success(appLabel())
                    // 电池优化豁免：没有它，锁屏一会儿引擎就被冻结。
                    "batteryExempt" -> result.success(isBatteryExempt())
                    "requestBatteryExempt" -> result.success(requestBatteryExempt())
                    "networkMetered" -> result.success(isMetered())
                    // 厂商自己的开关页；打不开就退到应用详情页（返回 true：
                    // 人已经被带到能改的地方了，具体改没改由人自己说）。
                    "openVendorSettings" -> {
                        val which = call.argument<String>("switch") ?: ""
                        result.success(openVendorSettings(which))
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

    // ── 引导「想让鲸盒帮你做哪些事」：厂商、电池、厂商开关页 ──────────────

    /**
     * 厂商键，与 Dart 侧 `vendorSwitches` 的键一一对应。
     *
     * 判 `MANUFACTURER` 优先（`BRAND` 在部分机型上是营销名），都取小写：
     * Honor 的 MANUFACTURER 仍是 HONOR、Redmi 的 BRAND 是 Redmi。
     */
    private fun vendorKey(): String? {
        val m = (Build.MANUFACTURER ?: "").lowercase(Locale.ROOT)
        val b = (Build.BRAND ?: "").lowercase(Locale.ROOT)
        return when {
            m.contains("huawei") -> "huawei"
            m.contains("honor") || b.contains("honor") -> "honor"
            m.contains("xiaomi") || m.contains("redmi") || m.contains("poco") ||
                b.contains("xiaomi") || b.contains("redmi") || b.contains("poco") -> "xiaomi"
            m.contains("vivo") || m.contains("iqoo") || b.contains("vivo") || b.contains("iqoo") -> "vivo"
            m.contains("oppo") || m.contains("realme") || b.contains("oppo") || b.contains("realme") -> "oppo"
            m.contains("samsung") -> "samsung"
            else -> null
        }
    }

    /** 系统设置里这个 App 的名字（厂商设置页的文案里要用）。 */
    private fun appLabel(): String = try {
        val info = packageManager.getApplicationInfo(packageName, 0)
        packageManager.getApplicationLabel(info).toString()
    } catch (_: Exception) {
        "鲸盒"
    }

    /** 是否已经在电池优化白名单里。 */
    private fun isBatteryExempt(): Boolean {
        val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return false
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    /**
     * 拉起「允许后台运行」的系统弹窗。
     *
     * Google 对 `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 有上架限制，
     * 部分 ROM 直接抛 ActivityNotFound；这时退到电池优化列表页，再不行就
     * 交给 `openSettings` 落到应用详情页。
     */
    private fun requestBatteryExempt(): Boolean {
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:$packageName"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            return true
        } catch (_: Exception) {
            openSettings(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
            return true
        }
    }

    /** 当前网络是不是按流量计费（语音模型下载前要提醒）。 */
    private fun isMetered(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return false
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    /**
     * 打开厂商自己的开关页（后台 / 自启动 / 后台弹出界面）。
     *
     * 这些开关没有 API 能读也没 API 能写，只能把人带到那一页。组件名按各家
     * 常见 ROM 写，一个都打不开就退回应用详情页——那里至少能进「权限」，
     * 用户自己也能找到。
     */
    private fun openVendorSettings(which: String): Boolean {
        val candidates = mutableListOf<Intent>()
        when (vendorKey()) {
            "vivo" -> when (which) {
                "background" -> candidates += Intent().setComponent(
                    ComponentName("com.vivo.abe", "com.vivo.applicationbehaviorengine.ui.ExcessivePowerManagerActivity"),
                )
                "autostart" -> candidates += Intent().setComponent(
                    ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
                )
                "popup" -> candidates += Intent().setComponent(
                    ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.SoftPermissionDetailActivity"),
                )
            }
            "xiaomi" -> when (which) {
                "background" -> candidates += Intent().setComponent(
                    ComponentName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"),
                )
                "autostart" -> candidates += Intent().setComponent(
                    ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
                )
                "popup" -> candidates += Intent().setComponent(
                    ComponentName("com.miui.securitycenter", "com.miui.permcenter.permissions.PermissionsEditorActivity"),
                )
            }
            "huawei", "honor" -> candidates += Intent().setComponent(
                ComponentName("com.huawei.systemmanager", "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity"),
            )
            "oppo" -> candidates += Intent().setComponent(
                ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            )
        }
        for (intent in candidates) {
            try {
                startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (_: Exception) {
                // 下一个候选。
            }
        }
        openSettings(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri())
        return true
    }

    @Suppress("unused")
    private fun appContext(): Context = applicationContext
}
