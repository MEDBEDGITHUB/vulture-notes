# AGENTS.md — Vulture Notes

Instructions for any coding agent working in this repository. Read this before the first
edit. Facts here were checked against the tree at commit `5eec2b5`; if the code disagrees
with this file, the code wins and this file is wrong — say so in your report.

## What this is

`vulture-notes` is a fork of **Linwood Butterfly** — a handwriting / infinite-canvas notes
app. Flutter client, Dart everywhere, one monorepo with three separate Dart projects.

- Upstream: `LinwoodDev/Butterfly`, branch `develop`, remote name `upstream`. Never push there.
- Work on `vulture/*` branches. Merge `upstream/develop` regularly; keep our diff thin.
- License **AGPL-3.0**. Branding assets are CC BY-SA 4.0 and do **not** grant the Linwood marks.

## Positioning: Butterfly base, Saber reference

- The base is Butterfly and it stays. The document model — infinite canvas, layers, elements —
  is the thing its users defend. Do not propose a page model; Saber's own users asked for
  pageless (`saber-notes/saber` #88, 87 reactions).
- `saber-notes/saber` is the reference for handwriting feel, not for architecture. Already
  taken from it: `perfect_freehand` (MIT), pen pressure, dark-theme inversion.
- Deliberately **not** taken: Saber's page model, its PDF pipeline (its worst module —
  #1520, #1617, #1645), and sync bound to a single backend (#1320).
- The gap both apps leave open is indexed handwriting — search inside the notes — and input
  latency. Response time beats feature count; a fast app is forgiven missing features.
- Complaints arrive from both communities and often repeat. Stylus buttons are the clearest
  case: Butterfly #270, Saber #1410. Fix once, test on Samsung and Surface hardware.

## Hard rules

1. **Never push to `upstream`.** Never force-push `develop`.
2. **Keep the file format compatible.** A `.bfly` file is a zip: `META-INF/butterfly.json`
   plus `BFLY/info.json`, `BFLY/pages/*.json`, `images/`, `textures/`, `packs/`. Notes written
   before your change must open after it. Breaking the format needs the owner's explicit yes.
3. **Do not rebrand internal names.** The Dart package stays `butterfly`, imports stay
   `package:butterfly/...`. User-visible identity (app name, bundle id, icons) is a separate,
   deliberate change — see `FORK.md` for the table of what and where.
4. **No new dependencies without asking.** Every package added has to be AGPL-compatible and
   justified in one sentence.
5. **Do not touch generated code by hand**: `*.g.dart`, `*.freezed.dart`,
   `lib/src/generated/**`. Regenerate instead.
6. **Translations:** edit only `app/lib/l10n/app_en.arb`. Every other `app_*.arb` is owned by
   Crowdin and will be overwritten.

## Layout

```
app/     Flutter client — the only place UI lives
api/     pure Dart: models, .bfly archive, converters. No Flutter imports here.
docs/    Astro documentation site (pnpm)
tools/   build and release scripts (Dart)
```

Inside `app/lib`: `handlers/` (gesture → element), `renderers/elements/` (element → canvas),
`cubits/` (small app state: settings, input, viewport), `bloc/` (document save/load),
`views/view/` (the canvas view), `selections/`, `dialogs/`, `services/`, `settings/`,
`api/` (platform-split helpers: html vs io).

Two projects, two rules of thumb: **models and format go in `api/`**, **anything that imports
Flutter goes in `app/`**.

## Setup

Requires Flutter **3.50.1** (pinned in `app/pubspec.yaml` under `environment.flutter`) and
Dart SDK `>=3.14.0 <4.0.0`. Linux also needs `libsecret-1-dev` and `libjsoncpp-dev`.

```bash
cd app && flutter pub get
cd api && flutter pub get
```

## Commands — these are the CI commands, use the same ones

Run from the project directory (`app/`, `api/`, `tools/`), mirroring `.github/workflows/dart.yml`:

```bash
flutter gen-l10n                                              # app only, before analyze
dart format --output=none --set-exit-if-changed lib           # tools: use "."
flutter analyze --fatal-infos
dart run build_runner build --delete-conflicting-outputs      # app, api
dart format .                                                 # generated output
flutter test                                                  # app
dart test                                                     # api
```

`--fatal-infos` is not optional: CI fails on infos. Formatting is checked, not fixed — run
`dart format` before you finish, and make sure `git diff` is clean after regeneration.

Run a single test file when iterating: `flutter test test/handlers/eraser_handler_test.dart`.

## Code conventions

- `app/` uses `flutter_lints` plus `prefer_single_quotes: true` and `use_super_parameters: true`
  (`app/analysis_options.yaml`); `api/` and `tools/` use `package:lints/recommended.yaml`. Use
  `'single quotes'` in all three — it is the house style even where the linter is silent.
- State: `bloc`/`cubit` — a new feature adds a cubit, not a `setState`.
- A new tool is three things: a handler in `handlers/`, a renderer in `renderers/elements/`,
  and a settings entry. Do not put drawing math in a widget.
- Public classes and non-obvious methods get a doc comment; trivial getters do not.
- No `print` in library code — the analyzer flags it.

## Invariants in the drawing pipeline — check before "improving" it

Already implemented. Rewriting any of this is how pressure and stroke quality get broken:

| Concern | Where |
| --- | --- |
| Stroke outline (`perfect_freehand` 2.5.2+1) | `app/lib/renderers/elements/pen.dart` (`_getOutlinePoints`) |
| Pressure normalization | `getPressureOfEvent`, `app/lib/handlers/handler.dart` |
| Pressure stored per point | `PathPoint.pressure`, `api/lib/src/models/point.dart` |
| Stylus buttons | `app/lib/cubits/settings.dart` — Flutter's `kPrimaryStylusButton` / `kSecondaryStylusButton`, plus fork-only `kFallbackSecondaryStylusButton = 0x20` because some S-Pens report the secondary button as `0x20` |
| Pen-only mode | `detectPen` → `sessionPenOnlyInput`, `app/lib/cubits/editor_input.dart` |
| Delayed autosave (don't make it eager again) | `app/lib/cubits/document_save.dart` |
| Renderer reuse by element identity | `app/lib/cubits/editor_renderer.dart`, `loadElements` |

`deferPointer` is not used anywhere: palm rejection is software-side only. Adding hardware
palm rejection is a real task, not a refactor.

## Performance: what upstream already learned — do not re-solve it

Two upstream issues describe the lag. Both were investigated by the maintainer, and both
fixes are present in this tree. Check they have not regressed before inventing a new cause.

- **#667 "performance issue on large single page"** (open since 2024-04): lag while panning a
  large page, the eraser repainting the whole visible area, and — the telling one — *starting*
  a new stroke getting slower over time while drawing itself stays fast. Disabling autosave
  removed the lag for reporters; the maintainer's fix was to merge autosave into a delayed one.
- **#827 "Using certain tools causes performance drops until next bake"** (closed): after path
  eraser, eraser, undo or lasso, pen input degrades until the next bake. A reporter traced it to
  `loadElements` running on element removal, where it rebuilt the whole renderer list.

Where those fixes live in this fork:

- `app/lib/cubits/document_save.dart` — delayed autosave (`settings.delayedAutosave`,
  `autosaveDelaySeconds`). Serializing the document on every stroke is the classic trap here.
- `app/lib/cubits/editor_renderer.dart`, `loadElements` — renderers are reused by element
  identity, with a comment explaining why: hashing a `PadElement` walks every point of a pen
  stroke, so ordinary map keys make refresh cost proportional to the total point count.

So if input feels slow: measure with the DevTools timeline first, and check these two paths
before touching the stroke pipeline. The stroke pipeline is not the usual suspect.

## Definition of done

A change is done when all of these hold, and you can quote the output:

- [ ] `dart format` run; `git status` shows no unintended generated diff
- [ ] `flutter analyze --fatal-infos` clean in the project you touched
- [ ] Tests pass: `flutter test` (app) and/or `dart test` (api)
- [ ] A test exists for new logic that can be tested without a device
- [ ] Old `.bfly` notes still open — if the format was touched at all
- [ ] Behaviour verified on a real build, not only in a unit test, for anything input-related
- [ ] The diff does one thing. Unrelated cleanup goes in its own change.

## Reporting

Report in this shape, short:

1. What changed — files and one line each.
2. Evidence — command output, test names, before/after numbers.
3. What you did **not** do, and why.
4. Anything you assumed.

Never report success from a plan or from "it should work". If verification was impossible,
write exactly that and name what blocked it.

## When to stop and ask

Ask the owner before: changing the file format, adding a dependency, touching branding or
bundle ids, deleting a test, changing CI, or anything that needs a credential. Everything
else inside `app/` and `api/` is yours to do.
