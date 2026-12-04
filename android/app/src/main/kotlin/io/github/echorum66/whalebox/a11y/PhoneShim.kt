package io.github.echorum66.whalebox.a11y

import android.app.Activity
import android.content.Context
import android.graphics.drawable.Drawable
import android.view.View
import android.widget.TextView
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * 悬浮条的适配层（shim）。
 *
 * 背景：鲸盒的悬浮条是从 dsh-go 的 phone/a11y 整组搬来的（ControlOverlay / OverlayCapsule /
 * OverlayLook / OverlayBall / OverlayScreen / OverlayModel / EdgeBeam / EdgeBeamModel /
 * ScreenFormat / OverlayPrefs 等，约 8000 行），那套 UI 依赖 dsh-go 的「手机操控任务」状态机
 * （PhoneControl / PhoneRegistry / UserGate / PhonePrompt…，在 dsh-go 里是 phone 包 + runtime +
 * skills 共 380 多个文件）。
 *
 * 鲸盒没有那条任务链，也不需要：它只需要「悬浮条能显示鲸盒自己的状态、能暂停/继续/停止、
 * 能拖动/贴边/折叠」。所以这里给出同名的类型与成员，行为和 dsh-go 的契约一致，但状态源换成
 * 鲸盒自己的：由 [WhaleAccessibilityService] 通过 [PhoneControl.start]/[PhoneControl.setLive]
 * 与 [UserGate.status] 驱动。
 *
 * 原则：只实现被 UI 真正调用到的成员，保持签名一致，不引入 dsh-go 的任务执行、技能、自检。
 */

// ───────────────────────────── 文案 ─────────────────────────────

object AppStrings {
    const val APP_NAME = "鲸盒"

    fun get(ctx: Context, id: Int, vararg args: Any): String = try {
        if (args.isEmpty()) ctx.getString(id) else ctx.getString(id, *args)
    } catch (_: Exception) {
        ""
    }

    fun plural(ctx: Context, id: Int, count: Int, vararg args: Any): String = try {
        ctx.resources.getQuantityString(id, count, *args)
    } catch (_: Exception) {
        ""
    }
}

/** 强调色：鲸盒自己的鲸蓝。dsh-go 从主题里取，这里固定一个值即可（悬浮条配色见 OverlayLook）。 */
object ThemeAccent {
    fun notificationColor(ctx: Context): Int = 0xFF2F7CF6.toInt()
}

// ───────────────────────────── 人的回答 ─────────────────────────────

enum class Decision { ALLOW_ONCE, ALLOW_APP_FOR_TASK, ALLOW_VISUAL_FOR_TASK, DENY, STOP, UNAVAILABLE, TIMEOUT }

enum class HandoffResult { CONTINUE, STOP, TIMEOUT }

enum class HandoffCause(val rule: String) {
    SECRET("secret-field"),
    SYSTEM("system-page"),
    DENY_LIST("deny-list"),
}

data class ConfirmRequest(
    val sentence: String,
    val appLabel: String? = null,
    val packageName: String? = null,
    val firstInApp: Boolean = false,
    val timeoutMs: Long = 120_000L,
    val allowRound: Boolean = true,
    val owner: Any? = null,
    val visualScope: Any? = null,
    val appPackages: Set<String> = emptySet(),
)

/** 已解除的限制。字段名与 dsh-go 的 PhoneUnlocks 对齐，UI 只用这四个。 */
class PhoneUnlocks(
    val any: Boolean = false,
    val systemPages: Boolean = false,
    val secretFields: Boolean = false,
    val ownApp: Boolean = false,
)

// ───────────────────────────── 控件契约 ─────────────────────────────

interface TaskControls {
    val taskId: Long
    val lifecycle: Long
    fun isCurrentDisplay(): Boolean = false
    fun isPaused(): Boolean
    fun setPaused(paused: Boolean): Boolean
    fun stop(reason: String): Boolean
    fun interject(text: String): Boolean
}

interface ControlListener {
    fun shownControls(): TaskControls? = null
    fun onStopAllRequested(reason: String) {}
    fun onAccessibilityChanged(connected: Boolean) {}
}

interface UserGate {
    fun confirm(request: ConfirmRequest): Decision
    fun handoff(reason: String, timeoutMs: Long): HandoffResult
    fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?): HandoffResult = handoff(reason, timeoutMs)
    fun status(text: String?)
    fun status(text: String?, ifCurrent: (() -> Unit) -> Boolean) {
        if (ifCurrent {}) status(text)
    }
    fun clearStatus(ifCurrent: (() -> Unit) -> Unit = { it() }) = ifCurrent { status(null) }
    fun close(ifCurrent: (() -> Unit) -> Unit = { it() }) = ifCurrent { status(null) }
}

// ───────────────────────────── 提示（引擎提问）契约 ─────────────────────────────

enum class PromptSurface(val wire: String) { NONE("none"), OVERLAY("overlay"), NOTIFICATION("notification"), APP("app") }

enum class PromptChoice { ALLOW_ONCE, ALLOW_APP, ALLOW_VISUAL, REJECT, OPEN, LATER, STOP, CONTINUE }

/**
 * 提示票据：dsh-go 里负责「这张卡还能不能回答」的仲裁。鲸盒没有引擎侧提问队列，
 * 这里只保留生命周期形状：一张卡一次回答，retire 后失效。
 */
class PromptTicket {
    @Volatile private var stopped = false

    fun owns(p: PromptPresentation): Boolean = !stopped

    fun shown(p: PromptPresentation): Boolean = !stopped

    fun choose(p: PromptPresentation, choice: PromptChoice) = Unit

    fun retire(p: PromptPresentation) = Unit

    fun onFinished(block: () -> Unit) = Unit

    fun stop() {
        stopped = true
    }
}

class PromptPresentation(val ticket: PromptTicket, val surface: PromptSurface, val nonce: String) {
    var shown = false
        private set

    val live: Boolean get() = ticket.owns(this)

    fun markShown(): Boolean {
        if (!live) return false
        shown = true
        return ticket.shown(this)
    }

    fun choose(choice: PromptChoice) = ticket.choose(this, choice)

    fun retire() = ticket.retire(this)
}

interface PhonePromptPresenter {
    fun showPrompt(presentation: PromptPresentation): (() -> Unit)?
}

/** 提示卡的视图工厂。鲸盒当前不跑引擎提问队列，这里给一张最小的只读卡片。 */
object PhonePromptUi {
    fun card(ctx: Context, p: PromptPresentation): View = TextView(ctx).apply {
        text = AppStrings.get(ctx, io.github.echorum66.whalebox.R.string.overlay_waiting)
        setPadding(24, 20, 24, 20)
    }

    fun handoffCause(ctx: Context, cause: HandoffCause): CharSequence? = when (cause) {
        HandoffCause.SECRET -> AppStrings.get(ctx, io.github.echorum66.whalebox.R.string.overlay_unlock_secrets)
        HandoffCause.SYSTEM -> AppStrings.get(ctx, io.github.echorum66.whalebox.R.string.overlay_unlock_system)
        HandoffCause.DENY_LIST -> null
    }
}

/** 主线程调用：post 到主线程并等结果，超时返回 null（与 dsh-go 同语义）。 */
class MainThreadCall<T>(private val block: () -> T) {
    private val lock = Any()
    private val done = CountDownLatch(1)
    private var cancelled = false
    private var result: T? = null

    fun run() {
        synchronized(lock) { if (cancelled) return }
        try {
            val value = block()
            synchronized(lock) { if (!cancelled) result = value }
        } finally {
            done.countDown()
        }
    }

    fun await(timeoutMs: Long): T? {
        val ready = try {
            done.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt(); false
        }
        synchronized(lock) {
            if (!ready) cancelled = true
            return if (ready && !cancelled) result else null
        }
    }
}

// ───────────────────────────── 平台小件 ─────────────────────────────

/** 「用系统灵动岛显示」：鲸盒不接管系统岛，恒为 false；控件按胶囊形态显示。 */
object LiveActivity {
    @Volatile var islandListener: (() -> Unit)? = null

    fun islandShows(ctx: Context): Boolean = false

    fun setPhoneIcon(ctx: Context, label: String, icon: Drawable) = Unit
}

/** 悬浮条里「查看」跳转用的 Activity；鲸盒里只在 Manifests 未声明时不跳。 */
class LinkTrampolineActivity : Activity()

object Json {
    fun write(value: Any?): String = when (value) {
        null -> "null"
        is String -> buildString {
            append('"')
            for (ch in value) when (ch) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> if (ch < ' ') append(String.format("\\u%04x", ch.code)) else append(ch)
            }
            append('"')
        }
        is Number, is Boolean -> value.toString()
        is Map<*, *> -> value.entries.joinToString(",", "{", "}") { (k, v) -> write(k?.toString()) + ":" + write(v) }
        is Iterable<*> -> value.joinToString(",", "[", "]") { write(it) }
        else -> write(value.toString())
    }
}

/** 敏感词：鲸盒不代填密码/验证码，这些判定恒为「不是」，留给上层策略。 */
object SensitiveWords {
    fun confirmHit(label: String?, viewId: String?): String? = null
    fun autoTapBlocked(desc: String?, viewId: String?): Boolean = false
    fun secretHit(hint: String?, desc: String?, viewId: String?): String? = null
}

object BackgroundPreview {
    enum class ConsumerKind { OVERLAY, SCREEN }
}

// ───────────────────────────── 任务状态源 ─────────────────────────────

/**
 * 鲸盒自己的「正在被操控的任务」。
 *
 * dsh-go 里 PhoneControl 是任务执行核心（1355 行）；这里只有悬浮条要读的四件事：
 * 活着的任务（id + 应用名）、预览订阅（后台屏画面，鲸盒没有，恒为空）、后台屏目标。
 */
class PhoneControl private constructor() {

    class LiveTask(val id: Long, val app: String?)

    inner class PreviewHub {
        var enabled: Boolean = false

        fun addConsumer(owner: Any, taskId: Long, kind: BackgroundPreview.ConsumerKind, onFrame: (Map<String, Any?>) -> Unit) {
            // 鲸盒没有后台屏镜像：不产帧，悬浮条会显示「暂时无法预览后台屏」以外的常态。
        }

        fun removeConsumer(owner: Any) = Unit
    }

    inner class BackgroundHub {
        fun previewTarget(id: Long): Any? = null
    }

    val preview = PreviewHub()
    val background = BackgroundHub()

    @Volatile private var live: LiveTask? = null

    fun liveTask(): LiveTask? = live

    fun taskSession(taskId: Long): String? = live?.takeIf { it.id == taskId }?.id?.toString()

    fun setLive(task: LiveTask?) {
        live = task
    }

    /** 「回到鲸盒」：dsh-go 这里重开对应会话；鲸盒没有会话树，返回 false 让调用方走启动主界面兜底。 */
    fun reopen(session: String?, extra: Any?): Boolean = false

    companion object {
        @Volatile private var instance: PhoneControl? = null

        fun peek(): PhoneControl? = instance

        fun start(): PhoneControl = instance ?: PhoneControl().also { instance = it }

        fun stop() {
            instance?.live = null
            instance = null
        }
    }
}

object PhoneRegistry {
    @Volatile var overlayGate: UserGate? = null
    @Volatile var notificationGate: UserGate? = null
    @Volatile var promptGate: UserGate? = null
    @Volatile var controlListener: ControlListener? = null
    @Volatile var unlocks: () -> PhoneUnlocks = { PhoneUnlocks() }

    fun gate(): UserGate? = overlayGate ?: notificationGate
}

/** DSH 在会话里说的话（悬浮条卡片的「在想什么」）。鲸盒暂不接模型输出，接口形状照搬。 */
object PhoneThoughts {
    private val bySession = ConcurrentHashMap<String, String>()

    @Volatile var listener: (() -> Unit)? = null

    fun set(session: String, text: String?) {
        val words = text?.trim()?.takeIf { it.isNotEmpty() }?.takeLast(MAX_CHARS)
        val changed = if (words == null) bySession.remove(session) != null else bySession.put(session, words) != words
        if (bySession.size > MAX_SESSIONS) {
            bySession.keys.filter { it != session }.take(bySession.size - MAX_SESSIONS).forEach(bySession::remove)
        }
        if (changed) listener?.invoke()
    }

    fun get(session: String?): String? = session?.let(bySession::get)

    fun clear() {
        if (bySession.isEmpty()) return
        bySession.clear()
        listener?.invoke()
    }

    const val MAX_CHARS = 600
    private const val MAX_SESSIONS = 8
}

/**
 * 注入输入守卫（dsh-go 里有真身：手势与节点操作会先打标记，卡片按钮据此拒绝注入的点击）。
 *
 * 鲸盒的悬浮条只承载「暂停 / 继续 / 停止」这类用户自己的操作，没有可被模型注入点击的卡片，
 * 所以这里恒为「没有注入」，即不拦用户触摸；一旦以后接上确认卡，需要接真身。
 */
object InjectGuard {
    fun active(): Boolean = false
}
