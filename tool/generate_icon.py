"""把 icon_windows.png 转成 Windows 与 Android 两套应用图标。

图标源是仓库根目录的 icon_windows.png (256 × 256，黑色圆角底 + 金色文件夹与播放键)。
Windows 的可执行文件只认 .ico；Android 需要按密度拆开的 mipmap，以及一枚
自适应图标 (背景 + 前景两层，前景只留金色图形)。换图标就替换那张 PNG，再跑一次。

用法 (无需预先安装 Pillow)：
    uv run --with pillow --no-project python tool/generate_icon.py
"""

from __future__ import annotations

import os
import sys

from PIL import Image

# ICO 内嵌的尺寸 (Windows 按显示场景自行挑选：任务栏、资源管理器、Alt+Tab 等)。
WINDOWS_SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]

# Android 自适应图标的各密度：108dp 画布 + 48dp 的旧版图标。
ANDROID_DENSITIES = {
    "mdpi": (48, 108),
    "hdpi": (72, 162),
    "xhdpi": (96, 216),
    "xxhdpi": (144, 324),
    "xxxhdpi": (192, 432),
}

# 自适应图标的前景内容要落在安全区里 (108dp 画布中央 66dp)。启动器通常只
# 展示中间 72dp，0.42 时金色图形约 45dp，在桌面图标里约占 63%，不会显得塞满。
FOREGROUND_SCALE = 0.42

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "icon_windows.png")
WINDOWS_TARGET = os.path.join(ROOT, "windows", "runner", "resources", "app_icon.ico")
ANDROID_RES = os.path.join(ROOT, "android", "app", "src", "main", "res")


def android_res(*parts: str) -> str:
    return os.path.join(ANDROID_RES, *parts)


def glyph_layer(source: Image.Image) -> Image.Image:
    """只留金色图形：黑底与透明圆角都抠掉，边缘按黄色程度保留抗锯齿。"""
    rgba = source.convert("RGBA")
    out = Image.new("RGBA", rgba.size, (0, 0, 0, 0))
    pixels = rgba.load()
    target = out.load()
    for y in range(rgba.height):
        for x in range(rgba.width):
            r, g, b, a = pixels[x, y]
            if a == 0:
                continue
            # 金色 (r 高、b 低) 与黑底 (r、g、b 都接近 0) 的区分；阈值放宽一点，
            # 让图形的抗锯齿边缘也留下来，不会出现锯齿。
            if (r + g) / 2 - b > 16:
                target[x, y] = (r, g, b, a)
    box = out.getbbox()
    if box is None:
        sys.exit("图标源里没有可用的金色图形")
    return out.crop(box)


def write_android(source: Image.Image) -> None:
    glyph = glyph_layer(source)
    for density, (legacy_size, foreground_size) in ANDROID_DENSITIES.items():
        directory = android_res(f"mipmap-{density}")
        os.makedirs(directory, exist_ok=True)

        legacy = source.resize((legacy_size, legacy_size), Image.Resampling.LANCZOS)
        legacy.save(os.path.join(directory, "ic_launcher.png"))
        # 圆形图标与普通图标同源；启动器自己做圆角裁切。
        legacy.save(os.path.join(directory, "ic_launcher_round.png"))

        canvas = Image.new("RGBA", (foreground_size, foreground_size), (0, 0, 0, 0))
        side = max(1, round(foreground_size * FOREGROUND_SCALE))
        # 不能用 thumbnail：它不会放大小图，xxxhdpi 下前景会停在源图原尺寸，
        # 各密度的占比就不一致了。这里显式按最长边缩放到 side。
        ratio = min(side / glyph.width, side / glyph.height)
        scaled = glyph.resize(
            (
                max(1, round(glyph.width * ratio)),
                max(1, round(glyph.height * ratio)),
            ),
            Image.Resampling.LANCZOS,
        )
        canvas.alpha_composite(
            scaled,
            (
                (foreground_size - scaled.width) // 2,
                (foreground_size - scaled.height) // 2,
            ),
        )
        canvas.save(os.path.join(directory, "ic_launcher_foreground.png"))


def write_android_xml() -> None:
    anydpi = android_res("mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    for name in ("ic_launcher", "ic_launcher_round"):
        # newline="\n" 钉住行尾：Windows 默认写 CRLF，重新生成一次 XML
        # 就是全文件 diff (与 generate_pinyin_table.py 同一个理由)。
        with open(
            os.path.join(anydpi, f"{name}.xml"),
            "w",
            encoding="utf-8",
            newline="\n",
        ) as handle:
            handle.write(
                '<?xml version="1.0" encoding="utf-8"?>\n'
                "<adaptive-icon xmlns:android=\"http://schemas.android.com/apk/res/android\">\n"
                '    <background android:drawable="@color/ic_launcher_background" />\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
                "</adaptive-icon>\n"
            )


def main() -> None:
    if not os.path.isfile(SOURCE):
        sys.exit(f"找不到图标源文件：{SOURCE}")

    with Image.open(SOURCE) as source:
        icon = source.convert("RGBA")
        if icon.width != icon.height:
            sys.exit(f"图标源文件必须是正方形：{SOURCE} 是 {icon.width}×{icon.height}")
        if icon.width < WINDOWS_SIZES[-1][0]:
            print(f"提示：源文件只有 {icon.width}×{icon.width}，大于它的尺寸会被跳过")
        icon.save(WINDOWS_TARGET, format="ICO", sizes=WINDOWS_SIZES)
        write_android(icon)
        write_android_xml()

    print("wrote", WINDOWS_TARGET, os.path.getsize(WINDOWS_TARGET), "bytes")
    print("wrote Android mipmaps + adaptive icon under", ANDROID_RES)


if __name__ == "__main__":
    main()
