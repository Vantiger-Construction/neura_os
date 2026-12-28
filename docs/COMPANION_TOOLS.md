# Companion Tools

Ten approved companion improvements, built on the `Neura` branch at
`1458233ccbbdf967a51c53ab6ff1f1e5777bdedb` (PR #283). Open **Companion Tools**
from the main dashboard command list, or **Chat options → Companion Tools —
routines and more**. Existing chat tools, voice controls and preferences remain
available in their original locations.

The subsequent [Everyday Companion upgrades](EVERYDAY_COMPANION.md) add care
tools and five-language UI/teaching. They extend this envelope to schema 2,
preserve the original collections, and add optional Android/Windows reminder
delivery. The English-only and no-new-permission descriptions below record the
original PR #284 slice; see the new guide for current language and permission scope.

## Implemented behavior

| Addition | What the user can do | Boundaries and first-version scope |
| --- | --- | --- |
| Teach Neura My Way | Propose a routine in conversation, then review, save, edit and delete it; follow one step at a time. An exact `Neura, <phrase>` request opens a reviewed routine in chat. | 1–12 steps, 20 saved routines. Steps guide the user and cannot execute code, change devices, or grant memory/cloud access. Review the saved list again after a safety, privacy or lifecycle boundary. |
| Hear Me Right | Tap **That’s not what I meant** below chat to stop the reply, remove the mistaken turn and restore the last spoken sentence for editing. Compare a correction in the toolkit and open it as a draft. | No automatic resend or action replay. A subsequent typed turn removes the old repair target. Existing separately confirmed short-word learning is preserved. |
| Practice Room | Choose job interview, appointment or difficult-conversation templates, edit the role/goal, practise, stop, restart and request feedback. | Windows can explicitly use the installed local Ollama model. Guided prompts and self-review work without a model, including on Android; they are labelled as guided prompts rather than simulated replies. Existing explicitly approved cloud rehearsal stays separate from the new local toolkit entry. |
| Paperwork Companion | Paste text or select a UTF-8 TXT, MD, CSV or JSON file; review dates/amounts with source line numbers; tick suggested checklist items; optionally ask the installed Windows model for an explanation. | 32 KB selected text, no directory scanning or document persistence. PDF/image text must be copied into the editor. Matching action words/month names currently uses English; numeric dates and $, € and £ are recognized. Matches are candidates, not validated deadlines. Local model requests are limited to 6,000 UTF-8 bytes including the numbered source. Generated explanations need checking against that source. |
| Decision Desk | Enter 2–4 options and 1–5 priorities, weight each priority, rate options, keep unanswered questions and save/reopen a comparison. | Scores reflect user-entered ratings only. Missing ratings remain unknown and suppress all comparative scores. No inferred financial, medical or other outcome is claimed. |
| Pick Up Where We Left Off | Review a task title, progress and next step; save/edit/delete a bookmark; reopen it after restarting and resume as an editable chat draft. | 20 bookmarks. Chat never bulk-saves a transcript. Resuming neither sends the draft, warms a model, starts a microphone nor executes an action. |
| Why Do You Remember That? | Explicitly review companion notes and inspect their authored source, original date, confirmation date and status; correct, mark outdated or forget. | A saved statement is not independent verification. Outdated notes remain reviewable but are excluded from prompt recall, including after restart. Correcting a note makes it current again. Every review/change retains the existing separate, expiring memory permission. |
| Someone’s Here Mode | Use the persistent **Someone’s here** control to cover the entire workspace and remove its private content from painting, interaction and accessibility semantics. | Manual privacy cover, not account authentication. Active replies are cancelled, memory grants revoked, notes paused, capture and playback requests blocked. Reveal does not restart listening or replay speech. Physical audio shutdown still requires device acceptance. |
| Home Scene Rehearsal | Adjust virtual brightness, a thermostat target and curtains; review the proposed scene and undo the preview. Also available inside a Day Companion device-approval card. | No real state read or device change. A webhook’s automation cannot be inspected by Neura; the user must check that its actual targets match. Existing exact action selection, one-minute approval, local transport, cancellation and **Run once** remain controlling. |
| Smooth on My Device | Choose Balanced, Automatic or Economy; see the current content-free activity label. Economy pauses decorative avatar tickers; Automatic reduces effects while listening/thinking or under frame pressure. | Balanced preserves the default. Only the user’s chosen enum persists. Automatic uses a bounded 30-frame window and hysteresis, never records text or invents RAM/battery measurements. It does not change models, voices, memory admission limits or the bounded speech queue. |

For example: `Neura, when I say help me wind down, guide me through put the
book away then choose tomorrow’s first task.` This opens an editable proposal;
nothing is saved until the user chooses Save. Semicolons or “then” separate steps.

The new tool interface is English. User-authored routine phrases, bookmarks and
decision text accept Unicode. The existing five-language command catalogue and
voice/locale controls are unchanged. The addressed conversational repair shortcut
also accepts:

- `Neura, that's not what I meant.`
- `Neura, no es lo que quise decir.`
- `Neura, non è quello che intendevo.`
- `Neura, das habe ich nicht gemeint.`
- `Neura, ce n'est pas ce que je voulais dire.`

Quoted, partial, conditional and chained requests do not match these shortcuts.
Commands and device actions are never inferred from a document or routine step.

## Storage and cancellation

`CompanionToolsService` owns only explicitly saved routines, decisions and
bookmarks. `EncryptedCompanionToolsStore` uses production AES-GCM and requires the
existing OS-backed memory key. Its separate encrypted preference envelope is
`neura.companion_tools.authored.v1`, capped at 400,000 characters. It cannot load or
mutate owner records in profile sessions, Safe Mode, recovery, background or
under the privacy curtain. Documents and practice transcripts are transient.

A save needs a direct gesture, a successful prior review, a current foreground
route and a single-use permit bound to the owner, revision and session. Permits
expire after two minutes. Stores recheck the permit after key loading/encryption
and immediately before platform mutation. Failed or ambiguous writes invalidate
the loaded view and require a new review before another save.

Full wipe closes admission synchronously and drains all admitted tool operations,
including key loads, before deleting preferences and keys. A drain timeout is an
incomplete wipe, not success. Ordinary safety/profile/privacy transitions clear
the decrypted cache and revoke pending changes. The wipe gate stays closed for
that process. No new dependencies, native permissions, model downloads or cloud
fallbacks are introduced.

Implementation: `lib/companion_tools/`, with integration in dashboard navigation,
chat, rehearsal, companion memory, avatar motion, speech adapters and the existing
full-wipe service. No event/action schema changes.

## Verification and device acceptance

Synthetic regression tests cover encrypted persistence/restart, malformed records,
gesture/expiry/owner/revision checks, route and lifecycle cancellation, concurrent
writes, a wipe during an actual production-key write, retired-memory prompt
exclusion, all ten entry points, guided routines, document source references,
unknown decision ratings, virtual preview/undo, the privacy curtain’s semantics,
practice Stop and delayed replies, compact enlarged-text layouts, and frame policy.
Existing chat integration also checks speech correction, unsent bookmark drafts,
microphone cancellation and no speech replay after reveal.

Run with the branch-pinned Flutter 3.47.9 / Dart 3.13.7:

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test --no-pub --concurrency 2 --timeout 2m
python3 tools/test_avatar_source_composition.py
python3 -m unittest discover -s tools/security -p 'test_*.py' -v
git diff --check
```

Hosted Windows and Android packaging must check the actual PR head. Synthetic
callbacks and CI builds do not establish physical voice or performance results.
No physical test, installation, real-memory access, cloud inference, microphone
activation or home-device request is authorized merely by creating this PR.

| Priority | Physical acceptance | Windows laptop, about 8 GB | Samsung SM-S366V, Android 16 |
| --- | --- | --- | --- |
| P0 | Mishear a fictional sentence; repair, edit and send exactly once; verify the mistaken turn is absent. | Not run | Not run |
| P0 | Stop speech and capture with Someone’s Here; inject no further inputs; reveal and verify no automatic restart. Repeat with Safe Mode and backgrounding. | Not run | Not run |
| P0 | Create fictional routine/bookmark/decision, restart, review persistence, then test a full wipe in an isolated disposable workspace only. | Not run | Not run |
| P0 | Review a fictional note, mark outdated, restart and confirm prompt exclusion and correction/reactivation. | Not run | Not run |
| P1 | Run interview practice, Stop during reply and request feedback only after a fresh gesture. Check guided mode on devices without the Windows model runtime. | Not run | Not run |
| P1 | Select a text letter, compare numbered lines, tick candidate tasks and leave/reopen; the document must be gone. | Not run | Not run |
| P1 | Change decision weights; unknowns must not contribute guessed zeroes. Resume a bookmark and verify the draft stays unsent. | Not run | Not run |
| P1 | Rehearse a fictional home scene; preview must produce no device request. Verify the original approval expiry/cancel path before any separately authorized hardware trial. | Not run | Not run |
| P1 | Compare Balanced/Automatic/Economy with the same existing local model and fictional phrases. Record process RAM, first-response time, frame times and phone battery observations. | Unmeasured | Unmeasured |

Keep build SHA/tree, device/OS, installed voice/model identities, result, latency,
peak process RAM and any failure notes with each acceptance run. No measured
performance improvement or physical shutdown latency is claimed here.
