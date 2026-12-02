# Contributing to Pillbox

Use macOS 15 or later and a Swift 6 toolchain with a macOS 26 SDK. Fork and clone the repository, then run:

```sh
swift build
swift test
python3 Scripts/check-localizations.py
PILLBOX_DATA_ROOT="$PWD/Fixtures/home" swift run Pillbox --open-panel
```

Report the macOS and agent versions you tested. Describe visible changes with fixture screenshots. Use synthetic session IDs, prompts, paths, and timestamps in fixtures, and keep account data and credentials out of PRs.

## Add an agent

1. Describe the local signal in a GitHub issue. Include whether it exposes active work, completion, and requests for approval or input.
2. Implement `AgentSource` in `Sources/PillboxEngine` and wire it into `Sources/PillboxApp/main.swift`. Read from `EngineEnvironment.dataRoot` so contributors can test against an isolated tree.
3. Add a sanitized fixture or a small fixture builder in `Tests/PillboxEngineTests`. See `Fixtures/home/pillbox-fixture.json` for a sample clock and process list.
4. Test that new work reveals the pill, old history stays hidden, and completion or process exit clears the activity. Only report approval or input when the source explicitly signals it.

## Build the preview app

Run `Scripts/package-app.sh /tmp/pillbox-preview` with a new output directory. The script builds both executables, bundles the app and its resources, and verifies the ad hoc signature. Open the app to test it locally.

After tagging a release, update `version` and `sha256` in `Scripts/install.sh` with the version and SHA-256 of that tag's GitHub source archive. Run the installer with a temporary `HOME` and confirm that the installed app reports the tag's version.
