#!/usr/bin/env python3
"""真机 UI 自动化小工具（基于 uiautomator dump + adb input）。

用法:
  python tools/ui.py nodes [device_id]              # 列出语义节点与中心坐标
  python tools/ui.py tapdesc <关键字> [device_id]   # 按 content-desc/text 匹配并点击
  python tools/ui.py tap <x> <y> [device_id]
  python tools/ui.py swipe <x1> <y1> <x2> <y2> [ms] [device_id]
  python tools/ui.py key <keycode> [device_id]
  python tools/ui.py shot <本地保存路径> [device_id] # 截图
Flutter 的文本在 content-desc 里，scripts 需同时匹配 text 与 content-desc。
"""
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

UI_PATH = "/data/local/tmp/toneisle_ui.xml"


def adb(dev, *args):
    cmd = ["adb"]
    if dev:
        cmd += ["-s", dev]
    cmd += list(args)
    env = dict(os.environ, MSYS2_ARG_CONV_EXCL="*")
    return subprocess.run(cmd, capture_output=True, text=True, env=env, errors="replace")


def pick_device(args, offset):
    # 设备 ID 形态独特（adb-xxx / emulator-5554 / 无线调试的 ._adb-tls-connect._tcp），
    # 直接扫描所有参数，避免多设备时误取列表第一台（真机 15:33 复现）。
    for arg in args:
        if "._adb-tls-connect._tcp" in arg or arg.startswith("emulator-") or \
                re.match(r"^[A-Za-z0-9]{10,}$", arg):
            return arg
    out = adb("", "devices").stdout
    devices = [line.split()[0] for line in out.splitlines()[1:]
               if len(line.split()) >= 2 and line.split()[1] == "device"]
    if len(devices) > 1:
        print(f"[warn] 检测到 {len(devices)} 台设备，默认使用 {devices[0]}；"
              f"请显式传入设备 ID", file=sys.stderr)
    return devices[0] if devices else ""


def dump(dev):
    res = adb(dev, "shell", "uiautomator", "dump", UI_PATH)
    if "dumped to" not in res.stdout:
        print("dump failed:", res.stdout, res.stderr)
        sys.exit(1)
    xml = adb(dev, "shell", "cat", UI_PATH).stdout
    return ET.fromstring(xml)


def nodes(root):
    out = []
    for node in root.iter("node"):
        a = node.attrib
        desc = a.get("content-desc", "").strip()
        text = a.get("text", "").strip()
        label = desc or text
        bounds = a.get("bounds", "")
        m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", bounds)
        if not m:
            continue
        x1, y1, x2, y2 = map(int, m.groups())
        out.append({
            "label": label.replace("&#10;", " / "),
            "cx": (x1 + x2) // 2, "cy": (y1 + y2) // 2,
            "bounds": bounds,
            "clickable": a.get("clickable") == "true",
            "cls": a.get("class", "").split(".")[-1],
        })
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    op = sys.argv[1]
    args = sys.argv[2:]
    dev = pick_device(args, 1 if op in ("nodes", "shot", "key") else 2)
    if op == "tap":
        dev = pick_device(args, 2)
    root = dump(dev)

    if op == "nodes":
        for i, n in enumerate(nodes(root)):
            if n["label"] or n["clickable"]:
                print(f'{i:02d} ({n["cx"]:4d},{n["cy"]:4d}) {n["bounds"]:24s} '
                      f'{"C" if n["clickable"] else "-"} {n["cls"]:16s} {n["label"][:90]}')
    elif op == "tapdesc":
        key = args[0]
        for n in nodes(root):
            if key in n["label"]:
                print(f'tap "{n["label"][:60]}" @ ({n["cx"]},{n["cy"]})')
                print(adb(dev, "shell", "input", "tap", str(n["cx"]), str(n["cy"])).stdout.strip())
                return 0
        print(f"no node matching: {key}")
        return 2
    elif op == "tap":
        print(adb(dev, "shell", "input", "tap", args[0], args[1]).stdout.strip())
    elif op == "swipe":
        ms = args[4] if len(args) > 4 and args[4].isdigit() else "400"
        print(adb(dev, "shell", "input", "swipe", args[0], args[1], args[2], args[3], ms).stdout.strip())
    elif op == "key":
        print(adb(dev, "shell", "input", "keyevent", args[0]).stdout.strip())
    elif op == "shot":
        path = args[0]
        adb(dev, "shell", "screencap", "-p", UI_PATH.replace(".xml", ".png"))
        print(adb(dev, "pull", UI_PATH.replace(".xml", ".png"), path).stdout.strip())
    return 0


if __name__ == "__main__":
    sys.exit(main())
