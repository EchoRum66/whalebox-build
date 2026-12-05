# 鲸盒验证 UI 助手（Flutter Semantics 树走 uiautomator）
#   wb-ui.ps1 dump                    -> 打印所有带语义的节点（desc/text + bounds + 中心点）
#   wb-ui.ps1 find <文本>             -> 按 content-desc/text 模糊匹配，输出中心坐标
#   wb-ui.ps1 tap <X> <Y>             -> input tap
#   wb-ui.ps1 swipetap <X> <Y>        -> 合成层吞点击时的替代
#   wb-ui.ps1 text <字符串>           -> input text
#   wb-ui.ps1 key <KEYCODE>           -> keyevent
param(
  [Parameter(Mandatory=$true, Position=0)][string]$Cmd,
  [Parameter(Position=1)][string]$A1,
  [Parameter(Position=2)][string]$A2
)
$adb = "D:\android_sdk\platform-tools\adb.exe"

function Get-Xml {
  & $adb shell uiautomator dump /sdcard/_wb_ui.xml 2>&1 | Out-Null
  $raw = (& $adb exec-out cat /sdcard/_wb_ui.xml) -join "`n"
  if ([string]::IsNullOrWhiteSpace($raw)) { throw "dump empty" }
  return [xml]$raw
}

function Parse-Bounds($b) {
  $m = [regex]::Match($b, '\[(\d+),(\d+)\]\[(\d+),(\d+)\]')
  if (-not $m.Success) { return $null }
  $x1=[int]$m.Groups[1].Value; $y1=[int]$m.Groups[2].Value
  $x2=[int]$m.Groups[3].Value; $y2=[int]$m.Groups[4].Value
  return @{ cx=[int](($x1+$x2)/2); cy=[int](($y1+$y2)/2); w=$x2-$x1; h=$y2-$y1 }
}

switch ($Cmd) {
  "dump" {
    $doc = Get-Xml
    foreach ($n in $doc.SelectNodes("//node")) {
      $d = $n.'content-desc'; $t = $n.text
      if ([string]::IsNullOrEmpty($d) -and [string]::IsNullOrEmpty($t)) { continue }
      $p = Parse-Bounds $n.bounds
      if (-not $p) { continue }
      "{0,-6} {1,4},{2,-4} {3}x{4,-4} {5}" -f $(if($n.clickable -eq 'true'){'CLICK'}else{'-'}), $p.cx, $p.cy, $p.w, $p.h, $(if($t){"t:$t"}else{"d:$d"})
    }
  }
  "find" {
    $doc = Get-Xml
    $hit = 0
    foreach ($n in $doc.SelectNodes("//node")) {
      $d = [string]$n.'content-desc'; $t = [string]$n.text
      if (($d -like "*$A1*") -or ($t -like "*$A1*")) {
        $p = Parse-Bounds $n.bounds
        if (-not $p) { continue }
        $hit++
        "{0},{1}  {2}  click={3}" -f $p.cx, $p.cy, $(if($t){"t:$t"}else{"d:$d"}), $n.clickable
      }
    }
    if ($hit -eq 0) { "NOTFOUND $A1" }
  }
  "tap"    { & $adb shell input tap $A1 $A2 | Out-Null; "tap $A1 $A2" }
  "swipetap" { & $adb shell input swipe $A1 $A2 $A1 $A2 120 | Out-Null; "swipetap $A1 $A2" }
  "text"   { & $adb shell input text ($A1 -replace ' ','%s') | Out-Null; "text $A1" }
  "key"    { & $adb shell input keyevent $A1 | Out-Null; "key $A1" }
  "size"   { & $adb shell wm size; & $adb shell wm density }
  default  { "unknown cmd: $Cmd" }
}
