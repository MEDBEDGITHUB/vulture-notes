"""Regenerate the fountain pen nib mark and native derivatives using Python stdlib.

Run from any directory: python tools/generate_identity.py
Artwork is pure vector geometry, so generation needs no fonts or imaging dependencies.
"""
from functools import lru_cache
import hashlib
import json
import math
from pathlib import Path
import re
import struct
import xml.etree.ElementTree as ET
import zlib

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'app'
BACKGROUND = (24, 25, 26, 255)
SLIT_HALF = 1.7
HOLE_CX, HOLE_CY, HOLE_R = 50.0, 49.5, 5.8
HOLE_DY = math.sqrt(HOLE_R ** 2 - SLIT_HALF ** 2)
COLLAR_X0, COLLAR_X1, COLLAR_Y0, COLLAR_Y1, COLLAR_R = 33.0, 67.0, 77.5, 86.0, 2.2
ROOTS = ('images', 'web', 'web_nightly', 'android/app/src',
         'ios/Runner/Assets.xcassets', 'macos/Runner/Assets.xcassets',
         'windows/runner/resources', 'linux')


def _quad(p0, p1, p2, steps=24):
    pts = []
    for i in range(1, steps + 1):
        t = i / steps
        mt = 1.0 - t
        pts.append((mt * mt * p0[0] + 2 * mt * t * p1[0] + t * t * p2[0],
                    mt * mt * p0[1] + 2 * mt * t * p1[1] + t * t * p2[1]))
    return pts


def _arc(cx, cy, r, a0, a1, steps=32):
    return [(cx + r * math.cos(a0 + (a1 - a0) * i / steps),
             cy + r * math.sin(a0 + (a1 - a0) * i / steps)) for i in range(steps + 1)]


def _build_polygons():
    a_right = math.atan2(-HOLE_DY, SLIT_HALF)
    a_left = math.atan2(-HOLE_DY, -SLIT_HALF)
    if a_left <= a_right:
        a_left += 2 * math.pi
    nib = [(50.0 - SLIT_HALF, 13.5)]
    nib += _quad((50.0 - SLIT_HALF, 13.5), (34.5, 29.0), (26.0, 48.0), 24)
    nib += [(35.0, 72.5), (65.0, 72.5), (74.0, 48.0)]
    nib += _quad((74.0, 48.0), (65.5, 29.0), (50.0 + SLIT_HALF, 13.5), 24)
    nib += _arc(HOLE_CX, HOLE_CY, HOLE_R, a_right, a_left, 32)
    collar = []
    collar += _arc(COLLAR_X1 - COLLAR_R, COLLAR_Y0 + COLLAR_R, COLLAR_R, -math.pi / 2, 0, 8)
    collar += _arc(COLLAR_X1 - COLLAR_R, COLLAR_Y1 - COLLAR_R, COLLAR_R, 0, math.pi / 2, 8)
    collar += _arc(COLLAR_X0 + COLLAR_R, COLLAR_Y1 - COLLAR_R, COLLAR_R, math.pi / 2, math.pi, 8)
    collar += _arc(COLLAR_X0 + COLLAR_R, COLLAR_Y0 + COLLAR_R, COLLAR_R, math.pi, 3 * math.pi / 2, 8)
    return (tuple(nib), tuple(collar))


POLYGONS = _build_polygons()


def nib_path_data(width, height, scale_factor=1.0):
    """Build crisp SVG / Android VectorDrawable pathData for the fountain pen nib."""
    size = min(width, height) * scale_factor
    ox, oy = (width - size) / 2.0, (height - size) / 2.0

    def fx(x):
        return f'{ox + x * size / 100.0:.3f}'.rstrip('0').rstrip('.')

    def fy(y):
        return f'{oy + y * size / 100.0:.3f}'.rstrip('0').rstrip('.')

    def fr(r):
        return f'{r * size / 100.0:.3f}'.rstrip('0').rstrip('.')

    def pt(x, y):
        return f'{fx(x)},{fy(y)}'

    hole_top_y = HOLE_CY - HOLE_DY
    r_hole = fr(HOLE_R)
    r_col = fr(COLLAR_R)
    nib_d = (
        f'M{pt(50.0 - SLIT_HALF, 13.5)}'
        f'Q{pt(34.5, 29.0)} {pt(26.0, 48.0)}'
        f'L{pt(35.0, 72.5)}H{fx(65.0)}L{pt(74.0, 48.0)}'
        f'Q{pt(65.5, 29.0)} {pt(50.0 + SLIT_HALF, 13.5)}'
        f'V{fy(hole_top_y)}'
        f'A{r_hole},{r_hole} 0 1,1 {pt(50.0 - SLIT_HALF, hole_top_y)}'
        f'Z'
    )
    collar_d = (
        f'M{pt(COLLAR_X0 + COLLAR_R, COLLAR_Y0)}'
        f'H{fx(COLLAR_X1 - COLLAR_R)}'
        f'A{r_col},{r_col} 0 0,1 {pt(COLLAR_X1, COLLAR_Y0 + COLLAR_R)}'
        f'V{fy(COLLAR_Y1 - COLLAR_R)}'
        f'A{r_col},{r_col} 0 0,1 {pt(COLLAR_X1 - COLLAR_R, COLLAR_Y1)}'
        f'H{fx(COLLAR_X0 + COLLAR_R)}'
        f'A{r_col},{r_col} 0 0,1 {pt(COLLAR_X0, COLLAR_Y1 - COLLAR_R)}'
        f'V{fy(COLLAR_Y0 + COLLAR_R)}'
        f'A{r_col},{r_col} 0 0,1 {pt(COLLAR_X0 + COLLAR_R, COLLAR_Y0)}'
        f'Z'
    )
    return nib_d + collar_d


def dimensions(data):
    if data.startswith(b'\x89PNG'):
        return struct.unpack('>II', data[16:24])
    if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        kind = data[12:16]
        if kind == b'VP8X':
            return (int.from_bytes(data[24:27], 'little') + 1,
                    int.from_bytes(data[27:30], 'little') + 1)
        if kind == b'VP8L':
            bits = int.from_bytes(data[21:25], 'little')
            return (bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1
        if kind == b'VP8 ':
            width, height = struct.unpack('<HH', data[26:30])
            return width & 0x3fff, height & 0x3fff
    raise ValueError('Unrecognized branding image header')


def chunk(name, body):
    return struct.pack('>I', len(body)) + name + body + struct.pack('>I', zlib.crc32(name + body))


@lru_cache(maxsize=None)
def png(width, height, foreground=False, solid=False):
    """Rasterize the vector with 4x coverage antialiasing and adaptive padding."""
    scale = min(width, height) * (0.65 if foreground else 1)
    ox, oy = (width - scale) / 2, (height - scale) / 2
    polygons = [[(ox + x * scale / 100, oy + y * scale / 100) for x, y in poly]
                for poly in POLYGONS]
    background = (0, 0, 0, 0) if foreground else BACKGROUND
    raw = bytearray()
    for y in range(height):
        coverage = bytearray(width)
        if not solid:
            for sy in range(4):
                sample_y = y + (sy + 0.5) / 4
                edges = []
                for points in polygons:
                    for (x1, y1), (x2, y2) in zip(points, points[1:] + points[:1]):
                        if min(y1, y2) <= sample_y < max(y1, y2):
                            edges.append(x1 + (sample_y - y1) * (x2 - x1) / (y2 - y1))
                edges.sort()
                for left, right in zip(edges[::2], edges[1::2]):
                    for sx in range(max(0, int(left * 4)), min(width * 4, int(right * 4) + 1)):
                        if left <= (sx + 0.5) / 4 < right:
                            coverage[sx // 4] += 1
        raw.append(0)
        for count in coverage:
            if foreground:
                raw.extend((255, 255, 255, round(count * 255 / 16)))
            else:
                raw.extend(round(c + (255 - c) * count / 16) for c in background[:3])
                raw.append(255)
    header = struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')


def ico(data):
    count = struct.unpack('<H', data[4:6])[0]
    sizes = [((data[6 + i * 16] or 256), (data[7 + i * 16] or 256)) for i in range(count)]
    images = [png(width, height) for width, height in sizes]
    result = bytearray(struct.pack('<HHH', 0, 1, len(images)))
    offset = 6 + 16 * len(images)
    for (width, height), image in zip(sizes, images):
        result.extend(struct.pack('<BBBBHHII', width % 256, height % 256, 0, 0, 1, 32, len(image), offset))
        offset += len(image)
    return bytes(result) + b''.join(images)


def generate():
    records = []
    for relative in ROOTS:
        for path in sorted((APP / relative).rglob('*')):
            if not path.is_file() or path.suffix.lower() not in ('.png', '.webp', '.ico'):
                continue
            data = path.read_bytes()
            target = path
            if path.suffix == '.ico':
                output = ico(data)
                size = None
            else:
                size = dimensions(data)
                foreground = 'foreground' in path.name
                solid = path.name.lower().startswith('background') or min(size) <= 1
                output = png(*size, foreground=foreground, solid=solid)
                if path.suffix == '.webp':
                    target = path.with_suffix('.png')
                    assert not target.exists(), f'Duplicate resource: {target}'
            target.write_bytes(output)
            if target != path:
                # Both resolved files are verified inside the app resource tree.
                assert path.resolve().is_relative_to(APP.resolve())
                path.unlink()
            records.append({'path': target.relative_to(ROOT).as_posix(), 'size': size,
                            'sha256': hashlib.sha256(output).hexdigest()})
    for name in ('logo', 'nightly', 'banner'):
        path = APP / f'images/{name}.svg'
        element = ET.fromstring(path.read_text(encoding='utf-8'))
        view = element.attrib.get('viewBox', '0 0 1024 1024').replace(',', ' ').split()
        width, height = float(view[-2]), float(view[-1])
        path_d = nib_path_data(width, height, 1.0)
        svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width:g} {height:g}">\n'
               f'<title>Vulture Notes</title><path fill="#18191a" d="M0 0H{width:g}V{height:g}H0Z"/>'
               f'<path fill="white" d="{path_d}"/>\n</svg>\n')
        path.write_bytes(svg.encode('utf-8'))
    mono_d = nib_path_data(100.0, 100.0, 0.65)
    vector = ('<vector xmlns:android="http://schemas.android.com/apk/res/android" '
              'android:width="108dp" android:height="108dp" android:viewportWidth="100" android:viewportHeight="100">\n'
              f'<path android:fillColor="#FFFFFF" android:pathData="{mono_d}"/>\n'
              '</vector>\n')
    for path in (APP / 'android/app/src').rglob('ic_launcher_monochrome.xml'):
        path.write_bytes(vector.encode('utf-8'))
    for path in list((APP / 'android/app/src').rglob('styles.xml')) + list((APP / 'android/app/src').rglob('ic_launcher_background.xml')):
        original = path.read_bytes().decode('utf-8')
        text = re.sub(r'(?i)#(?:FAFAFA|353535|2F2F2F)', '#18191A', original)
        if text != original:
            path.write_bytes(text.encode('utf-8'))
    for path in APP.glob('flutter_native_splash-*.yaml'):
        original = path.read_bytes().decode('utf-8')
        text = re.sub(r'(?i)#(?:FAFAFA|353535)', '#18191A', original)
        if text != original:
            path.write_bytes(text.encode('utf-8'))
    for directory in ('web', 'web_nightly'):
        path = APP / directory / 'index.html'
        original = path.read_bytes().decode('utf-8')
        text = re.sub(r'(?i)#(?:FAFAFA|353535)', '#18191A', original)
        if text != original:
            path.write_bytes(text.encode('utf-8'))
    return records


INVENTORY_PATH = ROOT / 'tools' / 'branding_inventory.json'
BASELINE_PATH = ROOT / 'tools' / 'branding_baseline.json'


if __name__ == '__main__':
    records = generate()
    INVENTORY_PATH.write_bytes((json.dumps(records, indent=2) + '\n').encode('utf-8'))
    print(f'Generated {len(records)} raster resources and source/adaptive vectors without dependencies.')
