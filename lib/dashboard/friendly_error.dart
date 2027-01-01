import '../l10n/l10n.dart';

/// Translate a raw backend-fetch failure into a short, user-facing message.
///
/// The data screens bound their loads so a stalled backend resolves into their
/// existing error state instead of holding the shimmer open. That error state
/// (and the refresh SnackBars) used to render `e.toString()` verbatim, so a
/// stall showed `TimeoutException after 0:00:30.000000: ...` in large, bold
/// text — implementation detail that reads like a crash. The onboarding
/// connect screen already maps these same exception shapes to plain guidance;
/// mirror it here so every error state stays actionable and consistent.
///
/// Short, meaningful messages (an ApiException's status code and backend
/// detail, HTTP status strings, auth failures) pass through unchanged so no
/// useful information is lost.
String friendlyFetchError(Object error) {
  final text = error.toString();
  final lower = text.toLowerCase();

  // A raw Dart `Error` is not an `Exception`, so its `toString()` never carries
  // the word "Exception" and the `lower.contains('exception')` catch-all below
  // cannot translate it. The dashboard/stats catch sites pass the throwable
  // itself here, so the runtime type is authoritative: a plugin mismatch that
  // throws NoSuchMethodError, or a shape drift that slips past the raw-map
  // guards and throws a TypeError, must not dump framework jargon
  // ("Bad state: ...", "RangeError: ...", "type 'X' is not a subtype ...") into
  // a large, bold ErrorWithRetry. The string patterns at the bottom cover the
  // stringified form, which is what main.dart hands us for a failed startup
  // restore (_initError is already a String by then). No new widget or string
  // in the common path.
  if (error is Error) {
    return tr('Could not load data from the backend. Please try again.');
  }

  // ApiException carries the response status and the backend's own message —
  // that detail tells the user what was actually rejected, so keep it as-is.
  if (lower.startsWith('apiexception(')) return text;

  if (lower.contains('timeout') || lower.contains('timed out')) {
    return tr('The backend did not respond in time. Please try again.');
  }
  if (lower.contains('socketexception') ||
      lower.contains('connection refused') ||
      lower.contains('network is unreachable') ||
      lower.contains('failed host lookup') ||
      lower.contains('no route to host') ||
      lower.contains('connection reset') ||
      lower.contains('httpexception')) {
    return tr('Could not reach the backend. Check your connection and try again.');
  }
  if (lower.contains('format') ||
      lower.contains('invalid port') ||
      lower.contains('invalid url')) {
    return tr('The backend returned an invalid response. Please try again.');
  }
  if (lower.contains('handshake') ||
      lower.contains('certificate') ||
      lower.contains('tls') ||
      lower.contains('ssl')) {
    return tr('Could not establish a secure connection to the backend.');
  }
  // Startup restore reads the saved URL (SharedPreferences) and credentials
  // (flutter_secure_storage) through platform channels before it ever reaches
  // the backend. Those failures carry raw `MissingPluginException` /
  // `PlatformException` text. The startup error banner also offers a "Connect
  // manually instead" escape, so point there rather than blaming the backend
  // (which the generic "exception" branch below would do) or dumping the
  // platform message. This helper is shared with the data screens, where such
  // failures are not expected, so the extra case is harmless there.
  if (lower.contains('missingpluginexception') ||
      lower.contains('platformexception') ||
      lower.contains('sharedpreferences') ||
      lower.contains('fluttersecurestorage')) {
    return tr('Could not read the saved connection settings on this device. Try connecting manually.');
  }
  // Any other exception text is implementation detail — never surface it
  // verbatim. Dart's network/parse *Exceptions* end in "Exception", but the
  // parallel *Error* hierarchy does not: a stringified TypeError reads
  // "type 'X' is not a subtype of type 'Y' in type cast", while StateError,
  // RangeError, NoSuchMethodError, UnsupportedError, ArgumentError,
  // AssertionError and ConcurrentModificationError carry only their own label
  // or a framework phrase (verified against the SDK's toString()). main.dart
  // stringifies the boot failure before calling here, so the runtime check
  // above cannot cover that path — match both the TypeError signature and the
  // Error labels here so the startup banner and the data-screen error states
  // stay actionable. Short backend messages ("Server returned status 404",
  // "Authentication failed", "Connection lost") carry none of these markers
  // and still pass through unchanged. No new widget or string is introduced.
  if (lower.contains('exception') ||
      lower.contains('is not a subtype of type') ||
      RegExp(r'(bad state:|rangeerror:|nosuchmethoderror:|unsupported operation:|'
              r'invalid argument\(s\)|assertion failed:|concurrent modification)')
          .hasMatch(lower)) {
    return tr('Could not load data from the backend. Please try again.');
  }
  return text;
}
