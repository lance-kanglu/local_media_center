# 一键打包安装脚本：build → drop → 新窗口启动桌面上的 Setup.cmd
#
# 两个子脚本各自开一个进程跑 (与 .cmd 母版里的 CALL 等价)：
# 这样即使本机执行策略较严，也能靠 -ExecutionPolicy Bypass 只放行这两个进程。

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot
try { $Host.UI.RawUI.WindowTitle = '本地媒体中心 - 打包并安装' } catch { }

Write-Host '正在执行 build.ps1 . . .'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ScriptRoot 'build.ps1')
if ($LASTEXITCODE -ne 0) {
    Write-Host "build.ps1 失败 (退出码 $LASTEXITCODE)，已中止。"
    exit 1
}

Write-Host ''
Write-Host '正在执行 drop.ps1 . . .'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ScriptRoot 'drop.ps1')
if ($LASTEXITCODE -ne 0) {
    Write-Host "drop.ps1 失败 (退出码 $LASTEXITCODE)，已中止。"
    exit 1
}

# 项目名自己反推一次，不依赖 drop.ps1 留在同一会话里的变量
$ExeFiles = @(Get-ChildItem -LiteralPath (Join-Path $ProjectRoot 'dist') -Filter '*.exe' -File)
if ($ExeFiles.Count -eq 0) {
    Write-Host "dist 里没有 exe，无法定位安装脚本：$(Join-Path $ProjectRoot 'dist')"
    exit 1
}
$SetupCmd = Join-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) $ExeFiles[0].BaseName) 'Setup.cmd'
if (-not (Test-Path -LiteralPath $SetupCmd)) {
    Write-Host "没有找到安装脚本：$SetupCmd"
    exit 1
}

Write-Host ''
Write-Host "正在新窗口启动 $SetupCmd . . ."
Start-Process -FilePath $SetupCmd -WorkingDirectory (Split-Path -Parent $SetupCmd)
Write-Host '完成！安装脚本已经在新的窗口里跑起来了，按它的提示操作即可。'
exit 0
