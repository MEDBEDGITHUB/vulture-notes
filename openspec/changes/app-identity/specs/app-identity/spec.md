# Spec Delta

## Purpose

Give Vulture Notes an independent installation, display, asset, and default-storage identity across supported platforms while preserving upstream document interoperability and attribution.

## ADDED Requirements

### Requirement: Application display names
Stable builds SHALL display `Vulture Notes`; nightly and development builds SHALL display `Vulture Notes Nightly`. Application-owned visible identity strings SHALL contain neither Linwood nor Butterfly outside license, copyright, and explicit upstream-attribution content.

#### Scenario: Launch stable and nightly builds
- **WHEN** a user launches either build and visits its home screen, settings, onboarding, or native window
- **THEN** the application name matches its variant and has no Linwood prefix

#### Scenario: Read a translated interface
- **WHEN** a user selects any supported interface language
- **THEN** application-name mentions use Vulture Notes without changing unrelated translated text, placeholders, or meaning

### Requirement: Android installation identity
Android builds SHALL use `ru.tgrk.vulturenotes` as their application ID and namespace. Production, development, and nightly builds SHALL use that exact application ID. Launcher labels SHALL match the build variant, and the launcher activity and screenshot instrumentation SHALL resolve under the fork identity.

#### Scenario: Install the debug production APK
- **WHEN** the production debug APK is installed on Android
- **THEN** the package is `ru.tgrk.vulturenotes`, its launcher label is `Vulture Notes`, and launching its activity opens the app

#### Scenario: Inspect other Android variants
- **WHEN** development or nightly APK metadata is inspected
- **THEN** its label is `Vulture Notes Nightly` and its application ID is exactly `ru.tgrk.vulturenotes`

### Requirement: Apple installation identity
iOS and macOS SHALL use `ru.tgrk.vulturenotes` as the application bundle ID and `ru.tgrk.vulturenotes.RunnerTests` for test bundles. iOS display names SHALL follow the build variant. macOS SHALL expose the matching display name and the product/binary name `vulture-notes`.

#### Scenario: Inspect Apple products
- **WHEN** an iOS or macOS build configuration is resolved
- **THEN** its bundle ID matches the fork identity, tests target the matching application, and macOS product references resolve to `vulture-notes.app` and its executable

### Requirement: Linux installation identity
Linux SHALL use application ID `ru.tgrk.vulturenotes`, binary and package name `vulture-notes`, launcher filename `vulture-notes.desktop`, and AppStream filename `ru.tgrk.vulturenotes.appdata.xml`. Launchers, icon lookups, package manifests, and AppStream launchable references SHALL resolve consistently.

#### Scenario: Launch an installed Linux package
- **WHEN** a user starts Vulture Notes from a packaged desktop launcher
- **THEN** its Exec target resolves to the installed `vulture-notes` binary and its displayed name and icon match the build variant

### Requirement: Windows and store package identity
Windows title and ProductName SHALL match the build variant; `butterfly.exe` MAY remain as its executable filename. MSIX SHALL use identity `Tgrk.VultureNotes` and publisher display name `Tgrk`. Snap SHALL use name `vulture-notes`, matching display title, and common ID `ru.tgrk.vulturenotes`.

#### Scenario: Inspect installer and store metadata
- **WHEN** a user inspects Windows installer, MSIX, or Snap metadata
- **THEN** display identity belongs to Vulture Notes and machine identifiers match their specified values
- **AND** preserved upstream copyright is identified as attribution rather than fork publisher branding

### Requirement: Web installation identity
Stable and nightly web builds SHALL expose their matching application names in manifest name/short_name, document title, and apple-mobile-web-app-title. Existing document file-handler identifiers and extensions SHALL remain unchanged.

#### Scenario: Install either PWA variant
- **WHEN** a user loads and installs a stable or nightly web build
- **THEN** its page title and installation name identify the matching Vulture Notes variant and its existing note file handlers remain available

### Requirement: Independent default data directory
The native default data subdirectory SHALL be `/VultureNotes` instead of `/Linwood/Butterfly`. The application SHALL preserve explicit path overrides and selected document paths. It SHALL NOT automatically read, migrate, copy, rename, or delete the legacy data directory as part of this identity change.

#### Scenario: Launch with no configured document path
- **WHEN** the app resolves its native storage location without an override or nonempty saved path
- **THEN** it uses the platform base directory followed by `/VultureNotes`
- **AND** a pre-existing legacy directory and its contents remain untouched

#### Scenario: Honor an explicit path
- **WHEN** a user provides a command-line path override or a saved nonempty document path
- **THEN** that path retains its existing precedence and is used without appending `/VultureNotes`

### Requirement: Temporary fork artwork
All application-bundled branding SHALL use a temporary white `V` on a dark background. Stable, development, and nightly launcher, adaptive, splash, web, desktop, installer, file-icon, and in-app branding variants SHALL contain no upstream logo.

#### Scenario: Inspect packaged branding
- **WHEN** each build variant is packaged and its visible branding assets are inspected
- **THEN** all branding uses the temporary V mark, including Android legacy/adaptive launchers and startup screens
- **AND** no unused bundled branding asset retains the upstream logo

### Requirement: Existing note interoperability
Pre-change `.bfly` notes SHALL open and export with unchanged note content. Archive layout, format version behavior, MIME identifiers (including `application/x-butterfly`), extensions, and `dev.linwood.butterfly.*` document UTIs SHALL remain compatible and unchanged by the identity work.

#### Scenario: Open and export a legacy note
- **WHEN** an unedited note made before this change is imported, opened, and exported on Android
- **THEN** its pages, strokes, pressure, attachments, and embedded resources remain unchanged
- **AND** comparison against the same no-edit operation on the baseline build shows no additional archive-content changes

### Requirement: Upstream attribution and source availability
The fork SHALL preserve upstream copyright, AGPL licensing, and explicit upstream attribution. A distributed source tree SHALL include a NOTICE identifying the fork and its identity changes, and documentation SHALL explain how recipients obtain the corresponding source without presenting an unverified fork URL as published.

#### Scenario: Inspect distribution source and licenses
- **WHEN** the source for a Vulture Notes build is prepared for distribution
- **THEN** NOTICE describes the identity changes, upstream notices and AGPL remain present, and recipients have access to corresponding source
- **AND** remaining upstream names in licenses and attribution are documented as intentional
