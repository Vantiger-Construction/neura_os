import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:neuro_companion/modules/navigation/presence_navigation_shell.dart';
import 'package:neuro_companion/neura_shell/models/neura_room.dart';
import 'package:neuro_companion/neura_shell/widgets/neura_penthouse_scene.dart';

void main() {
  group('PresenceNavigationLayoutPolicy', () {
    test('uses a bottom rail below the wide breakpoint', () {
      expect(
        PresenceNavigationLayoutPolicy.modeForWidth(959),
        PresenceLayoutMode.compact,
      );
    });

    test('uses a side rail at and above the wide breakpoint', () {
      expect(
        PresenceNavigationLayoutPolicy.modeForWidth(960),
        PresenceLayoutMode.wide,
      );
      expect(
        PresenceNavigationLayoutPolicy.modeForWidth(1440),
        PresenceLayoutMode.wide,
      );
    });
  });

  group('presenceCommandMatches', () {
    final command = PresenceCommand(
      id: 'memory-vault',
      title: 'Memory Vault',
      subtitle: 'Encrypted notes for what matters.',
      icon: Icons.lock_outline,
      keywords: const <String>['private', 'journal'],
      onSelected: () {},
    );

    test('matches title, subtitle, and keywords without case sensitivity', () {
      expect(presenceCommandMatches(command, 'MEMORY'), isTrue);
      expect(presenceCommandMatches(command, 'encrypted'), isTrue);
      expect(presenceCommandMatches(command, 'JOURNAL'), isTrue);
    });

    test('matches an empty query and rejects unrelated text', () {
      expect(presenceCommandMatches(command, '  '), isTrue);
      expect(presenceCommandMatches(command, 'weather'), isFalse);
    });
  });

  group('PresenceNavigationShell', () {
    final commands = <PresenceCommand>[
      PresenceCommand(
        id: 'memory-vault',
        title: 'Memory Vault',
        subtitle: 'Encrypted notes for what matters.',
        icon: Icons.lock_outline,
        keywords: const <String>['private', 'journal'],
        onSelected: () {},
      ),
    ];
    const status = PresenceShellStatus(
      safeMode: true,
      cloudLabel: 'Cloud blocked',
      voiceLabel: 'Voice off',
      presenceLabel: 'Safe Mode · audio is off',
    );

    Future<void> pumpShell(
      WidgetTester tester,
      Size size, {
      int currentIndex = 0,
      List<Widget>? destinationPages,
      Widget? support,
      NeuraRoom room = NeuraRoom.penthouse,
      PresenceShellStatus shellStatus = status,
      VoidCallback? onListen,
      ValueNotifier<bool>? listenOnOpen,
      ValueChanged<bool>? onListenOnOpenChanged,
      VoidCallback? onGetHelp,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PresenceNavigationShell(
              currentIndex: currentIndex,
              onDestinationSelected: (_) {},
              destinationPages: destinationPages ??
                  const <Widget>[
                    SizedBox.shrink(),
                    Center(child: Text('Spaces surface')),
                    Center(child: Text('Care surface')),
                    Center(child: Text('Memory surface')),
                    Center(child: Text('Controls surface')),
                  ],
              commands: commands,
              status: shellStatus,
              now: const Text('A quiet local moment'),
              onListen: onListen,
              listenOnOpen: listenOnOpen,
              onListenOnOpenChanged: onListenOnOpenChanged,
              support: support,
              onGetHelp: onGetHelp,
              onOpenNeura: () {},
              onOpenDiagnostics: () {},
              room: room,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('labels the tabs for a wellness day', (tester) async {
      await pumpShell(tester, const Size(1280, 800));
      for (final label in <String>[
        'Today',
        'Talk',
        'Journal',
        'Insights',
        'You',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
    });

    for (final size in <Size>[const Size(1280, 800), const Size(390, 844)]) {
      testWidgets('shows Get help now on every tab at ${size.width}',
          (tester) async {
        for (var index = 0; index < 5; index++) {
          var opened = 0;
          await pumpShell(
            tester,
            size,
            currentIndex: index,
            onGetHelp: () => opened++,
          );
          final button = find.byKey(const ValueKey<String>('get-help-now'));
          expect(button, findsOneWidget, reason: 'tab $index');
          await tester.tap(button);
          expect(opened, 1, reason: 'tab $index');
        }
      });
    }

    testWidgets('hides Get help now when no handler is given', (tester) async {
      await pumpShell(tester, const Size(1280, 800));
      expect(find.byKey(const ValueKey<String>('get-help-now')), findsNothing);
    });

    testWidgets('home displays support before its existing sections',
        (tester) async {
      await pumpShell(tester, const Size(1280, 800),
          support: const Text('Wellbeing choices'));
      expect(find.text('Wellbeing choices'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Wellbeing choices')).dy,
          lessThan(tester.getTopLeft(find.text('Now')).dy));
    });

    testWidgets('uses a dedicated stage and side rail on wide screens', (
      tester,
    ) async {
      await pumpShell(tester, const Size(1280, 800));

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.text('Neura is here'), findsOneWidget);
      expect(find.text('Approval every time'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('gives Neura her own corner on the far right', (tester) async {
      await pumpShell(tester, const Size(1280, 800));

      final corner = tester.getRect(find.byKey(const ValueKey('neura-corner')));
      final rail = tester.getRect(find.byType(NavigationRail));
      final palette = tester.getRect(
        find.text('Ask Neura or type a command…'),
      );
      expect(corner.right, closeTo(1280, 0.5));
      expect(rail.right, lessThan(palette.left));
      expect(palette.right, lessThan(corner.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows the room Neura is in behind her and the menu', (
      tester,
    ) async {
      await pumpShell(
        tester,
        const Size(1280, 800),
        room: NeuraRoom.herSuite,
      );
      final scenes = tester.widgetList<NeuraPenthouseScene>(
        find.byType(NeuraPenthouseScene),
      );
      expect(scenes, hasLength(2));
      for (final scene in scenes) {
        expect(scene.room.id, NeuraRoom.herSuite.id);
      }
      final painters = tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((paint) => paint.painter)
          .whereType<NeuraPenthousePainter>()
          .toList();
      expect(painters, hasLength(2));
      for (final painter in painters) {
        expect(painter.room.id, NeuraRoom.herSuite.id);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('paints the penthouse behind Neura and the whole menu', (
      tester,
    ) async {
      await pumpShell(tester, const Size(1280, 800));
      expect(find.byType(NeuraPenthouseScene), findsNWidgets(2));
      expect(find.byKey(const ValueKey('neura-penthouse')), findsOneWidget);

      await pumpShell(tester, const Size(400, 860));
      expect(find.byKey(const ValueKey('neura-penthouse')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    const liveStatus = PresenceShellStatus(
      safeMode: false,
      cloudLabel: 'Cloud gated',
      voiceLabel: 'Voice ready',
      presenceLabel: 'Neura is nearby',
    );

    testWidgets('one tap on the mic starts listening from the menu', (
      tester,
    ) async {
      var listens = 0;
      await pumpShell(
        tester,
        const Size(1280, 800),
        shellStatus: liveStatus,
        onListen: () => listens++,
      );

      await tester.tap(find.byKey(const ValueKey('neura-listen-button')));
      await tester.tap(find.byKey(const ValueKey('palette-mic')));
      expect(listens, 2);
      expect(find.text('Type to Neura'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone layout has its own mic next to Neura', (tester) async {
      var listens = 0;
      await pumpShell(
        tester,
        const Size(400, 860),
        shellStatus: liveStatus,
        onListen: () => listens++,
      );

      await tester
          .tap(find.byTooltip('Talk to Neura. She listens right away').first);
      expect(listens, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Safe Mode disables every mic control', (tester) async {
      var listens = 0;
      final listenOnOpen = ValueNotifier<bool>(false);
      addTearDown(listenOnOpen.dispose);
      await pumpShell(
        tester,
        const Size(1280, 800),
        onListen: () => listens++,
        listenOnOpen: listenOnOpen,
        onListenOnOpenChanged: (value) => listenOnOpen.value = value,
      );

      await tester.tap(find.byKey(const ValueKey('neura-listen-button')));
      await tester.tap(find.byKey(const ValueKey('palette-mic')));
      await tester.tap(find.byKey(const ValueKey('listen-on-open-switch')));
      expect(listens, 0);
      expect(listenOnOpen.value, isFalse);
      expect(find.text('Voice off'), findsWidgets);
    });

    testWidgets('the listen-on-open switch reflects and changes the opt-in', (
      tester,
    ) async {
      final listenOnOpen = ValueNotifier<bool>(false);
      addTearDown(listenOnOpen.dispose);
      final changes = <bool>[];
      await pumpShell(
        tester,
        const Size(1280, 800),
        shellStatus: liveStatus,
        onListen: () {},
        listenOnOpen: listenOnOpen,
        onListenOnOpenChanged: changes.add,
      );

      await tester.tap(find.byKey(const ValueKey('listen-on-open-switch')));
      expect(changes, <bool>[true]);
      listenOnOpen.value = true;
      await tester.pump();
      expect(
        tester
            .widget<Switch>(find.byKey(const ValueKey('listen-on-open-switch')))
            .value,
        isTrue,
      );
    });

    testWidgets('uses a compact stage and bottom rail on phone screens', (
      tester,
    ) async {
      await pumpShell(tester, const Size(400, 860));

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Neura is here'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('moves Neura into the selected room with a local activity', (
      tester,
    ) async {
      await pumpShell(
        tester,
        const Size(1280, 800),
        room: NeuraRoom.reflectionBay,
      );

      expect(find.text('Reflection Bay · Reflective'), findsOneWidget);
      expect(
        find.text('A slower place for reflection and private writing.'),
        findsOneWidget,
      );
      expect(find.text('Memory Vault'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('opens a searchable secondary-command palette', (tester) async {
      await pumpShell(tester, const Size(400, 860));

      await tester.tap(find.text('Ask Neura or type a command…'));
      await tester.pumpAndSettle();
      expect(find.text('Memory Vault'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'unrelated');
      await tester.pump();
      expect(find.text('No matching Neura spaces.'), findsOneWidget);
    });

    testWidgets('mounts destinations lazily and retains visited state', (
      tester,
    ) async {
      var spacesMounts = 0;
      var careMounts = 0;
      var careDisposals = 0;
      final destinationPages = <Widget>[
        const SizedBox.shrink(),
        _LifecycleProbe(onMount: () => spacesMounts++),
        _LifecycleProbe(
          onMount: () => careMounts++,
          onDispose: () => careDisposals++,
        ),
        const SizedBox.shrink(),
        const SizedBox.shrink(),
      ];

      await pumpShell(
        tester,
        const Size(1280, 800),
        destinationPages: destinationPages,
      );
      expect(spacesMounts, 0);
      expect(careMounts, 0);

      await pumpShell(
        tester,
        const Size(1280, 800),
        currentIndex: 2,
        destinationPages: destinationPages,
      );
      expect(spacesMounts, 0);
      expect(careMounts, 1);

      await pumpShell(
        tester,
        const Size(1280, 800),
        destinationPages: destinationPages,
      );
      await pumpShell(
        tester,
        const Size(1280, 800),
        currentIndex: 2,
        destinationPages: destinationPages,
      );
      expect(careMounts, 1);
      expect(careDisposals, 0);
    });
  });
}

class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({required this.onMount, this.onDispose});

  final VoidCallback onMount;
  final VoidCallback? onDispose;

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
