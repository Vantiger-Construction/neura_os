import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/avatar/rig/neura_rig.dart';

NeuraRig _rig(NeuraRigActivity activity, {double seconds = 2.5}) {
  final rig = NeuraRig(random: math.Random(4))..activity = activity;
  _run(rig, seconds);
  return rig;
}

void _run(NeuraRig rig, double seconds) {
  for (var i = 0; i < (seconds * 60).round(); i++) {
    rig.update(1 / 60);
  }
}

double _distance(NeuraRig a, NeuraRig b) {
  var most = 0.0;
  for (var i = 0; i < a.positions.length; i++) {
    most = math.max(most, (a.positions[i] - b.positions[i]).abs());
  }
  return most;
}

/// Both hands hang below her hips and close to her sides.
bool _armsDown(NeuraRig rig) => [0, 1].every(
      (side) =>
          rig.hands[side * 2 + 1] > 680 &&
          (rig.hands[side * 2] - 548.5).abs() < 180,
    );

void main() {
  test('every activity keeps a finite mesh inside her artwork', () {
    for (final activity in NeuraRigActivity.values) {
      final rig = NeuraRig(random: math.Random(1))..activity = activity;
      for (var i = 0; i < 900; i++) {
        if (i == 300) rig.wave();
        rig.update(1 / 60);
        for (final index in rig.indices) {
          final x = rig.positions[index * 2];
          final y = rig.positions[index * 2 + 1];
          expect(x.isFinite && y.isFinite, isTrue);
          expect(x, inInclusiveRange(0, kNeuraRigArtWidth));
          expect(y, inInclusiveRange(0, kNeuraRigArtHeight));
        }
      }
      for (final index in rig.indices) {
        expect((rig.colors[index] >> 24) & 0xFF, 0xFF);
      }
    }
  });

  test('she stands with her arms down, never in a T-pose', () {
    expect(_armsDown(NeuraRig()), isTrue);
    expect(_armsDown(_rig(NeuraRigActivity.walking)), isTrue);
  });

  test('she walks when idle and stops to listen, think and speak', () {
    expect(_rig(NeuraRigActivity.walking).walkAmount, closeTo(1, 0.05));
    final poses = {
      for (final a in NeuraRigActivity.values) a: _rig(a),
    };
    for (final a in NeuraRigActivity.values.skip(1)) {
      expect(poses[a]!.walkAmount, closeTo(0, 0.05), reason: a.name);
      for (final b in NeuraRigActivity.values) {
        if (a == b) continue;
        expect(_distance(poses[a]!, poses[b]!), greaterThan(40));
      }
    }
  });

  test('her hands go to her heart and chin', () {
    final listening = _rig(NeuraRigActivity.listening);
    expect((listening.hands[0] - listening.heartX).abs(), lessThan(60));
    expect((listening.hands[1] - listening.heartY).abs(), lessThan(60));
    final thinking = _rig(NeuraRigActivity.thinking);
    expect((thinking.hands[2] - 548.5).abs(), lessThan(60));
    expect(thinking.hands[3], lessThan(460));
  });

  test('changing activity never jumps', () {
    final rig = _rig(NeuraRigActivity.walking);
    var previous = List<double>.of(rig.positions);
    for (final activity in [
      NeuraRigActivity.listening,
      NeuraRigActivity.thinking,
      NeuraRigActivity.speaking,
      NeuraRigActivity.walking,
    ]) {
      rig.activity = activity;
      for (var i = 0; i < 90; i++) {
        rig.update(1 / 60);
        for (final index in rig.indices) {
          for (final k in [index * 2, index * 2 + 1]) {
            expect((rig.positions[k] - previous[k]).abs(), lessThan(70));
          }
        }
        previous = List<double>.of(rig.positions);
      }
    }
  });

  test('she blinks on her own, on request, and holds eye contact to listen',
      () {
    final rig = NeuraRig(random: math.Random(2));
    rig.blink();
    _run(rig, 0.1);
    expect(rig.eyes, NeuraRigEyes.closed);
    _run(rig, 0.2);
    expect(rig.eyes, NeuraRigEyes.open);

    final seen = <NeuraRigEyes>{};
    rig.activity = NeuraRigActivity.listening;
    for (var i = 0; i < 3600; i++) {
      rig.update(1 / 60);
      seen.add(rig.eyes);
    }
    expect(seen, {NeuraRigEyes.open, NeuraRigEyes.half, NeuraRigEyes.closed});
  });

  test('a wave raises one hand and then she carries on', () {
    final rig = NeuraRig(random: math.Random(3))..wave();
    _run(rig, 1.2);
    expect(rig.hands[3], lessThan(437)); // above her shoulder
    expect(rig.hands[1], greaterThan(680));
    _run(rig, 3);
    expect(_armsDown(rig), isTrue);
    expect(rig.walkAmount, closeTo(1, 0.05));
  });

  test('bad time steps are ignored', () {
    final rig = NeuraRig();
    final before = List<double>.of(rig.positions);
    for (final dt in [0.0, -1.0, double.nan, double.infinity]) {
      rig.update(dt);
    }
    expect(rig.positions, before);
  });
}
