# NSIS 安装包生成脚本：校验 dist 与版本号、生成许可页 RTF、按需重做图标、
# 调 makensis 出安装包。
#
# 用法 (在项目根目录)：
#   pwsh -NoProfile -File .\utils\build.ps1   # 先产出 dist (flutter build windows --release)
#   pwsh -NoProfile -File .\nsis\build.ps1    # 再出安装包
#
# 产物：dist\local_media_center-<版本>-Setup.exe。脚本跑完即退，不等待按键。
#
# 本文件必须存成 UTF-8 **带 BOM**：Windows PowerShell 5.1 只按 BOM 认 UTF-8，
# 没有 BOM 就按系统 ANSI 解码，中文提示会乱码。

param(
    # 图标没重做但想强制重画时用它
    [switch]$RefreshIcons
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot
try { $Host.UI.RawUI.WindowTitle = '本地媒体中心 - 生成安装包' } catch { }

$NsiScript = Join-Path $ScriptRoot 'installer.nsi'

function Stop-WithMessage {
    param([string]$Message)
    Write-Host $Message
    exit 1
}

# ---------------------------------------------------------------- 从 nsi 读 exe 名

$NsiText = [System.IO.File]::ReadAllText($NsiScript, [System.Text.Encoding]::UTF8)
if ($NsiText -notmatch '!define\s+APP_FILE_NAME\s+"([^"]+)"') {
    Stop-WithMessage 'installer.nsi 里找不到 !define APP_FILE_NAME "..."。'
}
$AppFileName = $Matches[1]

# ---------------------------------------------------------------- 版本号

# 版本号的唯一来源是 pubspec.yaml 的 version (1.59.0+57)：前三段给安装包与
# 「关于」对话框用，+ 后面的构建号填第四个版本字段 (VS_VERSIONINFO 要四段数字)。
$Pubspec = Join-Path $ProjectRoot 'pubspec.yaml'
if (-not (Test-Path -LiteralPath $Pubspec)) {
    Stop-WithMessage "找不到 pubspec.yaml：$Pubspec"
}
$PubspecText = [System.IO.File]::ReadAllText($Pubspec, [System.Text.Encoding]::UTF8)
if ($PubspecText -notmatch '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?\s*$') {
    Stop-WithMessage 'pubspec.yaml 里找不到 version: x.y.z 或 version: x.y.z+n。'
}
$Version = $Matches[1]
$Build = if ($Matches[2]) { $Matches[2] } else { '0' }
$Version4 = "$Version.$Build"

# ---------------------------------------------------------------- 产物校验

$DistDir = Join-Path $ProjectRoot 'dist'
$ExePath = Join-Path $DistDir "$AppFileName.exe"
if (-not (Test-Path -LiteralPath $ExePath)) {
    Stop-WithMessage "还没有 dist\$AppFileName.exe，请先运行 utils\build.ps1。"
}

# exe 的 ProductVersion 是 `flutter build` 从 pubspec 注入的完整版本 (1.59.0+57)，
# 与这里的版本源对不上就说明 dist 是旧的 (改了版本号却没重编)，装出去会名不符实。
$ProductVersion = (Get-Item -LiteralPath $ExePath).VersionInfo.ProductVersion
if (-not [string]::IsNullOrEmpty($ProductVersion)) {
    $Normalized = ($ProductVersion -split '[+-]')[0]
    $ProductCore = (($Normalized -split '\.')[0..2]) -join '.'
    $VersionCore = (($Version -split '\.')[0..2]) -join '.'
    if ($ProductCore -ne $VersionCore) {
        Stop-WithMessage "dist\$AppFileName.exe 的 ProductVersion = $ProductVersion，pubspec.yaml 是 $Version。请重新运行 utils\build.ps1。"
    }
}

# ---------------------------------------------------------------- 许可页

# 本工程不分发 LICENSE (字体的 HarmonyOS Sans 许可随包放在
# data\flutter_assets\assets\fonts\ 里)，所以这里按「有就出许可页、没有就跳过」处理：
# installer.nsi 只在收到 /DHAVE_LICENSE 时插入 MUI_PAGE_LICENSE。
$LicenseSource = $null
foreach ($name in 'LICENSE', 'LICENSE.txt', 'LICENSE.md') {
    $candidate = Join-Path $DistDir $name
    if (Test-Path -LiteralPath $candidate) { $LicenseSource = $candidate; break }
}

# NSIS 的许可页按纯文本读文件, UTF-8 无 BOM 的 LICENSE 会按 ANSI 解码导致乱码。
# 这里生成 RTF 转义副本给 makensis, 源文件保持原样; .build 由 .gitignore 排除。
function ConvertTo-LicenseRtf {
    param([string]$Text)

    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.Append('{\rtf1\ansi\ansicpg1252\deff0{\fonttbl{\f0\fnil\fcharset134 Microsoft YaHei;}}\viewkind4\uc1\pard\f0\fs20 ')
    [void]$builder.Append("`r`n")
    foreach ($line in ($Text -split '\r?\n')) {
        $escaped = [System.Text.StringBuilder]::new()
        foreach ($ch in $line.ToCharArray()) {
            switch ($ch) {
                '\' { [void]$escaped.Append('\\') }
                '{' { [void]$escaped.Append('\{') }
                '}' { [void]$escaped.Append('\}') }
                default {
                    $code = [int]$ch
                    if ($code -gt 127) {
                        # RTF 的 \uN 是有符号 16 位整数
                        if ($code -gt 32767) { $code -= 65536 }
                        [void]$escaped.Append("\u${code}?")
                    } else {
                        [void]$escaped.Append($ch)
                    }
                }
            }
        }
        [void]$builder.Append($escaped.ToString()).Append('\par').Append("`r`n")
    }
    [void]$builder.Append('}')
    return $builder.ToString()
}

$BuildDir = Join-Path $ScriptRoot '.build'
$LicenseOut = Join-Path $BuildDir 'license.rtf'
if ($null -ne $LicenseSource) {
    $null = New-Item -ItemType Directory -Path $BuildDir -Force
    $LicenseText = [System.IO.File]::ReadAllText($LicenseSource, [System.Text.Encoding]::UTF8)
    [System.IO.File]::WriteAllText($LicenseOut, (ConvertTo-LicenseRtf $LicenseText), [System.Text.Encoding]::ASCII)
} else {
    Write-Host 'dist 里没有 LICENSE，安装向导不含许可页 (字体许可已随 data\flutter_assets 一并分发)。'
}

# ---------------------------------------------------------------- 图标

# 程序图标的源是 windows\runner\resources\app_icon.ico，它由 tool\generate_icon.py
# 从仓库根的 icon_windows.png 生成 —— 两者任一更新都要重画安装包图标。
$IconSource = Join-Path $ProjectRoot 'windows\runner\resources\app_icon.ico'
if (-not (Test-Path -LiteralPath $IconSource)) {
    $IconSource = Join-Path $ProjectRoot 'icon.ico'
}
$IconOrigin = Join-Path $ProjectRoot 'icon_windows.png'
$InstallerIcon = Join-Path $ScriptRoot 'icons\installer.ico'
$UninstallerIcon = Join-Path $ScriptRoot 'icons\uninstaller.ico'
$IconGenerator = Join-Path $ScriptRoot 'make-icons.py'

$IconsMissing = (-not (Test-Path -LiteralPath $InstallerIcon)) -or (-not (Test-Path -LiteralPath $UninstallerIcon))
$IconsStale = $false
if (-not $IconsMissing) {
    $IconTime = (Get-Item -LiteralPath $InstallerIcon).LastWriteTimeUtc
    foreach ($source in @($IconSource, $IconOrigin)) {
        if (-not (Test-Path -LiteralPath $source)) { continue }
        if ((Get-Item -LiteralPath $source).LastWriteTimeUtc -gt $IconTime) { $IconsStale = $true }
    }
}

if ($RefreshIcons -or $IconsMissing -or $IconsStale) {
    $Python = @(
        Get-Command -Name 'python' -CommandType Application -ErrorAction SilentlyContinue |
            Select-Object -First 1
    )
    if ($Python.Count -eq 0) {
        Stop-WithMessage '需要生成安装包图标, 但 PATH 里没有 python (图标脚本依赖 Pillow)。'
    }
    Write-Host '正在生成安装包图标 . . .'
    & $Python[0].Source $IconGenerator
    if ($LASTEXITCODE -ne 0) {
        Stop-WithMessage "生成图标失败！python 的退出码为 $LASTEXITCODE"
    }
}

# ---------------------------------------------------------------- makensis

$Candidates = @()
$OnPath = @(
    Get-Command -Name 'makensis.exe' -CommandType Application -ErrorAction SilentlyContinue |
        Select-Object -First 1
)
if ($OnPath.Count -gt 0) { $Candidates += $OnPath[0].Source }

# NSIS 安装时把自己的目录写进注册表默认值 (64 位系统在 WOW6432Node 下)
foreach ($key in 'HKLM:\SOFTWARE\NSIS', 'HKLM:\SOFTWARE\WOW6432Node\NSIS', 'HKCU:\SOFTWARE\NSIS') {
    $dir = (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).'(default)'
    if (-not [string]::IsNullOrEmpty($dir)) { $Candidates += (Join-Path $dir 'makensis.exe') }
}
if (-not [string]::IsNullOrEmpty($env:ProgramFiles)) {
    $Candidates += Join-Path $env:ProgramFiles 'NSIS\makensis.exe'
}
$ProgramFilesX86 = ${env:ProgramFiles(x86)}
if (-not [string]::IsNullOrEmpty($ProgramFilesX86)) {
    $Candidates += Join-Path $ProgramFilesX86 'NSIS\makensis.exe'
}
if (-not [string]::IsNullOrEmpty($env:LOCALAPPDATA)) {
    $Candidates += Join-Path $env:LOCALAPPDATA 'Programs\NSIS\makensis.exe'
}

$Makensis = $Candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if ([string]::IsNullOrEmpty($Makensis)) {
    Stop-WithMessage '没有找到 makensis.exe (NSIS 3)，请安装 NSIS 或把它所在目录加进 Path。'
}

$MakensisVersion = (& $Makensis /VERSION) -join ' '
if ($MakensisVersion -notmatch 'v(\d+)\.') {
    Stop-WithMessage "无法识别 makensis 的版本：$MakensisVersion"
}
if ([int]$Matches[1] -lt 3) {
    Stop-WithMessage "NSIS 版本过低 ($MakensisVersion)，安装脚本需要 NSIS 3 的 Unicode 支持。"
}

# ---------------------------------------------------------------- 编译

# 显示名等常量一律写在 installer.nsi 里, /D 只传纯数字与开关: 命令行按空格切分,
# 带空格的中文值一传就断。
$DefineArgs = @("/DAPP_VERSION=$Version", "/DAPP_VERSION4=$Version4")
if ($null -ne $LicenseSource) { $DefineArgs += '/DHAVE_LICENSE' }

Write-Host "正在编译安装包 (NSIS $MakensisVersion，版本 $Version，构建 $Build) . . ."
Push-Location -LiteralPath $ScriptRoot
try {
    & $Makensis /V3 @DefineArgs $NsiScript
    $MakensisExit = $LASTEXITCODE
} finally {
    Pop-Location
}
if ($MakensisExit -ne 0) {
    Stop-WithMessage "生成安装包失败！makensis 的退出码为 $MakensisExit"
}

$SetupPath = Join-Path $DistDir "$AppFileName-$Version-Setup.exe"
if (-not (Test-Path -LiteralPath $SetupPath)) {
    Stop-WithMessage "makensis 报告成功，但找不到产物：$SetupPath"
}

$SetupSize = (Get-Item -LiteralPath $SetupPath).Length
$SetupHash = (Get-FileHash -LiteralPath $SetupPath -Algorithm SHA256).Hash

Write-Host ''
Write-Host "安装包已生成：$SetupPath"
Write-Host ("大小：{0:N2} MB" -f ($SetupSize / 1MB))
Write-Host "SHA256：$SetupHash"
exit 0
