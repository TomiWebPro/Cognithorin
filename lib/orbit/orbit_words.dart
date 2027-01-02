import 'dart:convert';

import '../l10n/l10n.dart';
import 'orbit_engine.dart' show OrbitDoing;

/// Fixed rules that turn what an agent does into short plain sentences. They
/// need no model, cost nothing and work offline.
abstract final class OrbitWords {
  static final _code = RegExp(r'```[\s\S]*?(```|$)');
  static final _marks = RegExp(
    r'[*_`#>|]+|^\s*(?:[-+]|\d+[.)])\s+',
    multiLine: true,
  );
  static final _space = RegExp(r'\s+');
  static final _sentence = RegExp(
    r'[^。！？!?.\n]+(?:[。！？!?]+|\.(?=\s|$)|\n|$|\.)',
  );
  static final _technical = RegExp(r'[{}<>\[\]\\=;]|https?:|\w_\w|\w/\w+/');

  /// Shortens [text] to about [most] Latin letters; wide characters count
  /// twice.
  static String clip(String text, {int most = 64}) {
    var width = 0;
    final out = StringBuffer();
    for (final rune in text.runes) {
      width += rune > 0x2E7F ? 2 : 1;
      if (width > most) return '${out.toString().trimRight()}…';
      out.writeCharCode(rune);
    }
    return out.toString();
  }

  static final _usedUp = RegExp(
    r'limit of the ChatGPT plan|(?:usage|session|weekly|5-hour) limit|hit your limit',
    caseSensitive: false,
  );
  static final _signIn = RegExp(
    r'sign in (?:again|with)|not logged in|sign-in has ended|run /login',
    caseSensitive: false,
  );

  /// What keeps an agent from going on, in a few words.
  static String trouble(String why) => _usedUp.hasMatch(why)
      ? tr('The plan is used up for now')
      : _signIn.hasMatch(why)
      ? tr('Needs you to sign in again')
      : tr('Something went wrong');

  /// The part of an answer that is meant for people: everything in front of
  /// its first command.
  static String spoken(String content) {
    final brace = content.indexOf('{');
    return (brace < 0 ? content : content.substring(0, brace))
        .replaceAll(_code, ' ')
        .replaceAll('```json', '')
        .trim();
  }

  static List<String> _sentences(String text) => [
    for (final match in _sentence.allMatches(
      text.replaceAll(_code, ' ').replaceAll(_marks, ''),
    ))
      match[0]!.replaceAll(_space, ' ').trim(),
  ].where((s) => s.length > 1).toList();

  /// The sentence that says best what [thinking] is about right now: the last
  /// complete one without code in it. Null when there is none. While the text
  /// is [growing], its unfinished end is left out.
  static String? thought(
    String thinking, {
    int most = 64,
    bool growing = false,
  }) {
    if (growing) {
      final end = thinking.lastIndexOf(RegExp(r'[。！？!?\n]|\.(?=\s)'));
      thinking = thinking.substring(0, end + 1);
    }
    for (final s in _sentences(thinking).reversed) {
      if (s.length < 4 || _technical.hasMatch(s)) continue;
      return clip(_trimEnd(s), most: most);
    }
    return null;
  }

  /// One sentence for a message between agents. A short greeting is skipped.
  static String message(String body, {int most = 52}) {
    final all = _sentences(body);
    if (all.isEmpty) return tr('Sent a message');
    final first = all.first.length <= 6 && all.length > 1 ? all[1] : all.first;
    return clip(_trimEnd(first), most: most);
  }

  static String _trimEnd(String s) => s.replaceFirst(RegExp(r'[。.,，:：]+$'), '');

  /// Finds the commands an agent wrote into its answer.
  static List<Map<String, dynamic>> commands(String content) {
    final found = <Map<String, dynamic>>[];
    for (var at = content.indexOf('{'); at >= 0;) {
      var depth = 0, end = -1;
      var text = false;
      for (var k = at; k < content.length; k++) {
        final c = content[k];
        if (text) {
          if (c == r'\') {
            k++;
          } else if (c == '"') {
            text = false;
          }
        } else if (c == '"') {
          text = true;
        } else if (c == '{') {
          depth++;
        } else if (c == '}' && --depth == 0) {
          end = k + 1;
          break;
        }
      }
      if (end < 0) break;
      try {
        final value = jsonDecode(content.substring(at, end));
        if (value is Map<String, dynamic> && value['command'] is String) {
          found.add(value);
        }
      } on FormatException {
        // Braces in prose are not a command.
      }
      at = content.indexOf('{', end);
    }
    return found;
  }

  /// What an app is told: `action` for execute, `params` for the rest. Models
  /// mix the two up, and the backend takes either.
  static Map<String, dynamic> _params(Map<String, dynamic> command) {
    final all = <String, dynamic>{};
    for (var part in [command['params'], command['action']]) {
      if (part is String) {
        try {
          part = jsonDecode(part);
        } on FormatException {
          continue;
        }
      }
      if (part is Map<String, dynamic>) all.addAll(part);
    }
    return all;
  }

  static String? _text(Map<String, dynamic> params, List<String> names) {
    for (final name in names) {
      final value = params[name];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  /// Receiver and text when [command] sends a message, whichever app it uses.
  static ({String to, String body})? sends(Map<String, dynamic> command) {
    final params = _params(command);
    final to = _text(params, const ['to', 'recipient', 'recipient_id']);
    final body = _text(params, const [
      'body',
      'message',
      'text',
      'content',
      'subject',
    ]);
    return to == null || body == null ? null : (to: to, body: body);
  }

  static final _searching = RegExp('search|find|grep|query|lookup|fetch|scan');
  static final _writing = RegExp('write|edit|create|append|update|patch|save');
  static final _reading = RegExp('read|list|open|view|inbox|poll|load|get');

  /// Describes a finished step.
  static ({OrbitDoing doing, String text}) action(
    String? command,
    String? app, [
    Map<String, dynamic> written = const {},
  ]) {
    final name = appName(app);
    final what = command ?? '';
    if (what.contains('note')) {
      return (doing: OrbitDoing.note, text: tr('Writing a note'));
    }
    if (what.contains('diary')) {
      return (doing: OrbitDoing.note, text: tr('Writing in the diary'));
    }
    if (what.contains('alarm') || what.contains('remind')) {
      return (doing: OrbitDoing.tool, text: tr('Setting an alarm'));
    }
    if (name == null) {
      return (doing: OrbitDoing.tool, text: tr('Taking the next step'));
    }
    if (what.startsWith('open')) {
      return (doing: OrbitDoing.tool, text: tr('Opening {0}', [name]));
    }
    if (what.startsWith('close')) {
      return (doing: OrbitDoing.tool, text: tr('Closing {0}', [name]));
    }
    final params = _params(written);
    final how =
        '$app ${_text(params, const ['op', 'action', 'operation', 'mode']) ?? ''}'
            .toLowerCase();
    if (_searching.hasMatch(how)) {
      return (doing: OrbitDoing.search, text: tr('Searching with {0}', [name]));
    }
    if (_writing.hasMatch(how)) {
      return (doing: OrbitDoing.note, text: tr('Writing with {0}', [name]));
    }
    if (_reading.hasMatch(how)) {
      return (doing: OrbitDoing.search, text: tr('Reading with {0}', [name]));
    }
    return (doing: OrbitDoing.tool, text: tr('Working with {0}', [name]));
  }

  /// An app id as people would write it.
  static String? appName(String? id) {
    final words = (id ?? '').split('_').where((w) => w.isNotEmpty);
    if (words.isEmpty) return null;
    return words.map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }
}
