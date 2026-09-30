"""把 icon_windows.png 转成 Windows 应用图标 (windows/runner/resources/app_icon.ico)。

图标源是仓库根目录的 icon_windows.png (256 × 256，深色圆角底 + 金色文件夹与播放键)，
Windows 的可执行文件只认 .ico，所以这里负责把它降采样成一组内嵌尺寸。
换图标就替换那张 PNG，再跑一次本脚本。

用法 (无需预先安装 Pillow)：
    uv run --with pillow --no-project python tool/generate_icon.py
"""

from __future__ import annotations

import os
import sys

from PIL import Image

# ICO 内嵌的尺寸 (Windows 按显示场景自行挑选：任务栏、资源管理器、Alt+Tab 等)。
SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "icon_windows.png")
TARGET = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")


def main() -> None:
    if not os.path.isfile(SOURCE):
        sys.exit(f"找不到图标源文件：{SOURCE}")

    with Image.open(SOURCE) as source:
        icon = source.convert("RGBA")
        if icon.width != icon.height:
            sys.exit(f"图标源文件必须是正方形：{SOURCE} 是 {icon.width}×{icon.height}")
        if icon.width < SIZES[-1][0]:
            print(f"提示：源文件只有 {icon.width}×{icon.width}，大于它的尺寸会被跳过")
        # Pillow 生成 ICO 时按 LANCZOS 把源图缩到各内嵌尺寸，并保留透明通道。
        icon.save(TARGET, format="ICO", sizes=SIZES)

    print("wrote", TARGET, os.path.getsize(TARGET), "bytes")


if __name__ == "__main__":
    main()
