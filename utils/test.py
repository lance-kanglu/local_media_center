#!/usr/bin/env python3
"""单元 / widget 测试的包装脚本 (原 `utils/test.ps1` 的 Python 版)。

**先看这条**：日常改动用 `flutter test test/xxx_test.dart` 只跑**受影响的套件**，
别一上来就跑全量。本机 `flutter test` 有相当高的运行器抖动概率 —— flutter_tester.exe
会随机 access violation (退出码 -1073741819，上游 flutter/flutter#92428)，现象是失败
一律 `did not complete`、日志里没有 Expected: / Actual:、挂点每轮漂移、事后残留
flutter_tester 进程，偶发加载阶段的 `Connection closed before test suite loaded`
与 exit 79 (No tests were found)。这与项目代码无关，重跑即可。

**打印出「挂点每轮漂移，形态与环境抖动一致」就是判完了，不要再跑一轮** —— 全量跑时
几乎每轮都有套件连挂三轮，而且每轮换一个套件 (实测一个批次里 detail_cover_flow →
settings_naming → resume → settings_screen 轮着来，每个单独跑都全绿)；再跑一轮只是
再掷一次骰子。要确认就把那一个套件单独跑一次 (本脚本接单套件参数)，能过即放过。

本脚本把上述判别依据自动化：跑之前先清掉残留的 flutter_tester；失败时若输出符合
抖动特征 (含特征串、且没有真正的断言差异)，自动重跑；重跑耗尽仍然失败才判真回归。
任何一轮全绿即返回 0。

判别有一条容易搞反的边界：**硬约束违规 (widget 测试里有不被等待的真实异步文件 I/O)
的症状与运行器抖动完全相同** —— 都是 `did not complete`、日志无报错。两者的区别在
挂点：抖动每轮漂移，真实悬挂每轮都停在同一条用例上。重试耗尽时脚本会比对各轮挂点，
固定就改口提示真实悬挂，别让人按环境问题放过真回归。

另有超时看门狗：`flutter test` 自己没有 per-test 超时，套件真死锁时会永远等下去，
单轮超过 `ATTEMPT_TIMEOUT_SECONDS` 就杀掉进程树重来。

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
import threading
from pathlib import Path

# 连续重跑上限：按本机实测，抖动轮次的失败用例数与挂点每轮都不同，两三次内基本必绿。
MAX_ATTEMPTS = 3

# 单轮 flutter test 的看门狗秒数。最大的套件实测远低于 2 分钟，5 分钟足够宽松 ——
# 它防的是「真死锁让脚本永远等下去」，不是精确的性能预算。
ATTEMPT_TIMEOUT_SECONDS = 300

# 运行器层面失败的标志串；出现其中之一才考虑判为抖动。
FLAKE_PATTERNS = (
    'did not complete',
    'Connection closed before test suite loaded',
    'No tests were found',
)

# 输出行里「挂在某条用例上」的标记，前面那半截就是用例名。
HANG_MARKER = ' - did not complete'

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


def kill_process_tree(process: subprocess.Popen) -> None:
    """杀掉整个进程树 (flutter.bat → dart → flutter_tester) 并回收。

    超时的那一轮里子进程已经没人管了，只杀父进程会把 flutter_tester 留成孤儿，
    拖着测试的窗口与句柄不放。
    """
    if sys.platform == 'win32':
        subprocess.run(
            ['taskkill', '/F', '/T', '/PID', str(process.pid)],
            capture_output=True,
            check=False,
        )
    try:
        process.kill()
        process.wait()
    except OSError:
        pass


def run_flutter_test(arguments: list[str]) -> tuple[int | None, str, bool]:
    """跑一轮 `flutter test`，输出边收边打，返回 (退出码, 合并后的文本, 是否超时)。

    子进程的输出按 UTF-8 解 (flutter test 自己写的就是 UTF-8；旧脚本用 PowerShell
    接管这条管道时，反被控制台代码页重新编码成 GBK)。解不开的字节换成替换字符，
    不让一个坏字节吞掉整轮日志。

    读输出放在后台线程，主线程给 `wait` 上超时：真死锁时 `flutter test` 既不结束
    也不再写输出，光靠读管道会永远等下去。超时后杀进程树，退出码置 None。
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

    def reader() -> None:
        # 实时回显 (父进程常常就是拿这行日志判断卡在哪一步)。
        for line in process.stdout:
            print(line, end='', flush=True)
            collected.append(line)

    thread = threading.Thread(target=reader, daemon=True)
    thread.start()
    try:
        exit_code: int | None = process.wait(timeout=ATTEMPT_TIMEOUT_SECONDS)
        timed_out = False
    except subprocess.TimeoutExpired:
        kill_process_tree(process)
        exit_code, timed_out = None, True
    except BaseException:
        kill_process_tree(process)
        raise
    # 管道里可能还有没读完的行；线程是 daemon，读不出来也不会拖住退出。
    thread.join(timeout=30)
    return exit_code, ''.join(collected), timed_out


def looks_like_runner_flake(exit_code: int | None, output: str) -> bool:
    """区分「上游运行器抖动」与「真回归」。

    判据 (见 AGENTS.md「测试稳定性」)：失败输出里带抖动特征串，且**没有**断言差异。
    有 `Expected:` / `Actual:` 一律当真回归，重跑没有意义。
    """
    if exit_code in (None, 0):
        return False
    if 'Expected:' in output or 'Actual:' in output:
        return False
    return any(pattern in output for pattern in FLAKE_PATTERNS)


def hang_points(output: str) -> list[str]:
    """抠出这一轮「挂在哪几条用例上」，按出现顺序去重。

    认的是逐条结果行 `耗时 +N: 用例名 - did not complete`；末尾 `Failing tests:`
    清单里的同名条目用的是括号写法，不会被重复收进来。
    """
    points: list[str] = []
    for line in output.splitlines():
        if HANG_MARKER not in line:
            continue
        name = line.split(HANG_MARKER, 1)[0].split(': ', 1)[-1].strip()
        if name and name not in points:
            points.append(name)
    return points


def fixed_hang_point(per_attempt: list[list[str]]) -> str | None:
    """各轮挂点都完整且首轮挂点完全相同时，返回那条用例名。

    这是「环境抖动」与「真实悬挂」的分水岭：抖动的挂点每轮漂移，硬约束违规
    (不被等待的真实异步文件 I/O) 每轮都停在同一条上。
    """
    firsts = [points[0] for points in per_attempt if points]
    if len(firsts) == len(per_attempt) and len(firsts) >= 2 and len(set(firsts)) == 1:
        return firsts[0]
    return None


def report_exhausted(per_attempt: list[list[str]]) -> None:
    """重试耗尽后的收尾判词：挂点漂移按抖动报，挂点固定改口提示真实悬挂。"""
    fixed = fixed_hang_point(per_attempt)
    if fixed is not None:
        print(f'== 挂点每轮都固定在「{fixed}」：优先怀疑真实悬挂 —— widget 测试里')
        print('   有不被等待的真实异步文件 I/O (跑挂了且日志无报错)，不是环境抖动。')
    else:
        print('== 挂点每轮漂移，形态与环境抖动一致 (上游 flutter_tester bug，与项目代码无关)。')
        print('   到此为止，不要再跑一轮 —— 换来的只是再掷一次骰子；要确认就把上面那个')
        print('   套件单独跑一次 (python utils/test.py test/xxx_test.dart)，能过即放过。')


def run_with_retry(arguments: list[str], label: str) -> bool:
    """同一个目标最多跑 MAX_ATTEMPTS 轮，只在「抖动形态」或超时时重跑。"""
    per_attempt: list[list[str]] = []
    for attempt in range(1, MAX_ATTEMPTS + 1):
        clear_stale_tester()
        print(f'== flutter test (第 {attempt}/{MAX_ATTEMPTS} 次) {label}', flush=True)

        exit_code, output, timed_out = run_flutter_test(arguments)
        if timed_out:
            per_attempt.append(hang_points(output))
            print(
                f'== 超过 {ATTEMPT_TIMEOUT_SECONDS} 秒没跑完，杀掉进程树 (死锁看门狗)。'
            )
            continue
        if exit_code == 0:
            return True
        if not looks_like_runner_flake(exit_code, output):
            print('== 失败具备真实回归特征 (有断言差异或无抖动特征串)，不再重跑。')
            return False
        per_attempt.append(hang_points(output))
        if attempt < MAX_ATTEMPTS:
            print('== 失败形态为运行器抖动 (did not complete / 连接中断，无断言差异)，重跑。')
    report_exhausted(per_attempt)
    return False


def iter_suites() -> list[Path]:
    """test/ 下的全部套件，按文件名排序 (与旧脚本的 Sort-Object Name 一致)。"""
    return sorted((ROOT / 'test').glob('*_test.dart'), key=lambda path: path.name)


def main(argv: list[str]) -> int:
    force_utf8_stdio()

    # 串行跑套件：`flutter test` 不会读项目里的配置文件来串行 (曾经放着
    # `dart_test.yaml` 的 concurrency，它根本不看，那个文件已删)，不显式传参时它会
    # 并行编译多个套件 —— 而那正是运行器崩溃的主要触发条件 (实测同一个套件：并行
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
