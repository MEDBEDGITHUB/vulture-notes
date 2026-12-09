# Design

## Context

See `proposal.md` for intent and `specs/app-identity/spec.md` for the behavior contract. The source checkout is nested at `C:\Users\Тагир\Downloads\vulture-notes-src\vulture-notes`; the parent is not a Git repository. The baseline is `5eec2b522`, and the active branch is `vulture/app-identity`. `AGENTS.md` and `FORK.md` were already untracked when work began; preserve them. The old workspace remains untouched.

`FORK.md` identifies the main identity surfaces but is not exhaustive. Inspection also found `app/web_nightly/`, `app/ButterflySetup.iss`, `app/DmgSetup.json`, `app/scripts/build-rpm.sh`, and `tools/apply_branding.dart`. The latter performs exact-string replacements and copies variant assets; changing only native configuration would break nightly preparation or restore old branding. Its existing nightly ID substitutions must also change.

`app/lib/api/file_system.dart` resolves a command-line override first, then a saved nonempty `document_path`, then a platform directory plus `butterflySubDirectory`. This precedence must stay intact. Existing coverage is in `app/test/api/file_system_test.dart`.

Production/development/nightly Android flavors exist. Nightly currently adds `.nightly`, and nightly shares `src/development` resources. Dart's `isNightly` also recognizes `dev`. `app/pubspec.yaml` contains MSIX settings but has no default build flavor. `flutter_native_splash` is commented out, so its YAML files alone do not provide a working generator. Flutter/Dart executables were not found on the current PATH during discovery; this is not evidence that no SDK exists elsewhere.

## Goals / Non-Goals

**Goals:** Make the identity change reviewable as a thin diff; maintain consistent native, Flutter, packaging, and web names; regenerate branding reproducibly; retain all note and path-override behavior.

**Non-Goals:** Rename Dart packages, internal classes, platform channels or `.bfly` format identifiers; change drawing/input/autosave; migrate storage or settings; redesign UI; produce the final logo; add dependencies; alter CI or publish binaries/source during proposal work.

## Decisions

### 1. Change identity at its existing boundaries

Use the requested constants directly in native build configuration and packaging. Do not globally replace `butterfly` or `linwood`: that would corrupt imports, UTIs, MIME associations, channels, copyright and archive paths. A new branding abstraction adds indirection without removing native duplication; the existing boundaries plus targeted checks are sufficient.

- Android: update `app/android/app/build.gradle.kts` namespace and base application ID; remove the nightly suffix to honor the exact requested ID for all variants. Move `MainActivity.java` to `src/main/java/ru/tgrk/vulturenotes/`; move `AutomateScreenshotsTest.java` to the corresponding `androidTest` path and adjust package/import references. Update fastlane `Appfile` and `Screengrabfile`. Preserve existing signing behavior.
- iOS: change application and RunnerTests IDs in all Xcode configurations and display names in `Info.plist`. Change visible document type descriptions without changing `UTTypeIdentifier`, extensions or conformity.
- macOS: set `PRODUCT_NAME = vulture-notes`, `APP_DISPLAY_NAME = Vulture Notes`, and the requested bundle ID in `AppInfo.xcconfig`. Update Xcode product references and RunnerTests host paths/IDs, plus `DmgSetup.json` paths to `vulture-notes.app`; retain upstream copyright.
- Linux: update `CMakeLists.txt` binary, application ID and variant names; rename Debian/RPM launchers to `vulture-notes.desktop`, RPM spec/package to `vulture-notes`, and AppStream XML to `ru.tgrk.vulturenotes.appdata.xml`. Use `ru.tgrk.vulturenotes` for installed icon names; fix matching icon lookups, AppStream launchable, package manifests, portable launcher and `app/scripts/build-rpm.sh`. Preserve MIME type strings while updating their icon references and visible descriptions.
- Windows: update native window title, file/product descriptions and publisher branding to the fork values. Keep `butterfly.exe` and its matching references. Update `ButterflySetup.iss` display names, publisher to `Tgrk`, install/start-menu branding and output filename. Generate distinct fork installer GUIDs for stable/nightly, document them, and do not reuse upstream uninstall identity. Set MSIX values exactly as requested; do not invent a signing publisher or certificate.
- Snap: align `name`, title, common ID, app command, desktop/metainfo/icon paths, part/adopt-info names and bundle lookup with the Linux rename.
- Web: update both `web/` and `web_nightly/` manifests and HTML metadata, retaining existing file-handler MIME strings (including the observed `application/dev.linwood.butterfly`).
- Flutter: set `shortApplicationName` to the requested variant name and `applicationName = shortApplicationName`. Add a production default flavor to the existing Flutter configuration so unqualified acceptance build commands target stable identity; verify the pinned SDK accepts it.

Stable/nightly IDs are deliberately the exact values given by the owner, including a shared MSIX identity. These variants cannot co-install under separate identities; Android replacement also requires compatible signatures. Do not silently introduce `.nightly` or another store identity. Development and `dev` keep the existing nightly display-name semantics.

### 2. Make precise localized name substitutions

The owner's follow-up explicitly permits replacing names in every `app/lib/l10n/app_*.arb`. Update application-name mentions, including translated/transliterated references where present, and preserve keys, interpolation placeholders, metadata, punctuation and unrelated translations. Preserve names used as explicit upstream attribution or document-format interoperability references. Regenerate localization with `flutter gen-l10n`; never edit `lib/src/generated/**` by hand. Record this authorization as a narrow exception, not permission for translation cleanup. Use ARB parsing, placeholder comparisons and a residual-brand audit across all locales; render representative English/Russian screens and any exceptional locale entries the audit flags.

For user-facing upstream links, preserve genuine upstream targets and label them as upstream attribution rather than pretending they belong to Vulture Notes. Do not invent a fork support, update or source URL. Existing update/sync/network behavior is out of scope.

### 3. Change only the default directory suffix

Keep `butterflySubDirectory` and function names as internal identifiers and change only its value to `/VultureNotes`. Do not migrate old settings, read a legacy directory as a fallback, or delete anything. A user's explicitly selected old directory still works through the existing override mechanism. Web database name `butterfly.db` remains unchanged: renaming it would be a separate storage migration, not the native suffix change requested here.

Extend the existing filesystem test with mocked path-provider/preferences behavior: new default, empty preference, explicit preference, `usePrefs: false`, command-line override precedence, normalized path separators, and an untouched legacy-directory sentinel. Avoid extracting unrelated filesystem logic solely for this change.

### 4. Generate the mark and every bundled derivative

Use a simple outlined polygon for the white V on a chosen dark background (`#18191A`), with no text-font dependency. Source assets stay at `app/images/logo.svg` and `logo.png`. Use the same mark for nightly/development; the display name distinguishes variants. Replace `nightly.svg/png`, branding banners and file icons if they contain upstream marks, including assets bundled by the `images/` asset directory even if they are not currently visible.

Provide a reproducible generator using installed tooling or standard-library facilities rather than adding a project dependency. Inventory actual resource files and their dimensions before generation. Cover Android production/development density icons, adaptive foreground/background and Android 12 splash layers, iOS/macOS asset catalogs and launch images, Windows ICO resources/MSIX imagery, Linux stable/nightly sizes, both web trees' favicons/icons/splash and their referenced sizes. Preserve catalog names and resource references unless a rename is necessary for identity. Update splash YAML sources along with generated resources; do not uncomment/add `flutter_native_splash` without owner approval. Verify deterministic reruns, dimensions, references, adaptive safe-area clipping, and actual launcher/startup visuals. Merely changing logo.png does not satisfy this work.

Update `tools/apply_branding.dart` to the new exact strings/paths and requested invariant IDs. Test it on disposable source copies for each platform and supported variant, including reruns; never validate it by irreversibly mutating the working checkout. Old artwork hashes plus a visual contact sheet support the asset audit; a text search cannot detect raster logos.

### 5. Keep attribution and record evidence

Add root `NOTICE` describing the fork, baseline and changed identity/storage/assets. Preserve `LICENSE`, `BRANDING_LICENSE`, copyright headers and license-screen attribution. Document identity, no automatic data migration, shared variant IDs, build/regeneration commands, preserved internal/format identifiers and source-distribution obligations in `FORK.md`/README using targeted additions. The repository has only an `upstream` remote; no published fork location is established. Source publication or a new remote requires a separate explicit request, and distribution must not be reported as ready without an actual corresponding-source delivery method.

Use a baseline note made before code changes, with strokes/pressure, multiple pages and an embedded image. Save the original SHA-256, archive entry list and uncompressed entry bytes. Compare no-edit open/export before and after the identity change, including the raw NoteFile encode/decode path. An archive byte hash alone can differ due to ZIP metadata; compare uncompressed payload bytes and entry names too. Any pre-existing export metadata normalization must be documented from the baseline operation, with no new differences accepted. Reimport the exported file and check visible content. Do not modify the original fixture during testing.

Record command, working directory, exit code, output, tool versions and artifact path in the implementation evidence. Required commands from `app/` include `flutter gen-l10n`, targeted formatting checks, `flutter analyze --fatal-infos`, `flutter test`, `flutter build apk --debug` and `flutter build web`. Validate explicit nightly builds separately and inspect their metadata. Run the tools analyzer if its Dart sources change. Run code generation only where needed; review generated changes and discard only work introduced by the change that is demonstrably unrelated, preserving all pre-existing work.

## Risks / Trade-offs

- Shared variant IDs prevent side-by-side installation → state it in release notes; do not remove an existing installation or its data without consent merely to obtain a screenshot.
- New Android/Apple IDs create new sandboxes → users must import notes explicitly; no hidden migration. Test with an imported legacy fixture, not an assumed shared sandbox.
- Crowdin may restore upstream names later → document the narrow fork substitutions and check all locales whenever translations are refreshed.
- Exact-match branding helpers and hard-coded package paths can become stale → update helpers and verify generated metadata and copied assets in disposable trees.
- `.github/workflows/build.yml` and `snap.yml` hard-code old Linux paths → do not edit CI under this authorization. Document affected jobs and local packaging commands; if owner wants CI updated, request permission with the precise diff. CI release readiness remains unverified meanwhile.
- No SDK currently on PATH, Android device not yet checked, Apple builds need a suitable host → locate installed tools during apply and report concrete blockers; never substitute config inspection for native/device verification.
- Format changes disguised as identity cleanup → guard `git diff --name-only` against `api/`, drawing/input code and immutable MIME/UTI strings; add a legacy-note roundtrip regression in `app/test/`.

## Migration Plan

Implement on `vulture/app-identity`; leave `develop`, `upstream` and the old workspace untouched. First capture baseline fixture/export behavior, then apply configuration, data suffix, localization, artwork and helper changes with focused tests. Finish with integration/build/device evidence and an explicit residual-identity list. No automatic data or preference migration is introduced. Rollback reverts only this change's source/assets; it must not delete either application's data. Runtime/build/device checks remain implementation tasks, not claims made by these planning artifacts.
