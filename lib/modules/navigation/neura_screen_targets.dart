import 'package:flutter/widgets.dart';

import '../../neura_shell/app_map/neura_app_map.dart';
import '../../services/neura_voice_command.dart';
import '../chat/neura_voice_destinations.dart';
import 'enhanced_navigation.dart';

/// A screen Neura can push: its route name and the widget that shows it.
typedef NeuraScreenTarget = ({String route, WidgetBuilder builder});

/// How to open the app-map screen [id], reusing the exact widget its
/// command palette entry or voice command opens. Null for a screen Neura may
/// not open herself (see [NeuraAppMap.openable]) or one with no pushed route.
NeuraScreenTarget? neuraScreenTarget(String id) {
  NeuraAppScreen? screen;
  for (final candidate in NeuraAppMap.openable) {
    if (candidate.id == id) screen = candidate;
  }
  if (screen == null) return null;
  final route = screen.route!;

  NeuraScreenTarget? found;
  final commands = buildNeuraPaletteCommands(
    // Records what the command would open instead of opening it. Neura
    // never changes the room as a side effect of opening a screen.
    openRoute: (name, builder, {room}) =>
        found = (route: name, builder: builder),
    openTab: (_) {},
    openChat: () {},
    openVoice: () {},
    openDiagnostics: () {},
  );
  for (final command in commands) {
    if (command.id != id) continue;
    command.onSelected();
    break;
  }
  if (found != null && found!.route == route) return found;

  for (final command in NeuraVoiceCommand.values) {
    final destination = neuraVoiceDestination(command);
    if (destination != null && destination.name == route) {
      return (route: destination.name, builder: destination.builder);
    }
  }
  return null;
}
