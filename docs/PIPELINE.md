# How features get built and shipped

Every feature goes through the same six steps. Nothing ships without step 5 passing.

## 1. Research
- What do people actually ask for? Sources: GitHub issues of other Mac cleaners, Hacker News,
  Apple Support Communities, Apple Developer Forums, Apple's own docs and man pages.
- Write down the evidence (links), how it can be done safely, and what must never be touched.

## 2. Plan
- One file per batch in `docs/features/YYYY-MM-name.md`: the problem, evidence, design,
  safety rules, how it will be tested, and what's out of scope.
- Safety first. Prefer the tool's own command (`brew cleanup`, `docker system prune`,
  `xcrun simctl delete`) over deleting its files. Everything else goes to the Trash.
  Anything that can't be rebuilt is marked *Important data* (two-step confirmation).

## 3. Build
- Logic in `Sources/ClearwayCore` (no UI, testable). Views in `Sources/Clearway`.
- Parsers and decision rules are pure functions, so they can be checked with fixture input.

## 4. Test while building
- Add checks to the area's `*Checks.swift` file (run with `swift run ClearwayChecks`).
- Run the live probe: `.build/debug/ClearwayChecks --cleanup --timing` shows what a scan finds
  on this Mac and how long each group takes.

## 5. QA pipeline: `scripts/qa.sh`
| Stage | What it proves |
|---|---|
| Build | Compiles; core logic has no Swift 6 errors |
| Checks | Every parser, rule and safety check passes |
| Safety | A live scan never offers protected data, and finishes within budget |
| Bundle | Universal app, DMG and zip; version and signature valid |
| UI self-test | Every page opens, finishes loading and renders (screenshots in `build.noindex/qa/screens`) |
| Installer E2E | The one-line installer installs the fresh build and it starts; running it again updates in place |
| Update E2E | An old copy updates itself in place to the new build: one app, valid signature |

`scripts/qa.sh --quick` runs only Build and Checks while iterating.
Look at the screenshots before shipping UI changes.

## 6. Ship
- CI runs the same pipeline on every push (`.github/workflows/qa.yml`) and before every
  release (`release.yml`). Screenshots and the report are attached to each run.
- Release: bump the version in `scripts/bundle.sh`, add `docs/releases/vX.Y.Z.md`, push to
  `main`, wait for QA to pass, then push the tag. Installed apps offer the update themselves.
