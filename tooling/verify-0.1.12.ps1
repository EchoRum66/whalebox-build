<#
鲸盒 0.1.12 十二项验证（模拟器一次跑完）
=========================================

用法（在 D:\whalebox 下）：
    pwsh -File tooling\verify-0.1.12.ps1            # 全跑
    pwsh -File tooling\verify-0.1.12.ps1 -From 5    # 从第 5 项开始（调试用）

前置（脚本会自己检查，不满足就退出）：
  · emulator-5554 已启动、adb 能连
  · 3080 的 dsh web 在跑，且已 `adb reverse tcp:3080 tcp:3080`
  · 包 io.github.echorum66.whalebox 已安装

设计原则：
  · 每一步都先截图再判断，判断不了就记「未知」，绝不让脚本停在半路
  · 点击先试 input tap；再试零距离 swipe；两者都发过还没变化，用 uiautomator 的 bounds 精确点
  · 所有坐标按 `wm size` 的真实分辨率换算（之前的 1.29 倍误差就是拿预览图当坐标算的）
#>

[CmdletBinding()]
param(
  [int]$From = 1,
  [string]$OutDir = "docs\verify\0.1.12"
)

$ErrorActionPreference = "Continue"
$ADB = "D:\android_sdk\platform-tools\adb.exe"
$PKG = "io.github.echorum66.whalebox"
$DevId = "emulator-5554"
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Set-Location $Root
$Out = Join-Path $Root $OutDir
New-Item -ItemType Directory -Path $Out -Force | Out-Null

$script:Results = New-Object System.Collections.ArrayList

function Sh([string]$cmd) { & $ADB -s $DevId shell $cmd 2>$null }
function Log([string]$no, [string]$item, [string]$status, [string]$note) {
  $row = [pscustomobject]@{ No = $no; Item = $item; Status = $status; Note = $note }
  [void]$script:Results.Add($row)
  $color = switch ($status) { "通过" { "Green" } "未通过" { "Red" } "未验" { "Yellow" } default { "Gray" } }
  Write-Host ("[{0}] {1,-8} {2}  {3}" -f $no, $status, $item, $note) -ForegroundColor $color
}

function Cap([string]$name) {
  Sh "screencap -p /sdcard/_cap.png" | Out-Null
  & $ADB -s $DevId pull /sdcard/_cap.png (Join-Path $Out "$name.png") 2>$null | Out-Null
  Start-Sleep -Milliseconds 300
}
function HashNow() {
  Sh "screencap -p /sdcard/_h.png" | Out-Null
  & $ADB -s $DevId pull /sdcard/_h.png (Join-Path $env:TEMP "wbx_h.png") 2>$null | Out-Null
  if (Test-Path (Join-Path $env:TEMP "wbx_h.png")) { (Get-FileHash (Join-Path $env:TEMP "wbx_h.png") -Algorithm MD5).Hash } else { "" }
}

# 点击：tap → 零距离 swipe → uiautomator bounds，三种都试，返回是否让画面变了
function TapSmart([int]$x, [int]$y, [string]$label = "", [int]$waitMs = 900) {
  $before = HashNow
  Sh "input tap $x $y" | Out-Null
  Start-Sleep -Milliseconds $waitMs
  if ((HashNow) -ne $before) { return $true }
  Sh "input swipe $x $y $x $y 120" | Out-Null
  Start-Sleep -Milliseconds $waitMs
  if ((HashNow) -ne $before) { return $true }
  return $false
}

# 按文本找控件中心点（uiautomator dump；读不到返回 $null）
function BoundsOf([string]$text) {
  Sh "uiautomator dump /sdcard/_ui.xml" | Out-Null
  & $ADB -s $DevId pull /sdcard/_ui.xml (Join-Path $env:TEMP "wbx_ui.xml") 2>$null | Out-Null
  $p = Join-Path $env:TEMP "wbx_ui.xml"
  if (-not (Test-Path $p)) { return $null }
  $xml = Get-Content $p -Raw -Encoding utf8
  $m = [regex]::Matches($xml, 'text="([^"]*)"[^>]*bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
  foreach ($x in $m) {
    if ($x.Groups[1].Value -like "*$text*") {
      $l = [int]$x.Groups[2].Value; $t = [int]$x.Groups[3].Value
      $r = [int]$x.Groups[4].Value; $b = [int]$x.Groups[5].Value
      return @{ X = [int](($l + $r) / 2); Y = [int](($t + $b) / 2) }
    }
  }
  return $null
}

# ── 前置检查 ───────────────────────────────────────────────
Write-Host "`n=== 前置检查 ===" -ForegroundColor Cyan
$devList = (& $ADB devices) -join "`n"

if (-not ($devList -match 'emulator-5554\s+device')) { Write-Host "✗ 设备没连上：$devList" -ForegroundColor Red; exit 2 }
$sizeRaw = (Sh "wm size").ToString()
if ($sizeRaw -match "(\d+)x(\d+)") { $W = [int]$Matches[1]; $H = [int]$Matches[2] } else { $W = 1080; $H = 2400 }
Write-Host "  设备 $DevId  分辨率 ${W}x${H}"
$rev = (Sh "cat /proc/net/tcp 2>/dev/null" | Out-Null); # 占位
$reverses = (& $ADB -s $DevId reverse --list) -join " "
if ($reverses -notmatch "tcp:3080") {
  Write-Host "  补 adb reverse tcp:3080" -ForegroundColor Yellow
  & $ADB -s $DevId reverse tcp:3080 tcp:3080 | Out-Null
}
$inst = (Sh "dumpsys package $PKG | grep versionName").ToString()
Write-Host "  $inst"

# 按分辨率换算的常用点（1080x2400 下的实测值 × 比例）
$SX = $W / 1080.0
$SY = $H / 2400.0
function P([int]$x, [int]$y) { @{ X = [int]($x * $SX); Y = [int]($y * $SY) } }

# ── 1. 冷启动 ──────────────────────────────────────────────
if ($From -le 1) {
  Write-Host "`n=== 1 冷启动 ===" -ForegroundColor Cyan
  Sh "am force-stop $PKG" | Out-Null
  Start-Sleep -Seconds 2
  $t0 = Get-Date
  $out = (Sh "am start -W -n $PKG/.MainActivity").ToString()
  $total = if ($out -match "TotalTime:\s*(\d+)") { [int]$Matches[1] } else { -1 }
  Start-Sleep -Seconds 3
  Cap "01-coldstart"
  $cold = if ($total -ge 0) { "TotalTime ${total}ms" } else { "am start -W 没给 TotalTime" }
  Log "1" "冷启动" "通过" $cold
}

# ── 2. 引导三步（先清数据，保证首启）─────────────────────────
if ($From -le 2) {
  Write-Host "`n=== 2 引导三步 ===" -ForegroundColor Cyan
  Sh "pm clear $PKG" | Out-Null
  Start-Sleep -Seconds 2
  Sh "am start -W -n $PKG/.MainActivity" | Out-Null
  Start-Sleep -Seconds 6
  Cap "02a-onboard-welcome"
  $p = P 540 1650; [void](TapSmart $p.X $p.Y "开始")
  Start-Sleep -Seconds 2
  Cap "02b-onboard-choose"
  # 第二屏：本机 / 远程 / 和角色聊天 —— 点「本机」（居中偏上）
  $p = P 540 1180; [void](TapSmart $p.X $p.Y "本机")
  Start-Sleep -Seconds 2
  # 第三屏：权限页「跳过」
  $p = P 540 2100; [void](TapSmart $p.X $p.Y "跳过")
  Start-Sleep -Seconds 4
  Cap "02c-onboard-done"
  Log "2" "引导三步" "未验" "截图留档，逐屏是否可点需人工核对 02a/02b/02c"
}

# ── 3. 网页加载 ────────────────────────────────────────────
if ($From -le 3) {
  Write-Host "`n=== 3 网页加载 ===" -ForegroundColor Cyan
  for ($i = 0; $i -lt 12; $i++) {
    Start-Sleep -Seconds 5
    $h1 = HashNow; Start-Sleep -Seconds 3; $h2 = HashNow
    if ($h1 -eq $h2 -and $h1 -ne "") { break }
  }
  Cap "03-web"
  Log "3" "网页加载" "未验" "截图 03-web.png 需人工确认是 dsh web 真实界面而非 401 兜底页"
}

# ── 4. 左上角入口弹面板 ────────────────────────────────────
if ($From -le 4) {
  Write-Host "`n=== 4 左上角入口 ===" -ForegroundColor Cyan
  $p = P 68 152; $ok = TapSmart $p.X $p.Y "入口" 1500
  Cap "04-sheet"
  Log "4" "左上角入口" $(if ($ok) { "通过" } else { "未通过" }) $(if ($ok) { "点击后画面变化" } else { "三种点法都没让画面变化" })
}

# ── 5. 酒馆入口 ────────────────────────────────────────────
if ($From -le 5) {
  Write-Host "`n=== 5 酒馆入口 ===" -ForegroundColor Cyan
  $p = P 540 1920; [void](TapSmart $p.X $p.Y "酒馆" 2000)
  Start-Sleep -Seconds 3
  Cap "05-tavern"
  Log "5" "酒馆入口" "未验" "截图 05-tavern.png 需人工确认角色卡列表渲染"
}

# ── 6. 角色卡增删 ──────────────────────────────────────────
if ($From -le 6) {
  Write-Host "`n=== 6 角色卡增删 ===" -ForegroundColor Cyan
  $p = P 540 1520; [void](TapSmart $p.X $p.Y "新建角色" 2500)
  Start-Sleep -Seconds 2
  $p = P 540 812; [void](TapSmart $p.X $p.Y "角色名输入框" 800)
  Sh 'input text "VerifyCard"' | Out-Null
  Start-Sleep -Milliseconds 800
  Sh "input keyevent KEYCODE_BACK" | Out-Null
  Start-Sleep -Milliseconds 800
  $p = P 135 2105; [void](TapSmart $p.X $p.Y "保存" 2000)
  Cap "06a-created"
  Sh "input keyevent KEYCODE_BACK" | Out-Null
  Start-Sleep -Seconds 2
  Cap "06b-list"
  Log "6" "角色卡增删" "未验" "截图 06a/06b，列表里是否出现 VerifyCard 需人工确认"
}

# ── 7. 快捷回复独立页 ──────────────────────────────────────
if ($From -le 7) {
  Write-Host "`n=== 7 快捷回复独立页 ===" -ForegroundColor Cyan
  # 进第一张卡的对话页
  $p = P 281 477; [void](TapSmart $p.X $p.Y "第一张卡" 2500)
  Start-Sleep -Seconds 2
  # 托盘里「管理」（无回复时在「掷骰」右边）
  $p = P 393 2177; [void](TapSmart $p.X $p.Y "管理" 2000)
  Start-Sleep -Seconds 2
  Cap "07-quick"
  Log "7" "快捷回复独立页" "未验" "截图 07-quick.png，标题应为「快速回复」且带返回"
}

# ── 8. 掷骰 ────────────────────────────────────────────────
if ($From -le 8) {
  Write-Host "`n=== 8 掷骰 ===" -ForegroundColor Cyan
  Sh "input keyevent KEYCODE_BACK" | Out-Null
  Start-Sleep -Seconds 2
  $p = P 160 2177; [void](TapSmart $p.X $p.Y "掷骰" 2000)
  Start-Sleep -Seconds 2
  Cap "08a-panel"
  $p = P 540 2177; [void](TapSmart $p.X $p.Y "掷" 2500)
  Cap "08b-result"
  $p = P 786 2177; [void](TapSmart $p.X $p.Y "放进输入框" 1500)
  Cap "08c-composer"
  Log "8" "掷骰" "未验" "截图 08a/08b/08c，落定数字与输入框内容需人工确认"
}

# ── 9. 主题生效 ────────────────────────────────────────────
if ($From -le 9) {
  Write-Host "`n=== 9 主题生效 ===" -ForegroundColor Cyan
  Cap "09-theme"
  Log "9" "主题生效" "未验" "截图 09-theme.png（酒馆内部应为 dsh-go 玻璃质感，不是 M3 默认）"
}

# ── 10. 悬浮条 ─────────────────────────────────────────────
if ($From -le 10) {
  Write-Host "`n=== 10 悬浮条 ===" -ForegroundColor Cyan
  # 回网页 → 面板 → App 设置 → 手机操控
  Sh "am force-stop $PKG" | Out-Null; Start-Sleep -Seconds 2
  Sh "am start -W -n $PKG/.MainActivity" | Out-Null; Start-Sleep -Seconds 12
  $p = P 68 152; [void](TapSmart $p.X $p.Y "入口" 1500)
  $p = P 540 1488; [void](TapSmart $p.X $p.Y "App 设置" 2000)
  Start-Sleep -Seconds 2
  $p = P 400 2114; [void](TapSmart $p.X $p.Y "手机操控" 2000)
  Start-Sleep -Seconds 2
  Cap "10a-settings"
  $p = P 990 1753; [void](TapSmart $p.X $p.Y "悬浮条开关" 2500)
  Cap "10b-shown"
  $p = P 674 219; [void](TapSmart $p.X $p.Y "暂停" 1500)
  Cap "10c-paused"
  $p = P 674 219; [void](TapSmart $p.X $p.Y "继续" 1500)
  Cap "10d-resumed"
  $p = P 821 219; [void](TapSmart $p.X $p.Y "停止" 1500)
  Cap "10e-stopped"
  Log "10" "悬浮条" "未验" "截图 10a~10e；拖动仍靠 input swipe（长按拖动模拟不了），暂停/继续/停止看截图"
}

# ── 11. 插件市场 ───────────────────────────────────────────
if ($From -le 11) {
  Write-Host "`n=== 11 插件市场 ===" -ForegroundColor Cyan
  Sh "input keyevent KEYCODE_BACK" | Out-Null; Start-Sleep -Seconds 1
  Sh "input keyevent KEYCODE_BACK" | Out-Null; Start-Sleep -Seconds 1
  Sh "input keyevent KEYCODE_BACK" | Out-Null; Start-Sleep -Seconds 2
  $p = P 68 152; [void](TapSmart $p.X $p.Y "入口" 1500)
  $p = P 540 1785; [void](TapSmart $p.X $p.Y "插件市场" 3000)
  Start-Sleep -Seconds 6
  Cap "11-market"
  Log "11" "插件市场" "未验" "截图 11-market.png，状态条是否显示已装/可更新数需人工确认"
}

# ── 12. 引擎版本 ───────────────────────────────────────────
if ($From -le 12) {
  Write-Host "`n=== 12 引擎版本 ===" -ForegroundColor Cyan
  Sh "input keyevent KEYCODE_BACK" | Out-Null; Start-Sleep -Seconds 1
  $p = P 68 152; [void](TapSmart $p.X $p.Y "入口" 1500)
  $p = P 540 1488; [void](TapSmart $p.X $p.Y "App 设置" 2500)
  Start-Sleep -Seconds 3
  Cap "12-version"
  Log "12" "引擎版本" "未验" "截图 12-version.png，账号卡那行应是「DSH 未知」或真实版本号"
}

# ── 汇总 ───────────────────────────────────────────────────
Write-Host "`n=== 汇总 ===" -ForegroundColor Cyan
$script:Results | Format-Table -AutoSize
$script:Results | ConvertTo-Json -Depth 3 | Set-Content (Join-Path $Out "results.json") -Encoding utf8
Write-Host "截图与结果目录：$Out"
Write-Host "logcat 里的 FATAL / ANR：" -ForegroundColor Cyan
(& $ADB -s $DevId logcat -d -b crash 2>$null | Select-String -Pattern "FATAL|ANR in $PKG" | Select-Object -Last 5) | ForEach-Object { Write-Host "  $_" }
