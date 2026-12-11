# Identity compatibility fixtures

`pre_identity.bfly` derives from `api/test/assets/study.tbfly` at baseline
`5eec2b522`: two pages, pressure-bearing strokes, and an embedded synthetic PNG.
It is a source-derived compatibility fixture, not a note captured on a device.

`pre_identity_export.bfly` records a no-edit load/export through that baseline's
unchanged pure Dart API. Its existing v12-to-v13 migration normalizes paint/page
JSON and updates metadata. The regression compares every exported archive entry
against this baseline, ignoring only the existing `updatedAt` timestamp.
The raw `NoteFile` encode/decode path must preserve the original bytes exactly.

SHA-256 hashes, source provenance and the initial invalid-PNG fixture retained
for the audit are recorded in `identity-evidence/baseline.json`. The synthetic
image was corrected after Flutter's image decoder detected its invalid CRC;
the corrected fixture/export were captured through the byte-for-byte unchanged
baseline API. The regression also decodes the embedded image with Flutter.

Device import/open/export verification is recorded separately; these tests
do not constitute device acceptance.
