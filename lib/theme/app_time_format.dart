import '../l10n/l10n.dart';

/// Shared presentation format for ISO-8601 timestamps returned by the backend.
///
/// The backend's `BackendInfo.timestamp` (and the dashboard's `lastUpdated`)
/// arrive as raw ISO-8601 strings such as
/// `2026-11-19T10:30:45.123456+00:00`. Screens that print that value verbatim
/// expose an implementation detail that is hard to scan and reads aloud as a
/// stream of punctuation; the dashboard instead humanises it inline with an
/// ad-hoc `replaceFirst('T', ' ')` chain. With no shared formatter, each new
/// surface has to re-derive the wording, so the same instant gets a different
/// presentation on the dashboard, onboarding and the Settings connection tab
/// (findings #487 and #495).
///
/// [AppTimeFormat.serverTime] is the single source of truth for that wording.
/// It parses the components directly from the ISO-8601 text rather than calling
/// `DateTime.parse`, so the wall-clock time and zone the backend sent are shown
/// unchanged — no device-local-time conversion that would make the same server
/// time read differently on two devices. The date is written the way the app's
/// language writes it, and an unparseable or empty value yields a neutral
/// placeholder instead of echoing a raw technical string.
abstract final class AppTimeFormat {
  /// Neutral value shown when there is no usable timestamp. Matches the empty
  /// placeholder used by the other shared value widgets.
  static const String fallback = '—';

  // Optional fractional seconds and an optional Z / ±HH:MM(?:SS) offset.
  static final RegExp _iso8601 = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[Tt ](\d{2}):(\d{2})'
    r'(?::(\d{2})(?:\.\d+)?)?(Z|z|[+-]\d{2}:?\d{2})?$',
  );

  static const List<String> _months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static const List<String> _monthsDe = <String>[
    'Jan.', 'Feb.', 'März', 'Apr.', 'Mai', 'Juni',
    'Juli', 'Aug.', 'Sept.', 'Okt.', 'Nov.', 'Dez.',
  ];

  /// Formats a backend ISO-8601 [raw] timestamp as e.g.
  /// `19 Nov 2026, 10:30:45 UTC` or `19 Nov 2026, 10:30 UTC+02:00`.
  ///
  /// Returns [fallback] when [raw] is null, empty or not a valid ISO-8601
  /// timestamp, so a malformed value never leaks onto a user-facing surface.
  static String serverTime(String? raw, {String fallback = AppTimeFormat.fallback}) {
    if (raw == null) return fallback;
    final match = _iso8601.firstMatch(raw.trim());
    if (match == null) return fallback;

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final seconds = match.group(6);
    final offset = match.group(7);

    // Reject impossible calendar/time values rather than echoing the malformed
    // raw string. DateTime is used only as a days-in-month calculator; its
    // time-zone behaviour is deliberately avoided (see class doc).
    if (month < 1 || month > 12) return fallback;
    final daysInMonth = DateTime(year, month + 1, 0).day;
    if (day < 1 || day > daysInMonth) return fallback;
    if (hour > 23 || minute > 59) return fallback;
    if (seconds != null && int.parse(seconds) > 59) return fallback;

    final time = '${hour.toString().padLeft(2, '0')}'
        ':${minute.toString().padLeft(2, '0')}'
        '${seconds == null ? '' : ':${seconds.padLeft(2, '0')}'}';
    final zone = _zoneLabel(offset);
    final suffix = zone.isEmpty ? '' : ' $zone';
    final date = switch (AppLanguageChoice.instance.current) {
      AppLanguage.english =>
        '${day.toString().padLeft(2, '0')} ${_months[month - 1]} $year,',
      AppLanguage.german => '$day. ${_monthsDe[month - 1]} $year,',
      AppLanguage.chinese || AppLanguage.japanese => '$year年$month月$day日',
    };
    return '$date $time$suffix';
  }

  /// Renders an explicit ISO zone offset as a short, readable suffix. An
  /// absent offset returns the empty string (no zone is invented); `Z` and
  /// zero offsets read as `UTC`, others as `UTC±HH:MM`.
  static String _zoneLabel(String? offset) {
    if (offset == null) return '';
    final upper = offset.toUpperCase();
    if (upper == 'Z') return 'UTC';
    final normalized = offset.contains(':')
        ? offset
        : '${offset.substring(0, 3)}:${offset.substring(3)}';
    final sign = normalized.substring(0, 1);
    final parts = normalized.substring(1).split(':');
    if (parts.length != 2) return '';
    final hours = int.tryParse(parts[0]);
    final minutes = int.tryParse(parts[1]);
    // A numerically out-of-range offset is malformed data, not a real zone.
    // Bounding it (numeric ISO/RFC-3339 offsets top out at 23:59) keeps a bad
    // backend value from being echoed into user-facing text as a fabricated
    // "UTC+99:99" — the same "never leak a raw technical string" contract the
    // rest of this formatter enforces for date/time components. Such an offset
    // is treated as absent: the valid wall-clock time is still shown, just
    // without a zone marker rather than with a nonsense one.
    if (hours == null || minutes == null || hours > 23 || minutes > 59) {
      return '';
    }
    if (hours == 0 && minutes == 0) return 'UTC';
    return 'UTC$sign${hours.toString().padLeft(2, '0')}'
        ':${minutes.toString().padLeft(2, '0')}';
  }
}
