import 'package:flutter/material.dart';

import '../models/neura_room.dart';
import 'neura_penthouse_scene.dart';

/// A card for one of Neura's rooms, showing a picture of that room: the same
/// painted scene that appears behind her when she is there.
///
/// The scene is static, so a sheet full of these costs nothing at idle. A
/// soft fade over the lower half keeps the room's name readable on every
/// scene, and the selected room gets a bright border.
class NeuraRoomTile extends StatelessWidget {
  const NeuraRoomTile({
    super.key,
    required this.room,
    required this.selected,
    required this.onTap,
  });

  final NeuraRoom room;
  final bool selected;
  final VoidCallback onTap;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(16));

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final border = Border.all(
      color: selected
          ? Colors.white.withValues(alpha: 0.8)
          : Colors.white.withValues(alpha: 0.12),
      width: selected ? 2 : 1,
    );
    final scrim = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        room.gradient.first.withValues(alpha: 0.1),
        Colors.black.withValues(alpha: 0.15),
        Colors.black.withValues(alpha: 0.7),
      ],
      stops: const <double>[0, 0.45, 1],
    );
    return Semantics(
      button: true,
      selected: selected,
      label: selected ? '${room.title}, active' : room.title,
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: _radius,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            NeuraPenthouseScene(
              key: ValueKey<String>('room-tile-scene-${room.id}'),
              room: room,
            ),
            DecoratedBox(decoration: BoxDecoration(gradient: scrim)),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(room.icon, size: 22, color: Colors.white),
                  const Spacer(),
                  Text(
                    room.title,
                    style: textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    selected ? 'Active' : 'Tap to enter',
                    style: textTheme.bodySmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(borderRadius: _radius, border: border),
            ),
            Material(
              type: MaterialType.transparency,
              child: InkWell(borderRadius: _radius, onTap: onTap),
            ),
          ],
        ),
      ),
    );
  }
}
