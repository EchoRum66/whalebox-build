# WhaleBox 签名密钥生成（Windows / PowerShell 版，等价于 tooling/gen-keystore.sh）
#
# 用法:
#   pwsh -File tooling/gen-keystore.ps1
#   pwsh -File tooling/gen-keystore.ps1 -Force
#
# 环境变量:
#   WHALEBOX_KEYSTORE_PASSWORD  store 密码（缺失则交互输入，不回显）
#   WHALEBOX_KEY_PASSWORD       key 密码（默认与 store 相同）
#   WHALEBOX_KEY_ALIAS          alias（默认 whalebox）
#   WHALEBOX_KEY_DNAME          dname
#   JAVA_HOME / KEYTOOL         keytool 位置
#
# 输出约定：keystore -> android/app/whalebox.keystore，属性 -> android/key.properties

[CmdletBinding()]
param(
    [switch]$Force,
    # 第二份备份目录（默认 ~/keys）。keystore 丢了 = 已发布版本永远无法覆盖安装，
    # 所以这个目录请再手动拷一份到 U 盘或网盘。
    [string]$BackupDir = (Join-Path $env:USERPROFILE 'keys')
)

$ErrorActionPreference = 'Stop'

# 中文输出统一 UTF-8（Windows PowerShell 5.1 与 pwsh 7 都适用）
try {
    $utf8Console = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [Console]::OutputEncoding = $utf8Console
    $OutputEncoding = $utf8Console
} catch { }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = (Resolve-Path (Join-Path $scriptDir '..')).Path

$ksDir    = Join-Path $root 'android\app'
$ks       = Join-Path $ksDir 'whalebox.keystore'
$keyProps = Join-Path $root 'android\key.properties'

$alias = if ($env:WHALEBOX_KEY_ALIAS) { $env:WHALEBOX_KEY_ALIAS } else { 'whalebox' }
$dname = if ($env:WHALEBOX_KEY_DNAME) { $env:WHALEBOX_KEY_DNAME } else { 'CN=WhaleBox, OU=whalebox, O=echorum66, L=Earth, ST=Earth, C=CN' }

Write-Host "[gen] 仓库根: $root"

# ---- keytool 定位 ----------------------------------------------------------
$keytool = $null
if ($env:KEYTOOL -and (Test-Path $env:KEYTOOL)) {
    $keytool = $env:KEYTOOL
}
elseif ($env:JAVA_HOME -and (Test-Path (Join-Path $env:JAVA_HOME 'bin\keytool.exe'))) {
    $keytool = Join-Path $env:JAVA_HOME 'bin\keytool.exe'
}
else {
    $cmd = Get-Command keytool.exe -ErrorAction SilentlyContinue
    if (-not $cmd) { $cmd = Get-Command keytool -ErrorAction SilentlyContinue }
    if ($cmd) { $keytool = $cmd.Source }
}

if (-not $keytool) {
    Write-Error "找不到 keytool，请设置 JAVA_HOME 或 KEYTOOL 环境变量"
    exit 2
}
Write-Host "[gen] keytool: $keytool"

# ---- 覆盖保护 --------------------------------------------------------------
if ((Test-Path $ks) -and (-not $Force)) {
    Write-Host "[error] $ks 已存在，拒绝覆盖。" -ForegroundColor Red
    Write-Host "        覆盖后已发布版本的签名会变，用户无法增量升级。"
    Write-Host "        确认要重建（仅限从未发布过）请加 -Force。"
    exit 3
}

# ---- 密码读取（不回显） ----------------------------------------------------
function Read-SecretString([string]$Prompt) {
    $secure = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

$storePass = $env:WHALEBOX_KEYSTORE_PASSWORD
if ([string]::IsNullOrEmpty($storePass)) {
    $storePass = Read-SecretString '请输入 keystore 密码（输入不回显）'
}
if ([string]::IsNullOrEmpty($storePass)) {
    Write-Host "[error] keystore 密码为空" -ForegroundColor Red
    exit 2
}
if ($storePass.Length -lt 6) {
    Write-Host "[error] keystore 密码至少 6 位（keytool 限制）" -ForegroundColor Red
    exit 2
}

$keyPass = $env:WHALEBOX_KEY_PASSWORD
if ([string]::IsNullOrEmpty($keyPass)) { $keyPass = $storePass }
if ($keyPass -ne $storePass) {
    Write-Host "[warn] PKCS12 keystore 不支持 store/key 不同密码，key 密码将被忽略" -ForegroundColor Yellow
}

# ---- 生成 ------------------------------------------------------------------
if (-not (Test-Path $ksDir)) {
    New-Item -ItemType Directory -Path $ksDir -Force | Out-Null
}

Write-Host "[gen] 生成 $ks"
Write-Host "[gen] alias=$alias  validity=10000  keyalg=RSA  keysize=2048"

# 密码经环境变量传入 keytool（-storepass:env），不出现在进程命令行里
$env:WHALEBOX_KS_PASS = $storePass
try {
    & $keytool -genkeypair -v `
        -keystore $ks `
        -storetype PKCS12 `
        -alias $alias `
        -keyalg RSA `
        -keysize 2048 `
        -validity 10000 `
        '-storepass:env' 'WHALEBOX_KS_PASS' `
        '-keypass:env' 'WHALEBOX_KS_PASS' `
        -dname $dname

    if ($LASTEXITCODE -ne 0) {
        Write-Host "[error] keytool 退出码 $LASTEXITCODE" -ForegroundColor Red
        exit 4
    }
}
finally {
    Remove-Item Env:\WHALEBOX_KS_PASS -ErrorAction SilentlyContinue
}

if (-not (Test-Path $ks)) {
    Write-Host "[error] keystore 未生成：$ks" -ForegroundColor Red
    exit 4
}

# ---- key.properties（UTF-8 无 BOM） ----------------------------------------
$content = @(
    '# 由 tooling/gen-keystore.ps1 生成；请勿提交到仓库（.gitignore 已覆盖）'
    'storeFile=../app/whalebox.keystore'
    "storePassword=$storePass"
    "keyAlias=$alias"
    "keyPassword=$keyPass"
) -join "`r`n"

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($keyProps, $content + "`r`n", $utf8NoBom)
Write-Host "[gen] 已写入 $keyProps"

# ---- 密码单独存一份 + 两处备份 ---------------------------------------------
# 为什么要单独存密码：keystore 和密码放同一个文件里等于没上锁，但两者又
# 必须一起留档（只留钥匙不知道密码一样是废的）。这里分开成两个文件、
# 都收紧 ACL，再各复制一份到 $BackupDir。
$passFile = Join-Path (Split-Path -Parent $ks) 'whalebox.keystore.pass'
$passContent = @(
    '# 与 whalebox.keystore 配套；两样都要留档，缺一个就再也签不出能覆盖安装的包'
    "alias=$alias"
    "storePassword=$storePass"
    "keyPassword=$keyPass"
) -join "`r`n"
[System.IO.File]::WriteAllText($passFile, $passContent + "`r`n", $utf8NoBom)
Write-Host "[gen] 已写入 $passFile"

function Protect-File([string]$Path) {
    # chmod 600 的 Windows 等价物：断开继承，只给当前用户读写。
    if (-not (Test-Path $Path)) { return }
    try {
        & icacls $Path /inheritance:r /grant:r "$($env:USERNAME):(R,W)" *> $null
    }
    catch {
        Write-Host "[gen][warn] 收紧 ACL 失败：$Path" -ForegroundColor Yellow
    }
}

Protect-File $ks
Protect-File $passFile

if ($BackupDir) {
    try {
        New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null
        Copy-Item $ks $BackupDir -Force
        Copy-Item $passFile $BackupDir -Force
        Protect-File (Join-Path $BackupDir (Split-Path -Leaf $ks))
        Protect-File (Join-Path $BackupDir (Split-Path -Leaf $passFile))
        Write-Host "[gen] 已备份到 $BackupDir"
        Write-Host '      再手动拷一份到 U 盘/网盘：这两样丢了不可逆。' -ForegroundColor Yellow
    }
    catch {
        Write-Host "[gen][warn] 备份到 $BackupDir 失败：$_" -ForegroundColor Yellow
    }
}

# ---- 大小与自检 ------------------------------------------------------------
$sizeKb = [math]::Round((Get-Item $ks).Length / 1KB, 1)
Write-Host "[gen] keystore 大小: $sizeKb KB"

$gitExe = (Get-Command git.exe -ErrorAction SilentlyContinue)
if ($gitExe) {
    Push-Location $root
    try {
        git rev-parse --git-dir *> $null
        if ($LASTEXITCODE -eq 0) {
            git check-ignore -q 'android/key.properties'
            if ($LASTEXITCODE -eq 0) { Write-Host "[gen] 自检: android/key.properties 已被 .gitignore 忽略" }
            else { Write-Host "[gen][warn] android/key.properties 未被 .gitignore 忽略" -ForegroundColor Yellow }

            git check-ignore -q 'android/app/whalebox.keystore'
            if ($LASTEXITCODE -eq 0) { Write-Host "[gen] 自检: whalebox.keystore 已被 .gitignore 忽略" }
            else { Write-Host "[gen][warn] whalebox.keystore 未被 .gitignore 忽略" -ForegroundColor Yellow }
        }
    }
    finally {
        Pop-Location
    }
}

# ---- 下一步指引 ------------------------------------------------------------
Write-Host ''
Write-Host '下一步：base64 编码后放进 GitHub Secrets'
Write-Host ''
Write-Host '  # 1) 编码（Git Bash / WSL，务必 -w0 不换行）'
Write-Host '  base64 -w0 whalebox.keystore'
Write-Host ''
Write-Host '  # 2) Windows 等价写法（PowerShell）：'
Write-Host '  [Convert]::ToBase64String([IO.File]::ReadAllBytes("android\app\whalebox.keystore")) | Set-Content -NoNewline whalebox.keystore.b64'
Write-Host ''
Write-Host '  # 3) GitHub 仓库 Settings -> Secrets and variables -> Actions，新建：'
Write-Host '  #   KEYSTORE_BASE64      上一步的 base64 单行内容'
Write-Host '  #   KEYSTORE_PASSWORD    keystore 密码'
Write-Host '  #   KEY_ALIAS            whalebox'
Write-Host '  #   KEY_PASSWORD         key 密码（与 keystore 密码相同）'
Write-Host ''
Write-Host '  # 4) 上传后删除本地 b64：'
Write-Host '  Remove-Item whalebox.keystore.b64 -ErrorAction SilentlyContinue'
Write-Host ''
Write-Host '  # 5) 验签（可选）：'
Write-Host "  keytool -list -v -keystore android\app\whalebox.keystore"
