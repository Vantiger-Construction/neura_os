import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/modules/chat/neura_voice_destinations.dart';
import 'package:neuro_companion/modules/navigation/enhanced_navigation.dart';
import 'package:neuro_companion/modules/navigation/presence_navigation_shell.dart';
import 'package:neuro_companion/neura_shell/app_map/neura_app_map.dart';
import 'package:neuro_companion/services/neura_voice_command.dart';

void main() {
  group('NeuraAppMap', () {
    test('ids and routes are unique', () {
      final ids = NeuraAppMap.screens.map((s) => s.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      final routes = [
        for (final s in NeuraAppMap.screens)
          if (s.route != null) s.route!,
      ];
      expect(routes.toSet(), hasLength(routes.length));
    });

    test('every screen is described and reachable', () {
      for (final screen in NeuraAppMap.screens) {
        expect(screen.title.trim(), isNotEmpty, reason: screen.id);
        expect(screen.purpose.trim(), isNotEmpty, reason: screen.id);
        expect(screen.route != null || screen.tab != null, isTrue,
            reason: screen.id);
        if (screen.route != null) {
          expect(screen.route, startsWith('/'), reason: screen.id);
          expect(NeuraAppMap.byRoute(screen.route!), same(screen));
        }
        expect(NeuraAppMap.byId(screen.id), same(screen));
      }
      expect(() => NeuraAppMap.byId('not-a-screen'), throwsArgumentError);
    });

    test(
        'screens that change settings, devices, money or the mic are '
        'guide-only', () {
      const guideOnly = <String>{
        'camera-hawk',
        'day-companion',
        'talk-voice',
        'intelligence',
        'money',
        'trusted-devices',
        'diagnostics',
        'controls',
        'voice-settings',
        'accessibility',
        'themes',
        'privacy',
        'notifications',
      };
      for (final screen in NeuraAppMap.screens) {
        expect(
          screen.access,
          guideOnly.contains(screen.id)
              ? NeuraScreenAccess.guideOnly
              : NeuraScreenAccess.open,
          reason: screen.id,
        );
      }
      for (final screen in NeuraAppMap.screens) {
        if (screen.area == NeuraAppArea.settings && screen.id != 'help') {
          expect(screen.access, NeuraScreenAccess.guideOnly, reason: screen.id);
        }
      }
    });

    test('urgent human support stays open to Neura', () {
      final urgent = NeuraAppMap.byId('urgent-human-support');
      expect(urgent.access, NeuraScreenAccess.open);
      expect(urgent.area, NeuraAppArea.safety);
    });
  });

  group('command palette', () {
    late List<String> opened;
    late List<String> movedTo;

    List<PresenceCommand> build() => buildNeuraPaletteCommands(
          openRoute: (route, builder, {room}) {
            opened.add(route);
            if (room != null) movedTo.add('$route>${room.id}');
          },
          openTab: (tab) => opened.add('tab:${tab.name}'),
          openChat: () => opened.add('/chat'),
          openVoice: () => opened.add('/chat-voice'),
          openDiagnostics: () => opened.add('/diagnostics'),
        );

    setUp(() {
      opened = <String>[];
      movedTo = <String>[];
    });

    test('lists exactly the palette screens of the map, in order', () {
      final commands = buildNeuraPaletteCommands(
        openRoute: (_, __, {room}) {},
        openTab: (_) {},
        openChat: () {},
        openVoice: () {},
        openDiagnostics: () {},
      );
      final palette = NeuraAppMap.palette.toList();
      expect(commands.map((c) => c.id), palette.map((s) => s.id));
      for (var i = 0; i < commands.length; i++) {
        expect(commands[i].title, palette[i].title);
        expect(commands[i].subtitle, palette[i].purpose);
        expect(commands[i].keywords, palette[i].keywords);
      }
    });

    test('each command opens the route or tab the map names', () {
      final commands = build();
      for (final command in commands) {
        opened.clear();
        command.onSelected();
        final screen = NeuraAppMap.byId(command.id);
        expect(
          opened,
          [screen.tab != null ? 'tab:${screen.tab!.name}' : screen.route!],
          reason: command.id,
        );
      }
    });

    test('keeps the rooms that screens open in', () {
      for (final command in build()) {
        command.onSelected();
      }
      expect(movedTo, <String>[
        '/care/mood-check-in>mood_den',
        '/memory/journal-prompt>reflection_bay',
        '/memory/voice-journal>reflection_bay',
        '/spaces/dreams>dream_atrium',
        '/memory/legacy>legacy_vault',
      ]);
    });

    test('tabs follow the navigation shell order', () {
      expect(NeuraAppTab.values.map((t) => t.label),
          <String>['Today', 'Talk', 'Journal', 'Insights', 'You']);
    });
  });

  group('tab pages', () {
    test('every tab is in the map', () {
      for (final tab in NeuraAppTab.values) {
        expect(
          NeuraAppMap.screens.where((s) => s.tab == tab),
          hasLength(1),
          reason: tab.name,
        );
      }
    });

    test('Get help now opens a screen that stays open to Neura', () {
      final urgent = NeuraAppMap.byId('urgent-human-support');
      expect(urgent.route, '/care/urgent-support');
      expect(urgent.inPalette, isTrue);
    });

    test('non-wellness tools come after the wellness screens', () {
      final ids = NeuraAppMap.palette.map((s) => s.id).toList();
      final firstTool = ids.indexOf('companion-tools');
      for (final id in <String>[
        'camera-hawk',
        'money',
        'decision-path',
        'trusted-devices',
        'diagnostics',
        'day-companion',
      ]) {
        expect(ids.indexOf(id), greaterThan(firstTool), reason: id);
      }
      for (final id in <String>[
        'talk',
        'care-loop',
        'mood-check-in',
        'journal-prompt',
        'urgent-human-support',
        'therapy-journal',
        'mood-history',
      ]) {
        expect(ids.indexOf(id), lessThan(firstTool), reason: id);
      }
    });

    testWidgets('each hub card runs its palette command', (tester) async {
      final ran = <String>[];
      final commands = [
        for (final screen in NeuraAppMap.palette)
          PresenceCommand(
            id: screen.id,
            title: screen.title,
            subtitle: screen.purpose,
            icon: Icons.circle_outlined,
            onSelected: () => ran.add(screen.id),
          ),
      ];
      final pages = buildNeuraTabPages(commands);
      expect(pages, hasLength(NeuraAppTab.values.length));

      final shown = <String>[];
      for (var i = 1; i < pages.length; i++) {
        // A tall view builds every card; a new key starts each page fresh.
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester
            .pumpWidget(MaterialApp(key: ValueKey<int>(i), home: pages[i]));
        expect(find.text(NeuraAppTab.values[i].label), findsOneWidget);
        for (final command in commands) {
          final card = find.widgetWithText(ListTile, command.title);
          if (card.evaluate().isEmpty) continue;
          ran.clear();
          await tester.tap(card);
          expect(ran, <String>[command.id]);
          shown.add(command.id);
        }
      }
      // Everything but Today's own pinned steps has a home on a tab.
      expect(
        NeuraAppMap.palette.map((s) => s.id).toSet().difference(shown.toSet()),
        <String>{'care-loop', 'mood-check-in', 'daily-plan'},
      );
      // You keeps the other tools together under More tools.
      await tester.pumpWidget(MaterialApp(home: pages[4]));
      expect(find.text('More tools'), findsOneWidget);
    });
  });

  test('every voice destination is a screen in the map', () {
    var destinations = 0;
    for (final command in NeuraVoiceCommand.values) {
      final destination = neuraVoiceDestination(command);
      if (destination == null) continue;
      destinations++;
      final screen = NeuraAppMap.byRoute(destination.name);
      expect(screen, isNotNull,
          reason: '${command.name} opens ${destination.name}');
      expect(screen!.voicePhrase, command.phrase, reason: command.name);
    }
    expect(destinations, greaterThan(0));
    expect(
      NeuraAppMap.screens.where((s) => s.voicePhrase != null),
      hasLength(destinations),
    );
  });
}
