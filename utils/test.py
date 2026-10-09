#!/usr/bin/env python3
"""单元 / widget 测试的包装脚本 (原 `utils/test.ps1` 的 Python 版)。

背景：本机 `flutter test` 有相当高的运行器抖动概率 —— flutter_tester.exe 会随机
access violation (退出码 -1073741819，上游 flutter/flutter#92428)，现象是失败一律
`did not complete`、日志里没有 Expected: / Actual:、挂点每轮漂移、事后残留
flutter_tester 进程，偶发加载阶段的 `Connection closed before test suite loaded`
与 exit 79 (No tests were found)。这与项目代码无关，重跑即可。

本脚本把上述判别依据自动化：跑之前先清掉残留的 flutter_tester；失败时若输出符合
抖动特征 (含特征串、且没有真正的断言差异)，自动重跑；重跑耗尽仍然失败才判真回归。
任何一轮全绿即返回 0。

不带参数时**逐个套件**跑并各自重试：整轮跑时任意一个套件崩掉都会让这一轮失败。

用法：
    python utils/test.py                      # 全部套件，逐个跑
    python utils/test.py test/home_flow_test.dart
    python utils/test.py --name=选集           # 其余参数原样透传给 flutter test

为什么从 PowerShell 换成 Python：pwsh 7 在 Windows 上默认按控制台代码页 (本机 GBK)
写**重定向 / 管道**输出，所以旧脚本的控制台既显示乱码、日志文件也是 GBK 字节，按
UTF-8 读它的父进程 (AI coding 工具、CI) 拿到的是乱码；而 PowerShell 里想自救就得在
每个入口先设 `[Console]::OutputEncoding`。Python 侧只需 reconfigure 一次，输出永远是
UTF-8 (见 force_utf8_stdio)。判据、重试轮数、逐套件策略与旧脚本完全一致。
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

# 连续重跑上限：按本机实测，抖动轮次的失败用例数与挂点每轮都不同，两三次内基本必绿。
MAX_ATTEMPTS = 3

# 运行器层面失败的标志串；出现其中之一才考虑判为抖动。
FLAKE_PATTERNS = (
    'did not complete',
    'Connection closed before test suite loaded',
    'No tests were found',
)

ROOT = Path(__file__).resolve().parent.parent


def force_utf8_stdio() -> None:
    """把本脚本自己的输出钉成 UTF-8 (stdout 与 stderr 都要)。

    Windows 上 Python 的管道 / 重定向 stdout 默认走系统 ANSI 代码页 (本机 cp936)：
    报告里的中文会变成乱码，遇到写不出的字符还会直接抛 UnicodeEncodeError 把整轮
    测试打断。钉成 UTF-8 之后，无论接到终端、日志文件还是 AI coding 工具，读到的
    都是同一份字节。
    """
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, 'reconfigure', None)
        if reconfigure is not None:
            reconfigure(encoding='utf-8', errors='backslashreplace')


def flutter_executable() -> str:
    """定位 flutter (Windows 上是 flutter.bat，用 PATHEXT 解析)。"""
    for name in ('flutter', 'flutter.bat'):
        path = shutil.which(name)
        if path:
            return path
    raise FileNotFoundError('PATH 里找不到 flutter')


def clear_stale_tester() -> None:
    """清掉上一轮崩溃残留的 flutter_tester 进程。

    只按映像名杀 (与旧脚本的 Get-Process -Name flutter_tester 同义)；一个都没有时
    taskkill 会返回非零，按预期忽略。非 Windows 平台直接跳过 —— 本项目只发行
    Windows 桌面端。
    """
    if sys.platform != 'win32':
        return
    subprocess.run(
        ['taskkill', '/F', '/IM', 'flutter_tester.exe'],
        capture_output=True,
        check=False,
    )


def run_flutter_test(arguments: list[str]) -> tuple[int, str]:
    """跑一轮 `flutter test`，输出边收边打，返回 (退出码, 合并后的文本)。

    子进程的输出按 UTF-8 解 (flutter test 自己写的就是 UTF-8；旧脚本用 PowerShell
    接管这条管道时，反被控制台代码页重新编码成 GBK)。解不开的字节换成替换字符，
    不让一个坏字节吞掉整轮日志。
    """
    command = [flutter_executable(), 'test', *arguments]
    process = subprocess.Popen(
        command,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding='utf-8',
        errors='replace',
        bufsize=1,
    )
    assert process.stdout is not None
    collected: list[str] = []
    try:
        for line in process.stdout:
            # 实时回显 (父进程常常就是拿这行日志判断卡在哪一步)。
            print(line, end='', flush=True)
            collected.append(line)
    except KeyboardInterrupt:
        process.kill()
        raise
    # 必须 wait() 之后再取 returncode：读完 stdout 不等于子进程已被回收，
    # 此刻 process.returncode 可能还是 None，会被误判成「失败」。
    exit_code = process.wait()
    return exit_code, ''.join(collected)


def looks_like_runner_flake(exit_code: int, output: str) -> bool:
    """区分「上游运行器抖动」与「真回归」。

    判据 (见 AGENTS.md「测试稳定性」)：失败输出里带抖动特征串，且**没有**断言差异。
    有 `Expected:` / `Actual:` 一律当真回归，重跑没有意义。
    """
    if exit_code == 0:
        return False
    if 'Expected:' in output or 'Actual:' in output:
        return False
    return any(pattern in output for pattern in FLAKE_PATTERNS)


def run_with_retry(arguments: list[str], label: str) -> bool:
    """同一个目标最多跑 MAX_ATTEMPTS 轮，只在「抖动形态」时重跑。"""
    for attempt in range(1, MAX_ATTEMPTS + 1):
        clear_stale_tester()
        print(f'== flutter test (第 {attempt}/{MAX_ATTEMPTS} 次) {label}', flush=True)

        exit_code, output = run_flutter_test(arguments)
        if exit_code == 0:
            return True
        if not looks_like_runner_flake(exit_code, output):
            print('== 失败具备真实回归特征 (有断言差异或无抖动特征串)，不再重跑。')
            return False
        if attempt < MAX_ATTEMPTS:
            print('== 失败形态为运行器抖动 (did not complete / 连接中断，无断言差异)，重跑。')
    return False


def iter_suites() -> list[Path]:
    """test/ 下的全部套件，按文件名排序 (与旧脚本的 Sort-Object Name 一致)。"""
    return sorted((ROOT / 'test').glob('*_test.dart'), key=lambda path: path.name)


def main(argv: list[str]) -> int:
    force_utf8_stdio()

    # 串行跑套件：`flutter test` **不读** dart_test.yaml 里的 concurrency，不显式传参时
    # 它会并行编译多个套件 —— 而那正是运行器崩溃的主要触发条件 (实测同一个套件：并行
    # 跑崩在第一条详情页用例、显式串行跑则全绿)。调用方自己传了 --concurrency 就以
    # 调用方为准。
    serial = [] if any(arg.startswith('--concurrency') for arg in argv) else ['--concurrency=1']

    try:
        flutter_executable()
    except FileNotFoundError as error:
        print(f'== {error}', file=sys.stderr)
        return 2

    if argv:
        label = ' '.join(argv)
        if not run_with_retry([*serial, *argv], label):
            print(
                f'== 连续 {MAX_ATTEMPTS} 次均失败且均为抖动形态：'
                '环境抖动异常偏高，请稍后再试或重启机器。'
            )
            return 1
        print('== 全绿。')
        return 0

    suites = iter_suites()
    failed: list[Path] = []
    for suite in suites:
        if not run_with_retry([*serial, str(suite)], suite.name):
            failed.append(suite)

    if failed:
        print(f'== {len(failed)}/{len(suites)} 个套件连续 {MAX_ATTEMPTS} 轮都没跑过：')
        for path in failed:
            print(f'   {path}')
        return 1

    print(f'== 全绿 ({len(suites)} 个套件)。')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        print('\n== 已中断。', file=sys.stderr)
        sys.exit(130)
