import 'dart:convert';

import 'package:url_launcher/url_launcher.dart';

import '../../startup/neura_prefs_cache.dart';

/// The Kids Mode game list: two built-in activities, plus web games a parent
/// added after entering the owner password.
///
/// Parent-added games are https links only, kept on this device, and open in
/// the browser. Installed apps are never launched.
class KidsGameLibraryService {
  KidsGameLibraryService({Future<bool> Function(Uri url)? openLink})
      : _openLink = openLink ?? _openInBrowser;

  static final KidsGameLibraryService instance = KidsGameLibraryService();

  static const storageKey = 'neura.kids.games.v1';
  static const maxParentGames = 12;
  static const maxNameLength = 40;
  static const maxUrlLength = 500;

  static const Map<String, String> _builtIn = {
    'Calm Breathing Game': 'neura://kids/breathing',
    'Gratitude Stars': 'neura://kids/gratitude',
  };

  final Future<bool> Function(Uri url) _openLink;
  final Map<String, String> _parent = {};

  static Future<bool> _openInBrowser(Uri url) =>
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// Built-in games first, then parent-added ones in the order added.
  List<String> get games => [..._builtIn.keys, ..._parent.keys];

  String? getLaunchTarget(String name) => _builtIn[name] ?? _parent[name];

  bool isParentAdded(String name) => _parent.containsKey(name);

  /// Reads parent-added games. A damaged list is ignored, not repaired.
  Future<void> load() async {
    _parent.clear();
    await NeuraPrefsCache.init();
    final raw = NeuraPrefsCache.prefs.getString(storageKey);
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final item in decoded) {
        if (item is! Map) continue;
        final name = item['name'];
        final url = item['url'];
        if (name is! String || url is! String) continue;
        if (_problemWith(name, url) == null) _parent[name.trim()] = url.trim();
        if (_parent.length >= maxParentGames) break;
      }
    } catch (_) {
      _parent.clear();
    }
  }

  /// Adds a web game. Throws [ArgumentError] with a parent-facing message.
  Future<void> addLink(String name, String url) async {
    final problem = _problemWith(name, url);
    if (problem != null) throw ArgumentError(problem);
    if (_parent.length >= maxParentGames) {
      throw ArgumentError('Kids Mode holds up to $maxParentGames added games.');
    }
    _parent[name.trim()] = url.trim();
    await _save();
  }

  Future<void> removeLink(String name) async {
    if (_parent.remove(name) == null) return;
    await _save();
  }

  Future<void> _save() async {
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.setString(
      storageKey,
      jsonEncode([
        for (final entry in _parent.entries)
          {'name': entry.key, 'url': entry.value},
      ]),
    );
  }

  String? _problemWith(String name, String url) {
    final cleanName = name.trim();
    if (cleanName.isEmpty) return 'Give the game a name.';
    if (cleanName.length > maxNameLength) {
      return 'Keep the name under $maxNameLength characters.';
    }
    final lower = cleanName.toLowerCase();
    if (games.any((existing) => existing.toLowerCase() == lower)) {
      return 'There is already a game with that name.';
    }
    final cleanUrl = url.trim();
    final uri = Uri.tryParse(cleanUrl);
    if (cleanUrl.length > maxUrlLength ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return 'Use a full web address that starts with https://';
    }
    return null;
  }

  /// Built-in games return true for the screen to open them in Neura.
  /// Parent-added games open in the browser.
  Future<bool> launchGame(String name) async {
    final target = getLaunchTarget(name);
    if (target == null) return false;
    if (target.startsWith('neura://')) return true;
    final uri = Uri.tryParse(target);
    if (uri == null || uri.scheme != 'https') return false;
    try {
      return await _openLink(uri);
    } catch (_) {
      return false;
    }
  }
}
