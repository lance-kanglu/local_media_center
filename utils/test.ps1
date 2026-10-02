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
# 用法：pwsh -File utils\test.ps1 [flutter test 的参数]
#   pwsh -File utils\test.ps1                       # 全量
#   pwsh -File utils\test.ps1 test/home_flow_test.dart
param(
  [Parameter(ValueFromRemainingArguments = $true)]
  [string[]]$TestArgs = @()
)

$ErrorActionPreference = 'Continue'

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

for ($attempt = 1; $attempt -le $maxAttempts; $attempt++) {
  Clear-StaleTester
  Write-Host "== flutter test (第 $attempt/$maxAttempts 次) $TestArgs" -ForegroundColor Cyan

  $output = & flutter test @TestArgs 2>&1 | Tee-Object -Variable testOutput
  $exitCode = $LASTEXITCODE

  if ($exitCode -eq 0) {
    Write-Host '== 全绿。' -ForegroundColor Green
    exit 0
  }

  $joined = $testOutput -join "`n"
  $hasFlakeSignature = $false
  foreach ($pattern in $flakePatterns) {
    if ($joined -match [regex]::Escape($pattern)) {
      $hasFlakeSignature = $true
      break
    }
  }
  # 断言差异 (Expected: / Actual:) 出现即真回归，重跑没有意义。
  $hasAssertionDiff = $joined -match 'Expected:' -or $joined -match 'Actual:'

  if (-not $hasFlakeSignature -or $hasAssertionDiff) {
    Write-Host '== 失败具备真实回归特征 (有断言差异或无抖动特征串)，不再重跑。' -ForegroundColor Red
    exit $exitCode
  }

  Write-Host '== 失败形态为运行器抖动 (did not complete / 连接中断，无断言差异)，重跑。' -ForegroundColor Yellow
}

Write-Host ("== 连续 $maxAttempts 次均失败且均为抖动形态：环境抖动异常偏高，请稍后再试或重启机器。") -ForegroundColor Red
exit 1
