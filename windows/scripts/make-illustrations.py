#!/usr/bin/env python3
"""Writes the show illustrations for the Windows app.

The drawings themselves are in tools/illustrations.py, which also writes them for the iOS and the Android
app. This takes the same drawings from that tool, so the three apps show the same pictures, and writes them
as C#.

    python3 windows/scripts/make-illustrations.py          rewrite the C# file
    python3 windows/scripts/make-illustrations.py check    fail if the C# file is out of date
"""

import importlib.util
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
TOOL = ROOT / "tools/illustrations.py"
OUT = ROOT / "windows/src/LightOfHuedot.Core/Generated/IllustrationData.cs"


def load_tool():
    # Reading the tool must leave nothing behind in tools/.
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("illustrations", TOOL)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def csharp_name(show_id):
    return "Draw" + "".join(part.capitalize() for part in show_id.split("-"))


def csharp_ink(tool, ink):
    kind, value, alpha = ink
    if kind == "palette":
        return f"Ink.Palette({value})" if alpha == 1 else f"Ink.Palette({value}, {tool.alpha_text(alpha)}f)"
    return f"Ink.Fixed(0x{value:06X})" if alpha == 1 else f"Ink.Fixed(0x{value:06X}, {tool.alpha_text(alpha)}f)"


def csharp_motion(tool, how):
    if how is None:
        return ""
    period, named, at = tool.motion_arguments(how)
    parts = [f"{period}f"] + [f"{name}: {text}f" for name, text in named]
    if at:
        parts += [f"px: {at[0]}f", f"py: {at[1]}f"]
    return f", Motion: Motion.{how[0].capitalize()}({', '.join(parts)})"


def text(tool):
    drawings = {show_id: draw() for show_id, draw in tool.DRAWINGS.items()}
    out = [
        "// Written by windows/scripts/make-illustrations.py from the drawings in tools/illustrations.py.",
        "// Change the drawings there, then run both again.",
        "namespace LightOfHuedot.Core;",
        "",
        "public static partial class IllustrationData",
        "{",
        "    private static Dictionary<string, IReadOnlyList<IllustrationShape>> Build() => new(StringComparer.Ordinal)",
        "    {",
    ]
    out += [f'        ["{show_id}"] = {csharp_name(show_id)}(),' for show_id in drawings]
    out.append("    };")
    for show_id, shapes in drawings.items():
        out += ["", f"    private static IReadOnlyList<IllustrationShape> {csharp_name(show_id)}() =>", "    ["]
        for path, fill_ink, stroke_ink, width, how in shapes:
            if fill_ink is not None:
                out.append(f'        new("{path}", Fill: {csharp_ink(tool, fill_ink)}{csharp_motion(tool, how)}),')
            else:
                out.append(
                    f'        new("{path}", Stroke: {csharp_ink(tool, stroke_ink)}, '
                    f"StrokeWidth: {tool.num(width)}f{csharp_motion(tool, how)}),"
                )
        out.append("    ];")
    out += ["}", ""]
    count = sum(len(shapes) for shapes in drawings.values())
    return "\n".join(out), len(drawings), count


def main():
    command = sys.argv[1] if len(sys.argv) > 1 else "write"
    wanted, drawings, shapes = text(load_tool())
    if command == "check":
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != wanted:
            raise SystemExit(
                f"{OUT.relative_to(ROOT)} is out of date: run python3 windows/scripts/make-illustrations.py"
            )
        print(f"the Windows illustrations are up to date ({drawings} drawings, {shapes} shapes)")
    elif command == "write":
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_text(wanted, encoding="utf-8")
        print(f"wrote {OUT.relative_to(ROOT)}: {drawings} drawings, {shapes} shapes")
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
