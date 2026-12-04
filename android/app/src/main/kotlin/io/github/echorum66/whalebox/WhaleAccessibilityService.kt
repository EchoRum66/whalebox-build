package io.github.echorum66.whalebox

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.accessibilityservice.GestureDescription
import android.graphics.Bitmap
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import io.github.echorum66.whalebox.a11y.ControlListener
import io.github.echorum66.whalebox.a11y.ControlOverlay
import io.github.echorum66.whalebox.a11y.PhoneControl as A11yPhoneControl
import io.github.echorum66.whalebox.a11y.PhoneRegistry
import io.github.echorum66.whalebox.a11y.TaskControls
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.util.ArrayDeque
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * 鲸盒的手机操控服务（照 dsh-go 的 PhoneA11yService 裁剪）。
 *
 * 与 dsh-go 的关系：协议、事件处理要点、手势/读树/截图能力都按它的实现对齐；
 * 但它那套 ControlOverlay / MainScreenDriver（约 700KB Kotlin，另依赖 pet、
 * runtime、mlkit 半个仓库）没有搬，鲸盒这边只保留「能读、能点、能截」的最小面。
 *
 * 四条不能动的要点（都写在 res/xml 的注释里）：
 *  1. isAccessibilityTool=false —— Play Protect 下更安全，dataSensitive 视图对我们隐藏；
 *  2. 不设 notificationTimeout —— 设了每类事件只投最后一个，文本会丢；
 *  3. 事件类型必须全（含 selectionChanged / scrolled）—— 有些 App 只在事件里带文本；
 *  4. 事件里的文本要自己记（[EventTextStore]），读树时补进节点。
 */
class WhaleAccessibilityService : AccessibilityService() {

    private val main = Handler(Looper.getMainLooper())

    /** 事件里带的文本，按 windowId 存最近若干条；读树时用来补空节点。 */
    private val eventTexts = EventTextStore()

    /** 悬浮条：dsh-go 的 ControlOverlay 整组（球 / 胶囊 / 卡片 / 边缘光束 / 拖动贴边）。 */
    private var control: ControlOverlay? = null

    /** 悬浮条要显示的任务：鲸盒只有一个「正在操控」状态，由设置页开关与悬浮条按钮共同驱动。 */
    private val task = WhaleTaskControls(this)

    private val controllerListener = object : ControlListener {
        // 悬浮条的暂停 / 停止按钮都走这里拿到「当前任务」；不返回 null，按钮才有效。
        override fun shownControls(): TaskControls = task
        override fun onAccessibilityChanged(connected: Boolean) {}
    }

    /** 悬浮条状态：hidden / running / paused / stopped（Dart 侧读 overlayStatus）。 */
    @Volatile
    var overlayState: String = "hidden"
        private set

    fun showOverlay() {
        val view = control ?: run {
            val made = ControlOverlay(this)
            control = made
            PhoneRegistry.overlayGate = made
            PhoneRegistry.controlListener = controllerListener
            A11yPhoneControl.start().setLive(A11yPhoneControl.LiveTask(TASK_ID, null))
            made
        }
        task.begin()
        overlayState = if (task.isPaused()) "paused" else "running"
        view.status(statusText())
    }

    fun hideOverlay() {
        control?.destroy()
        control = null
        PhoneRegistry.overlayGate = null
        PhoneRegistry.controlListener = null
        A11yPhoneControl.stop()
        overlayState = "hidden"
    }

    fun setOverlayState(state: String) {
        when (state) {
            "paused" -> {
                task.setPaused(true)
                control?.status(statusText())
                overlayState = "paused"
            }
            "running" -> {
                task.setPaused(false)
                control?.status(statusText())
                overlayState = "running"
            }
            "stopped", "hidden" -> hideOverlay()
        }
    }

    /** 悬浮条上点了暂停 / 继续：把状态同步给设置页。 */
    fun onUiPauseChanged(paused: Boolean) {
        overlayState = if (paused) "paused" else "running"
    }

    /** 悬浮条上点了停止：控件自己会先显示「已停止」再收起，这里只同步状态。 */
    fun onUiStop() {
        overlayState = "stopped"
    }

    private fun statusText(): String = if (task.isPaused()) "鲸盒正在操作 · 已暂停" else "鲸盒正在操作"

    override fun onServiceConnected() {
        super.onServiceConnected()
        if (instance !== this) instance = this
        // 这行日志是「绑定是否真的建立」的唯一证据：dumpsys 显示 enabled 但没这行，
        // 就说明系统没把它 bind 起来（label/权限/类路径三者之一不对）。
        android.util.Log.i(TAG, "accessibility service connected")
        A11yKeeper.start(applicationContext)
        val info = serviceInfo ?: return
        // 配置里已声明；这里再显式追加一次，防止某些 ROM 覆盖 flags。
        info.flags = info.flags or
            AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS or
            AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
            AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS
        serviceInfo = info
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        val e = event ?: return
        // 只记「文本类」事件，且跳过密码框。平台在回调结束就重用 event，
        // 所以这里必须立刻把字符串拷出来，不能留 event 引用。
        if (e.eventType == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED ||
            e.eventType == AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED
        ) {
            if (!e.isPassword) {
                eventTexts.add(e.windowId, e.text.joinToString(""))
            }
        }
        // 窗口切换后，旧窗口的文本作废（新窗口的 windowId 不会复用旧文本）。
        if (e.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            eventTexts.forgetWindow(e.windowId)
        }
    }

    override fun onInterrupt() {
        // 系统收回反馈通道时不做任何事：鲸盒没有常驻朗读/震动，
        // 任务归属与已下发的手势都不受影响。
    }

    override fun onUnbind(intent: android.content.Intent?): Boolean {
        android.util.Log.i(TAG, "accessibility service unbound")
        if (instance === this) instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        android.util.Log.i(TAG, "accessibility service destroyed")
        hideOverlay()
        if (instance === this) instance = null
        super.onDestroy()
    }

    // ─────────────────────────── 能力：读树 ───────────────────────────

    /**
     * 读当前窗口的可访问树，返回 JSON 数组字符串。
     *
     * 限制节点数与深度：整棵树在某些 App 上能到几千个节点，全量序列化会卡住
     * 桥调用（25s 超时）。400 个节点、深度 24 足够覆盖一屏可见内容。
     */
    fun dumpTree(maxNodes: Int = 400, maxDepth: Int = 24): String {
        val root = rootInActiveWindow ?: return "[]"
        val out = JSONArray()
        val queue = ArrayDeque<Pair<AccessibilityNodeInfo, Int>>()
        queue.add(root to 0)
        try {
            while (queue.isNotEmpty() && out.length() < maxNodes) {
                val (node, depth) = queue.removeFirst()
                val text = node.text?.toString().orEmpty()
                val desc = node.contentDescription?.toString().orEmpty()
                // 节点自己没有文本时，用事件里记下的那一份补上（vivo 计算器就是这类）。
                val eventText = if (text.isEmpty() && desc.isEmpty()) eventTexts.text(node.windowId) else null
                val bounds = Rect()
                node.getBoundsInScreen(bounds)
                out.put(
                    JSONObject()
                        .put("text", text.ifEmpty { eventText ?: "" })
                        .put("desc", desc)
                        .put("cls", node.className?.toString().orEmpty())
                        .put("pkg", node.packageName?.toString().orEmpty())
                        .put("clickable", node.isClickable)
                        .put("editable", node.isEditable)
                        .put("scrollable", node.isScrollable)
                        .put("bounds", JSONArray(listOf(bounds.left, bounds.top, bounds.right, bounds.bottom)))
                        .put("depth", depth)
                )
                if (depth >= maxDepth) continue
                for (i in 0 until node.childCount) {
                    node.getChild(i)?.let { queue.add(it to depth + 1) }
                }
            }
        } catch (_: Exception) {
            // 树在遍历中被回收是常态，已收集到的部分照样返回。
        }
        return out.toString()
    }

    // ─────────────────────────── 能力：手势 ───────────────────────────

    fun tap(x: Int, y: Int): Boolean {
        val path = Path().apply { moveTo(x.toFloat(), y.toFloat()) }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 60))
            .build()
        return dispatchGesture(gesture, null, main)
    }

    fun swipe(x1: Int, y1: Int, x2: Int, y2: Int, durationMs: Long): Boolean {
        val path = Path().apply {
            moveTo(x1.toFloat(), y1.toFloat())
            lineTo(x2.toFloat(), y2.toFloat())
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, durationMs.coerceIn(60, 3000)))
            .build()
        return dispatchGesture(gesture, null, main)
    }

    fun global(action: String): Boolean {
        val id = when (action) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents" -> GLOBAL_ACTION_RECENTS
            "notifications" -> GLOBAL_ACTION_NOTIFICATIONS
            "quickSettings" -> GLOBAL_ACTION_QUICK_SETTINGS
            "lock" -> if (Build.VERSION.SDK_INT >= 28) GLOBAL_ACTION_LOCK_SCREEN else return false
            else -> return false
        }
        return performGlobalAction(id)
    }

    // ─────────────────────────── 能力：截图 ───────────────────────────

    /** 截图并压成 PNG 字节；API < 30 或系统拒绝时返回 null。 */
    fun screenshotPng(): ByteArray? {
        if (Build.VERSION.SDK_INT < 30) return null
        val latch = CountDownLatch(1)
        var png: ByteArray? = null
        try {
            takeScreenshot(
                Display.DEFAULT_DISPLAY,
                // 注意：takeScreenshot 的第二个参数是 Executor，不是 Handler；
                // dispatchGesture 的第三个参数才是 Handler。两者不能互换。
                mainExecutor,
                object : TakeScreenshotCallback {
                    override fun onSuccess(result: ScreenshotResult) {
                        val buffer = result.hardwareBuffer
                        val bitmap = Bitmap.wrapHardwareBuffer(buffer, result.colorSpace)
                        val copy = bitmap?.copy(Bitmap.Config.ARGB_8888, false)
                        bitmap?.recycle()
                        buffer.close()
                        if (copy != null) {
                            val stream = ByteArrayOutputStream()
                            // 0.8 + 长边限 1440：手机全屏截图不压缩会有 8MB+，桥会拒。
                            val scaled = scaleDown(copy, 1440)
                            scaled.compress(Bitmap.CompressFormat.PNG, 100, stream)
                            if (scaled !== copy) scaled.recycle()
                            copy.recycle()
                            png = stream.toByteArray()
                        }
                        latch.countDown()
                    }

                    override fun onFailure(errorCode: Int) {
                        latch.countDown()
                    }
                },
            )
            latch.await(3, TimeUnit.SECONDS)
        } catch (_: Exception) {
            return null
        }
        return png
    }

    private fun scaleDown(source: Bitmap, maxEdge: Int): Bitmap {
        val longest = maxOf(source.width, source.height)
        if (longest <= maxEdge) return source
        val ratio = maxEdge.toFloat() / longest
        return Bitmap.createScaledBitmap(
            source,
            (source.width * ratio).toInt().coerceAtLeast(1),
            (source.height * ratio).toInt().coerceAtLeast(1),
            true,
        )
    }

    fun recentEventTexts(limit: Int = 12): String = eventTexts.dump(limit)

    companion object {
        private const val TAG = "WhaleA11y"

        /** 悬浮条上的「任务」只有一个：鲸盒不跑多任务队列，id 固定。 */
        private const val TASK_ID = 1L

        /** 当前连上的服务实例；没连上时为 null。 */
        @Volatile
        var instance: WhaleAccessibilityService? = null
            private set

        fun isConnected(): Boolean = instance != null

        /**
         * 用户是否在系统设置里勾选了鲸盒（可能还没绑定）。
         *
         * 与 dsh-go 相同，用 component 精确比对：字符串里出现包名不等于我们的
         * 服务被启用（一个包可以有多个无障碍服务）。
         *
         * 0.1.13：先看总开关 `ACCESSIBILITY_ENABLED`。总开关是 0 时列表里的残留项
         * 不算数——那正是「显示开着但从来没绑定」的来源（dsh-go PhoneA11yService.isEnabled）。
         */
        fun isEnabled(context: android.content.Context): Boolean {
            val master = try {
                android.provider.Settings.Secure.getInt(
                    context.contentResolver,
                    android.provider.Settings.Secure.ACCESSIBILITY_ENABLED,
                )
            } catch (_: Exception) {
                0
            }
            if (master != 1) return false
            val list = try {
                android.provider.Settings.Secure.getString(
                    context.contentResolver,
                    android.provider.Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
                )
            } catch (_: Exception) {
                null
            } ?: return false
            val me = android.content.ComponentName(context.packageName, WhaleAccessibilityService::class.java.name)
            return list.split(':').any { entry ->
                android.content.ComponentName.unflattenFromString(entry.trim()) == me
            }
        }

        /**
         * 三态（照 dsh-go `PhoneControl.a11yState()`）：
         *  CONNECTED             服务已连上（instance 非空）
         *  ENABLED_NOT_CONNECTED 设置里开着，但系统还没 bind（或刚被回收）
         *  DISABLED              真的没开
         */
        fun state(context: android.content.Context): String = when {
            instance != null -> "connected"
            isEnabled(context) -> "enabled_not_connected"
            else -> "disabled"
        }
    }
}

/**
 * 悬浮条按钮（暂停 / 继续 / 停止）对应的任务控制。
 *
 * dsh-go 里 TaskControls 是任务执行器的一部分（暂停后驱动不再下发动作）。鲸盒没有任务执行链，
 * 这里只把它当成「悬浮条上的状态开关」：暂停 / 继续改状态并同步回设置页，停止即收起悬浮条。
 * 语义与 dsh-go 对齐：暂停时 isPaused() 为真，悬浮条据此显示「已暂停」。
 */
private class WhaleTaskControls(private val service: WhaleAccessibilityService) : TaskControls {

    override val taskId: Long = 1L

    override var lifecycle: Long = 0L
        private set

    @Volatile
    private var paused: Boolean = false

    /** 每次从设置页打开悬浮条算一次新任务：暂停状态复位，生命周期递增。 */
    fun begin() {
        lifecycle++
        paused = false
    }

    override fun isPaused(): Boolean = paused

    override fun setPaused(paused: Boolean): Boolean {
        this.paused = paused
        service.onUiPauseChanged(paused)
        return true
    }

    override fun stop(reason: String): Boolean {
        android.util.Log.i("WhaleA11y", "overlay stop: $reason")
        service.onUiStop()
        return true
    }

    /** 悬浮条卡片上的「插话」：鲸盒还没有接线到模型，先如实返回 false，界面会提示未发送。 */
    override fun interject(text: String): Boolean = false
}

/**
 * 事件里的文本（照 dsh-go 的 EventTexts 裁剪）。
 *
 * 只做一件事：记住每个窗口最近一条「事件里带的文本」，供读树时补空节点。
 * dsh-go 的版本还带 seq/lostAt 的精细失效逻辑，是为它那套长任务驱动服务的；
 * 鲸盒这边单次调用即用，保留「窗口切换即忘」的语义就够了。
 */
private class EventTextStore {
    private data class Entry(val window: Int, val text: String, val at: Long)

    private val lock = Any()
    private val entries = ArrayDeque<Entry>()
    private var seq = 0L

    private companion object {
        const val MAX = 64
    }

    fun add(window: Int, text: String) = synchronized(lock) {
        entries.addLast(Entry(window, text, ++seq))
        while (entries.size > MAX) entries.removeFirst()
    }

    /** 取这个窗口最新一条非空文本。 */
    fun text(window: Int): String? = synchronized(lock) {
        entries.lastOrNull { it.window == window && it.text.isNotEmpty() }?.text
    }

    fun forgetWindow(window: Int) = synchronized(lock) {
        entries.removeAll { it.window == window }
    }

    fun dump(limit: Int): String = synchronized(lock) {
        val out = JSONArray()
        entries.toList().takeLast(limit).forEach { out.put(it.text) }
        out.toString()
    }
}
