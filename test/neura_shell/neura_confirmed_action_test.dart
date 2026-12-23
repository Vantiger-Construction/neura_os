import 'package:flutter_test/flutter_test.dart';

import 'package:neuro_companion/neura_shell/neura_confirmed_action.dart';

void main() {
  test('a quest needs a title and is cleaned and bounded', () {
    final parsed = NeuraConfirmedAction.parse({
      'action': 'add_quest',
      'title': '  Drink\n a glass\u0000 of water ',
      'details': 'x' * 400,
    });
    final action = parsed.action!;
    expect(action.kind, NeuraConfirmedKind.addQuest);
    expect(action.title, 'Drink a glass of water');
    expect(action.details.length, NeuraConfirmedAction.maxText);
    expect(action.prompt.title, 'Add this quest?');
    expect(action.prompt.message, contains('“Drink a glass of water”'));

    expect(
      NeuraConfirmedAction.parse({'action': 'add_quest', 'title': ' '}).error,
      contains('title'),
    );
  });

  test('a kind act uses a known category', () {
    final action = NeuraConfirmedAction.parse({
      'action': 'log_kind_act',
      'category': 'helped someone',
      'note': 'Carried synthetic groceries',
    }).action!;
    expect(action.category, 'helped someone');
    expect(action.prompt.message, contains('Helped someone'));
    expect(action.prompt.message, contains('Carried synthetic groceries'));

    expect(
      NeuraConfirmedAction.parse({'action': 'log_kind_act'}).action!.category,
      'other',
    );
    expect(
      NeuraConfirmedAction.parse(
          {'action': 'log_kind_act', 'category': 'bribed'}).error,
      contains('unknown category'),
    );
  });

  test('unknown actions are refused, and arguments round-trip', () {
    expect(NeuraConfirmedAction.parse({'action': 'delete_all'}).action, isNull);
    final action = NeuraConfirmedAction.parse({
      'action': 'add_quest',
      'title': 'Synthetic walk',
      'details': 'Ten minutes',
    }).action!;
    final back = NeuraConfirmedAction.parse(
            Map<String, dynamic>.from(action.toArguments()))
        .action!;
    expect(back.toArguments(), action.toArguments());
  });
}
