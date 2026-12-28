# Combined release acceptance: privacy repairs and Everyday Companion

This candidate combines PR #285 head
`35750ffd13ac8e25a551b33ea7ed39b13d9ef753` and PR #286 head
`bd79e80344167f38f65a73a951d8039f163158d6` on merged #284.
The two test-import conflicts retain both sets of regressions. Use the new
package manifest's PR head, compiled merge, source tree and SHA-256 for every
trial. The separate older #285 and #286 packages do not contain this combined
candidate. Independent review is still required before merging.

## Package and rollback evidence

The hosted Windows package job now checks the actual generated candidate ZIP
against the published #284 ZIP with SHA-256
`44367831acb3f102f8f5310ec3c489699c156229c836bf4911371470a24375f3`.
It runs the existing fail-closed release contract and distinct-payload staging
rehearsal in temporary folders on the ephemeral runner, before publication.
Its `neura-portable-rollback-RUN-ATTEMPT` artifact contains `BUILD_PAIR.json`,
`RELEASE_MANIFEST.json`, `SHA256SUMS.txt` and `ROLLBACK_REHEARSAL.json`.
The build-pair receipt records both exact identities and the candidate ZIP hash.

This is a development payload-copy rehearsal. It does not establish production
Authenticode, installer reliability, an installed-data migration, a real app
rollback, or physical device acceptance. In particular, schema-1-only builds
cannot load or rewrite the schema-2 Companion Tools envelope introduced by
#286. Do not downgrade an account that has written schema 2 into an older app.
Keep upgrade/data-compatibility trials in disposable accounts with fictional
records. Never restore or wipe the owner's real encrypted memories for QA.

## Installed Android preflight (read-only)

The verified #285 preview pair uses application ID `com.neurocompanion.app`:
version 816 signer
`879a0217985a4cc483040aec4e66db59b4a46ba76dcb981470457748c9ce0a2f`
and version 818 signer
`649da1718c5c6f354f0db314fe14ea3fb53aed982fda128461877032d034b0ed`.
That pair cannot update in place. Neither identifies the currently installed
Samsung app; each new debug build also needs its own signature inspection.

On an already authorized ADB connection, choose the Samsung's exact serial.
Read `adb -s SERIAL shell getprop ro.product.model` and
`adb -s SERIAL shell pm path com.neurocompanion.app`. Pull only the returned
base APK (application code, not app data) into a private temporary directory:
`adb -s SERIAL pull RETURNED_BASE_APK_PATH installed-neura.apk`.
Do not enable debugging, clear data, uninstall, replace the installation or
read the app's private directories as part of this preflight.

With Android SDK Build Tools available, run:

```sh
python tools/release/check_android_update.py --build-tools BUILD_TOOLS_DIRECTORY installed-neura.apk CANDIDATE.apk
```

Retain the JSON and exit code. Exit 0 confirms signature/app-ID/version
preconditions only; 1 is a blocker; 2 is incomplete inspection. When blocked,
preserve the installed app. Use a separate disposable Android user/device for
first-launch testing rather than uninstalling to work around a certificate
mismatch. Do not publish the installed APK or device identifiers.

## Physical acceptance: NOT RUN

The code and CI worker cannot certify the owner's hardware without a connected
target. Record all observations against the exact new package, using the
existing [Windows first acceptance](WINDOWS_FIRST_ACCEPTANCE.md) and
[local-model guidance](NEURA_OLLAMA_CHAT.md). A new ZIP folder does not isolate
shared app data: use a separate standard Windows account without imported
memories. Keep the regular account, installation and selected avatar intact.

| Trial | Required record | Initial result |
| --- | --- | --- |
| Windows 5 cold + 5 warm starts | Exact EXE/ZIP hashes; launch-to-visible-and-responsive time; actual main-menu appearance; first failure | NOT RUN |
| Windows 10 minutes / at least 10 completed offline turns | Synthetic prompts; transcription separately from answer; first visible/spoken sentence and final reply latency | NOT RUN |
| Low-RAM performance | Total/available RAM and whole Neura/sidecar/Ollama/runner working set; peak pressure, paging and UI stalls; cold vs resident model | NOT RUN |
| Stop, interruption, background and Safe Mode | Capture off, cancelled generation, no stale text/speech, no automatic listening restart; restart/recovery | NOT RUN |
| Voice and notes | Installed local voice name+locale, speed persistence, doubtful-text correction then explicit Send, newer notes surviving delayed saves | NOT RUN |
| Disposable data upgrade | Fictional notes/commitments/corrections retained and isolated; current keys; failed writes/cleanup reported honestly | NOT RUN |
| Samsung SM-S366V / Android 16 | Installed/candidate signer+version preflight; five cold/five warm launches; main menu; crash/blank-screen logs if needed | NOT RUN |

Use only the existing compatible local Qwen3 4B setup and synthetic material.
Keep cloud processing and background capture off. The initial 4B admission
requires at least 7 GiB physical RAM and 3.5 GiB available; use the current
resident-model policy, never lower the gates or install a different model to
force a pass. Safe Mode always keeps microphones off. Do not count a launch
sentinel, hosted tests, generated art or simulated notification calls as an
observed device result. Stop a trial if capture cannot be confirmed off.
