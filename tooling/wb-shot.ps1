# 鲸盒验证截图助手：shot.ps1 -Name 01-welcome [-Wait 400]
param(
  [Parameter(Mandatory=$true)][string]$Name,
  [int]$Wait = 300,
  [string]$OutDir = "D:\whalebox\docs\verify\0.1.16"
)
$adb = "D:\android_sdk\platform-tools\adb.exe"
if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }
Start-Sleep -Milliseconds $Wait
$dev = "/sdcard/_wb_shot.png"
& $adb shell screencap -p $dev | Out-Null
$local = Join-Path $OutDir "$Name.png"
& $adb pull $dev $local 2>&1 | Out-Null
& $adb shell rm -f $dev | Out-Null
if (Test-Path $local) {
  $len = (Get-Item $local).Length
  Write-Output "OK $local ($len bytes)"
} else {
  Write-Output "FAIL $local"
}
