#!/usr/bin/env python3
"""检查 App 界面文案的本地化覆盖。

源码里的中文字面量就是本地化 key（zh-Hans 直接显示 key），英文译文放在
Support/en.lproj/Localizable.strings。用编译器的 -emit-localized-strings 提取
真正会被本地化的 key，再检查两件事：
1. 每个含中文的 key 都有英文译文；
2. App 目标里的中文字面量都被提取到了（没提取到说明它是普通 String，会原样显示）。
行尾带 `l10n-ignore` 的行跳过第 2 项。
"""
import glob
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# stewardd 里只有发给 App 的固定提示用了 String(localized:)，命令行报错不提取
MODULES = ("Sources/MacStewardApp/", "Sources/FanCore/", "Sources/stewardd/", "Sources/FinderKit/", "Sources/FinderTools/",
           "Sources/MacStewardFinder/")
STRICT = "Sources/MacStewardApp/"
HAN = re.compile(r"[一-鿿]")
LITERAL = re.compile(r'"(?:[^"\\]|\\.)*"')


def extract(out_dir):
    subprocess.run(
        ["swift", "build", "-Xswiftc", "-emit-localized-strings",
         "-Xswiftc", "-emit-localized-strings-path", "-Xswiftc", out_dir],
        cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
    keys, lines = set(), set()
    for f in glob.glob(os.path.join(out_dir, "*.stringsdata")):
        data = json.load(open(f, encoding="utf-8"))
        src = os.path.relpath(data["source"], ROOT)
        if not src.startswith(MODULES):
            continue
        for entries in data["tables"].values():
            for e in entries:
                keys.add(e["key"])
                lines.add((src, e["location"]["startingLine"]))
    return keys, lines


def load_strings(path):
    out = subprocess.run(["plutil", "-convert", "json", "-o", "-", path],
                         check=True, capture_output=True)
    return json.loads(out.stdout)


def main():
    with tempfile.TemporaryDirectory() as tmp:
        keys, lines = extract(tmp)
    en = load_strings(os.path.join(ROOT, "Support/en.lproj/Localizable.strings"))
    problems = []

    for k in sorted(keys):
        if HAN.search(k) and k not in en:
            problems.append(f"缺少英文译文: {k!r}")

    for path in sorted(glob.glob(os.path.join(ROOT, STRICT, "**", "*.swift"), recursive=True)):
        rel = os.path.relpath(path, ROOT)
        for no, line in enumerate(open(path, encoding="utf-8"), 1):
            code = line.split("//")[0] if not line.lstrip().startswith("//") else ""
            if "l10n-ignore" in line or not any(HAN.search(s) for s in LITERAL.findall(code)):
                continue
            if (rel, no) not in lines:
                problems.append(f"未本地化的字面量: {rel}:{no}: {line.strip()}")

    unused = sorted(k for k in en if k not in keys)
    for p in problems:
        print(p)
    if unused:
        print(f"（提示）{len(unused)} 条译文没有被代码直接引用，可能是后台服务文案: " + ", ".join(map(repr, unused[:8])))
    print(f"{len(keys)} 个 key，{len(problems)} 个问题")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
