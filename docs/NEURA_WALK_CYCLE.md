# Neura walk cycle

No Rive or Lottie avatar is installed, so the default companion falls back to
`assets/images/neura_fullbody.png`. That artwork was a T-pose, which is what
the app showed. She now walks on the spot while motion is on, and stands with
both arms lowered when it is off.

![Rendered walk preview](previews/neura_walk_cycle.gif)

This is a rendered artwork preview, not a recording of the Windows app.

## Runtime behavior

- `NeuraWalkView` loops 24 frames in 1.2 seconds from one local atlas.
- Safe Mode, recovery, the Still preference, reduced motion, reduced effects,
  hidden routes and backgrounding show the standing art and release the atlas.
  So does a missing or invalid atlas.
- Frames are placed inside the original 1100 x 1500 art box. Her size and
  position do not change when she starts or stops.
- Shared body motion (breathing, gestures, mood) still applies on top.
- The desktop mascot is not changed.

The atlas is 2112 x 1728 pixels, 14.6 MB decoded (14,598,144 bytes), excluding
engine and GPU overhead. That is an image budget, not a memory measurement.

## Artwork

`tools/build_neura_walk_cycle.py` cuts the original painting into cape, legs,
body and arms and moves them with a front-view gait. The original T-pose is in
git history:

```sh
git show 4a6db8d:assets/images/neura_fullbody.png > /tmp/tpose.png
python3 tools/build_neura_walk_cycle.py --source /tmp/tpose.png \
  --preview docs/previews/neura_walk_cycle.gif
```

It is a 2D rig: she faces forward, and she cannot turn or walk across a room.
That needs frames rendered from the rigged 3D model, as the startup turntable
does.
