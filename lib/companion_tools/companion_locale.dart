import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import '../services/neura_language.dart';
import '../services/neura_language_prefs.dart';
import '../startup/neura_prefs_cache.dart';
import 'companion_translations.dart';

/// Only the language enum persists here. Personal text is never translated or
/// sent anywhere by this UI catalogue.
abstract final class CompanionLocale {
  static const key = 'neura.companion_tools.ui_language.v1';
  static final changes = ValueNotifier<int>(0);
  static bool _suspended = false;
  static final _active = <Future<void>>{};
  @visibleForTesting
  static void resetWipeForTesting() {
    if (_active.isNotEmpty) throw StateError('Language writes are pending.');
    _suspended = false;
  }

  static void suspendForDataWipe() {
    _suspended = true;
  }

  static Future<void> drainForDataWipe() =>
      Future.wait(_active.toList()).timeout(const Duration(seconds: 30));
  static NeuraLanguage get language {
    try {
      return NeuraLanguage.fromCode(
              NeuraPrefsCache.prefsOrNull?.getString(key)) ??
          NeuraLanguagePrefs.instance.listeningLanguage ??
          NeuraLanguage.en;
    } catch (_) {
      // A corrupt content-free preference must not break startup/privacy UI.
      return NeuraLanguage.en;
    }
  }

  static Future<void> select(NeuraLanguage value) async {
    if (_suspended) throw StateError('Language settings are suspended.');
    final work = () async {
      final prefs = NeuraPrefsCache.prefs;
      if (!await prefs.setString(key, value.code)) {
        throw StateError('Language save unconfirmed.');
      }
      if (!_suspended) changes.value++;
    }();
    final drain =
        work.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _active.add(drain);
    try {
      await work;
    } finally {
      _active.remove(drain);
    }
  }

  static void resetAfterDataWipe() => changes.value++;
  static String date(DateTime value) {
    final d = value.toLocal();
    return switch (language) {
      NeuraLanguage.en => '${d.month}/${d.day}/${d.year}',
      NeuraLanguage.de => '${d.day}.${d.month}.${d.year}',
      _ => '${d.day}/${d.month}/${d.year}'
    };
  }

  static String time(DateTime value) {
    final date = value.toLocal();
    final minutes = date.minute.toString().padLeft(2, '0');
    if (language == NeuraLanguage.en) {
      return '${date.hour % 12 == 0 ? 12 : date.hour % 12}:$minutes ${date.hour < 12 ? 'AM' : 'PM'}';
    }
    return '${date.hour.toString().padLeft(2, '0')}:$minutes';
  }

  static String number(double value) {
    final raw = value.toStringAsFixed(2);
    return language == NeuraLanguage.en ? raw : raw.replaceFirst('.', ',');
  }
}

String ct(String english, [Map<String, Object?> arguments = const {}]) {
  final language = CompanionLocale.language;
  var result = language == NeuraLanguage.en
      ? english
      : (companionTranslations[english]?[language.index - 1] ?? english);
  result = result.replaceAllMapped(
      RegExp(r'\{([a-zA-Z0-9_]+)\}'),
      (match) => arguments.containsKey(match.group(1))
          ? arguments[match.group(1)]?.toString() ?? '—'
          : match.group(0)!);
  return result;
}

class CompanionLanguagePicker extends StatelessWidget {
  const CompanionLanguagePicker({super.key});
  @override
  Widget build(BuildContext context) => MenuAnchor(
          // An owned overlay leaves the private editor's route current. Foreign
          // routes and safety transitions still revoke and clear its drafts.
          consumeOutsideTap: true,
          builder: (context, controller, child) => IconButton(
              tooltip: ct('Tool language'),
              icon: const Icon(Icons.translate),
              onPressed: () {
                if (controller.isOpen) {
                  controller.close();
                } else {
                  controller.open();
                }
              }),
          menuChildren: [
            for (final language in NeuraLanguage.values)
              MenuItemButton(
                  onPressed: () async {
                    try {
                      await CompanionLocale.select(language);
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(ct('Language save unconfirmed.'))));
                      }
                    }
                  },
                  child: Text(language.nativeName))
          ]);
}

class CompanionLanguageScope extends StatelessWidget {
  const CompanionLanguageScope({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Localizations.override(
      context: context,
      locale: Locale(CompanionLocale.language.code),
      delegates: GlobalMaterialLocalizations.delegates,
      child: child);
}
