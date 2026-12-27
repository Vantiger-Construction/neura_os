import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/neura_shell/models/neura_room.dart';
import 'package:neuro_companion/neura_shell/widgets/neura_penthouse_scene.dart';
import 'package:neuro_companion/neura_shell/widgets/neura_room_tile.dart';

void main() {
  Widget tile(NeuraRoom room, {bool selected = false, VoidCallback? onTap}) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox.square(
            dimension: 160,
            child: NeuraRoomTile(
              room: room,
              selected: selected,
              onTap: onTap ?? () {},
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('each card shows a picture of its own room', (tester) async {
    for (final room in NeuraRoom.all) {
      await tester.pumpWidget(tile(room));
      final scene = tester.widget<NeuraPenthouseScene>(
        find.byType(NeuraPenthouseScene),
      );
      expect(scene.room.id, room.id, reason: room.id);
      expect(find.text(room.title), findsOneWidget);
      expect(tester.takeException(), isNull, reason: room.id);
    }
  });

  testWidgets('the active room says so', (tester) async {
    await tester.pumpWidget(tile(NeuraRoom.moodDen, selected: true));
    expect(find.text('Active'), findsOneWidget);
    expect(find.bySemanticsLabel('Mood Den, active'), findsOneWidget);

    await tester.pumpWidget(tile(NeuraRoom.moodDen));
    expect(find.text('Tap to enter'), findsOneWidget);
    expect(find.bySemanticsLabel('Mood Den'), findsOneWidget);
  });

  testWidgets('tapping a card chooses its room', (tester) async {
    var taps = 0;
    await tester.pumpWidget(tile(NeuraRoom.joyLounge, onTap: () => taps++));
    await tester.tap(find.byType(NeuraRoomTile));
    await tester.pump();
    expect(taps, 1);
  });
}
