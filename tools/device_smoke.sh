#!/usr/bin/env bash
# 音屿 ToneIsle 真机冒烟测试：安装 -> 启动 -> 抓 UI 层级与 logcat -> 判定结果。
# 用法: bash tools/device_smoke.sh [device_id] [apk_path]
# 依赖: adb 已连接设备（小米需开启「USB 调试（安全设置）」才允许 adb install / input 注入）。
set -uo pipefail
export MSYS2_ARG_CONV_EXCL='*'   # 禁止 Git Bash 把 /data/... 转成本机路径

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# adb.exe 是 Windows 程序，需要混合风格路径（F:/...），否则在 Git Bash 下找不到文件。
WIN_APK="$(cygpath -m "$ROOT/build/app/outputs/flutter-apk/app-debug.apk" 2>/dev/null || echo "$ROOT/build/app/outputs/flutter-apk/app-debug.apk")"
APK="${2:-$WIN_APK}"
DEV="${1:-}"
PKG="com.toneisle.toneisle"
UI="/data/local/tmp/toneisle_smoke_ui.xml"

if [ -z "$DEV" ]; then
  DEV="$(adb devices | awk 'NR==2 && $2=="device" {print $1}')"
fi
if [ -z "$DEV" ]; then
  echo "[FAIL] 没有已连接的 adb 设备"
  exit 2
fi
if [ ! -f "$APK" ]; then
  echo "[FAIL] APK 不存在: $APK"
  exit 2
fi

echo "=== 设备: $DEV ==="
for p in ro.product.model ro.build.version.release ro.product.cpu.abi; do
  echo -n "  $p: "; adb -s "$DEV" shell getprop "$p"
done

echo "=== 安装 ==="
INSTALL="$(adb -s "$DEV" install -r -t "$APK" 2>&1 | tail -4)"
echo "$INSTALL"
if echo "$INSTALL" | grep -q "INSTALL_FAILED_USER_RESTRICTED"; then
  echo "[FAIL] 小米/HyperOS 拦截了 USB 安装：设置 → 更多设置 → 开发者选项 → 开启「USB 调试（安全设置）」"
  exit 3
fi
if ! echo "$INSTALL" | grep -q "Success"; then
  echo "[FAIL] 安装未成功"
  exit 3
fi

echo "=== 启动 ==="
adb -s "$DEV" logcat -c
adb -s "$DEV" shell am start -n "$PKG/.MainActivity" 2>&1 | tail -3
sleep 6

echo "=== 首页 UI 文本 ==="
adb -s "$DEV" shell uiautomator dump "$UI" >/dev/null 2>&1
# Flutter 语义节点写入 content-desc 而非 text，两者都要抓。
TEXT="$(adb -s "$DEV" shell cat "$UI" 2>/dev/null | grep -o -E 'text="[^"]*"|content-desc="[^"]*"' | sed -E 's/^(text|content-desc)="//;s/"$//' | grep -v '^$' | head -60)"
echo "$TEXT"

echo "=== 关键日志 ==="
LOG="$(adb -s "$DEV" logcat -d -v brief 2>/dev/null | grep -Ei "FATAL EXCEPTION|AndroidRuntime|flutter|toneisle|FFmpegKit|E_URI|E_PROBE|E_DECODE" | tail -60)"
echo "${LOG:-(无匹配日志)}"

echo "=== 判定 ==="
FATAL="$(echo "$LOG" | grep -Ei "FATAL EXCEPTION|Force finishing activity|Process .* has died" | head -5)"
if [ -n "$FATAL" ]; then
  echo "[FAIL] 启动阶段检测到崩溃："
  echo "$FATAL"
  exit 1
fi
if echo "$TEXT" | grep -qE "音屿|导入音频|最近工程"; then
  echo "[PASS] 应用启动成功，首页已渲染，无致命异常"
  exit 0
fi
echo "[WARN] 首页文本未命中预期关键字，需人工看 UI dump / 截图"
exit 4
