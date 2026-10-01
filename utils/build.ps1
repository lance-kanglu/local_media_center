# 编译脚本：flutter build windows --release，并把产物归拢到 dist\
#
# 产物统一放 dist\ 而不是直接用 build\windows\x64\runner\Release\：drop.ps1 需要
# 一个稳定的定位点，项目名也从 dist\*.exe 反推 (只有 exe 名才是要装的东西)。

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot
try { $Host.UI.RawUI.WindowTitle = '本地媒体中心 - 编译' } catch { }

function Wait-AnyKey {
    # 输入被重定向 (自动运行) 时直接返回，不阻塞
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

if (-not (Test-Path -LiteralPath 'pubspec.yaml')) {
    Fail-And-Exit "当前目录不像是一个 Flutter 项目 (找不到 pubspec.yaml) ：$ProjectRoot"
}

Write-Host '正在编译 (flutter build windows --release) . . .'
& flutter build windows --release
if ($LASTEXITCODE -ne 0) {
    Fail-And-Exit "编译失败！flutter 的退出码为 $LASTEXITCODE"
}

$ReleaseDir = Join-Path $ProjectRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path -LiteralPath $ReleaseDir)) {
    Fail-And-Exit "编译成功，但找不到产物目录：$ReleaseDir"
}

$DistDir = Join-Path $ProjectRoot 'dist'
if (Test-Path -LiteralPath $DistDir) {
    Remove-Item -LiteralPath $DistDir -Recurse -Force
}
$null = New-Item -ItemType Directory -Path $DistDir
Copy-Item -Path (Join-Path $ReleaseDir '*') -Destination $DistDir -Recurse -Force

Write-Host ''
Write-Host "编译完成！产物已归拢到：$DistDir"
Get-ChildItem -LiteralPath $DistDir | ForEach-Object { Write-Host "  $($_.Name)" }
Write-Host ''
Wait-AnyKey
exit 0
