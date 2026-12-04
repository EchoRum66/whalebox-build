package io.github.echorum66.whalebox.a11y

/**
 * 帧矩形与窗口/rest 原点换算（从 dsh-go 的 pet/PetFrames.kt 中摘出的两个纯函数）。
 *
 * dsh-go 的 PetFrames 是「宠物窗口的多形态帧」计算器，依赖 PetPack / PetAnimation（宠物包）；
 * 悬浮条只用得到「窗口原点 ↔ rest 原点」的换算（贴边吸附、拖动携带），所以这里只留这两支。
 * 语义与真身一致，[reach] 就是窗口可达帧范围。
 */
data class FramePx(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width: Int get() = right - left
    val height: Int get() = bottom - top
}

object PetFrames {
    /** 帧为 [frame] 的窗口在 [rest] 时，窗口左上角在哪。 */
    fun windowAt(rest: WindowPos, frame: FramePx): WindowPos = WindowPos(rest.x + frame.left, rest.y + frame.top)

    /** 窗口左上角在 [window] 时，rest 帧的原点在哪。 */
    fun restOf(window: WindowPos, frame: FramePx): WindowPos = WindowPos(window.x - frame.left, window.y - frame.top)
}
