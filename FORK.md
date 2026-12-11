# Vulture Notes — fork of Butterfly

Prepared 2026-12-01. This file is ours; it does not exist upstream.

## Base

- Upstream: `https://github.com/LinwoodDev/Butterfly` (remote name `upstream`)
- Branch: `develop`, commit `5eec2b5` (2026-11-28), version `2.6.4-rc.1+209`
- License: **AGPL-3.0** (`LICENSE`). Branding assets: CC BY-SA 4.0 (`BRANDING_LICENSE`)
- Stack: Flutter 3.50.1 / Dart SDK >= 3.14; monorepo: `app/` (Flutter app), `api/` (Dart models,
  converters, archive format), `docs/` (Astro site), `tools/`
- Upstream activity: 2 129 stars, 163 forks, 60 open issues, last push 2026-11-28

## What the fork must do (AGPL)

- Keep the code AGPL-3.0 and publish the source of any build we distribute.
- AGPL §13: if the app is offered as a network service, users must be able to get the source.
- Replace Butterfly name/logo/icon: the branding license does not give us the Linwood marks.
- Keep upstream copyright headers and add ours; note changes in the README.

## Identity surface to change

| What | Where |
| --- | --- |
| Android app id `dev.linwood.butterfly` | `app/android/app/build.gradle.kts` + Java package path |
| iOS bundle id | `app/ios/Runner.xcodeproj/project.pbxproj`, `Info.plist` |
| macOS bundle id / name | `app/macos/Runner/Configs/AppInfo.xcconfig` |
| Linux app id, .desktop, appdata, MIME | `app/linux/…` |
| Windows name | `app/windows/…` |
| Web manifest, file handler | `app/web/manifest.json` |
| Display name | `app/lib/main.dart` (`applicationName`), Android `appName` |
| Data dir `/Linwood/Butterfly` | `app/lib/api/file_system.dart` (`butterflySubDirectory`) |
| Icons, splash | `app/images/`, `flutter_native_splash-*.yaml` |
| Snap store id | `app/snapcraft.yaml` |

Note: the Dart package name `butterfly` and `package:butterfly/...` imports can stay. Renaming
them touches hundreds of files and makes every upstream merge conflict. Change user-visible
identity first; internal names later, if ever.

## Why this base fits "agent reads and writes notes"

- A note is a zip archive (`.bfly`) with `META-INF/butterfly.json` and `BFLY/` JSON:
  `info.json`, `pages/*.json`, `images/`, `textures/`, `packs/`. No proprietary binary blobs.
- `api/` already parses and converts this format in pure Dart, so an agent-side reader/writer
  does not need Flutter or the UI.
- Collaboration exists (Swamp protocol, E2E encrypted) but is experimental; do not build the
  agent on it yet.
- Open question: the write path. Two options — (a) file-level: agent opens the archive, edits
  JSON, writes back (simple, needs conflict handling while the app has it open); (b) in-app:
  a small local HTTP/CLI bridge inside the app. Decide before writing code.

## Upstream sync

- `git remote add upstream …` is already set; never push to it.
- Work on `vulture/*` branches, merge `upstream/develop` regularly, keep our diff thin.
- A deep rebrand of every string will conflict constantly; prefer a thin identity layer.

## Open decisions

- GitHub owner/repo name and bundle id (reverse-DNS) — needed before the first push.
- Whether the fork starts as a private repo.
- Agent write path: file-level first, or in-app bridge.

## App Identity Implementation (`app-identity`)

### Localization exception

- The fork owner explicitly authorized precise application-name replacements (`Vulture Notes`) across all `app/lib/l10n/app_*.arb` files, including translated/transliterated app-name variants where present.
- All ARB keys, interpolation placeholders, metadata, punctuation, and unrelated translations are preserved untouched; this is a narrow identity exception, not permission for general translation edits.
- Localization Dart files under `app/lib/src/generated/**` are regenerated exclusively via `flutter gen-l10n` (from `app/`) and are never edited by hand.
- Upstream attribution and note-format interoperability references remain intact. Note that future Crowdin syncs from upstream can restore upstream names, so all locales should be re-audited after any translation refresh.

### Default storage path, precedence, and no migration

Matches `app/lib/api/file_system.dart` and its regression tests in `app/test/api/file_system_test.dart`:

- Only the default native subdirectory suffix (`butterflySubDirectory`) changed, from `/Linwood/Butterfly` to `/VultureNotes`. Internal identifiers (`butterflySubDirectory`, `getButterflyDirectory`, `overrideButterflyDirectory`) are preserved.
- `getButterflyDirectory({bool usePrefs = true})` resolves in this exact precedence order:
  1. `overrideButterflyDirectory` (set via `--path` / `-p` CLI argument in `app/lib/main.dart`) — always takes precedence, including when `usePrefs: false`.
  2. Saved nonempty `document_path` in `SharedPreferences` when `usePrefs: true` (an empty string `''` is treated as unset).
  3. Platform base directory (`getExternalStorageDirectory()` on Android, falling back to `getApplicationDocumentsDirectory()`), with `\` normalized to `/`, followed by `/VultureNotes`.
- Explicit paths (CLI override or nonempty saved `document_path`) are returned directly without appending `/VultureNotes`.
- **No automatic migration or fallback:** Existing `/Linwood/Butterfly` directories and files are never read as a fallback, copied, renamed, or deleted (covered by the untouched legacy-sentinel test in `app/test/api/file_system_test.dart`). Users who want existing notes in a new sandbox/directory must import them explicitly or select their existing folder. The web IndexedDB database name (`butterfly.db`) is intentionally unchanged.

### Shared stable/nightly IDs and installer GUIDs

- Android (`applicationId` / `namespace`), iOS (`PRODUCT_BUNDLE_IDENTIFIER`), macOS (`PRODUCT_BUNDLE_IDENTIFIER`), Linux (`APPLICATION_ID` / AppStream), and Snap (`common-id`) use the exact identifier `ru.tgrk.vulturenotes` across production, development, and nightly variants (no `.nightly` suffix). Apple test bundles use `ru.tgrk.vulturenotes.RunnerTests`.
- Windows MSIX (`app/pubspec.yaml` `msix_config`) uses `identity_name: Tgrk.VultureNotes` and `publisher_display_name: Tgrk` across variants.
- Because stable and nightly variants share these identifiers, they replace one another rather than co-installing side-by-side (and Android replacement requires compatible signing keys).
- Windows Inno Setup (`app/ButterflySetup.iss`) uses separate fork-specific installer GUIDs (distinct from upstream):
  - Stable (`production`): `{26DCDE85-3B19-4F85-B27D-0A42B24EB42F}`
  - Nightly (`nightly` / `development` / `dev`): `{6CB47420-C0BB-452D-A367-6ED54E7C34D0}`

### Preserved internal & format identifiers and attribution

- **Code & runtime internals:** Dart package/import names (`butterfly`, `package:butterfly/...`, `butterfly_api`), `api/` format code, platform channels (`linwood.dev/butterfly`, `linwood.dev/butterfly/window`), Windows executable filename (`butterfly.exe`), and web database (`butterfly.db`) remain unchanged.
- **Document interoperability:** `.bfly` / `.tbfly` archive layout (`META-INF/butterfly.json`, `BFLY/`), MIME types (`application/x-butterfly`, `application/dev.linwood.butterfly`), and Apple UTIs (`dev.linwood.butterfly.note`, `dev.linwood.butterfly.textnote`, `dev.linwood.butterfly.xopp`) are unchanged.
- **Licenses & upstream attribution:** `LICENSE` (AGPL-3.0), `BRANDING_LICENSE` (CC BY-SA 4.0 for upstream branding; does not grant the Linwood/Butterfly marks), `api/LICENSE` (Apache-2.0), upstream copyright headers, the in-app third-party license viewer (`showLicensePage` in `app/lib/settings/pages/general.dart`), and upstream community/legal links are preserved. `NOTICE` records the fork, baseline (`5eec2b522`), and identity/storage/artwork changes.

### Artwork regeneration & platform packaging commands

- **Regenerate temporary V artwork** (dependency-free Python stdlib, white polygon `V` on `#18191A`, deterministic):
  - `python tools/generate_identity.py`
- **Apply variant branding** (updates platform files for `production` or `nightly`):
  - `dart run tools/apply_branding.dart <production|nightly> <android|ios|macos|linux|windows|web>`
- **Run identity & branding verification checks:**
  - `python tools/test_app_identity.py`
  - `python tools/test_branding.py`
- **Local build & packaging commands** (run from `app/` unless noted):
  - Localization, analysis & tests: `flutter gen-l10n`, `flutter analyze --fatal-infos`, `flutter test`
  - Android: `flutter build apk --debug` (targets `default-flavor: production`), `flutter build apk --release --flavor <production|nightly>`
  - Web: `flutter build web` (for nightly web, prepare first via `dart run ../tools/apply_branding.dart nightly web`)
  - Windows Inno Setup: `ISCC.exe /DMyAppVersion=<version> /DMyAppArch=<x64|arm64> /DMyAppFlavor=<production|nightly> ButterflySetup.iss` (outputs `build/windows/<arch>/vulture-notes-windows-setup.exe`)
  - Windows MSIX: `flutter build windows --release --flavor <production|nightly>`, copy `build/windows/x64/<flavor>/runner/Release` to `build/windows/x64/runner/Release`, then `dart run msix:create --build-windows=false`
  - Linux `.deb`: `flutter build linux --release --flavor <production|nightly>`, copy bundle to `linux/debian/usr/bin`, then `dpkg-deb --build --root-owner-group linux/debian`
  - Linux `.rpm`: `bash scripts/build-rpm.sh -d <x64|arm64> -b <x86_64|arm64> -f <production|nightly>` (outputs `build/vulture-notes-linux-<arch>.rpm`)
  - Linux Snap: copy `app/snapcraft.yaml` to `snap/snapcraft.yaml` at repo root, then `snapcraft pack`
  - macOS DMG: `flutter build macos --release` (produces `vulture-notes.app`), then `appdmg DmgSetup.json vulture-notes-macos.dmg`

### Host limitations

- On a Windows host, Apple (iOS/macOS) builds and `RunnerTests` cannot be executed (require macOS + Xcode), and Linux native builds/packages (`.deb`, `.rpm`, AppImage, Snap) cannot be built natively (require Linux with GTK/CMake/Ninja and the respective packaging tools). Static config/metadata checks on Windows do not substitute for native host build verification.

## Release CI limitations & corresponding-source delivery

### Unmodified workflows and hard-coded old-path consumers

`.github/workflows/build.yml` and `.github/workflows/snap.yml` were **not edited** (CI modifications require separate owner authorization). Both workflows still hard-code upstream paths and identities and will fail or mis-target upstream if run as-is:

- **`.github/workflows/build.yml`:**
  - `build-linux`: hard-codes `build/linux/<dir>/<flavor>/release/bundle/butterfly` (binary is now `vulture-notes`), AppDir paths `linux/debian/usr/share/metainfo/dev.linwood.butterfly.appdata.xml` (now `ru.tgrk.vulturenotes.appdata.xml`), `linux/debian/usr/share/applications/dev.linwood.butterfly.desktop` (now `vulture-notes.desktop`), `usr/bin/butterfly` -> `AppRun`, `dev.linwood.butterfly.png` (now `ru.tgrk.vulturenotes.png`), `dev.linwood.butterfly.svg`, AppImage zsync `LinwoodDev|butterfly`, and RPM artifact path `app/build/linwood-butterfly-linux-<arch>.rpm` (`scripts/build-rpm.sh` now outputs `build/vulture-notes-linux-<arch>.rpm`).
  - `build-windows`: copies `build/windows/<dir>/linwood-butterfly-windows-setup.exe` (`ButterflySetup.iss` now outputs `vulture-notes-windows-setup.exe`).
  - `build-macos`: zips `build/macos/Build/Products/Release/butterfly.app` (macOS `PRODUCT_NAME` is now `vulture-notes`, producing `vulture-notes.app`).
  - Release/publish jobs (`deploy`, `build-docker`, `deploy-to-play-store`, `publish-winget`, `update-flathub-beta`): hard-code `linwood-butterfly-*` release asset names, Docker tag `linwooddev/butterfly:<tag>`, WinGet IDs `LinwoodCloud.Butterfly` / `LinwoodCloud.Butterfly.Nightly`, Flathub repo `flathub/dev.linwood.butterfly` (`dev.linwood.butterfly.json`), and upstream CI credentials/identities.
- **`.github/workflows/snap.yml`:**
  - `build-snap` (nightly `Apply native branding` step): runs `sed`/`cp` against `title: 'Linwood Butterfly'`, `app/linux/debian/usr/share/icons/hicolor/256x256/apps/dev.linwood.butterfly.png`, `app/linux/debian/usr/share/applications/dev.linwood.butterfly.desktop` (`Name=Linwood Butterfly`), and `app/linux/debian/usr/share/metainfo/dev.linwood.butterfly.appdata.xml` (`<name>Linwood Butterfly</name>`), and `Publish Snap to Store` uses upstream `SNAP_CREDENTIALS`.

### Locally validated packaging vs. unverified CI

- Local validation (e.g., `flutter build apk --debug`, `flutter build web`, `flutter test`, `python tools/test_app_identity.py`, `python tools/test_branding.py`) verifies only the local checkout and supported host targets.
- GitHub Actions release CI remains **unverified** and must not be reported as release-ready until the workflow paths and publish targets are updated under explicit owner authorization.

### Corresponding-source delivery (AGPL-3.0)

- This checkout has only the `upstream` remote (`https://github.com/LinwoodDev/Butterfly.git`). Never push to `upstream`, and do not invent or advertise an unpublished fork URL.
- The upstream `LinwoodDev/Butterfly` repository is **not** the corresponding source for a modified Vulture Notes binary.
- Under AGPL-3.0 (including §13 if offered as a network service), any distributor of Vulture Notes builds must deliver the exact corresponding fork source alongside the distribution (for example, as a matching source archive) or first publish the fork repository at an actual URL and document that URL in `NOTICE` and `README.md`.
