#!/usr/bin/env python3
"""生成 Android 端中文排序用的拼音表。

Windows 上中文排序走 `CompareStringEx` (zh-CN)，Android 上没有对应的系统
collator 可用，于是把「汉字 → 拼音音节序号」烘成一张表，运行时按音节比较，
得到与 Windows 一致的拼音序。

表覆盖基础汉字区 U+4E00 ~ U+9FFF，每个码点两个字节 (小端，1 起，0 表示没有
读音)，整表 base64 后写进 `lib/utils/pinyin_table.dart`。读音取自 pypinyin，
多音字取它给的默认读音 (与 Windows collation 的「按字取默认读音」同一档精度)。

用法：

    uv run --with pypinyin --no-project python tool/generate_pinyin_table.py
"""

from __future__ import annotations

import base64
import struct
from pathlib import Path

from pypinyin import Style, pinyin

FIRST_HAN = 0x4E00
LAST_HAN = 0xA000  # 不含
OUTPUT = Path(__file__).resolve().parent.parent / "lib" / "utils" / "pinyin_table.dart"
LINE_WIDTH = 100


def build_table() -> tuple[bytes, list[str]]:
    """返回 (每个码点两字节的序号表, 按字母序排好的音节表)。"""
    readings: dict[int, str] = {}
    syllables: set[str] = set()
    for code in range(FIRST_HAN, LAST_HAN):
        result = pinyin(chr(code), style=Style.NORMAL, heteronym=False, errors="ignore")
        if not result or not result[0]:
            continue
        syllable = result[0][0]
        if not syllable:
            continue
        readings[code] = syllable
        syllables.add(syllable)

    ordered = sorted(syllables)
    rank = {syllable: index + 1 for index, syllable in enumerate(ordered)}

    data = bytearray()
    for code in range(FIRST_HAN, LAST_HAN):
        data += struct.pack("<H", rank.get(readings.get(code, ""), 0))
    return bytes(data), ordered


def render(data: bytes, syllables: list[str]) -> str:
    encoded = base64.b64encode(data).decode("ascii")
    chunks = [encoded[i : i + LINE_WIDTH] for i in range(0, len(encoded), LINE_WIDTH)]
    lines = [
        "// 由 tool/generate_pinyin_table.py 生成，请勿手改。",
        "//",
        "// 汉字 → 拼音音节序号 (1 起，0 表示没有读音)。基础汉字区 U+4E00 ~ U+9FFF",
        "// 每个码点两个字节 (小端)。生成命令：",
        "//   uv run --with pypinyin --no-project python tool/generate_pinyin_table.py",
        "",
        "const String pinyinTableBase64 =",
    ]
    for index, chunk in enumerate(chunks):
        suffix = ";" if index == len(chunks) - 1 else ""
        lines.append(f"    '{chunk}'{suffix}")
    lines.extend(
        [
            "",
            "/// 音节表 (按字母序)；表里的序号 1 对应第一条。",
            "const List<String> pinyinSyllables = <String>[",
        ]
    )
    for index, syllable in enumerate(syllables):
        comma = "," if index < len(syllables) - 1 else ""
        lines.append(f"  '{syllable}'{comma}")
    lines.append("];")
    lines.append("")
    return "\n".join(lines)


def main() -> None:
    data, syllables = build_table()
    # newline="\n" 是硬要求：Windows 上默认按 os.linesep 写 CRLF，
    # 重新生成一次就会把整份表变成「每一行都改了」的 diff。
    with OUTPUT.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(render(data, syllables))
    print(f"写好 {OUTPUT}：{len(data) // 2} 个码点、{len(syllables)} 个音节")


if __name__ == "__main__":
    main()
