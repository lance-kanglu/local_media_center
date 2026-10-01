# 打包分发脚本：把 dist\ 压成 Setup.7z，用 Gen-InstallScript3 生成安装脚本，
# 三件产物一起放到桌面 <项目名>\ 文件夹里。
#
# 三个脚本之所以用 .ps1 而不是 .cmd：桌面快捷方式名是中文 (本地媒体中心)，
# .cmd 的参数要过系统 ANSI 代码页，中文会被破坏；gen3 的产物本身也是
# Setup.ps1 + Setup.cmd 两件套，走 PowerShell 一路都是 UTF-16 / UTF-8。

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot
try { $Host.UI.RawUI.WindowTitle = '本地媒体中心 - 打包' } catch { }

# 双击 / 终端里手动运行时才需要「按任意键」与自动打开产物文件夹；
# 被 install.ps1 或其它脚本自动调起 (stdin 被重定向) 时跳过，免得卡住流程。
$Interactive = -not [Console]::IsInputRedirected

function Wait-AnyKey {
    if ([Console]::IsInputRedirected) { return }
    Write-Host '请按任意键退出. . .'
    try { $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown') } catch { Start-Sleep -Seconds 2 }
}

function Fail-And-Exit {
    param([string]$Message)
    Write-Host $Message
    Wait-AnyKey
    exit 1
}

$DistDir = Join-Path $ProjectRoot 'dist'
if (-not (Test-Path -LiteralPath $DistDir)) {
    Fail-And-Exit "还没有 dist 目录，请先运行 utils\build.ps1 ：$DistDir"
}

# 项目名从编译产物反推：exe 名就是要安装的东西，安装目录名与快捷方式目标都用它
$ExeFiles = @(Get-ChildItem -LiteralPath $DistDir -Filter '*.exe' -File)
if ($ExeFiles.Count -eq 0) {
    Fail-And-Exit "dist 里没有 exe，请先运行 utils\build.ps1 ：$DistDir"
}
$ProjectName = $ExeFiles[0].BaseName
$ShortcutName = '本地媒体中心'
$ShortcutTarget = "$ProjectName\$ProjectName.exe"

# 解压 / 压缩程序：PATH 里的 7za.exe，找不到再退到注册表里的完整版 7-Zip 的 7z.exe
$SevenZip = ''
foreach ($name in @('7za.exe', '7za')) {
    $found = @(Get-Command -Name $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($found.Count -gt 0) { $SevenZip = $found[0].Source; break }
}
if ([string]::IsNullOrEmpty($SevenZip)) {
    foreach ($key in 'HKCU:\Software\7-Zip', 'HKLM:\SOFTWARE\7-Zip', 'HKLM:\SOFTWARE\WOW6432Node\7-Zip') {
        $dir = (Get-ItemProperty -Path $key -Name Path -ErrorAction SilentlyContinue).Path
        if ([string]::IsNullOrEmpty($dir)) { continue }
        $candidate = Join-Path $dir '7z.exe'
        if (Test-Path -LiteralPath $candidate) { $SevenZip = $candidate; break }
    }
}
if ([string]::IsNullOrEmpty($SevenZip)) {
    Fail-And-Exit '没有找到 7za.exe 这个外部程序，注册表里也没有完整版 7-Zip 的 7z.exe ！'
}

# 安装脚本生成工具：走 PATH，不硬编码机器相关的路径
$GenInstall = @(Get-Command -Name 'Gen-InstallScript3.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($GenInstall.Count -eq 0) {
    Fail-And-Exit '没有找到 Gen-InstallScript3.exe 这个外部程序 (请安装它或把它所在目录加进 Path) ！'
}
$GenInstallPath = $GenInstall[0].Source

# 桌面 <项目名>\ 文件夹 (已存在则先删掉重建)
$DesktopDir = Join-Path ([Environment]::GetFolderPath('Desktop')) $ProjectName
if (Test-Path -LiteralPath $DesktopDir) {
    Remove-Item -LiteralPath $DesktopDir -Recurse -Force
}
$null = New-Item -ItemType Directory -Path $DesktopDir

Push-Location -LiteralPath $DistDir
try {
    Write-Host '正在压缩 Setup.7z . . .'
    & $SevenZip a -t7z -mx5 'Setup.7z' '*'
    if ($LASTEXITCODE -ne 0) {
        Fail-And-Exit "压缩失败！$SevenZip 的退出码为 $LASTEXITCODE"
    }

    Write-Host '正在生成 Setup.ps1 与 Setup.cmd . . .'
    # programs-notop：dist 内容是散文件 (exe + data\ + 若干 dll)，没有单一顶层文件夹；
    # -st 以 -pf 开头，工具会剥掉前缀再与安装目录拼接；-sn 就是桌面快捷方式名。
    & $GenInstallPath programs-notop -zf '.\Setup.7z' -uzp '*' -pf $ProjectName -st $ShortcutTarget -sn $ShortcutName
    if ($LASTEXITCODE -ne 0) {
        Fail-And-Exit "生成安装脚本失败！Gen-InstallScript3 的退出码为 $LASTEXITCODE"
    }
} finally {
    Pop-Location
}

Move-Item -LiteralPath (Join-Path $DistDir 'Setup.7z') -Destination $DesktopDir -Force
Move-Item -LiteralPath (Join-Path $DistDir 'Setup.ps1') -Destination $DesktopDir -Force
Move-Item -LiteralPath (Join-Path $DistDir 'Setup.cmd') -Destination $DesktopDir -Force

Write-Host ''
Write-Host "打包完成！产物在：$DesktopDir"
Write-Host '  Setup.7z   压缩包'
Write-Host '  Setup.ps1  安装脚本本体'
Write-Host '  Setup.cmd  启动层 (双击它开始安装)'
Write-Host ''
if ($Interactive) { Start-Process -FilePath 'explorer.exe' -ArgumentList $DesktopDir }
Wait-AnyKey
exit 0
