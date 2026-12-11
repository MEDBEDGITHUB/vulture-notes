# Proposal

## Why

The fork still installs and presents itself as Linwood Butterfly. Vulture Notes needs its own application identity and default storage location before distributing builds, while retaining upstream attribution and complete compatibility with existing notes.

## What Changes

- Present stable builds as `Vulture Notes` and nightly/development builds as `Vulture Notes Nightly`; remove the Linwood display-name prefix.
- Set Android namespace/application ID and Apple bundle IDs to `ru.tgrk.vulturenotes`; use `.RunnerTests` for Apple test bundles. Apply the requested exact application ID to every Android flavor, replacing the existing nightly suffix.
- Update Linux binary/packages/desktop launchers to `vulture-notes` and application/AppStream identity to `ru.tgrk.vulturenotes`; update Windows native metadata, installer, MSIX, Snap, macOS DMG, and stable/nightly web identity consistently.
- Use `/VultureNotes` as the default data subdirectory. Do not copy, rename, delete, or automatically migrate old data; preserve explicit user-selected paths.
- Replace bundled upstream branding with a temporary white `V` on a dark background, regenerating all launcher, adaptive, splash, file-icon and other bundled branding variants.
- Replace application-name mentions in all supported UI languages. The owner explicitly authorized precise name replacements in every `app_*.arb`; other translation edits remain prohibited.
- Add `NOTICE` and document fork changes/source availability without removing upstream copyright or AGPL notices.

## Capabilities

### New Capabilities

- `app-identity`: Consistent installed and displayed fork identity across platforms, bundled branding, isolated default storage, preserved note compatibility, and upstream attribution.

### Modified Capabilities

None. The OpenSpec capability inventory is empty.

## Impact

Implementation will touch identity configuration/assets under `app/`, related packaging and branding helpers (including `tools/apply_branding.dart`), and root attribution documentation. No changes to `api/`, the drawing pipeline, `.bfly` archive layout, Dart package/import names, MIME identifiers, or `dev.linwood.butterfly.*` document UTIs are permitted. No new package dependencies or CI changes are authorized.

The verified checkout is `C:\Users\Тагир\Downloads\vulture-notes-src\vulture-notes`, initially `develop` at `5eec2b522`; work is on `vulture/app-identity`. OpenSpec was copied from the old workspace without modifying it. Existing `AGENTS.md` already includes the old instructions and was preserved. This change is planning only until a subsequent apply request.

Validation for implementation includes fatal-info analysis, Flutter tests, debug APK and web builds, an Android launcher screenshot, and opening/exporting a pre-change `.bfly` fixture. Shared stable/nightly IDs intentionally mean these builds replace one another rather than co-install. Release CI contains hard-coded upstream paths; fixing CI requires separate owner authorization and its unverified state must be reported.
