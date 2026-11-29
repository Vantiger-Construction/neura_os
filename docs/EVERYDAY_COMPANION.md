# Everyday Companion

These are the second ten approved companion upgrades, based on merged PR #284
at `964416a18912510c8207b1a24c73ee02f1363d99` (complete tree
`c53e50c58d79d050b571a1883404604b0eb3acf5`). Open **Companion Tools →
Everyday Companion**, or **Chat options → Everyday Companion**. Chat also has
a support-choice button beside its composer. Creating this code does not
install it on a laptop or phone.

## What each upgrade does

| Upgrade | Implemented behavior | Authority and limits |
| --- | --- | --- |
| Understand Me First | Ask for tentative reflection and one clarifying question before advice. **That’s right — continue** fills a new, unsent draft and leaves clarification mode. Typing lets the person clarify instead. | Clarification advertises no tools and provides no action handler. Generated reflection quality needs actual-model acceptance; prompt instructions cannot establish understanding. Guided replies on devices without a model ask an explicit question and identify themselves as guided support. |
| Choose the Support You Need | Choose Listen, Comfort, Plan or Another Perspective, change the choice during a conversation, and use it in local or separately approved cloud replies. | These are session controls, not stored personal conclusions. Listen and Comfort also disable tool use. Existing guardrails, Stop and exact action approvals remain controlling. |
| Life Chapters | Explicitly review saved tools; author, edit or delete a temporary circumstance with a review date. Select one chapter for a single local reply. | A chapter past its review date cannot enter a reply. Opening the care hub does not decrypt saved tools. Chapters never become ordinary companion notes automatically. |
| Plans That Match Your Energy | Preview Low, Medium or High energy versions, keeping one, three or up to eight unfinished steps. Apply explicitly, retain completed work and show postponed steps. Undo restores the prior steps and progress. | Changes revoke plan approval. Rest remains a valid choice. Active plus postponed steps remain bounded to eight. Existing task transfer includes postponed steps as unfinished work, with no inherited approval. |
| Follow Up on What Matters | Review a topic and future date/time, save it, talk about a due topic using an unsent draft, postpone by one day, mark done or delete it. Completed topics remain deletable. Optional one-time device reminders work through the existing notification dependency on Windows/Android. | Notifications contain a generic invitation only, never the private topic or a conversation payload. Android asks for notification permission only after the person explicitly requests a device reminder. Scheduling receipts and unconfirmed setup are distinguished; delivery depends on the OS. |
| Learn What Actually Helps | Explicitly record a situation, an approach and Helped/Unsure/Did not help. Review or delete reports and choose one as context for a local reply. | This is user-reported feedback, not trained weights, a causal finding or a treatment recommendation. No chats, journals or ratings are silently converted to these records. |
| Untangle This With Me | Write what happened, what is assumed, what is needed and one thing within the person’s influence. Review the combined reflection and optionally open it as an unsent chat draft. | Writing stays transient; editing invalidates the reviewed reflection. Navigation, background, profile, privacy and safety transitions clear it and replace editor undo state. No feelings or facts are filled in by inference. |
| Low-Demand Companion Mode | Short-reply guidance, one-question guidance, captions and initially muted speech; hide optional attachment and saved-memory controls. Local replies use a smaller 80-token output cap. | The person can leave the mode or explicitly request voice. Opening it does not start capture or inference. Model/provider selection and RAM admission limits do not change. |
| Resolve Conflicting Memories | Select two reviewed notes to compare their statements and dates. Keep both, review either as outdated or correct the second note. | The person identifies a suspected conflict; Neura does not declare either statement true. Mutations use the existing fresh memory permission and exact confirmation. Revocation redacts an open comparison and removes change buttons. |
| Complete Tool Support in Five Languages | English, Spanish, Italian, German and French tool labels, help, save/delete/review controls, guided practice, scenario drafts, cloud approval labels and new care controls. The language enum persists locally. Dates, time display and comparison decimals follow the selected tool language; Material date/time dialogs use SDK localization. | Authored text, source quotations, model/voice names and request fingerprints remain exact. The general app has other legacy English surfaces outside these tools. This does not install recognition or synthesis languages, translate saved personal writing or establish physical speech quality. |

## Conversational drafts and language

The existing routine-teaching request now accepts all five languages. For example:

- `Neura, when I say help me prepare, guide me through choose a book then open it`
- `Neura, cuando diga ayúdame a preparar, guíame por elegir un libro luego abrirlo`
- `Neura, quando dico aiutami a preparare, guidami attraverso scegliere un libro poi aprirlo`
- `Neura, wenn ich sage hilf mir vorbereiten, führe mich durch ein Buch wählen dann öffnen`
- `Neura, quand je dis aide-moi à préparer, guide-moi pour choisir un livre puis l’ouvrir`

`Neura, ask me tomorrow how that conversation went` opens an unsaved follow-up
proposal for tomorrow at 9 am. Equivalent addressed prefixes are
`pregúntame mañana`, `chiedimi domani`, `frag mich morgen` and
`demande-moi demain`. Review the actual topic and time, then Save. A spoken time
after those prefixes is deliberately not inferred; use the date/time picker.
Quoted or unaddressed requests do not match. Crisis language uses the ordinary
support path instead of opening a follow-up draft. Recognition alone never saves
or schedules anything.

Selected-document month names and action-word candidates cover all five languages.
Numeric date order and amounts remain as written. Matches are candidates, not
verified deadlines. Model explanations and practice replies receive the selected
language instruction; their actual quality still needs language-speaker review.
The selected tool language is separate from installed recognizer and voice choices.

## Persistence and privacy

Life chapters, follow-ups and feedback share the existing OS-key-backed AES-GCM
tool envelope, `neura.companion_tools.authored.v1`. Its schema is now version 2;
version 1 loads without replacing routines, decisions or bookmarks. Each of the
six collections is bounded to 20 unique records and the existing 400,000-character
encrypted-envelope cap remains. Documents, reflections and practice transcripts
are absent from this store. An older application that only understands schema 1
will refuse to load schema 2; it should not be used to rewrite this envelope.

Writes keep the existing direct-gesture, loaded-view, one-use, two-minute,
owner/revision/session/route-bound permit. Saving an old tool preserves every new
collection. Failure invalidates the review instead of silently replacing records.
Notification cancellation precedes deleting its follow-up, keeping the record
available when cancellation fails. Scheduling first persists the request, then
records a confirmed scheduling receipt only after the native call and a verified
second encrypted write. An uncertain result stays explicitly unconfirmed.

One selected chapter and/or feedback record can enter one local reply within a
900-byte UTF-8 selection cap and the existing conversation budget. The selection
expires after two minutes, is invalidated by owner changes and safety/background
boundaries, and cannot be consumed twice. Its owner listener and expiry check can
cancel an active generation. Selected content goes through the input guardrails
as untrusted data. It cannot grant tool, memory or cloud permissions. Derived
replies remain part of visible history and retain the existing private-context
restrictions if the person later approves a cloud request.

The locale preference and notification-used marker contain only an enum/boolean.
No topic enters the notification system or telemetry. Android adds only
`POST_NOTIFICATIONS`, normal `RECEIVE_BOOT_COMPLETED`, the plugin’s non-exported
scheduled/boot receivers, and a local notification icon. The boot receiver restores
only explicitly scheduled generic reminders; it does not launch conversation,
open private records or start a microphone/model. Exact-alarm permission is not
requested. Nighttime avoidance moves proposed reminders between 10 pm and 8 am to
8 am and shows that time before saving. Device battery settings, permissions and
clock changes still require physical acceptance.

Android dependency validation records the intentional additional boot permission
with an exact old/new source-manifest SHA-256 pair and a single-permission delta
in `tools/android_validation/everyday_companion_permissions.json`. The notification
plugin already declares notification permission. Unexpected additions, removals,
different manifests, application identity, SDK or ABI changes still fail; the
receipt identifies the reviewed transition instead of claiming unchanged permissions.

Safe Mode, recovery, profile and privacy transitions cancel notification work.
Startup in a restricted state cleans up prior schedules. Full wipe suspends and
drains tool, locale and notification operations before deletion. Failed reminder
cleanup stops deletion and preserves its retry marker and encrypted records;
an incomplete wipe never becomes a successful retry merely because a marker was
cleared. Normal foreground return performs no automatic recall or capture.

The only dependency declaration change promotes the already locked Flutter SDK
`flutter_localizations` dependency from transitive to direct. No package versions,
model downloads, event/action schemas, repository settings or installed devices
are changed.

## Verification and device acceptance

Synthetic regressions exercise version migration, production encryption/restart,
preservation of old/new collections, admission/expiry/revocation, delayed saves,
notification failure/cancellation and wipe ordering. Chat integration verifies
support instructions, silent entry and the explicit continuation draft. Widget
tests cover memory comparison redaction, transient editor clearing and all five
languages on a narrow screen with enlarged text. Translation tests preserve every
placeholder and keep inserted personal text literal.

Run the branch-pinned Flutter 3.47.9 / Dart 3.13.7 with analytics suppressed:

```sh
flutter pub get --enforce-lockfile
flutter analyze --fatal-infos
flutter test --no-pub --concurrency 2 --timeout 2m
python3 tools/test_avatar_source_composition.py
python3 -m unittest discover -s tools/security -p 'test_*.py' -v
git diff --check
```

Hosted Windows and Android packaging must validate the exact published head.
Device acceptance is separate: all items below are **NOT RUN** in this workspace.

| Priority | Windows laptop around 8 GB / Samsung SM-S366V Android 16 acceptance |
| --- | --- |
| P0 | Start each support style, interrupt, check meaning, clarify and continue exactly once; confirm no unapproved tool executes. |
| P0 | Save fictional care records, restart, review them, then exercise a full wipe only in a disposable synthetic workspace. Simulate failed notification cancellation and verify a retry remains incomplete until cleanup succeeds. |
| P0 | Open a two-note comparison and a reflection, then use Safe Mode, privacy, background and profile boundaries; confirm private text and undo history cannot return. |
| P0 | Opt into a fictional reminder, grant/deny OS permission, postpone/cancel it, reboot, and verify a generic notification with no topic text. Test quiet-time adjustment, battery restrictions, Safe Mode and late platform completion. |
| P1 | Apply/undo all energy versions with completed work and postponed steps; transfer an approved fictional plan and review receiving-device progress. |
| P1 | Review tool labels, approval dialogs, routine teaching, document candidates and guided practice with speakers of all five languages. Verify actual installed voices/recognizers separately. |
| P1 | Compare ordinary and low-demand sessions with the same installed model; record first-response time, peak process RAM, screen-reader behavior and microphone stop latency. |

Record exact source/build identities, device/OS, voice/model identities and observed
results. Passing source tests or hosted compilation does not establish clinical
benefit, actual conversational understanding, OS delivery or physical performance.
