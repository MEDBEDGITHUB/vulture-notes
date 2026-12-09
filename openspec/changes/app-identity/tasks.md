# Tasks

## 1. Baseline and compatibility evidence

- [x] 1.1 Confirm the nested checkout, `vulture/app-identity` branch and baseline `5eec2b522`; capture initial Git status and locate the pinned Flutter 3.50.1/Dart SDK plus Android tooling. Verify versions against `app/pubspec.yaml` and preserve existing untracked `AGENTS.md`/`FORK.md`; record a precise blocker if a required tool is unavailable.
- [x] 1.2 Before code changes, produce or select a pre-change `.bfly` fixture containing multiple pages, pressure-bearing strokes and an image. Record its origin, SHA-256, entry list and payload hashes, plus baseline no-edit import/open/export behavior; verify the original remains unchanged and save baseline artifacts for comparison.
- [x] 1.3 Add an app-side regression around the legacy fixture and NoteFile encode/decode/export path without touching `api/`; run the focused test on the baseline and verify archive payload preservation, documenting any existing export normalization rather than hiding differences.

## 2. Flutter name, localized strings and default storage

- [x] 2.1 Update `app/lib/main.dart` names and remove the Linwood display prefix; configure production as the default Flutter flavor. Add focused identity assertions for production and nightly/development/`dev`; verify the tests under the appropriate flavor/define invocations and confirm no-flavor resolves to stable.
- [x] 2.2 Precisely replace application-name mentions in all `app/lib/l10n/app_*.arb` using the owner's explicit exception. Preserve keys/placeholders/metadata and other translations; verify parsed before/after key and placeholder sets, audit residual names including translated variants, run `flutter gen-l10n`, and review only regenerated localization changes.
- [x] 2.3 Change only the default suffix in `app/lib/api/file_system.dart` to `/VultureNotes`. Extend `app/test/api/file_system_test.dart` for default/empty preference, saved path, override precedence, `usePrefs: false`, separators and an untouched legacy sentinel; verify the focused tests pass and no migration/fallback is introduced.
- [x] 2.4 Document the localization exception, default path, explicit-path precedence and absence of migration in a targeted addition to `FORK.md`; verify the text matches the filesystem tests and no unrelated instructions/translations were rewritten.

## 3. Native and package identity

- [x] 3.1 Update Android namespace, exact application IDs and flavor labels in `build.gradle.kts`; move and update `MainActivity.java` and `AutomateScreenshotsTest.java` packages/imports and fastlane IDs. Verify every variant resolves to the requested ID, the production label is Vulture Notes, and instrumentation references the relocated activity.
- [x] 3.2 Update all iOS application/RunnerTests bundle IDs and display names; preserve UTIs/extensions and change visible document descriptions. Verify parsed plist and Xcode configuration values, with an explicit before/after assertion that format identifiers did not change; report host-build verification separately.
- [x] 3.3 Update macOS AppInfo configuration, Xcode product/test-host references and DMG title/product paths for `vulture-notes.app`; verify all configurations/test-host paths resolve consistently and retained copyright is untouched. Check native build/test results on a suitable host or document the unavailable-host limitation.
- [x] 3.4 Rename Linux binary/packages/launchers, RPM spec and AppStream XML; update installed icons, Exec/AppStream references, MIME icon/descriptions, RPM helper and Linux portable launcher. Verify all referenced paths exist, no old binary path remains in these packagers, and MIME strings match baseline; validate desktop/AppStream metadata and exercise package generation when required tooling is available.
- [x] 3.5 Update Windows title, native metadata and `ButterflySetup.iss` names/publisher/install destinations/output name while retaining `butterfly.exe`. Generate and document separate fork installer GUIDs. Verify resource/installer metadata consistently identifies Vulture Notes and shares no upstream installer GUID; preserve copyright and signing behavior.
- [x] 3.6 Update MSIX values in `app/pubspec.yaml` and align Snap name/title/common ID, app/part names, command and resource paths with Linux renames. Verify parsed metadata equals `Tgrk.VultureNotes`, `Tgrk` and `ru.tgrk.vulturenotes` as applicable and all package source paths resolve; do not add credentials or signing configuration.
- [x] 3.7 Update both web manifests and HTML identity fields; verify stable/nightly names and compare file-handler accept mappings/extensions against baseline to prove interoperability identifiers are unchanged.
- [x] 3.8 Add focused source/configuration checks for the native/store/web identities and immutable format identifiers, using existing test/tool facilities without new dependencies; run them and document shared stable/nightly IDs, platform packaging commands and any host limitations in `FORK.md`.

## 4. Artwork and branding preparation

- [x] 4.1 Inventory all bundled source/derived branding, including stable/nightly images, banners, file icons, Android adaptive/splash layers and both web trees. Implement a reproducible dependency-free generation path for the dark-background white polygon V and document its command; verify source SVG/PNG geometry, baseline asset hashes and complete destination inventory.
- [x] 4.2 Regenerate the inventory's Android, iOS/macOS, Windows/MSIX, Linux and web assets, including development/nightly copies and splash configuration sources. Verify dimensions, resource/catalog references, deterministic rerun hashes, adaptive safe areas and a visual contact sheet; confirm no bundled upstream-logo asset was omitted. Do not hand-edit generated Dart or add a splash package.
- [x] 4.3 Adapt `tools/apply_branding.dart` to the new names, paths, artwork and exact requested IDs. Add regression coverage on disposable source trees for each supported platform/variant, repeat execution and missing-input diagnostics; verify preparation cannot restore upstream branding or append a nightly bundle-ID suffix, and run tools formatting/analyzer checks.

## 5. Attribution and publishable source

- [x] 5.1 Add `NOTICE` identifying the fork, baseline and identity/storage/artwork changes, with targeted README/FORK additions for source availability, licenses, preserved internal/format identifiers and regeneration. Verify upstream notices and license files remain intact and license/upstream-attribution UI stays clearly attributed.
- [x] 5.2 Record the hard-coded old-path consumers in `.github/workflows/build.yml` and `snap.yml` and the resulting release-CI limitation without editing CI. Verify documentation distinguishes locally validated packaging from unverified CI, and explains corresponding-source delivery without inventing a published fork URL or pushing to upstream.

## 6. Integration and handoff evidence

- [x] 6.1 From `app/`, run `flutter gen-l10n`, format only changed handwritten Dart files, run `dart format --output=none --set-exit-if-changed lib` as the CI format check, `flutter analyze --fatal-infos`, and `flutter test`. Run necessary generation/checks for touched projects; preserve full output, working directory and exit codes, and report baseline formatting failures without reformatting unrelated files.
- [x] 6.2 From `app/`, run the exact acceptance commands `flutter build apk --debug` and `flutter build web`; verify exit codes and artifact paths and inspect APK/PWA names, package IDs and icon references. Exercise explicit production/nightly/development flavor builds and nightly web preparation as supported; report any failing/unavailable variant separately rather than extrapolating from stable.
- [x] 6.3 Install the stable debug APK on an authorized Android device without removing existing apps/data, launch it and capture a launcher screenshot showing `Vulture Notes` and the V icon plus package metadata. Check legacy/adaptive icon rendering and startup splash in light/dark modes; record device/build details and report a missing-device blocker if necessary.
- [x] 6.4 On Android import/open/export the unchanged baseline `.bfly`, reimport the result and compare its entry list/payloads with the baseline operation. Verify strokes/pressure/pages/images are preserved and original/legacy storage is untouched; deliver comparison output and exported fixture alongside the screenshot.
- [x] 6.5 Audit UI names in all locales and every bundled branding asset; inspect English/Russian home/settings/onboarding and exceptional strings. Deliver a residual-identity list with file paths/reasons for Dart packages/imports, channels, Windows executable, web database, archive names, MIME/UTIs, licenses and upstream links; verify every remaining visible upstream name is licensed attribution or an explicitly identified issue.
- [x] 6.6 Verify `git diff --name-only` and baseline comparisons contain no `api/`, drawing/input, unrelated formatting, CI, dependency or unintended generated changes. Deliver the complete changed-file list, command outputs, artifact paths, screenshot, compatibility evidence, assumptions and unresolved verification limits; do not mark device/build checks complete without their actual evidence.

## Workflow follow-up

- Review this proposal, then explicitly request apply to start implementation.
- Obtain separate owner authorization for a concrete CI diff or source publication action if either is requested; these are not implicitly part of proposal approval.
- Archive only after implementation review and its required verification have been addressed; incomplete device/host checks remain visibly unverified.
