import 'package:flutter/material.dart';

import '../../her_suite/her_suite_screens.dart';
import '../../src/app.dart';
import '../models/neura_room.dart';
import '../neura_shell.dart';
import 'neura_room_tile.dart';

class NeuraRoomSelectorSheet {
  /// Ignores the passed-in [context] for navigation purposes — callers like
  /// NeuraShellOverlay live above MaterialApp's Navigator (see
  /// NeuroCompanionApp.navigatorKey), so their context can never resolve
  /// Navigator.of(context). NeuraShellScope lookup still works fine from
  /// either context since it wraps the Navigator, but showModalBottomSheet
  /// needs one that's actually inside it.
  static Future<void> open(BuildContext context) async {
    final navContext = NeuroCompanionApp.navigatorKey.currentContext;
    if (navContext == null) return;
    final state = NeuraShell.of(navContext);

    await showModalBottomSheet<void>(
      context: navContext,
      showDragHandle: true,
      isScrollControlled: false,
      backgroundColor: Colors.black.withValues(alpha: 0.6),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) {
        final current = state.room;

        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Choose a room',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                children: [
                  for (final r in NeuraRoom.all)
                    NeuraRoomTile(
                      room: r,
                      selected: r.id == current.id,
                      onTap: () {
                        Navigator.of(context).pop();
                        // Her Suite is visited, not moved into: its screen
                        // switches the room and switches it back on leaving.
                        if (r.id == NeuraRoom.herSuite.id) {
                          HerSuiteScreen.open(navContext);
                        } else {
                          state.setRoom(r);
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: SwitchListTile(
                      value: state.ambientEnabled,
                      onChanged: (v) => state.setAmbientEnabled(v),
                      title: const Text('Ambient sound'),
                      subtitle: const Text(
                          'Soft background loop per room; gentle rain after a '
                          'hard week'),
                    ),
                  ),
                ],
              ),
              if (state.ambientEnabled)
                Padding(
                  padding: const EdgeInsets.only(left: 8, right: 8, bottom: 8),
                  child: Row(
                    children: [
                      const Icon(Icons.volume_down),
                      Expanded(
                        child: Slider(
                          value: state.ambientVolume,
                          onChanged: (v) => state.setAmbientVolume(v),
                        ),
                      ),
                      const Icon(Icons.volume_up),
                    ],
                  ),
                ),
              SwitchListTile(
                value: state.autoRoomSync,
                onChanged: (v) => state.setAutoRoomSync(v),
                title: const Text('Auto-sync room to tabs'),
                subtitle:
                    const Text('Neura changes rooms when you change tabs'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}
