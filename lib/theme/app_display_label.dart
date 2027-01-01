import '../l10n/l10n.dart';

/// Human-readable labels for the backend's raw internal token values.
///
/// Several backend fields arrive as implementation tokens that are meaningful
/// to the server but not to a user, and the app kept printing them verbatim:
/// an agent's `status` (`active` / `paused` / `idle`), a provider's `auth_type`
/// (`bearer` / `header` / `basic` / `none`), an alarm's `time_type`
/// (`agent` / `real`) and the `provider::model` composite key used for model
/// references. Each surfaced as lowercase, delimiter-leaking text (and read
/// aloud as punctuation by assistive technology), and the tracker repeatedly
/// asked for "a shared helper" to humanise them (`#291`, `#300`, `#312`,
/// `#352`, `#365`, `#442`, `#494`, `#508`) — yet every screen that already had
/// a friendly wording defined it privately (e.g. `agent_card._statusLabel` and
/// the provider-form/time-type dropdowns), so the same concept had two
/// wordings and no single source of truth.
///
/// [AppDisplayLabel] is that source of truth. Each formatter maps the known
/// tokens to the app's established, human-readable wording and degrades
/// safely: null/empty values yield a neutral placeholder, and an unrecognised
/// token is turned into readable title case instead of echoing a raw value.
/// Callers keep the raw token as the stored/selection value and use only the
/// returned label for display and `Semantics` announcements.
///
/// This module is pure Dart (no Flutter import) so it behaves identically in
/// every widget and on every platform. Keep the known-token tables in sync
/// with the backend and the dropdowns that produce these values.
abstract final class AppDisplayLabel {
  /// Neutral value shown when there is no usable token. Matches the empty
  /// placeholder used by the other shared value formatters.
  static const String fallback = '—';

  /// Friendly label for an agent [status] token: `active` → `Active`,
  /// `paused` → `Paused`, `idle` → `Idle`.
  ///
  /// An unrecognised value is title-cased rather than echoed raw; null/empty
  /// yields [fallback].
  static String status(String? raw) {
    final key = _key(raw);
    if (key.isEmpty) return fallback;
    return switch (key) {
      'active' => tr('Active'),
      'paused' => tr('Paused'),
      'idle' => tr('Idle'),
      final value => _humanize(value, fallback: tr('Unknown status')),
    };
  }

  /// Friendly label for a provider [authType] token: `bearer` → `Bearer Token`,
  /// `header` → `Custom Header`, `basic` → `Basic Auth`, `none` → `None`.
  ///
  /// These are the exact wordings offered by the provider form's Auth Type
  /// dropdown, so the list and the form now read identically.
  static String authType(String? raw) {
    final key = _key(raw);
    if (key.isEmpty) return fallback;
    return switch (key) {
      'bearer' => tr('Bearer Token'),
      'header' => tr('Custom Header'),
      'basic' => tr('Basic Auth'),
      'none' => tr('None'),
      final value => _humanize(value, fallback: tr('Unknown authentication')),
    };
  }

  /// Friendly label for an alarm [timeType] token: `agent` → `Agent Time`,
  /// `real` → `Real Time` (matching the create-alarm dropdown).
  static String timeType(String? raw) {
    final key = _key(raw);
    if (key.isEmpty) return fallback;
    return switch (key) {
      'agent' => tr('Agent Time'),
      'real' => tr('Real Time'),
      final value => _humanize(value, fallback: tr('Unknown time type')),
    };
  }

  /// Friendly display form of a `provider::model` composite [ref].
  ///
  /// The backend stores model references as `<provider>::<model>` and the
  /// picker shows that raw key (e.g. `openai::gpt-4o-mini`) to users who never
  /// open the picker. Render it as `openai — gpt-4o-mini`, keeping the model
  /// id's exact case (model names such as `gpt-4o` are case-sensitive). A value
  /// with no `::` delimiter is returned trimmed as-is; null/empty yields
  /// [fallback].
  ///
  /// Malformed refs degrade safely instead of leaking a dangling separator:
  /// empty components (e.g. `openai::`, `::gpt-4o` or `::`) are dropped before
  /// joining, and surrounding whitespace on each component is trimmed, so a
  /// partially-built ref reads as the meaningful part (`openai`, `gpt-4o`)
  /// rather than `openai — ` / ` — gpt-4o` / ` — ` — a blank, trailing dash a
  /// sighted user cannot interpret and a screen reader announces as noise. A
  /// ref with no usable component falls back to [fallback].
  static String modelRef(String? ref) {
    final value = ref?.trim() ?? '';
    if (value.isEmpty) return fallback;
    final parts = value
        .split('::')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return fallback;
    return parts.join(' — ');
  }

  /// Normalised lookup key: trimmed and lower-cased for token comparisons.
  static String _key(String? raw) => raw?.trim().toLowerCase() ?? '';

  /// Last-resort readable form for an unknown token — split on `_`/`-` and
  /// title-case each word so a raw internal value is never shown verbatim.
  ///
  /// A token made only of separators (e.g. `---` or `_`) leaves no words after
  /// splitting, so the naive join yields an empty string — a blank label that
  /// is worse than the raw token it was meant to replace (a sighted user sees
  /// nothing, a screen reader announces nothing). Fall back to [fallback]
  /// instead so an unrecognised token always produces a readable label.
  static String _humanize(String value, {required String fallback}) {
    if (value.isEmpty) return fallback;
    final humanized = value
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .split(' ')
        .where((word) => word.isNotEmpty)
        .map(_capitalize)
        .join(' ');
    return humanized.isEmpty ? fallback : humanized;
  }

  /// Upper-cases the first character of [word], leaving the rest untouched.
  static String _capitalize(String word) =>
      word.isEmpty ? word : word[0].toUpperCase() + word.substring(1);
}
