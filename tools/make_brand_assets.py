"""生成音屿 | ToneIsle 科技感品牌资源（PRD §15.2）。

只依赖 Pillow。产出：
- docs/brand/toneisle_logo.svg / toneisle_logo.png：品牌矢量源与 1024px 预览；
- mipmap-*/ic_launcher.png：各密度传统启动图标（厂商会自行套用遮罩）；
- mipmap-*/ic_launcher_foreground.png + mipmap-anydpi-v26/ic_launcher.xml：Android 8+ 自适应图标；
- values/colors.xml、drawable*/launch_background.xml：启动页底色。

Flutter 内的 BrandLogoPainter 与这里使用同一几何参数，保证 App 内外视觉一致。
"""
from __future__ import annotations

import math
import os
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
BRAND_DIR = os.path.join(ROOT, "docs", "brand")

DEEP = (6, 12, 32)
NAVY = (16, 31, 76)
INDIGO = (74, 108, 255)
CYAN = (37, 230, 217)
GLOW = (122, 215, 255)
AMPLITUDES = [0.10, 0.19, 0.32, 0.46, 0.28, 0.17, 0.38, 0.24, 0.13]


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def mix(c1, c2, t):
    return tuple(int(round(lerp(c1[i], c2[i], t))) for i in range(3))


def gradient(size: int) -> Image.Image:
    """低分辨率插值出对角渐变，再放大，避免依赖 numpy。"""
    small = 160
    img = Image.new("RGB", (small, small))
    px = img.load()
    stops = [(0.0, NAVY), (0.52, INDIGO), (1.0, DEEP)]
    for y in range(small):
        for x in range(small):
            t = (x + y) / (2 * (small - 1))
            for i in range(len(stops) - 1):
                t0, c0 = stops[i]
                t1, c1 = stops[i + 1]
                if t <= t1:
                    px[x, y] = mix(c0, c1, max(0.0, (t - t0) / (t1 - t0)))
                    break
            else:
                px[x, y] = stops[-1][1]
    return img.resize((size, size), Image.BICUBIC).convert("RGBA")


def rounded_mask(size: int, radius_ratio: float = 0.24) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, size - 1, size - 1), radius=int(size * radius_ratio), fill=255
    )
    return mask


def add_glow(base: Image.Image, layer: Image.Image, blur: float, alpha: float = 1.0):
    """把图层的模糊副本叠加为霓虹光晕。"""
    halo = layer.filter(ImageFilter.GaussianBlur(blur))
    if alpha != 1.0:
        a = halo.getchannel("A").point(lambda v: int(v * alpha))
        halo.putalpha(a)
    base.alpha_composite(halo)


def round_line(draw: ImageDraw.ImageDraw, p1, p2, fill, width):
    draw.line((p1, p2), fill=fill, width=width)
    r = width / 2
    for x, y in (p1, p2):
        draw.ellipse((x - r, y - r, x + r, y + r), fill=fill)


def design_layer(size: int) -> Image.Image:
    """透明背景上的全部矢量元素（科技环 + 岛 + 声波 + 网格）。"""
    s = size
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    step = s * 0.16
    grid_w = max(1, int(s * 0.004))
    v = step
    while v < s:
        d.line((v, 0, v, s), fill=(255, 255, 255, 14), width=grid_w)
        d.line((0, v, s, v), fill=(255, 255, 255, 14), width=grid_w)
        v += step

    # 中心光晕
    glow_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow_layer)
    gd.ellipse((s * 0.20, s * 0.18, s * 0.80, s * 0.78), fill=CYAN + (70,))
    img.alpha_composite(glow_layer.filter(ImageFilter.GaussianBlur(s * 0.07)))

    cx, cy = s * 0.5, s * 0.5
    ring_w = max(1, int(s * 0.009))
    for rr in (0.355, 0.435):
        d.ellipse(
            (cx - s * rr, cy - s * rr, cx + s * rr, cy + s * rr),
            outline=GLOW + (80,), width=ring_w,
        )
    arc_w = max(2, int(s * 0.026))
    # PIL 角度以 3 点方向为 0、顺时针为正；与 CustomPainter 的弧度视觉对齐。
    d.arc(
        (cx - s * 0.355, cy - s * 0.355, cx + s * 0.355, cy + s * 0.355),
        start=217, end=283, fill=CYAN + (255,), width=arc_w,
    )
    d.arc(
        (cx - s * 0.435, cy - s * 0.435, cx + s * 0.435, cy + s * 0.435),
        start=328, end=377, fill=INDIGO + (255,), width=arc_w,
    )
    # 弧端点圆帽
    for rr, angle_deg, color in (
        (0.355, 217, CYAN), (0.355, 283, CYAN),
        (0.435, 328, INDIGO), (0.435, 377, INDIGO),
    ):
        a = math.radians(angle_deg)
        x, y = cx + s * rr * math.cos(a), cy + s * rr * math.sin(a)
        d.ellipse((x - arc_w / 2, y - arc_w / 2, x + arc_w / 2, y + arc_w / 2), fill=color + (255,))

    # 轨道节点
    node_r = max(2, s * 0.022)
    nx, ny = s * 0.79, s * 0.24
    node_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    ImageDraw.Draw(node_layer).ellipse(
        (nx - node_r, ny - node_r, nx + node_r, ny + node_r), fill=GLOW + (255,)
    )
    add_glow(img, node_layer, s * 0.02)

    # 岛的轮廓（二次贝塞尔）+ 水平线
    p0 = (s * 0.16, s * 0.72)
    p1 = (s * 0.50, s * 0.52)
    p2 = (s * 0.84, s * 0.72)
    pts = []
    for i in range(61):
        t = i / 60
        x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t ** 2 * p2[0]
        y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t ** 2 * p2[1]
        pts.append((x, y))
    hill_w = max(2, int(s * 0.022))
    d.line(pts, fill=CYAN + (235,), width=hill_w, joint="curve")
    d.ellipse((pts[0][0] - hill_w / 2, pts[0][1] - hill_w / 2,
               pts[0][0] + hill_w / 2, pts[0][1] + hill_w / 2), fill=CYAN + (235,))
    d.ellipse((pts[-1][0] - hill_w / 2, pts[-1][1] - hill_w / 2,
               pts[-1][0] + hill_w / 2, pts[-1][1] + hill_w / 2), fill=CYAN + (235,))
    round_line(d, (s * 0.22, s * 0.78), (s * 0.78, s * 0.78),
               GLOW + (120,), max(1, int(s * 0.012)))

    # 对称声波：光晕 + 渐变柱
    n = len(AMPLITUDES)
    start = s * 0.27
    step_x = s * 0.46 / (n - 1)
    center_y = s * 0.45
    bar_w = max(2, int(s * 0.032))
    wave_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    wd = ImageDraw.Draw(wave_layer)
    for i, amp in enumerate(AMPLITUDES):
        h = amp * s
        x = start + i * step_x
        wd.line((x, center_y - h / 2, x, center_y + h / 2),
                fill=CYAN + (255,), width=bar_w)
    add_glow(img, wave_layer, s * 0.03, alpha=0.65)
    # 把声波形状作为蒙版，填入平滑的竖向霓虹渐变（无分段色带）。
    shape = Image.new("L", (s, s), 0)
    sd = ImageDraw.Draw(shape)
    for i, amp in enumerate(AMPLITUDES):
        h = amp * s
        x = start + i * step_x
        round_line(sd, (x, center_y - h / 2), (x, center_y + h / 2), 255, bar_w)
    stripe = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    st = ImageDraw.Draw(stripe)
    for y in range(s):
        t = y / max(1, s - 1)
        c = mix(GLOW, CYAN, min(1.0, t * 2)) if t < 0.5 else mix(CYAN, INDIGO, (t - 0.5) * 2)
        st.line((0, y, s, y), fill=c + (255,))
    stripe.putalpha(shape)
    img.alpha_composite(stripe)
    return img


def logo_square(size: int, bleed: bool = False, design_scale: float = 1.0) -> Image.Image:
    """完整标识：渐变底 + 设计层；bleed=True 时不做圆角裁切（供厂商遮罩使用）。"""
    out = gradient(size)
    dsize = int(size * design_scale)
    layer = design_layer(dsize)
    # 内边框
    border = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    bd = ImageDraw.Draw(border)
    bw = max(1, int(size * 0.014))
    bd.rounded_rectangle((0, 0, size - 1, size - 1),
                         radius=int(size * 0.24), outline=GLOW + (120,), width=bw)
    off = (size - dsize) // 2
    out.alpha_composite(layer, (off, off))
    out.alpha_composite(border)
    if not bleed:
        out.putalpha(Image.composite(out.getchannel("A"),
                                    Image.new("L", (size, size), 0),
                                    rounded_mask(size)))
    return out


def save_icons():
    densities = {
        "mdpi": (48, 1.0), "hdpi": (72, 1.5), "xhdpi": (96, 2.0),
        "xxhdpi": (144, 3.0), "xxxhdpi": (192, 4.0),
    }
    for folder, (dp, scale) in densities.items():
        path = os.path.join(RES, "mipmap-" + folder)
        os.makedirs(path, exist_ok=True)
        # 传统图标：整幅渐变 + 内缩设计，交给厂商遮罩裁切
        legacy = logo_square(dp * 4, bleed=True, design_scale=0.86)
        legacy.resize((dp, dp), Image.LANCZOS).save(
            os.path.join(path, "ic_launcher.png"), optimize=True)
        # 自适应前景：108dp 画布，内容落在中央 66dp 安全区内
        fg_size = int(round(108 * scale * 2))
        fg = Image.new("RGBA", (fg_size, fg_size), (0, 0, 0, 0))
        mark = logo_square(int(fg_size * 0.60), bleed=False)
        fg.alpha_composite(mark, ((fg_size - mark.width) // 2, (fg_size - mark.height) // 2))
        fg.save(os.path.join(path, "ic_launcher_foreground.png"), optimize=True)

    v26 = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(v26, exist_ok=True)
    with open(os.path.join(v26, "ic_launcher.xml"), "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                '    <background android:drawable="@color/ic_launcher_background" />\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
                '</adaptive-icon>\n')
    with open(os.path.join(RES, "values", "colors.xml"), "w", encoding="utf-8") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<resources>\n'
                '    <color name="ic_launcher_background">#060C20</color>\n'
                '</resources>\n')


def save_preview():
    os.makedirs(BRAND_DIR, exist_ok=True)
    logo_square(1024, bleed=False).save(
        os.path.join(BRAND_DIR, "toneisle_logo.png"), optimize=True)


def save_svg():
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512" width="512" height="512">',
        '  <defs>',
        '    <linearGradient id="bg" x1="0" y1="0" x2="1" y2="1">',
        '      <stop offset="0" stop-color="#101F4C"/><stop offset="0.52" stop-color="#4A6CFF"/><stop offset="1" stop-color="#060C20"/>',
        '    </linearGradient>',
        '    <linearGradient id="rim" x1="0" y1="0" x2="1" y2="1">',
        '      <stop offset="0" stop-color="#7AD7FF" stop-opacity="0.55"/><stop offset="1" stop-color="#25E6D9" stop-opacity="0.12"/>',
        '    </linearGradient>',
        '    <linearGradient id="wave" x1="0" y1="0" x2="0" y2="1">',
        '      <stop offset="0" stop-color="#7AD7FF"/><stop offset="0.5" stop-color="#25E6D9"/><stop offset="1" stop-color="#4A6CFF"/>',
        '    </linearGradient>',
        '    <linearGradient id="hill" x1="0" y1="0" x2="1" y2="0">',
        '      <stop offset="0" stop-color="#4A6CFF" stop-opacity="0.2"/><stop offset="0.5" stop-color="#25E6D9"/><stop offset="1" stop-color="#4A6CFF" stop-opacity="0.2"/>',
        '    </linearGradient>',
        '    <radialGradient id="halo"><stop offset="0" stop-color="#25E6D9" stop-opacity="0.3"/><stop offset="1" stop-color="#25E6D9" stop-opacity="0"/></radialGradient>',
        '    <clipPath id="clip"><rect width="512" height="512" rx="123"/></clipPath>',
        '  </defs>',
        '  <g clip-path="url(#clip)">',
        '    <rect width="512" height="512" fill="url(#bg)"/>',
    ]
    for i in range(1, 7):
        v = round(i * 81.92, 2)
        lines.append(f'    <path d="M{v} 0V512M0 {v}H512" stroke="#FFFFFF" stroke-opacity="0.055" stroke-width="2"/>')
    lines += [
        '    <circle cx="256" cy="256" r="190" fill="url(#halo)"/>',
        '    <circle cx="256" cy="256" r="182" fill="none" stroke="#7AD7FF" stroke-opacity="0.3" stroke-width="5"/>',
        '    <circle cx="256" cy="256" r="223" fill="none" stroke="#7AD7FF" stroke-opacity="0.3" stroke-width="5"/>',
        '    <path d="M 111 196 A 182 182 0 0 1 194 110" fill="none" stroke="#25E6D9" stroke-width="13" stroke-linecap="round"/>',
        '    <path d="M 440 344 A 223 223 0 0 1 375 452" fill="none" stroke="#4A6CFF" stroke-width="13" stroke-linecap="round"/>',
        '    <circle cx="404" cy="123" r="11" fill="#7AD7FF"/>',
        '    <path d="M82 369 Q256 266 430 369" fill="none" stroke="url(#hill)" stroke-width="11" stroke-linecap="round"/>',
        '    <path d="M113 399H399" stroke="#7AD7FF" stroke-opacity="0.45" stroke-width="6" stroke-linecap="round"/>',
    ]
    n = len(AMPLITUDES)
    start, step, center, bar_w = 0.27 * 512, 0.46 * 512 / (n - 1), 0.45 * 512, 16
    for i, amp in enumerate(AMPLITUDES):
        h = amp * 512
        x = start + i * step
        lines.append(f'    <path d="M{x:.1f} {center - h / 2:.1f}V{center + h / 2:.1f}" '
                     f'stroke="url(#wave)" stroke-width="{bar_w}" stroke-linecap="round"/>')
    lines += [
        '  </g>',
        '  <rect x="3" y="3" width="506" height="506" rx="121" fill="none" stroke="url(#rim)" stroke-width="7"/>',
        '</svg>',
    ]
    os.makedirs(BRAND_DIR, exist_ok=True)
    with open(os.path.join(BRAND_DIR, "toneisle_logo.svg"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    save_preview()
    save_svg()
    save_icons()
    print("brand assets generated")
