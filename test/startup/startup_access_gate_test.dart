import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/screens/local_owner_password_screen.dart';
import 'package:neuro_companion/screens/sign_in_screen.dart';
import 'package:neuro_companion/screens/sign_up_screen.dart';
import 'package:neuro_companion/services/local_owner_login.dart';
import 'package:neuro_companion/startup/startup_access_gate.dart';

class _ExistingOwner extends Fake implements LocalOwnerLogin {
  int reads = 0;
  bool failRead = false;
  bool hasPassword = true;
  Completer<void>? readGate;
  bool? savedPreference;

  @override
  Future<void> create(String password, {required bool remember}) async {
    savedPreference = remember;
  }

  @override
  Future<bool> unlockRemembered(Future<bool> Function() verifyDevice) =>
      verifyDevice();

  @override
  Future<bool?> remembered() async {
    reads++;
    await readGate?.future;
    if (failRead) throw StateError('synthetic storage failure');
    return hasPassword ? false : null;
  }

  @override
  Future<bool> unlock(String password, {required bool remember}) async =>
      password == 'synthetic owner phrase';
}

void main() {
  Widget gate(_ExistingOwner login) => StartupAccessGate(
      login: login,
      ownerBuilder: (hasPassword) =>
          MaterialApp(home: Text('Owner unlocked: $hasPassword')));

  // These two run first: opening the owner hides the guest choice for the
  // rest of the process.
  testWidgets('a saved password always stops at the welcome screen',
      (tester) async {
    await tester.pumpWidget(gate(_ExistingOwner()));
    await tester.pumpAndSettle();
    expect(find.text('Open my Neura'), findsOneWidget);
    expect(find.text('Continue as guest'), findsOneWidget);
    expect(find.textContaining('Owner unlocked'), findsNothing);
  });

  testWidgets(
      'guest can leave and return without unlocking or mounting the owner',
      (tester) async {
    final login = _ExistingOwner();
    var ownerBuilds = 0;
    await tester.pumpWidget(StartupAccessGate(
        login: login,
        ownerBuilder: (_) {
          ownerBuilds++;
          return const SizedBox();
        }));
    await tester.pumpAndSettle();
    for (var visit = 0; visit < 2; visit++) {
      await tester.tap(find.text('Continue as guest'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Plan a small step'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
      await tester.enterText(find.byType(TextField), 'Synthetic guest draft');
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('End guest session'));
      await tester.pumpAndSettle();
    }
    expect(ownerBuilds, 0);
    // Only the launch check for whether a password exists.
    expect(login.reads, 1);
  });

  testWidgets('without a password Neura opens with no welcome screen',
      (tester) async {
    final login = _ExistingOwner()
      ..hasPassword = false
      ..readGate = Completer<void>();
    await tester.pumpWidget(gate(login));
    // Nothing to choose and nothing opened while the lock is being checked.
    expect(find.text('Open my Neura'), findsNothing);
    expect(find.textContaining('Owner unlocked'), findsNothing);
    login.readGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Owner unlocked: false'), findsOneWidget);
    expect(find.text('Welcome to Neura'), findsNothing);
  });

  testWidgets('a lock check that fails or hangs never opens Neura',
      (tester) async {
    await tester.pumpWidget(gate(_ExistingOwner()..failRead = true));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not check'), findsOneWidget);
    expect(find.textContaining('Owner unlocked'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    final hung = _ExistingOwner()
      ..hasPassword = false
      ..readGate = Completer<void>();
    await tester.pumpWidget(gate(hung));
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('Could not check'), findsOneWidget);
    // A late answer does not open Neura behind the person's back.
    hung.readGate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('Owner unlocked'), findsNothing);
    expect(find.text('Open my Neura'), findsOneWidget);
  });

  testWidgets('read failure and incorrect password keep the owner shell closed',
      (tester) async {
    final login = _ExistingOwner()..failRead = true;
    await tester.pumpWidget(StartupAccessGate(
        login: login,
        ownerBuilder: (hasPassword) =>
            MaterialApp(home: Text('Owner unlocked: $hasPassword'))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open my Neura'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not check'), findsOneWidget);
    expect(find.byType(LocalOwnerPasswordScreen), findsNothing);
    login.failRead = false;
    await tester.tap(find.text('Open my Neura'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'wrong fixture');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('That password did not match.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'synthetic owner phrase');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Owner unlocked: true'), findsOneWidget);
  });

  testWidgets(
      'owner chooses remembered sign-in at setup and can fall back to a password',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final login = _ExistingOwner();
    int admissions = 0;
    const phrase = 'synthetic owner phrase';
    await tester.pumpWidget(MaterialApp(
        home: LocalOwnerPasswordScreen(
            creating: true,
            login: login,
            deviceSupported: () async => true,
            verifyDevice: () async => true,
            onSuccess: () => admissions++)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, phrase);
    await tester.tap(find.text('Save owner password'));
    await tester.pumpAndSettle();
    expect(admissions, 0);
    expect(login.savedPreference, isNull);
    await tester.enterText(find.byType(TextField).last, phrase);
    await tester.tap(find.text('Remember me with Windows Hello'));
    await tester.tap(find.text('Save owner password'));
    await tester.pumpAndSettle();
    expect(login.savedPreference, isTrue);
    expect(admissions, 1);

    bool deviceApproved = false;
    await tester.pumpWidget(MaterialApp(
        home: LocalOwnerPasswordScreen(
            key: const ValueKey('returning owner'),
            creating: false,
            remembered: true,
            login: login,
            deviceSupported: () async => true,
            verifyDevice: () async => deviceApproved,
            onSuccess: () => admissions++)));
    await tester.tap(find.text('Use Windows Hello'));
    await tester.pumpAndSettle();
    expect(admissions, 1);
    expect(find.text('Enter your owner password to continue.'), findsOneWidget);
    deviceApproved = true;
    await tester.tap(find.text('Use Windows Hello'));
    await tester.pumpAndSettle();
    expect(admissions, 2);
    await tester.tap(find.text('Remember me with Windows Hello'));
    await tester.pumpAndSettle();
    expect(find.text('Use Windows Hello'), findsNothing);
    await tester.enterText(find.byType(TextField), phrase);
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(admissions, 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
      'first sign-in carries the guarded owner destination into account creation',
      (tester) async {
    const destination = Text('Synthetic owner destination');
    await tester.pumpWidget(
        const MaterialApp(home: SignInScreen(destination: destination)));
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(tester.widget<SignUpScreen>(find.byType(SignUpScreen)).destination,
        same(destination));
    expect(find.text('Synthetic owner destination'), findsNothing);
  });

  for (final screen in <Widget>[
    const SignInScreen(),
    const SignUpScreen(),
    LocalOwnerPasswordScreen(creating: true, onSuccess: () {}),
    LocalOwnerPasswordScreen(creating: false, onSuccess: () {})
  ]) {
    testWidgets(
        'password visibility on ${screen.runtimeType} ${screen is LocalOwnerPasswordScreen ? screen.creating : ""}',
        (tester) async {
      await tester.pumpWidget(MaterialApp(home: screen));
      final field = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Password');
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      await tester.enterText(field, 'fictional input');
      await tester.tap(find.byTooltip('Show password').first);
      await tester.pump();
      expect(tester.widget<TextField>(field).obscureText, isFalse);
      await tester.tap(find.byTooltip('Hide password'));
      await tester.pump();
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      expect(
          tester.widget<TextField>(field).controller!.text, 'fictional input');
      await tester.tap(find.byTooltip('Show password').first);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(tester.widget<TextField>(field).obscureText, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  }
}
