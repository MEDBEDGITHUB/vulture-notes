"""Exercise flavor preparation in disposable trees and validate generated art."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parent))
import generate_identity as art

ROOT = Path(__file__).resolve().parent.parent


class ArtworkTest(unittest.TestCase):
    def test_png_is_deterministic_and_adaptive_foreground_has_padding(self):
        for foreground in (False, True):
            data = art.png(108, 108, foreground)
            self.assertEqual(art.dimensions(data), (108, 108))
            self.assertEqual(data, art.png(108, 108, foreground))
            offset = 8
            pixels = bytearray()
            while offset < len(data):
                length = struct.unpack('>I', data[offset:offset+4])[0]
                name = data[offset+4:offset+8]
                body = data[offset+8:offset+8+length]
                crc = struct.unpack('>I', data[offset+8+length:offset+12+length])[0]
                self.assertEqual(zlib.crc32(name + body), crc)
                if name == b'IDAT':
                    pixels.extend(zlib.decompress(body))
                offset += length + 12
            self.assertEqual(len(pixels), 108 * (1 + 108 * 4))
            if foreground:
                visible = [(x, y) for y in range(108) for x in range(108)
                           if pixels[y * 433 + 1 + x * 4 + 3]]
                self.assertTrue(visible)
                self.assertTrue(all((x-54)**2 + (y-54)**2 < 33**2 for x, y in visible))
            else:
                self.assertEqual(pixels[1:5], bytes(art.BACKGROUND))
                self.assertIn(b'\xff\xff\xff\xff', pixels)

    def test_all_generated_rasters_match_inventory(self):
        records = json.loads((ROOT / 'identity-evidence/asset-inventory.json').read_text())
        self.assertGreater(len(records), 300)
        before = json.loads((ROOT / 'identity-evidence/assets-before.json').read_text())
        before_map = before if isinstance(before, dict) else {e['path']: e['sha256'] for e in before}
        for entry in records:
            data = (ROOT / entry['path']).read_bytes()
            digest = hashlib.sha256(data).hexdigest()
            self.assertEqual(digest, entry['sha256'], entry['path'])
            if entry['path'] in before_map:
                old_hash = before_map[entry['path']]['sha256'] if isinstance(before_map[entry['path']], dict) else before_map[entry['path']]
                self.assertNotEqual(digest, old_hash, f'Unchanged upstream asset: {entry["path"]}')
            if entry['size']:
                self.assertEqual(list(art.dimensions(data)), entry['size'])

    def test_svg_and_monochrome_vectors_and_catalog_references(self):
        for name in ('logo', 'nightly', 'banner'):
            svg = (ROOT / f'app/images/{name}.svg').read_text(encoding='utf-8')
            self.assertIn('<title>Vulture Notes</title>', svg)
            self.assertIn('#18191a', svg.lower())
            self.assertIn('<polygon ', svg)
            self.assertNotIn('<text', svg)
        for variant in ('main', 'development'):
            mono = (ROOT / f'app/android/app/src/{variant}/res/drawable/ic_launcher_monochrome.xml').read_text(encoding='utf-8')
            self.assertIn('android:viewportWidth="100"', mono)
            self.assertIn('android:fillColor="#FFFFFF"', mono)
            self.assertNotIn('#EBB733', mono)
        for xc in (ROOT / 'app/ios/Runner/Assets.xcassets', ROOT / 'app/macos/Runner/Assets.xcassets'):
            for cj in xc.rglob('Contents.json'):
                for img in json.loads(cj.read_text(encoding='utf-8')).get('images', []):
                    fn = img.get('filename')
                    if fn:
                        fp = cj.parent / fn
                        self.assertTrue(fp.exists(), str(fp))
                        if img.get('size') and img.get('scale'):
                            w, h = [float(x) for x in img['size'].split('x')]
                            mult = int(img['scale'].rstrip('x'))
                            self.assertEqual(art.dimensions(fp.read_bytes()), (int(round(w * mult)), int(round(h * mult))))
        for wd in ('web', 'web_nightly'):
            manifest = json.loads((ROOT / f'app/{wd}/manifest.json').read_text(encoding='utf-8'))
            for icon in manifest.get('icons', []):
                fp = ROOT / f'app/{wd}' / icon['src']
                self.assertTrue(fp.exists(), str(fp))
                if 'sizes' in icon and 'x' in icon['sizes']:
                    self.assertEqual(art.dimensions(fp.read_bytes()), tuple(int(x) for x in icon['sizes'].split('x')))


class FlavorPreparationTest(unittest.TestCase):
    def prepare(self):
        temp = tempfile.TemporaryDirectory(prefix='vulture_branding_')
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        files = ['tools/apply_branding.dart', 'app/pubspec.yaml',
                 'app/linux/debian/usr/share/applications/vulture-notes.desktop',
                 'app/linux/debian/usr/share/metainfo/ru.tgrk.vulturenotes.appdata.xml',
                 'app/linux/rpm/vulture-notes.desktop',
                 'app/macos/Runner/Configs/AppInfo.xcconfig',
                 'app/ios/Runner/Info.plist', 'app/ios/Runner.xcodeproj/project.pbxproj']
        for size in (128, 256):
            files += [f'app/linux/branding/nightly-{size}.png',
                      f'app/linux/debian/usr/share/icons/hicolor/{size}x{size}/apps/ru.tgrk.vulturenotes.png']
        files += [f'app/web_nightly/ios/{size}.png' for size in (16, 32, 64, 128, 256, 512, 1024)]
        for relative in files:
            target = root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, target)
        for platform in ('ios', 'macos'):
            (root / f'app/{platform}/Runner/Assets.xcassets/AppIcon.appiconset').mkdir(parents=True, exist_ok=True)
        return root

    def invoke(self, root, flavor, platform):
        dart = shutil.which('dart') or shutil.which('dart.bat')
        self.assertIsNotNone(dart, 'Dart must be on PATH')
        # Direct script execution avoids pub resolution: this helper imports dart:io only.
        return subprocess.run([dart, str(root / 'tools/apply_branding.dart'), flavor, platform],
                              cwd=root, capture_output=True, text=True, encoding='utf-8', errors='replace', timeout=60)

    def test_all_platforms_and_variants_are_repeatable_and_keep_ids(self):
        for platform in ('windows', 'linux', 'macos', 'ios'):
            for flavor in ('production', 'nightly', 'development', 'dev'):
                with self.subTest(platform=platform, flavor=flavor):
                    root = self.prepare()
                    for _ in range(2):
                        result = self.invoke(root, flavor, platform)
                        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    texts = {p.relative_to(root).as_posix(): p.read_text(encoding='utf-8')
                             for p in root.rglob('*') if p.suffix in ('.yaml', '.xcconfig', '.pbxproj', '.plist', '.desktop', '.xml')}
                    joined = '\n'.join(texts.values())
                    for forbidden in (
                        'ru.tgrk.vulturenotes.nightly',
                        'dev.linwood.butterfly.nightly',
                        'Name=Linwood Butterfly',
                        '<name>Linwood Butterfly',
                        'display_name: Linwood Butterfly',
                        'APP_DISPLAY_NAME = Linwood Butterfly',
                        '<string>Butterfly</string>',
                        '<string>Butterfly Nightly</string>',
                    ):
                        self.assertNotIn(forbidden, joined)
                    self.assertIn('identity_name: Tgrk.VultureNotes', texts['app/pubspec.yaml'])
                    self.assertIn('PRODUCT_BUNDLE_IDENTIFIER = ru.tgrk.vulturenotes', texts['app/macos/Runner/Configs/AppInfo.xcconfig'])
                    self.assertIn('PRODUCT_BUNDLE_IDENTIFIER = ru.tgrk.vulturenotes;', texts['app/ios/Runner.xcodeproj/project.pbxproj'])
                    expected = 'Vulture Notes' + ('' if flavor == 'production' else ' Nightly')
                    if platform == 'windows':
                        self.assertIn('display_name: ' + expected + '\n', texts['app/pubspec.yaml'])
                    elif platform == 'linux':
                        self.assertIn('Name=' + expected + '\n', texts['app/linux/rpm/vulture-notes.desktop'])
                    elif platform == 'macos':
                        self.assertIn('APP_DISPLAY_NAME = ' + expected + '\n', texts['app/macos/Runner/Configs/AppInfo.xcconfig'])
                    else:
                        self.assertIn('<string>' + expected + '</string>', texts['app/ios/Runner/Info.plist'])

    def test_missing_asset_is_reported(self):
        root = self.prepare()
        (root / 'app/web_nightly/ios/16.png').unlink()
        result = self.invoke(root, 'nightly', 'macos')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Missing branding asset:', result.stderr)

    def test_missing_expected_branding_string_is_reported(self):
        root = self.prepare()
        xcconfig = root / 'app/macos/Runner/Configs/AppInfo.xcconfig'
        xcconfig.write_text('PRODUCT_BUNDLE_IDENTIFIER = ru.tgrk.vulturenotes\n', encoding='utf-8')
        result = self.invoke(root, 'nightly', 'macos')
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Expected branding value not found', result.stderr)

    def test_invalid_platform_returns_usage_error(self):
        root = self.prepare()
        result = self.invoke(root, 'nightly', 'android')
        self.assertEqual(result.returncode, 64)
        self.assertIn('Unsupported branding platform: android', result.stderr)


if __name__ == '__main__':
    unittest.main()
