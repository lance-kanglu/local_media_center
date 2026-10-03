# 单元 / widget 测试的包装脚本。
#
# 背景：本机 `flutter test` 有相当高的运行器抖动概率 —— flutter_tester.exe 会随机
# access violation (退出码 -1073741819，上游 flutter/flutter#92428，Windows 独有)，
# 现象是失败一律「did not complete」、日志里没有 Expected: / Actual:、挂点每轮漂移、
# 事后残留 flutter_tester 进程，偶发 loading 阶段的 Connection closed 与
# exit 79 (No tests were found)。这与项目代码无关，重跑即可。
#
# 本脚本把上述判别依据自动化：跑之前先清掉残留的 flutter_tester；
# 失败时若输出符合抖动特征 (含特征串、且没有真正的断言差异)，自动重跑；
# 重跑耗尽仍然失败才判真回归。任何一轮全绿即返回 0。
#
# 不带参数时**逐个套件**跑并各自重试：整轮跑时任意一个套件崩掉都会让这一轮失败。
#
# 用法：pwsh -File utils\test.ps1 [flutter test 的参数]
#   pwsh -File utils\test.ps1                       # 全部套件，逐个跑
#   pwsh -File utils\test.ps1 test/home_flow_test.dart
#   pwsh -File utils\test.ps1 --name=选集           # 其余参数原样透传给 flutter test
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$TestArgs = @()
)

$ErrorActionPreference = 'Continue'

# 串行跑套件：`flutter test` **不读** dart_test.yaml 里的 concurrency，不显式传参时
# 它会并行编译多个套件 —— 而那正是运行器崩溃的主要触发条件 (实测同一个套件：并行
# 跑崩在第一条详情页用例、显式串行跑则全绿)。调用方自己传了 --concurrency 就以
# 调用方为准。
$concurrencyArgs = @()
if (-not ($TestArgs -match '^--concurrency')) {
  $concurrencyArgs = @('--concurrency=1')
}

# 连续重跑上限：按本机实测，抖动轮次的失败用例数与挂点每轮都不同，两三次内基本必绿。
$maxAttempts = 3

# 运行器层面失败的标志串；出现其中之一才考虑判为抖动。
$flakePatterns = @(
  'did not complete',
  'Connection closed before test suite loaded',
  'No tests were found'
)

function Clear-StaleTester {
  Get-Process -Name 'flutter_tester' -ErrorAction SilentlyContinue |
    Stop-Process -Force -ErrorAction SilentlyContinue
}

# 跑一轮 flutter test，返回 @{ Ok; Code; Flake }；输出原样打到控制台。
function Invoke-Suite {
  param([string[]]$Arguments)

  $output = & flutter test @Arguments 2>&1 | Tee-Object -Variable lines
  $code = $LASTEXITCODE
  $joined = $lines -join "`n"
  # 断言差异 (Expected: / Actual:) 出现即真回归，重跑没有意义。
  $assertDiff = $joined -match 'Expected:' -or $joined -match 'Actual:'
  $signature = $false
  foreach ($pattern in $flakePatterns) {
    if ($joined -match [regex]::Escape($pattern)) {
      $signature = $true
      break
    }
  }
  return [pscustomobject]@{
    Ok    = ($code -eq 0)
    Code  = $code
    Flake = ($signature -and -not $assertDiff)
  }
}

# 同一个目标最多跑 $maxAttempts 轮，只在「抖动形态」时重跑。
function Invoke-WithRetry {
  param([string[]]$Arguments, [string]$Label)

  for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
    Clear-StaleTester
    Write-Host "== flutter test (第 $attempt/$maxAttempts 次) $Label" -ForegroundColor Cyan

    $result = Invoke-Suite -Arguments $Arguments
    if ($result.Ok) {
      return $true
    }
    if (-not $result.Flake) {
      Write-Host '== 失败具备真实回归特征 (有断言差异或无抖动特征串)，不再重跑。' -ForegroundColor Red
      return $false
    }
    if ($attempt -lt $maxAttempts) {
      Write-Host '== 失败形态为运行器抖动 (did not complete / 连接中断，无断言差异)，重跑。' -ForegroundColor Yellow
    }
  }
  return $false
}

# 没有点名目标时**逐个套件**跑。
#
# 为什么不是一次跑全量：一次跑全部套件时，任意一个套件崩掉这一轮就整体算失败 ——
# 按本机的抖动概率，23 个套件一整轮几乎必然至少崩一个 (实测整轮连跑 3 次全崩，
# 而同一批套件逐个跑只有 2/23 需要在第二次才过)。逐个跑只重跑崩掉的那一个。
if ($TestArgs.Count -gt 0) {
  if (-not (Invoke-WithRetry -Arguments ($concurrencyArgs + $TestArgs) -Label ($TestArgs -join ' '))) {
    Write-Host ("== 连续 $maxAttempts 次均失败且均为抖动形态：环境抖动异常偏高，请稍后再试或重启机器。") -ForegroundColor Red
    exit 1
  }
  Write-Host '== 全绿。' -ForegroundColor Green
  exit 0
}

$root = Split-Path -Parent $PSScriptRoot
$targets = @(
  Get-ChildItem -LiteralPath (Join-Path $root 'test') -Filter '*_test.dart' -File |
    Sort-Object -Property Name |
    ForEach-Object { $_.FullName }
)

$failed = @()
foreach ($target in $targets) {
  if (-not (Invoke-WithRetry -Arguments ($concurrencyArgs + @($target)) -Label (Split-Path $target -Leaf))) {
    $failed += $target
  }
}

if ($failed.Count -gt 0) {
  Write-Host "== $($failed.Count)/$($targets.Count) 个套件连续 $maxAttempts 轮都没跑过：" -ForegroundColor Red
  foreach ($path in $failed) {
    Write-Host "   $path" -ForegroundColor Red
  }
  exit 1
}

Write-Host "== 全绿 ($($targets.Count) 个套件)。" -ForegroundColor Green
exit 0
