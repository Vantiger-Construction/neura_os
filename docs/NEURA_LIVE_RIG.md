# Neura's live rig

No Rive or Lottie avatar is installed, so the default companion uses her own
full-body painting. `NeuraLiveView` cuts it into parts and moves them live.

![Rendered pose preview](previews/neura_live_rig.jpg)

This is a rendered preview of the rig's output, not a recording of the app.

## What she does

| Shared body phase | Pose |
| --- | --- |
| idle | walks on the spot |
| listening | stops, hand on her heart, small nods, holds eye contact |
| thinking | hand to her chin, looks up and away |
| speaking | talks with her hands, mouth follows the shared visemes |
| error | stands with hands folded, head lowered |

She also blinks, glances around, breathes, and raises a hand for each accepted
`wave` gesture. Her heart beats and brightens while she speaks, light drifts
around her, and the current room gently tints her (`NeuraRoomLight`).

## Boundaries

- It reads the phase, viseme, mouth opening, wave count and blink count that the
  app already shares. It never receives text, audio or memories, and opens no
  microphone, model or network connection.
- Safe Mode, recovery, Still, reduced motion, reduced effects, hidden routes
  and backgrounding show the standing painting and release the artwork. So does
  a missing or invalid atlas.
- The atlas is 1024 x 1128 pixels, 4.6 MB decoded (4,620,288 bytes), excluding
  engine and GPU overhead. That replaces the 14.6 MB walk-cycle atlas. It is an
  image budget, not a memory measurement.

## Limits

She faces forward. Turning, sitting and walking between rooms need the rigged
3D model. Windows smoothness, CPU use and appearance still need checking on the
target laptop.

## Artwork

`lib/avatar/rig/neura_rig.dart` is pure Dart and holds every pose.
`tools/build_neura_rig.py` builds the atlas from the original painting:

```sh
git show 4a6db8d:assets/images/neura_fullbody.png > /tmp/tpose.png
python3 tools/build_neura_rig.py --source /tmp/tpose.png
```

The standing `neura_fullbody.png` was made by the earlier walk-cycle tool,
which is in git history at `8e3c7e3`.
