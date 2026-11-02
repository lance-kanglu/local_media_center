#!/usr/bin/env bash
# 编译脚本：flutter build apk --release --split-per-abi，并按 ABI 打开产物目录。
#
# 与 utils/build-droid.cmd 做的事一致 (那个给 cmd / 双击用，这个给 Git Bash、
# WSL、Linux / macOS 的终端用)。跑完即退、不等待按键。
#
# 用法 (在任意目录)：
#   bash utils/build-droid.sh

set -euo pipefail

ScriptDir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
cd "$ScriptDir/.."

if [[ ! -f pubspec.yaml ]]; then
  echo "当前目录不像是一个 Flutter 项目 (找不到 pubspec.yaml)：$(pwd)" >&2
  exit 1
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo '没有找到 flutter 这个外部程序 (请安装 Flutter SDK 或把它的 bin 目录加进 PATH)！' >&2
  exit 1
fi

# 路径展示用：Git Bash / WSL 下换成 Windows 路径，别的平台原样打印。
display_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$1"
  elif command -v wslpath >/dev/null 2>&1; then
    wslpath -w "$1"
  else
    printf '%s\n' "$1"
  fi
}

# 与 build-droid.cmd 的 START 对应：编译完打开产物目录。打不开不算失败
# (脚本的结论只由编译决定)。
open_dir() {
  if command -v explorer.exe >/dev/null 2>&1; then
    explorer.exe "$(display_path "$1")" >/dev/null 2>&1 || true
  elif command -v open >/dev/null 2>&1; then
    open "$1" >/dev/null 2>&1 || true
  elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$1" >/dev/null 2>&1 || true
  else
    echo "产物目录：$1"
  fi
}

echo '正在编译 (flutter build apk --release --split-per-abi) . . .'
if flutter build apk --release --split-per-abi; then
  :
else
  Status=$?
  echo "编译失败！flutter 的退出码为 $Status" >&2
  exit "$Status"
fi

OutputDir='build/app/outputs/flutter-apk'
if [[ ! -d "$OutputDir" ]]; then
  echo "编译成功，但找不到产物目录：$OutputDir" >&2
  exit 1
fi

echo ''
echo "编译完成！产物在：$(display_path "$(pwd)/$OutputDir")"
# 只列这次 --split-per-abi 的三个产物：同目录里可能还躺着以前的 app-debug.apk /
# app-release.apk，一并列出来会让人以为那也是这次编的。
for Apk in "$OutputDir"/app-*-release.apk; do
  [[ -e "$Apk" ]] || continue
  echo "  $(basename "$Apk")"
done

open_dir "$(pwd)/$OutputDir"
exit 0
