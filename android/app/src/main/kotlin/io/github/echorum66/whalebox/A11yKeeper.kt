package io.github.echorum66.whalebox

import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import java.io.File

/**
 * 无障碍的「常驻」逻辑（照 dsh-go 的 A11yKeeper）。
 *
 * 要解决的问题：Android 会在这些情况下把无障碍服务悄悄关掉——系统省电清理、
 * 用户在多任务里划掉应用、某些 ROM 的「应用休眠」。表现是「开了又关」，
 * 用户以为按钮坏了。
 *
 * 手段分三档，从弱到强，都不申请额外权限去骗系统：
 *  1. **self**（默认）：只观察。发现被关了就记一笔，界面提示「重新打开鲸盒才能恢复」；
 *  2. **root**：发现被关就 `settings put secure enabled_accessibility_services …` 写回去
 *     （需要 su，模拟器/自编译机器常见）；
 *  3. **shizuku / adb**：由用户在外面授权一次，鲸盒只负责给出「复制这条命令」，
 *     不假装能自己做到——Shell 权限不是应用能自取的。
 *
 * 注：`expected` 这个标志是「用户想让它开着」的意图，存在静态字段里；
 * 进程被杀后自然丢失，所以被强杀后需要用户重新打开鲸盒，这一点在界面上说清楚。
 */
object A11yKeeper {
    private const val TAG = "WhaleA11yKeeper"
    private const val INTERVAL_MS = 8000L

    /** 用户是否希望无障碍保持开启（自动恢复开关打开时置位）。 */
    @Volatile
    var expected: Boolean = false

    /** 最近一次恢复尝试的结果，给界面显示。 */
    @Volatile
    var lastResult: String = ""

    /** 授权方式：self / root / shizuku / adb。 */
    @Volatile
    var mode: String = "self"

    private val handler = Handler(Looper.getMainLooper())
    private var running = false
    private var context: Context? = null

    private val tick = object : Runnable {
        override fun run() {
            val ctx = context ?: return
            if (expected && !isEnabled(ctx)) {
                val restored = tryRestore(ctx)
                lastResult = if (restored) {
                    Log.i(TAG, "accessibility service was off; restored via $mode")
                    "已自动恢复（$mode）"
                } else {
                    Log.w(TAG, "accessibility service off; restore unavailable in mode $mode")
                    "被系统关掉了，当前方式无法自动恢复"
                }
            }
            if (running) handler.postDelayed(this, INTERVAL_MS)
        }
    }

    fun start(ctx: Context) {
        context = ctx.applicationContext
        if (running) return
        running = true
        handler.postDelayed(tick, INTERVAL_MS)
    }

    fun stop() {
        running = false
        handler.removeCallbacks(tick)
    }

    /** 服务是否在系统里被勾选（不代表已绑定）。 */
    fun isEnabled(ctx: Context): Boolean {
        val raw = try {
            Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
        } catch (_: Exception) {
            null
        } ?: return false
        val me = ComponentName(ctx.packageName, WhaleAccessibilityService::class.java.name)
        return raw.split(':').any { ComponentName.unflattenFromString(it.trim()) == me }
    }

    /** 用户在设置里勾选但系统没绑定（正在重连）。 */
    fun isBound(): Boolean = WhaleAccessibilityService.isConnected()

    /**
     * 尝试把服务写回系统设置。只有 root 能做到；其它方式返回 false，
     * 由界面提示用户处理（Shizuku/ADB 的授权在外面完成）。
     */
    fun tryRestore(ctx: Context): Boolean = when (mode) {
        "root" -> runAsRoot(
            "settings put secure enabled_accessibility_services " +
                "${ctx.packageName}/${WhaleAccessibilityService::class.java.name}",
        ) && runAsRoot("settings put secure accessibility_enabled 1")
        else -> false
    }

    /** 一次性的授权命令，给界面「复制授权命令」用。 */
    fun grantCommand(ctx: Context): String {
        val component = "${ctx.packageName}/${WhaleAccessibilityService::class.java.name}"
        return "adb shell settings put secure enabled_accessibility_services $component\n" +
            "adb shell settings put secure accessibility_enabled 1"
    }

    private fun runAsRoot(command: String): Boolean = try {
        val process = Runtime.getRuntime().exec(arrayOf("su", "-c", command))
        // 带超时：su 弹授权框时不能把调用线程（通常是主线程里的通道调用）钉死。
        val done = process.waitFor(3, java.util.concurrent.TimeUnit.SECONDS)
        if (!done) {
            process.destroy()
            false
        } else {
            process.exitValue() == 0
        }
    } catch (e: Exception) {
        Log.w(TAG, "root restore failed", e)
        false
    }

    /**
     * 有没有 su（界面据此判断 root 档是否可用）。
     *
     * 只在第一次做真实探测，结果缓存：这里会被 MethodChannel 在主线程调用，
     * `which su` 在个别 ROM 上会挂住，waitFor 无超时会让整个界面 ANR。
     */
    @Volatile
    private var rootCache: Boolean? = null

    fun hasRoot(): Boolean {
        rootCache?.let { return it }
        val byFile = listOf("/system/bin/su", "/system/xbin/su", "/sbin/su").any { File(it).exists() }
        val result = byFile || try {
            val process = Runtime.getRuntime().exec(arrayOf("which", "su"))
            val done = process.waitFor(400, java.util.concurrent.TimeUnit.MILLISECONDS)
            if (!done) {
                process.destroy()
                false
            } else {
                process.exitValue() == 0
            }
        } catch (_: Exception) {
            false
        }
        rootCache = result
        return result
    }
}
