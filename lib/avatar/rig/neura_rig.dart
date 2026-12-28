// lib/avatar/rig/neura_rig.dart
//
// Neura's live 2D rig. Her painting is cut into cape, legs, arms and body
// (tools/build_neura_rig.py). This file bends those parts into a pose and
// writes one triangle mesh per frame; the view only has to draw it.
//
// Joints swing in depth and are projected through a camera that looks slightly
// down, so a forward foot sits lower and larger. Every change of activity
// moves through damped springs, so she eases between walking, listening,
// thinking and speaking instead of snapping.
//
// Pure Dart (no Flutter) so poses can be unit-tested and inspected offline.
// Presentation only: it receives an activity and mouth shape, never content.

import 'dart:math' as math;
import 'dart:typed_data';

/// What her body is doing. Idle is a walk on the spot.
enum NeuraRigActivity { walking, listening, thinking, speaking, concerned }

/// Painted mouth shapes, in atlas order. [rest] is the original painting.
enum NeuraRigMouth { rest, pressed, small, open, wide, round, teeth }

/// Painted eye states, in atlas order. [open] is the original painting.
enum NeuraRigEyes { open, half, closed, left, right, up }

const int kNeuraRigAtlasWidth = 1024;
const int kNeuraRigAtlasHeight = 1128;

/// The canvas every pose is expressed in: her full-body artwork.
const double kNeuraRigArtWidth = 1100;
const double kNeuraRigArtHeight = 1500;

const double _mid = 548.5;
const double _hip = 720, _knee = 935, _ankle = 1190, _sole = 1306;
const double _thighLength = 215, _shinLength = 255;
const double _neck = 405;
const double _shoulder = 58.5; // distance of the arm root from the midline
final double _cosPitch = math.cos(13 * math.pi / 180);
final double _sinPitch = math.sin(13 * math.pi / 180);

double _smooth(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

double _rad(double degrees) => degrees * math.pi / 180;

double _bump(double t, double centre, double width) {
  final d = (t - centre + 0.5) % 1 - 0.5;
  return math.exp(-(d / width) * (d / width));
}

/// Screen height covered per unit of a hanging limb swung by [angle].
double _drop(double angle) =>
    math.cos(angle) * _cosPitch + math.sin(angle) * _sinPitch;

/// Critically damped channel: smooth, and never overshoots into a wobble.
class _Channel {
  _Channel(this.hz);
  final double hz;
  double value = 0, velocity = 0, target = 0;

  void step(double dt) {
    final w = 2 * math.pi * hz;
    velocity += (w * w * (target - value) - 2 * w * velocity) * dt;
    value += velocity * dt;
  }

  void snap() {
    value = target;
    velocity = 0;
  }
}

class _Arm {
  /// Angle away from her side, degrees.
  final out = _Channel(1.5);

  /// Upper-arm swing in depth, degrees (+ is forward).
  final swing = _Channel(1.5);

  /// Elbow turn on screen, degrees (+ is towards her, - is outwards).
  final elbow = _Channel(1.4);

  /// Forearm swing in depth, degrees.
  final fore = _Channel(1.5);

  late final all = [out, swing, elbow, fore];

  void aim(double o, double s, double e, double f) {
    out.target = o;
    swing.target = s;
    elbow.target = e;
    fore.target = f;
  }
}

class _Grid {
  _Grid(this.first, this.columns, this.rows, this.x, this.y);
  final int first, columns, rows;
  final Float64List x, y; // painting coordinates
}

class NeuraRig {
  NeuraRig({math.Random? random}) : _random = random ?? math.Random() {
    _cape = _addGrid(296, 460, 506, 796, 0, 0, 22);
    _legs = [
      _addGrid(446, 636, 106, 676, 510, 0, 16),
      _addGrid(545, 636, 106, 676, 620, 0, 16),
    ];
    _arms = [
      _addGrid(112, 384, 378, 120, 510, 680, 11),
      _addGrid(607, 384, 378, 120, 510, 804, 11),
    ];
    _body = _addGrid(444, 184, 209, 560, 730, 0, 16);
    _eyeQuad = _addGrid(514, 308, 72, 20, 0, 0, 72);
    _mouthQuad = _addGrid(530, 342, 40, 22, 0, 0, 40);
    positions = Float32List(_points.length);
    textureCoordinates = Float32List.fromList(_uv);
    colors = Int32List(_points.length ~/ 2);
    _indices = Uint16List(_quads * 6 + _armQuads * 6);
    reset();
  }

  final math.Random _random;
  final List<double> _points = [];
  final List<double> _uv = [];
  int _quads = 0;
  int _armQuads = 0;

  late final _Grid _cape, _body, _eyeQuad, _mouthQuad;
  late final List<_Grid> _legs, _arms;

  /// Mesh for the current pose: x, y pairs in artwork coordinates.
  late final Float32List positions;
  late final Float32List textureCoordinates;

  /// ARGB light multiplied into each vertex.
  late final Int32List colors;
  late final Uint16List _indices;
  int _indexCount = 0;

  /// Triangles in back-to-front order.
  Uint16List get indices => Uint16List.sublistView(_indices, 0, _indexCount);

  // Inputs.
  NeuraRigActivity activity = NeuraRigActivity.walking;
  NeuraRigMouth mouth = NeuraRigMouth.rest;

  /// Room light, multiplied over her as red, green and blue (0..1).
  double lightRed = 1, lightGreen = 1, lightBlue = 1;

  // Springs.
  final _walk = _Channel(1.3);
  final _headTilt = _Channel(1.2);
  final _headX = _Channel(1.2);
  final _headY = _Channel(1.6);
  final _lean = _Channel(0.9);
  final _armPose = [_Arm(), _Arm()];
  late final List<_Channel> _channels = [
    _walk,
    _headTilt,
    _headX,
    _headY,
    _lean,
    for (final a in _armPose) ...a.all,
  ];

  double _clock = 0;
  double _stride = 0;
  double _blink = -1; // seconds since the lids started to fall
  double _nextBlink = 2;
  double _glance = 0; // seconds left
  NeuraRigEyes _glanceTo = NeuraRigEyes.left;
  double _nextGlance = 4;
  double _nextGesture = 0;
  double _wave = 0; // seconds left

  NeuraRigEyes _eyes = NeuraRigEyes.open;
  NeuraRigEyes get eyes => _eyes;
  double get walkAmount => _walk.value;
  double get clock => _clock;

  /// Where her glowing heart is in the current pose.
  double heartX = _mid, heartY = 480;

  /// Her hands: x, y of the image-left one, then of the image-right one.
  final Float64List hands = Float64List(4);

  static const _blinkSeconds = 0.2;
  static const _strideSeconds = 1.2;
  static const _waveSeconds = 2.2;

  /// Standing at rest with both arms down.
  void reset() {
    _clock = _stride = _glance = _wave = 0;
    _blink = -1;
    _nextBlink = 2;
    _nextGlance = 4;
    _nextGesture = 0;
    activity = NeuraRigActivity.walking;
    mouth = NeuraRigMouth.rest;
    for (final c in _channels) {
      c.target = 0;
      c.snap();
    }
    for (final a in _armPose) {
      a.aim(9, 0, 6, 9);
      for (final c in a.all) {
        c.snap();
      }
    }
    _eyes = NeuraRigEyes.open;
    _build();
  }

  /// Blink now, unless she is already mid-blink.
  void blink() {
    if (_blink < 0) _blink = 0;
  }

  /// Raise a hand and wave once.
  void wave() => _wave = _waveSeconds;

  /// Advance by [dt] seconds and rebuild the mesh.
  void update(double dt) {
    if (!dt.isFinite || dt <= 0) return;
    dt = math.min(dt, 0.1);
    _clock += dt;
    _wave = math.max(0, _wave - dt);
    _aim(dt);
    final steps = (dt * 120).ceil();
    for (var i = 0; i < steps; i++) {
      for (final c in _channels) {
        c.step(dt / steps);
      }
    }
    if (_walk.value > 0.02 || activity == NeuraRigActivity.walking) {
      _stride = (_stride + dt / _strideSeconds) % 1;
    }
    _face(dt);
    _build();
  }

  // ── Intent ────────────────────────────────────────────────────────────────

  void _aim(double dt) {
    final left = _armPose[0], right = _armPose[1];
    _walk.target = activity == NeuraRigActivity.walking && _wave == 0 ? 1 : 0;
    var tilt = 0.0, x = 0.0, y = 0.0, lean = 0.0;
    switch (activity) {
      case NeuraRigActivity.walking:
        left.aim(9, 0, 6, 9);
        right.aim(9, 0, 6, 9);
      case NeuraRigActivity.listening:
        // Hand on her heart, head inclined, small attentive nods.
        tilt = 5 + 1.2 * math.sin(_clock * 0.8);
        x = 3;
        lean = 3;
        y = 3 * math.pow(math.max(0, math.sin(_clock * 1.1)), 12).toDouble();
        left.aim(15, 14, 147, 4);
        right.aim(9, 2, 8, 12);
      case NeuraRigActivity.thinking:
        // One arm across her waist, the other hand raised to her chin.
        tilt = -5 + 1.5 * math.sin(_clock * 0.7);
        x = -2;
        lean = -3;
        left.aim(15, 8, 100, 20);
        right.aim(12, 50, 163 + 2 * math.sin(_clock * 1.3), -42);
      case NeuraRigActivity.speaking:
        tilt = 2.2 * math.sin(_clock * 0.9) + 1.2 * math.sin(_clock * 1.7);
        x = 2 * math.sin(_clock * 0.6);
        y = mouth == NeuraRigMouth.wide ? 1.5 : 0;
        lean = 3 * math.sin(_clock * 0.45);
        _nextGesture -= dt;
        if (_nextGesture <= 0) _gesture(left, right);
      case NeuraRigActivity.concerned:
        tilt = 4;
        y = 4;
        left.aim(12, 6, 80, 24);
        right.aim(12, 6, 80, 24);
    }
    if (activity != NeuraRigActivity.speaking) _nextGesture = 0;
    if (_wave > 0) {
      // Arm out to the side, forearm up, hand swinging from the elbow.
      right.aim(42, 0, -128 + 15 * math.sin(_clock * 11), 8);
      tilt = 4;
    }
    _headTilt.target = tilt;
    _headX.target = x;
    _headY.target = y;
    _lean.target = lean;
  }

  /// Pick the next open-handed talking gesture.
  void _gesture(_Arm left, _Arm right) {
    void place(_Arm arm, bool raised) {
      if (!raised) {
        arm.aim(9, 2, 6, 12);
      } else if (_random.nextDouble() < 0.4) {
        // Hand turned in, in front of her.
        arm.aim(12, 16, 88 + 34 * _random.nextDouble(), 26);
      } else {
        // Palm open to the side.
        arm.aim(8, 16, -(48 + 42 * _random.nextDouble()), 36);
      }
    }

    final both = _random.nextDouble();
    place(left, both < 0.72);
    place(right, both > 0.28);
    _nextGesture = 0.9 + 1.3 * _random.nextDouble();
  }

  void _face(double dt) {
    if (_blink >= 0) {
      _blink += dt;
      if (_blink > _blinkSeconds) {
        _blink = -1;
        // Now and then a quick double blink.
        _nextBlink =
            _random.nextDouble() < 0.15 ? 0.15 : 2 + 3.5 * _random.nextDouble();
      }
    } else {
      _nextBlink -= dt;
      if (_nextBlink <= 0) blink();
    }

    _glance = math.max(0, _glance - dt);
    _nextGlance -= dt;
    if (_nextGlance <= 0) {
      final thinking = activity == NeuraRigActivity.thinking;
      // She holds eye contact while listening and mostly while speaking.
      if (activity != NeuraRigActivity.listening) {
        _glance = thinking ? 1.8 : 0.5 + 0.6 * _random.nextDouble();
        _glanceTo = thinking && _random.nextDouble() < 0.75
            ? NeuraRigEyes.up
            : _random.nextBool()
                ? NeuraRigEyes.left
                : NeuraRigEyes.right;
      }
      _nextGlance = _glance +
          (thinking ? 0.6 : 3.0) +
          (thinking ? 1.2 : 4.5) * _random.nextDouble();
    }

    if (_blink >= 0) {
      final u = _blink / _blinkSeconds;
      _eyes = u < 0.22 || u > 0.7 ? NeuraRigEyes.half : NeuraRigEyes.closed;
    } else if (_glance > 0 && activity != NeuraRigActivity.listening) {
      _eyes = _glanceTo;
    } else {
      _eyes = NeuraRigEyes.open;
    }
  }

  // ── Mesh ──────────────────────────────────────────────────────────────────

  _Grid _addGrid(
    double x,
    double y,
    double width,
    double height,
    double u,
    double v,
    double step,
  ) {
    final columns = (width / step).round() + 1;
    final rows = math.max(2, (height / step).round() + 1);
    final first = _points.length ~/ 2;
    final gx = Float64List(columns * rows), gy = Float64List(columns * rows);
    // Columns first, so an arm draws from the shoulder to the hand.
    for (var i = 0; i < columns; i++) {
      for (var j = 0; j < rows; j++) {
        final dx = width * i / (columns - 1), dy = height * j / (rows - 1);
        gx[i * rows + j] = x + dx;
        gy[i * rows + j] = y + dy;
        _points
          ..add(x + dx)
          ..add(y + dy);
        _uv
          ..add(u + dx)
          ..add(v + dy);
      }
    }
    final quads = (columns - 1) * (rows - 1);
    _quads += quads;
    if (height == 120) _armQuads += quads; // arms may be drawn in two passes
    return _Grid(first, columns, rows, gx, gy);
  }

  void _put(int vertex, double x, double y, double light) {
    positions[vertex * 2] = x;
    positions[vertex * 2 + 1] = y;
    int channel(double tint) =>
        (255 * tint * light).round().clamp(0, 255).toInt();
    colors[vertex] = 0xFF000000 |
        channel(lightRed) << 16 |
        channel(lightGreen) << 8 |
        channel(lightBlue);
  }

  void _emit(_Grid g, {int from = 0, int? to, bool reverse = false}) {
    final last = to ?? g.columns - 1;
    for (var n = from; n < last; n++) {
      final i = reverse ? last - 1 - (n - from) : n;
      for (var j = 0; j < g.rows - 1; j++) {
        final a = g.first + i * g.rows + j, b = a + g.rows;
        _triangle(a, b, b + 1);
        _triangle(a, b + 1, a + 1);
      }
    }
  }

  void _triangle(int a, int b, int c) {
    final p = positions;
    final area = (p[b * 2] - p[a * 2]) * (p[c * 2 + 1] - p[a * 2 + 1]) -
        (p[b * 2 + 1] - p[a * 2 + 1]) * (p[c * 2] - p[a * 2]);
    if (area <= 0) return; // folded away inside a bent elbow
    _indices[_indexCount++] = a;
    _indices[_indexCount++] = b;
    _indices[_indexCount++] = c;
  }

  void _build() {
    _indexCount = 0;
    final walk = _walk.value.clamp(0.0, 1.0);
    final wave = 2 * math.pi * _stride;
    final breath = math.sin(_clock * 1.7);
    final phases = [_stride, (_stride + 0.5) % 1];

    // Hip, knee and foot angles per leg; phase 0 is heel strike.
    final hips = [0.0, 0.0], knees = [0.0, 0.0], feet = [0.0, 0.0];
    var reach = 0.0;
    for (var side = 0; side < 2; side++) {
      final t = phases[side];
      hips[side] = _rad(3 + 21 * math.cos(2 * math.pi * t)) * walk;
      knees[side] =
          _rad(5 + 11 * _bump(t, 0.14, 0.09) + 54 * _bump(t, 0.73, 0.13)) *
              walk;
      feet[side] =
          _rad(12 * _bump(t, 0, 0.08) - 42 * _bump(t, 0.62, 0.10)) * walk;
      reach = math.max(
        reach,
        _thighLength * math.cos(hips[side]) +
            _shinLength * math.cos(hips[side] - knees[side]),
      );
    }
    // The planted leg sets her height and takes her weight.
    final bob = 0.7 * (_thighLength + _shinLength - reach);
    final idle = (1 - walk) * 3 * math.sin(_clock * 0.55);
    final sway = -9 * walk * math.sin(wave) + idle + _lean.value;
    final roll = _rad(1.7) * walk * math.sin(wave) + idle * 0.0012;
    final chest = -_rad(1.5) * walk * math.sin(wave);

    var tx = 0.0, ty = 0.0;
    // Pelvis tilts with the step, chest counters it, head stays level.
    void torso(double x, double y) {
      final up = _smooth(690, 520, y);
      final turn = roll * (1 - up) + chest * up * _smooth(330, 420, y);
      final rise = _smooth(720, 420, y);
      final lean = sway * (1 - 0.55 * rise) + _lean.value * rise;
      final swell = math.exp(-math.pow((y - 490) / 70, 2)) * breath * 0.010;
      tx = x + lean - (y - 700) * turn * 0.35 + (x - _mid) * swell;
      ty = y + bob + (x - _mid) * turn - breath * 1.6 * _smooth(640, 430, y);
    }

    final tilt = _rad(_headTilt.value);
    final cosTilt = math.cos(tilt), sinTilt = math.sin(tilt);
    void head(double x, double y) {
      torso(_mid, _neck);
      final nx = tx, ny = ty;
      torso(x, y);
      final w = _smooth(414, 366, y);
      if (w == 0) return;
      final dx = tx - nx, dy = ty - ny;
      final hx = nx + dx * cosTilt - dy * sinTilt + _headX.value;
      final hy = ny + dx * sinTilt + dy * cosTilt + _headY.value;
      tx += (hx - tx) * w;
      ty += (hy - ty) * w;
    }

    // Cape: swings with her stride, and drifts in a light breeze at rest.
    for (var n = 0; n < _cape.x.length; n++) {
      final x = _cape.x[n], y = _cape.y[n];
      final hang = _smooth(470, 1240, y);
      final across = (x - _mid) / 60;
      final dx = hang *
          (walk *
                  (-13 * math.sin(wave - 1.1 * hang) +
                      5 * math.sin(2 * wave + across)) +
              4 * math.sin(_clock * 1.05 - 1.6 * hang + across * 0.7));
      final dy = hang *
          (walk * 5 * math.sin(2 * wave - 1 + across * 0.67) +
              1.5 * math.sin(_clock * 1.3 + across));
      torso(x, math.min(y, 560));
      _put(_cape.first + n, tx + dx, ty + math.max(y - 560, 0) + dy, 1);
    }
    _emit(_cape);

    // Legs, farther one first.
    final depth = [0.0, 0.0];
    for (var side = 0; side < 2; side++) {
      final sign = side == 0 ? -1.0 : 1.0;
      final hip = hips[side], bend = hips[side] - knees[side];
      final thigh = 1 + (_drop(hip) - _cosPitch);
      final shin = 1 + (_drop(bend) - _cosPitch);
      final toe = (1 - 0.55 * math.sin(feet[side])).clamp(0.8, 1.35);
      final kneeZ = _thighLength * math.sin(hip);
      final ankleZ = kneeZ + _shinLength * math.sin(bend);
      depth[side] = ankleZ;
      final cx = _mid + sign * 45.5;
      torso(cx, _hip);
      final hx = tx, hy = ty;
      final g = _legs[side];
      for (var n = 0; n < g.x.length; n++) {
        final x = g.x[n], y = g.y[n];
        final below = (y.clamp(_hip, _knee) - _hip) * thigh +
            (y.clamp(_knee, _ankle) - _knee) * shin +
            math.max(y - _ankle, 0) * toe;
        final z = y <= _hip
            ? 0.0
            : y <= _knee
                ? kneeZ * (y - _hip) / (_knee - _hip)
                : y <= _ankle
                    ? kneeZ + (ankleZ - kneeZ) * (y - _knee) / (_ankle - _knee)
                    : ankleZ + 20 * walk * (y - _ankle) / (_sole - _ankle);
        final down = _smooth(_hip, _sole, y);
        // Feet track towards her centre line and stay put as she sways.
        final centre = hx + down * (-sign * 11 * walk - sway);
        final size = 1 + 0.00055 * z;
        final w = _smooth(675, 790, y);
        torso(x, y);
        final px = tx + (centre + (x - cx) * size - tx) * w;
        final py = ty + (hy + below + math.min(y - _hip, 0) - ty) * w;
        final light = 1 + w * (0.0011 * z).clamp(-0.2, 0.0);
        _put(g.first + n, px, py, light);
      }
    }
    final back = depth[0] <= depth[1] ? 0 : 1;
    _emit(_legs[back]);
    _emit(_legs[1 - back]);

    for (var side = 0; side < 2; side++) {
      _bendArm(side, phases[side], walk, torso, () => (tx, ty));
      _emit(_arms[side], reverse: side == 0);
    }

    for (var n = 0; n < _body.x.length; n++) {
      head(_body.x[n], _body.y[n]);
      _put(_body.first + n, tx, ty, 1);
    }
    _emit(_body);
    head(_mid, 480);
    heartX = tx;
    heartY = ty;

    _tile(_eyeQuad, _eyes.index - 1, _eyeTiles, 288, 80, head, () => (tx, ty));
    _tile(
      _mouthQuad,
      mouth.index - 1,
      _mouthTiles,
      160,
      88,
      head,
      () => (tx, ty),
    );

    // Forearms again, so a raised hand passes in front of her body. Beside
    // her they land on exactly the same pixels.
    for (var side = 0; side < 2; side++) {
      final g = _arms[side];
      const root = 9; // columns nearest the shoulder stay behind her
      if (side == 0) {
        _emit(g, to: g.columns - 1 - root, reverse: true);
      } else {
        _emit(g, from: root);
      }
    }
  }

  static const _eyeTiles = [
    [4.0, 800.0],
    [4.0, 880.0],
    [360.0, 940.0],
    [730.0, 580.0],
    [660.0, 940.0],
  ];
  static const _mouthTiles = [
    [4.0, 1036.0],
    [172.0, 1036.0],
    [340.0, 1036.0],
    [508.0, 1036.0],
    [676.0, 1036.0],
    [844.0, 1036.0],
  ];

  void _tile(
    _Grid g,
    int index,
    List<List<double>> tiles,
    double width,
    double height,
    void Function(double, double) place,
    (double, double) Function() placed,
  ) {
    if (index < 0) return;
    for (var n = 0; n < g.x.length; n++) {
      place(g.x[n], g.y[n]);
      final (x, y) = placed();
      final vertex = g.first + n;
      _put(vertex, x, y, 1);
      textureCoordinates[vertex * 2] =
          tiles[index][0] + width * (n ~/ g.rows) / (g.columns - 1);
      textureCoordinates[vertex * 2 + 1] =
          tiles[index][1] + height * (n % g.rows) / (g.rows - 1);
    }
    _emit(g);
  }

  static const _armSamples = 400;
  final _armX = Float64List(_armSamples);
  final _armY = Float64List(_armSamples);
  final _armZ = Float64List(_armSamples);
  final _armAngle = Float64List(_armSamples);

  void _bendArm(
    int side,
    double phase,
    double walk,
    void Function(double, double) torso,
    (double, double) Function() placed,
  ) {
    final sign = side == 0 ? -1.0 : 1.0;
    final pose = _armPose[side];
    final swing = -math.cos(2 * math.pi * (phase - 0.03));
    final upper = _rad(pose.swing.value + (2 + 19 * swing) * walk);
    final fore = upper + _rad(pose.fore.value + (13 + 11 * swing) * walk);
    final out = _rad(pose.out.value), elbow = _rad(pose.elbow.value);

    // March along the arm from shoulder to fingertip. The painted arm already
    // slopes down by 8 degrees; the shoulder turns it the rest of the way.
    var x = 0.0, y = 0.0, z = 0.0;
    for (var s = 0; s < _armSamples; s++) {
      final at = s.toDouble();
      final heading = _rad(8) * _smooth(0, 44, at) +
          _smooth(0, 44, at) * (math.pi / 2 - out - _rad(8)) +
          _smooth(108, 192, at) * elbow;
      final hang = _smooth(25, 60, at);
      final deep = (upper + (fore - upper) * _smooth(120, 180, at)) * hang;
      final dx = math.cos(heading) * math.cos(deep);
      final dy =
          math.sin(heading) * math.cos(deep) + math.sin(deep) * _sinPitch;
      x += dx;
      y += dy;
      z += math.sin(deep);
      _armX[s] = x;
      _armY[s] = y;
      _armZ[s] = z;
      _armAngle[s] = math.atan2(dy, dx);
    }
    // Keep the angle continuous when a forearm folds past straight up.
    for (var s = 1; s < _armSamples; s++) {
      while (_armAngle[s] - _armAngle[s - 1] > math.pi) {
        _armAngle[s] -= 2 * math.pi;
      }
      while (_armAngle[s] - _armAngle[s - 1] < -math.pi) {
        _armAngle[s] += 2 * math.pi;
      }
    }

    torso(_mid + sign * _shoulder, 437);
    final (ox, oy) = placed();
    hands[side * 2] = ox + sign * _armX[320];
    hands[side * 2 + 1] = oy + _armY[320];
    final g = _arms[side];
    for (var n = 0; n < g.x.length; n++) {
      final along = ((g.x[n] - (_mid + sign * _shoulder)) * sign)
          .clamp(0.0, _armSamples - 1.0);
      final s = along.round();
      var v = g.y[n] - (437 + 0.135 * along);
      // A painted T-pose deltoid is too bulky once the arm hangs.
      if (v < 0) {
        v *= 1 - 0.24 * _smooth(0, 25, along) * _smooth(105, 50, along);
      }
      final size = 1 + 0.0007 * _armZ[s];
      final angle = _armAngle[s];
      _put(
        g.first + n,
        ox + sign * (_armX[s] - v * math.sin(angle) * size),
        oy + _armY[s] + v * math.cos(angle) * size,
        1 + (0.0009 * _armZ[s]).clamp(-0.12, 0.0),
      );
    }
  }
}
