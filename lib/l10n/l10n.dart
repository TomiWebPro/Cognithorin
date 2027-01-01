import 'app_language.dart';

export 'app_language.dart' show AppLanguage, AppLanguageChoice;

/// Returns [english] in the language the app is shown in.
///
/// The English text is the key, so the source stays readable and a text without
/// a translation is shown in English. Write a literal wherever possible: a test
/// reads the source and fails when a translation is missing.
///
/// `{0}`, `{1}`… stand for [args]. A translation may also choose a word by
/// count: `{0|Modell|Modelle}` gives `Modell` when argument 0 is 1.
///
/// Call it where the text is built for display, not in a `static` or a
/// top-level field: those keep the language they were first read in.
String tr(String english, [List<Object?> args = const []]) {
  final text =
      AppLanguageChoice.instance.current.translations[english] ?? english;
  if (args.isEmpty) return text;
  return text.replaceAllMapped(_placeholder, (match) {
    final index = int.parse(match[1]!);
    if (index >= args.length) return match[0]!;
    final value = '${args[index]}';
    if (match[2] == null) return value;
    return value == '1' ? match[2]! : match[3]!;
  });
}

final RegExp _placeholder = RegExp(r'\{(\d+)(?:\|([^|{}]*)\|([^|{}]*))?\}');
