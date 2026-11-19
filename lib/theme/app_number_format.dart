/// Shared, boundary-correct presentation for the app's numeric metrics.
///
/// Two user-facing numbers are rendered all over the app and were each
/// hand-rolled in a different file:
///
///  * **token counts** — `stats_screen._fmtTokens` (finding #292), rendered in
///    the token bars, the per-agent breakdown and the info rows;
///  * **durations** — `TimingBreakdown._fmtMs` in `services/api_service/models.dart`
///    (finding #514), rendered in the timing legend and the "Total Duration"
///    readout.
///
/// Both formatters had the *same* defect: they rounded/compared the raw value
/// against a unit threshold, so a value just below a boundary rendered a
/// nonsensical, non-monotonic label — `999,999` tokens as `"1000.0K"` instead
/// of `"1.0M"`, and `999.6 ms` as `"1000ms"` while `1000.6 ms` showed `"1.0s"`.
/// Fixing one in its owning file would leave the other to drift, exactly the
/// class of duplication this design system exists to remove.
///
/// [AppNumberFormat] is that single source of truth. It picks a unit from the
/// **rounded** value and promotes to the next unit when that rounded value
/// reaches the threshold, so a label is always correctly scaled and monotonic
/// across a boundary. The suffixes and one-decimal precision match the existing
/// formatters, so this is a drop-in for both call sites.
///
/// This module is pure Dart (no Flutter import) so it behaves identically on
/// every platform. It does NOT itself close #292/#514 — the owning depts must
/// still replace their hand-rolled helpers with these methods — but the shared
/// primitive they asked for now exists.
abstract final class AppNumberFormat {
  /// Neutral value returned for a non-finite duration (NaN / infinity).
  static const String fallback = '—';

  /// Compact suffixes for [`compactCount`] at powers of 1000.
  static const List<String> _countUnits = <String>['', 'K', 'M', 'B', 'T'];

  /// Formats an integer token/count as e.g. `'999'`, `'1.5K'`, `'2.5M'`.
  ///
  /// The unit is chosen from the rounded value, so `999999` becomes `'1.0M'`
  /// (not `'1000.0K'`) and the labels stay monotonic at every 1000 boundary.
  static String compactCount(int value) {
    final sign = value < 0 ? '-' : '';
    var scaled = value.abs().toDouble();
    if (scaled < 1000) return '$value';

    var unit = 0; // start at raw units; each division steps K, M, B, T.
    while (scaled >= 1000 && unit < _countUnits.length - 1) {
      scaled /= 1000;
      unit++;
    }
    // Rounding to one decimal can push a value below the next boundary up to
    // exactly that boundary (999.96 -> "1000.0"); promote so it never shows a
    // four-digit count with a smaller suffix.
    if (scaled.toStringAsFixed(1) == '1000.0' && unit < _countUnits.length - 1) {
      scaled /= 1000;
      unit++;
    }
    return '$sign${scaled.toStringAsFixed(1)}${_countUnits[unit]}';
  }

  /// Formats a duration given in milliseconds as e.g. `'999ms'`, `'1.5s'`
  /// or `'2.3m'`, matching `TimingBreakdown._fmtMs`' existing suffixes and
  /// precision.
  ///
  /// Unlike the hand-rolled version, the unit is derived from the rounded
  /// value: `999.6` ms becomes `'1.0s'` and `59999.7` ms becomes `'1.0m'`, so a
  /// label never jumps from a 4-digit `"1000ms"` back to `"1.0s"`. Non-finite
  /// values yield [fallback] so a bad backend number never leaks punctuation.
  static String duration(double milliseconds) {
    if (!milliseconds.isFinite) return fallback;
    final sign = milliseconds < 0 ? '-' : '';
    final magnitude = milliseconds.abs();

    if (magnitude < 1000) {
      final rounded = magnitude.round();
      // Rounding 999.6 ms to 0 decimals would otherwise print "1000ms".
      if (rounded >= 1000) return '${sign}1.0s';
      return '$sign${rounded}ms';
    }

    final seconds = magnitude / 1000;
    if (seconds < 60) {
      final label = seconds.toStringAsFixed(1);
      // Rounding 59.97 s to one decimal would otherwise print "60.0s".
      if (label == '60.0') return '${sign}1.0m';
      return '$sign${label}s';
    }

    return '$sign${(seconds / 60).toStringAsFixed(1)}m';
  }
}
