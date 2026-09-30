"""生成 Windows 应用图标 (windows/runner/resources/app_icon.ico)。

图标语义：深色底 + 一张 2:3 的金色海报，海报中间一个播放三角，
对应「海报墙 + 播放交给 mpv」这个应用本身。

用法 (无需预先安装 Pillow)：
    uv run --with pillow --no-project python tool/generate_icon.py
"""

from __future__ import annotations

import os

from PIL import Image, ImageDraw

# 在 1024 的画布上绘制，最后再降采样，边缘才够平滑。
CANVAS = 1024

BG_TOP = (30, 37, 51)
BG_BOTTOM = (10, 12, 16)
BORDER = (51, 62, 79)
GOLD_TOP = (242, 179, 43)
GOLD_BOTTOM = (214, 138, 8)
TRIANGLE = (18, 22, 28)

# ICO 需要内嵌的尺寸 (Windows 会按显示场景自行挑选)。
SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]


def vertical_gradient(size: int, top: tuple[int, int, int], bottom: tuple[int, int, int]) -> Image.Image:
    """生成竖直渐变图。"""
    image = Image.new("RGB", (size, size))
    draw = ImageDraw.Draw(image)
    for y in range(size):
        ratio = y / max(size - 1, 1)
        color = tuple(round(top[i] + (bottom[i] - top[i]) * ratio) for i in range(3))
        draw.line([(0, y), (size, y)], fill=color)
    return image


def rounded_mask(size: int, radius: int) -> Image.Image:
    """生成圆角矩形蒙版。"""
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return mask


def build() -> Image.Image:
    unit = CANVAS / 256  # 以 256 为设计基准，换算到实际画布

    def px(value: float) -> int:
        return round(value * unit)

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))

    # 1. 底板：圆角矩形 + 竖直渐变 + 一圈描边
    plate_mask = rounded_mask(CANVAS, px(52))
    plate = vertical_gradient(CANVAS, BG_TOP, BG_BOTTOM).convert("RGBA")
    canvas.paste(plate, (0, 0), plate_mask)

    outline = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    ImageDraw.Draw(outline).rounded_rectangle(
        [px(2), px(2), CANVAS - px(2) - 1, CANVAS - px(2) - 1],
        radius=px(50),
        outline=BORDER + (255,),
        width=px(3),
    )
    canvas = Image.alpha_composite(canvas, Image.composite(outline, Image.new("RGBA", canvas.size, (0, 0, 0, 0)), plate_mask))

    # 2. 海报：2:3 的金色圆角矩形，居中
    poster_width = px(104)
    poster_height = round(poster_width * 1.5)
    left = (CANVAS - poster_width) // 2
    top = (CANVAS - poster_height) // 2
    poster_mask = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(poster_mask).rounded_rectangle(
        [left, top, left + poster_width - 1, top + poster_height - 1],
        radius=px(13),
        fill=255,
    )
    poster = vertical_gradient(CANVAS, GOLD_TOP, GOLD_BOTTOM).convert("RGBA")
    canvas = Image.alpha_composite(canvas, Image.composite(poster, Image.new("RGBA", canvas.size, (0, 0, 0, 0)), poster_mask))

    # 3. 播放三角：居中略偏右，视觉重心才正
    center_x = CANVAS // 2 + px(4)
    center_y = CANVAS // 2
    half_height = px(30)
    depth = px(26)
    ImageDraw.Draw(canvas).polygon(
        [
            (center_x - depth, center_y - half_height),
            (center_x - depth, center_y + half_height),
            (center_x + depth, center_y),
        ],
        fill=TRIANGLE + (255,),
    )
    return canvas


def main() -> None:
    icon = build()
    target = os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        "windows",
        "runner",
        "resources",
        "app_icon.ico",
    )
    icon.save(target, format="ICO", sizes=SIZES)
    print("wrote", target, os.path.getsize(target), "bytes")


if __name__ == "__main__":
    main()
