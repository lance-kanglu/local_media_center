# 编译脚本：flutter build windows --release，并把产物归拢到 dist\
#
# 用法 (在项目根目录)：
#   pwsh -NoProfile -File .\utils\build.ps1
#
# 产物统一放 dist\ 而不是直接用 build\windows\x64\runner\Release\：drop.ps1 需要
# 一个稳定的定位点，项目名也从 dist\*.exe 反推 (只有 exe 名才是要装的东西)。
# 跑完即退、不等待按键 (可能被 install.ps1 串联调用，等待只会挡住无人值守)。

$ErrorActionPreference = 'Stop'
# 子进程 (flutter) 的中文输出按 UTF-8 不按控制台代码页 (本机 GBK) 解，否则日志乱码。
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot
try { $Host.UI.RawUI.WindowTitle = '本地媒体中心 - 编译' } catch { }

if (-not (Test-Path -LiteralPath 'pubspec.yaml')) {
    Write-Host "当前目录不像是一个 Flutter 项目 (找不到 pubspec.yaml) ：$ProjectRoot"
    exit 1
}

Write-Host '正在编译 (flutter build windows --release) . . .'
& flutter build windows --release
if ($LASTEXITCODE -ne 0) {
    Write-Host "编译失败！flutter 的退出码为 $LASTEXITCODE"
    exit 1
}

$ReleaseDir = Join-Path $ProjectRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path -LiteralPath $ReleaseDir)) {
    Write-Host "编译成功，但找不到产物目录：$ReleaseDir"
    exit 1
}

if (Test-Path -LiteralPath 'dist') {
    Remove-Item -LiteralPath 'dist' -Recurse -Force
}
$null = New-Item -ItemType Directory -Path 'dist'
Copy-Item -Path (Join-Path $ReleaseDir '*') -Destination 'dist' -Recurse -Force

Write-Host ''
Write-Host "编译完成！产物已归拢到：$(Join-Path $ProjectRoot 'dist')"
Get-ChildItem -LiteralPath 'dist' | ForEach-Object { Write-Host "  $($_.Name)" }
exit 0
