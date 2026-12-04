# 在设备/模拟器上跑鲸盒
#
# 用法：
#   pwsh -File tooling/run-on-device.ps1                    # 自动选设备，端口 3080
#   pwsh -File tooling/run-on-device.ps1 -Emu               # 强制用模拟器
#   pwsh -File tooling/run-on-device.ps1 -Port 3080 -Rebuild
#
# 它做四件事：
#   1. 选设备（真机优先，除非 -Emu）；
#   2. adb reverse：把宿主机的 dsh web 映射到设备回环，这样 App 里的
#      127.0.0.1:3080 才真的能连上（设备自己的 127.0.0.1 是它自己）；
#   3. 安装 build 目录里最新的 APK；
#   4. 把带 token 的入口地址打印出来 —— 首次登录要在 App 的设置页粘这一条。

[CmdletBinding()]
param(
  [int]$Port = 3080,
  [switch]$Emu,
  [switch]$Rebuild,
  [string]$Apk = '',
  [string]$Adb = 'D:\android_sdk\platform-tools\adb.exe',
  [string]$Package = 'io.github.echorum66.whalebox'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

if (-not (Test-Path $Adb)) {
  $found = Get-Command adb -ErrorAction SilentlyContinue
  if ($found) { $Adb = $found.Source } else { throw "找不到 adb：$Adb" }
}

# ── 1. 选设备 ───────────────────────────────────────────────────────────
$lines = & $Adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\tdevice$' }
if (-not $lines) { throw '没有已授权的设备。先启动 AVD 或用 USB 连接真机并允许调试。' }

$devices = $lines | ForEach-Object {
  $id = ($_ -split "`t")[0]
  [pscustomobject]@{ Id = $id; IsEmulator = $id -like 'emulator-*' }
}

$target = if ($Emu) { $devices | Where-Object IsEmulator | Select-Object -First 1 }
          else { $devices | Where-Object { -not $_.IsEmulator } | Select-Object -First 1 }
if (-not $target) { $target = $devices | Select-Object -First 1 }

Write-Host "设备：$($target.Id)  (模拟器=$($target.IsEmulator))" -ForegroundColor Cyan
$adbArgs = @('-s', $target.Id)

# ── 2. adb reverse ─────────────────────────────────────────────────────
Write-Host "映射端口：设备 127.0.0.1:$Port → 宿主 127.0.0.1:$Port" -ForegroundColor Cyan
& $Adb @adbArgs reverse "tcp:$Port" "tcp:$Port" | Out-Null
$current = & $Adb @adbArgs reverse --list
Write-Host "  $current"

# 确认宿主真的有服务在听
$listening = (Test-NetConnection -ComputerName 127.0.0.1 -Port $Port -InformationLevel Quiet -WarningAction SilentlyContinue)
if (-not $listening) {
  Write-Host "  [warn] 宿主 $Port 没有监听。先起本地服务：dsh --profile web --no-open --port $Port" -ForegroundColor Yellow
}

# ── 3. 安装 APK ────────────────────────────────────────────────────────
if ($Rebuild) {
  Write-Host '重新构建 x64 release…' -ForegroundColor Cyan
  & 'D:\flutter_sdk\flutter2\flutter\bin\flutter.bat' build apk --release --target-platform android-x64
}

if ($Apk -eq '') {
  $candidates = Get-ChildItem 'build\app\outputs\flutter-apk' -Filter '*.apk' -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending
  if (-not $candidates) { throw 'build\app\outputs\flutter-apk 下没有 APK，先跑 flutter build apk。' }
  $Apk = $candidates[0].FullName
}
Write-Host "安装：$Apk" -ForegroundColor Cyan
& $Adb @adbArgs install -r -d $Apk

# ── 4. 打印入口地址 ────────────────────────────────────────────────────
Write-Host ''
Write-Host '首次登录：dsh web 需要一张一次性 token 换 cookie。' -ForegroundColor Cyan
Write-Host "  宿主服务启动时会打印形如 http://127.0.0.1:$Port/?token=… 的地址；" -ForegroundColor Gray
Write-Host '  把那一整条粘进 App → 设置 → 登录入口 → 打开。' -ForegroundColor Gray
Write-Host '  登录成功后 App 会自己记住会话，之后不再需要 token。' -ForegroundColor Gray
Write-Host ''
Write-Host "启动：adb -s $($target.Id) shell am start -W -n $Package/.MainActivity" -ForegroundColor Gray
