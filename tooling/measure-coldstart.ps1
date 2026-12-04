# 冷启动验收：adb shell am start -W 连续 N 次取中位数
#
# 用法（Windows PowerShell）：
#   pwsh -File tooling/measure-coldstart.ps1
#   pwsh -File tooling/measure-coldstart.ps1 -Runs 7 -Device emulator-5554
#   pwsh -File tooling/measure-coldstart.ps1 -Warm        # 热启动（不 force-stop）
#
# 说明：
#  * 冷启动 = 先 am force-stop，再 am start -W。
#  * TotalTime 是系统口径（含 Application 创建、进程 fork、Activity 启动、
#    首帧绘制），和我们自己 BootClock 的 first-frame 不是一回事：
#    前者从「系统开始处理启动」算起，后者从 Dart 的 main() 算起。
#    验收看 TotalTime，排查看设置页的四个打点。
#  * 中位数而不是平均数：第一次往往带 IO 抖动，平均值会被它带偏。

[CmdletBinding()]
param(
  [int]$Runs = 5,
  [string]$Device = '',
  [string]$Package = 'io.github.echorum66.whalebox',
  [string]$Activity = '.MainActivity',
  [switch]$Warm,
  [string]$Adb = 'D:\android_sdk\platform-tools\adb.exe'
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path $Adb)) {
  $found = Get-Command adb -ErrorAction SilentlyContinue
  if ($found) { $Adb = $found.Source } else { throw "找不到 adb：$Adb" }
}

$adbArgs = @()
if ($Device -ne '') { $adbArgs = @('-s', $Device) }

function Invoke-Adb {
  param([string[]]$Arguments)
  $out = & $Adb @adbArgs @Arguments 2>&1
  return ($out | Out-String)
}

Write-Host "设备：$(& $Adb @adbArgs shell getprop ro.product.model)" -ForegroundColor Cyan
Write-Host "包名：$Package/$Activity" -ForegroundColor Cyan
Write-Host "模式：$(if ($Warm) { '热启动' } else { '冷启动' })  次数：$Runs`n" -ForegroundColor Cyan

# 预热一次：确保 APK 已安装、dex 已优化，否则第一次会把编译时间算进去。
$null = Invoke-Adb @('shell', 'am', 'start', '-W', '-n', "$Package/$Activity")
Start-Sleep -Seconds 2
$null = Invoke-Adb @('shell', 'am', 'force-stop', $Package)
Start-Sleep -Seconds 1

$totals = @()
$waits = @()
for ($i = 1; $i -le $Runs; $i++) {
  if (-not $Warm) {
    $null = Invoke-Adb @('shell', 'am', 'force-stop', $Package)
    Start-Sleep -Milliseconds 900
  }
  $raw = Invoke-Adb @('shell', 'am', 'start', '-W', '-n', "$Package/$Activity")
  $total = [regex]::Match($raw, 'TotalTime:\s*(\d+)')
  $wait = [regex]::Match($raw, 'WaitTime:\s*(\d+)')
  if ($total.Success) {
    $ms = [int]$total.Groups[1].Value
    $totals += $ms
    if ($wait.Success) { $waits += [int]$wait.Groups[1].Value }
    Write-Host ("  第 {0} 次：TotalTime = {1} ms" -f $i, $ms)
  } else {
    Write-Host ("  第 {0} 次：没解析到 TotalTime，原始输出：" -f $i) -ForegroundColor Yellow
    Write-Host $raw
  }
  Start-Sleep -Milliseconds 600
}

if ($totals.Count -eq 0) { throw '一次都没测到，检查设备连接与包名' }

$sorted = $totals | Sort-Object
$median = if ($sorted.Count % 2 -eq 1) {
  $sorted[[int](($sorted.Count - 1) / 2)]
} else {
  [int](($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2)
}

Write-Host ""
Write-Host ("样本：{0}" -f ($totals -join ', ')) -ForegroundColor Gray
Write-Host ("最小：{0} ms  最大：{1} ms" -f $sorted[0], $sorted[-1]) -ForegroundColor Gray
Write-Host ("中位数：{0} ms" -f $median) -ForegroundColor Green

$budget = if ($Warm) { 800 } else { 2000 }
if ($median -le $budget) {
  Write-Host ("预算 {0} ms → 通过（余量 {1} ms）" -f $budget, ($budget - $median)) -ForegroundColor Green
} else {
  Write-Host ("预算 {0} ms → 超支 {1} ms" -f $budget, ($median - $budget)) -ForegroundColor Red
  exit 2
}
