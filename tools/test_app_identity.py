"""Dependency-free checks for native identity and preserved format associations."""
import json
from pathlib import Path
import plistlib
import re
import subprocess
import unittest
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'app'
ID = 'ru.tgrk.vulturenotes'


def read(name):
    return (APP / name).read_text(encoding='utf-8')


def git_show_bytes(relpath):
    return subprocess.check_output(
        ['git', '-C', str(ROOT), 'show', f'HEAD:{relpath}'],
    )


def uti_signature(plist_bytes):
    info = plistlib.loads(plist_bytes)
    sig = {}
    for entry in info.get('UTExportedTypeDeclarations', []):
        sig[entry['UTTypeIdentifier']] = {
            'conforms_to': entry.get('UTTypeConformsTo', []),
            'extensions': entry.get('UTTypeTagSpecification', {}).get(
                'public.filename-extension', []
            ),
        }
    return sig


class IdentityTest(unittest.TestCase):
    def test_android_variants_activity_and_fastlane(self):
        gradle = read('android/app/build.gradle.kts')
        self.assertIn(f'namespace = "{ID}"', gradle)
        self.assertIn(f'applicationId = "{ID}"', gradle)
        self.assertNotIn('applicationIdSuffix = ".nightly"', gradle)
        self.assertEqual(gradle.count('applicationIdSuffix = ""'), 3)
        self.assertIn('manifestPlaceholders["appName"] = "Vulture Notes"', gradle)
        self.assertEqual(
            gradle.count('manifestPlaceholders["appName"] = "Vulture Notes Nightly"'),
            2,
        )
        main_activity = read('android/app/src/main/java/ru/tgrk/vulturenotes/MainActivity.java')
        screenshot_test = read(
            'android/app/src/androidTest/java/ru/tgrk/vulturenotes/AutomateScreenshotsTest.java'
        )
        self.assertIn(f'package {ID};', main_activity)
        self.assertIn('"linwood.dev/butterfly"', main_activity)
        self.assertIn(f'package {ID};', screenshot_test)
        self.assertIn(f'import {ID}.MainActivity;', screenshot_test)
        self.assertNotIn('dev.linwood.butterfly', screenshot_test)
        self.assertIn(f'package_name("{ID}")', read('android/fastlane/Appfile'))
        self.assertIn(f"app_package_name '{ID}'", read('android/fastlane/Screengrabfile'))

    def test_apple_ids_schemes_dmg_and_format(self):
        for platform in ('ios', 'macos'):
            project = read(f'{platform}/Runner.xcodeproj/project.pbxproj')
            ids = re.findall(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);', project)
            self.assertTrue(ids)
            self.assertTrue(set(ids) <= {ID, ID + '.RunnerTests'})

            plist_path = APP / platform / 'Runner/Info.plist'
            current_bytes = plist_path.read_bytes()
            baseline_bytes = git_show_bytes(f'app/{platform}/Runner/Info.plist')
            self.assertEqual(uti_signature(current_bytes), uti_signature(baseline_bytes))

            info = plistlib.loads(current_bytes)
            for entry in info.get('UTExportedTypeDeclarations', []):
                desc = entry.get('UTTypeDescription', '')
                self.assertNotRegex(desc, r'(?i)linwood|butterfly')

        ios_info = plistlib.loads((APP / 'ios/Runner/Info.plist').read_bytes())
        self.assertEqual(ios_info['CFBundleDisplayName'], 'Vulture Notes')
        self.assertEqual(ios_info['CFBundleName'], 'Vulture Notes')

        config = read('macos/Runner/Configs/AppInfo.xcconfig')
        self.assertIn('PRODUCT_NAME = vulture-notes', config)
        self.assertIn('APP_DISPLAY_NAME = Vulture Notes', config)
        self.assertIn(f'PRODUCT_BUNDLE_IDENTIFIER = {ID}', config)
        self.assertIn('PRODUCT_COPYRIGHT = Copyright © 2023 dev.linwood. All rights reserved.', config)

        macos_pbx = read('macos/Runner.xcodeproj/project.pbxproj')
        self.assertNotIn('butterfly.app', macos_pbx)
        self.assertIn(
            'TEST_HOST = "$(BUILT_PRODUCTS_DIR)/vulture-notes.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/vulture-notes";',
            macos_pbx,
        )
        scheme = read('macos/Runner.xcodeproj/xcshareddata/xcschemes/Runner.xcscheme')
        self.assertNotIn('butterfly.app', scheme)
        self.assertIn('BuildableName = "vulture-notes.app"', scheme)

        dmg = json.loads(read('DmgSetup.json'))
        self.assertEqual(dmg['title'], 'Vulture Notes')
        self.assertIn('vulture-notes.app', dmg['icon'])
        self.assertNotIn('butterfly.app', json.dumps(dmg))

    def test_linux_references_scripts_and_mime(self):
        cmake = read('linux/CMakeLists.txt')
        self.assertIn('set(BINARY_NAME "vulture-notes")', cmake)
        self.assertIn(f'set(APPLICATION_ID "{ID}")', cmake)
        self.assertIn('set(APPLICATION_NAME "Vulture Notes")', cmake)
        self.assertIn('set(APPLICATION_NAME "Vulture Notes Nightly")', cmake)

        deb_desktop = read('linux/debian/usr/share/applications/vulture-notes.desktop')
        self.assertIn('Name=Vulture Notes', deb_desktop)
        self.assertIn('Exec=vulture-notes %f', deb_desktop)
        self.assertIn(f'Icon={ID}', deb_desktop)
        for size in ('128x128', '256x256'):
            self.assertTrue(
                (APP / f'linux/debian/usr/share/icons/hicolor/{size}/apps/{ID}.png').is_file()
            )

        metainfo = ET.fromstring(read(f'linux/debian/usr/share/metainfo/{ID}.appdata.xml'))
        self.assertEqual(metainfo.findtext('id'), ID)
        self.assertEqual(metainfo.findtext('name'), 'Vulture Notes')
        self.assertEqual(metainfo.findtext('launchable'), 'vulture-notes.desktop')

        mime_xml = read('linux/debian/usr/share/mime/packages/dev.linwood.butterfly.xml')
        mime = ET.fromstring(mime_xml)
        baseline_mime = ET.fromstring(
            git_show_bytes('app/linux/debian/usr/share/mime/packages/dev.linwood.butterfly.xml')
        )
        ns = {'m': 'http://www.freedesktop.org/standards/shared-mime-info'}

        def mime_signature(root):
            return {
                x.attrib['type']: sorted(g.attrib['pattern'] for g in x.findall('m:glob', ns))
                for x in root.findall('m:mime-type', ns)
            }

        self.assertEqual(mime_signature(mime), mime_signature(baseline_mime))
        for mt in mime.findall('m:mime-type', ns):
            icon = mt.find('m:icon', ns)
            self.assertIsNotNone(icon)
            self.assertEqual(icon.attrib['name'], ID)
            self.assertNotRegex(mt.findtext('m:comment', '', ns), r'(?i)linwood|butterfly')

        self.assertIn('Package: vulture-notes', read('linux/debian/DEBIAN/control'))
        self.assertIn('Maintainer: Tgrk', read('linux/debian/DEBIAN/control'))

        rpm_desktop = read('linux/rpm/vulture-notes.desktop')
        self.assertIn('Name=Vulture Notes', rpm_desktop)
        self.assertIn('Exec=/usr/bin/vulture-notes %f', rpm_desktop)
        self.assertIn('Icon=/usr/share/vulture-notes/data/flutter_assets/images/logo.svg', rpm_desktop)
        self.assertRegex(read('linux/rpm/vulture-notes.spec'), r'Name:\s+vulture-notes')

        rpm_script = read('scripts/build-rpm.sh')
        self.assertIn('linux/rpm/vulture-notes.spec', rpm_script)
        self.assertIn('linux/rpm/vulture-notes.desktop', rpm_script)
        self.assertNotIn('linwood-butterfly', rpm_script)
        self.assertNotIn('mv build/SOURCES/vulture-notes-$RPM_VERSION/vulture-notes build/SOURCES/vulture-notes-$RPM_VERSION/vulture-notes', rpm_script)

        self.assertIn('./vulture-notes --path ./UserData', read('scripts/start.sh'))

    def test_windows_and_store_values(self):
        main_cpp = read('windows/runner/main.cpp')
        self.assertIn('L"Vulture Notes"', main_cpp)
        self.assertIn('L"Vulture Notes Nightly"', main_cpp)

        rc = read('windows/runner/Runner.rc')
        self.assertIn('"CompanyName", "Tgrk"', rc)
        self.assertIn('"ProductName", "Vulture Notes"', rc)
        self.assertIn('"ProductName", "Vulture Notes Nightly"', rc)
        self.assertIn('"OriginalFilename", "butterfly.exe"', rc)
        self.assertIn('Copyright (C) 2022 Linwood. Licensed under AGPL-3.0-only.', rc)

        iss = read('ButterflySetup.iss')
        self.assertIn('#define MyAppName "Vulture Notes"', iss)
        self.assertIn('#define MyAppName "Vulture Notes Nightly"', iss)
        self.assertIn('#define MyAppPublisher "Tgrk"', iss)
        self.assertIn('#define MyAppExeName "butterfly.exe"', iss)
        self.assertIn('OutputBaseFilename=vulture-notes-windows-setup', iss)
        self.assertIn('{{26DCDE85-3B19-4F85-B27D-0A42B24EB42F}', iss)
        self.assertIn('{{6CB47420-C0BB-452D-A367-6ED54E7C34D0}', iss)
        self.assertNotIn('966CE504-4AA5-49C7-A63B-74BD6C073E5B', iss)
        self.assertNotIn('5B1D8E23-CB62-4B4B-AE19-01914585A98B', iss)

        pubspec = read('pubspec.yaml')
        for value in (
            'display_name: Vulture Notes',
            'identity_name: Tgrk.VultureNotes',
            'publisher_display_name: Tgrk',
            'default-flavor: production',
        ):
            self.assertIn(value, pubspec)
        self.assertTrue((APP / 'images/logo.png').is_file())

        snap = read('snapcraft.yaml')
        self.assertTrue(snap.startswith('name: vulture-notes\n'))
        self.assertIn('adopt-info: vulture-notes', snap)
        self.assertIn("title: 'Vulture Notes'", snap)
        self.assertIn(f'common-id: {ID}', snap)
        self.assertIn('command: vulture-notes', snap)
        self.assertIn('desktop: meta/gui/vulture-notes.desktop', snap)
        for rel in (
            f'linux/debian/usr/share/icons/hicolor/256x256/apps/{ID}.png',
            f'linux/debian/usr/share/metainfo/{ID}.appdata.xml',
            'linux/debian/usr/share/applications/vulture-notes.desktop',
        ):
            self.assertIn(rel, snap)
            self.assertTrue((APP / rel).is_file(), rel)

    def test_web_names_icons_and_file_handlers(self):
        for folder, name in (('web', 'Vulture Notes'), ('web_nightly', 'Vulture Notes Nightly')):
            manifest = json.loads(read(f'{folder}/manifest.json'))
            baseline = json.loads(git_show_bytes(f'app/{folder}/manifest.json').decode('utf-8'))
            self.assertEqual(manifest['name'], name)
            self.assertEqual(manifest['short_name'], name)
            self.assertEqual(manifest['file_handlers'], baseline['file_handlers'])
            html = read(f'{folder}/index.html')
            self.assertIn(f'<title>{name}</title>', html)
            self.assertIn(f'name="apple-mobile-web-app-title" content="{name}"', html)
            for icon in manifest['icons']:
                self.assertTrue((APP / folder / icon['src']).is_file(), icon['src'])

    def test_translations_have_no_product_brand_leftovers(self):
        for path in (APP / 'lib/l10n').glob('app_*.arb'):
            messages = json.loads(path.read_text(encoding='utf-8'))
            for key, value in messages.items():
                if isinstance(value, str):
                    # URLs identify the upstream service; they are attribution.
                    visible = re.sub(r'https?://\S+', '', value)
                    self.assertNotRegex(visible, r'(?i)linwood|butterfly', f'{path.name}:{key}')


if __name__ == '__main__':
    unittest.main()
