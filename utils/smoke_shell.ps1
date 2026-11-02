# C++ 壳冒烟：原生单测 (windows\runner_tests) + 拉起真进程验证窗口 ⇄ 全屏。
#
# 覆盖的是壳的三条关键路径：
#   1. 原生单测：--windowed 参数解析、UTF-8 命令行转换、真实隐藏窗口上的
#      SetFullscreen (样式保存/恢复)、Alt+Enter 消息路径、最小尺寸、居中；
#   2. 真进程冒烟 (窗口模式)：启动后带标题栏，Alt+Enter 进全屏、再回来；
#   3. 真进程冒烟 (默认全屏)：启动后无标题栏，Alt+Enter 回到窗口模式。
#
# 用法：pwsh -File utils\smoke_shell.ps1 [-Build]
#   -Build 先跑 utils\build.ps1 重新编译；不传时要求 Release 产物已存在。
#
# 注意：真进程冒烟会在屏幕上闪出应用窗口 (约几秒)，属预期行为。

param([switch]$Build)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptRoot = $PSScriptRoot
if ([string]::IsNullOrEmpty($ScriptRoot)) { $ScriptRoot = (Get-Location).ProviderPath }
$ProjectRoot = Split-Path -Parent $ScriptRoot
Set-Location -LiteralPath $ProjectRoot

$script:failures = 0

function Fail-And-Exit {
    param([string]$Message)
    Write-Host $Message
    exit 1
}

function Assert-True {
    param([bool]$Condition, [string]$Name)
    if ($Condition) {
        Write-Host "PASS  $Name"
    } else {
        $script:failures = $script:failures + 1
        Write-Host "FAIL  $Name"
    }
}

# ---------- 定位 cmake (VS 自带，通常不在 Path 里) ----------

function Resolve-CMake {
    $fromPath = Get-Command cmake.exe -ErrorAction SilentlyContinue
    if ($null -ne $fromPath) { return $fromPath.Source }

    # vswhere 列出全部 VS 实例，逐个探测 cmake 的固定相对位置
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path -LiteralPath $vswhere) {
        $roots = @(& $vswhere -all -products * -property installationPath 2>$null)
        foreach ($root in $roots) {
            if ([string]::IsNullOrEmpty($root)) { continue }
            $candidate = Join-Path $root 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    Fail-And-Exit '没有找到 cmake.exe (不在 Path，VS 实例里也没有)。请确认 Visual Studio / Build Tools 装了 C++ 工作负载。'
}

# ---------- 原生单测 ----------

function Invoke-NativeTests {
    $cmake = Resolve-CMake
    Write-Host "cmake: $cmake"
    $testDir = Join-Path $ProjectRoot 'build\runner_tests'
    $sourceDir = Join-Path $ProjectRoot 'windows\runner_tests'

    & $cmake -S $sourceDir -B $testDir -A x64
    if ($LASTEXITCODE -ne 0) { Fail-And-Exit "cmake 配置失败 (退出码 $LASTEXITCODE)" }
    & $cmake --build $testDir --config Release
    if ($LASTEXITCODE -ne 0) { Fail-And-Exit "cmake 编译失败 (退出码 $LASTEXITCODE)" }

    $testExe = Join-Path $testDir 'Release\runner_tests.exe'
    if (-not (Test-Path -LiteralPath $testExe)) { Fail-And-Exit "没有生成 $testExe" }
    & $testExe
    if ($LASTEXITCODE -ne 0) { Fail-And-Exit "原生单测没过 (退出码 $LASTEXITCODE)" }
    Write-Host ''
}

# ---------- 真进程冒烟 ----------

Add-Type -Namespace LmcSmoke -Name Native -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern System.IntPtr GetWindowLongPtrW(System.IntPtr hWnd, int nIndex);
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SendMessageTimeout(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam, System.IntPtr lParam, uint fuFlags, uint uTimeout, out System.IntPtr lpdwResult);
'@

# Win32 常量：GWL_STYLE / WS_CAPTION / WM_SYSKEYDOWN / VK_RETURN / SMTO_ABORTIFHUNG
[int]$GwlStyle = -16
[int]$WsCaption = 0x00C00000
[int]$WmSysKeyDown = 0x0104
[int]$VkReturn = 0x0D
# lparam：低 16 位重复次数 1，第 29 位 (context code) 置 1 表示 Alt 按下
[intptr]$AltEnterLparam = 0x20000001

function Get-HasCaption {
    param([intptr]$Window)
    if ($Window -eq [intptr]::Zero) { return $false }
    # GetWindowLongPtrW 返回 LONG_PTR (64 位)：声明成 int 时高 32 位被截掉，
    # 样式位恰好都落在低位上才没出事 —— 但没有理由继续按 int 读。
    $style = [long][LmcSmoke.Native]::GetWindowLongPtrW($Window, $GwlStyle)
    return (($style -band $WsCaption) -eq $WsCaption)
}

function Send-AltEnter {
    param([intptr]$Window)
    $result = [intptr]::Zero
    $sent = [LmcSmoke.Native]::SendMessageTimeout(
        $Window, $WmSysKeyDown, [System.UIntPtr]::new([uint64]$VkReturn),
        $AltEnterLparam, 2, 3000, [ref]$result)
    if (-not $sent) { Write-Host "WARN  SendMessageTimeout 失败：$([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
}

function Wait-MainWindow {
    param([System.Diagnostics.Process]$Process, [int]$Seconds)
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        $Process.Refresh()
        if ($Process.HasExited) {
            Fail-And-Exit ('应用进程在窗口出现前退出 (exit=0x{0:X8})' -f $Process.ExitCode)
        }
        if ($Process.MainWindowHandle -ne [intptr]::Zero) {
            return $Process.MainWindowHandle
        }
        Start-Sleep -Milliseconds 250
    }
    Fail-And-Exit "等待应用窗口超时 (${Seconds}s)"
}

function Invoke-ProcessSmoke {
    param([string]$Exe, [string[]]$Arguments, [string]$Label, [bool]$ExpectCaptionAtStart)

    Write-Host "== $Label =="
    $p = Start-Process -FilePath $Exe -ArgumentList $Arguments -PassThru
    try {
        $hwnd = Wait-MainWindow -Process $p -Seconds 60
        Assert-True ($hwnd -ne [intptr]::Zero) "$Label 窗口出现"

        # 启动形态：窗口模式带标题栏，全屏 (WS_POPUP) 没有
        Assert-True ((Get-HasCaption $hwnd) -eq $ExpectCaptionAtStart) "$Label 启动形态符合预期"

        # Alt+Enter 切换过去，再切回来，两头的样式都要对
        Send-AltEnter -Window $hwnd
        Start-Sleep -Milliseconds 400
        Assert-True ((Get-HasCaption $hwnd) -ne $ExpectCaptionAtStart) "$Label Alt+Enter 第一次切换"

        Send-AltEnter -Window $hwnd
        Start-Sleep -Milliseconds 400
        Assert-True ((Get-HasCaption $hwnd) -eq $ExpectCaptionAtStart) "$Label Alt+Enter 切回原状"
    } finally {
        if (-not $p.HasExited) {
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-ShellSmoke {
    $exe = Join-Path $ProjectRoot 'build\windows\x64\runner\Release\local_media_center.exe'
    if (-not (Test-Path -LiteralPath $exe)) {
        Fail-And-Exit "没有找到 $exe ，先跑 utils\build.ps1 或给本脚本加 -Build"
    }

    Invoke-ProcessSmoke -Exe $exe -Arguments @('--windowed') `
        -Label '窗口模式启动' -ExpectCaptionAtStart $true
    Invoke-ProcessSmoke -Exe $exe -Arguments @() `
        -Label '默认全屏启动' -ExpectCaptionAtStart $false
}

# ---------- 串起来 ----------

if ($Build) {
    Write-Host '== 先跑 utils\build.ps1 重新编译 =='
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ScriptRoot 'build.ps1')
    if ($LASTEXITCODE -ne 0) {
        Fail-And-Exit "utils\build.ps1 失败，退出码 $LASTEXITCODE"
    }
    Write-Host ''
}

Invoke-NativeTests
Invoke-ShellSmoke

if ($script:failures -gt 0) {
    Fail-And-Exit "冒烟没过：$($script:failures) 条断言失败"
}
Write-Host ''
Write-Host 'C++ 壳冒烟全部通过！'
exit 0
