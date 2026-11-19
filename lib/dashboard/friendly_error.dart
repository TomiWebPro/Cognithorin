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

  // ApiException carries the response status and the backend's own message —
  // that detail tells the user what was actually rejected, so keep it as-is.
  if (lower.startsWith('apiexception(')) return text;

  if (lower.contains('timeout') || lower.contains('timed out')) {
    return 'The backend did not respond in time. Please try again.';
  }
  if (lower.contains('socketexception') ||
      lower.contains('connection refused') ||
      lower.contains('network is unreachable') ||
      lower.contains('failed host lookup') ||
      lower.contains('no route to host') ||
      lower.contains('connection reset') ||
      lower.contains('httpexception')) {
    return 'Could not reach the backend. Check your connection and try again.';
  }
  if (lower.contains('format') ||
      lower.contains('invalid port') ||
      lower.contains('invalid url')) {
    return 'The backend returned an invalid response. Please try again.';
  }
  if (lower.contains('handshake') ||
      lower.contains('certificate') ||
      lower.contains('tls') ||
      lower.contains('ssl')) {
    return 'Could not establish a secure connection to the backend.';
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
    return 'Could not read the saved connection settings on this device. Try connecting manually.';
  }
  // Any other exception text is implementation detail — never surface it
  // verbatim. Dart's network/parse errors all end in "Exception", while the
  // backend's short messages do not, so they fall through unchanged.
  if (lower.contains('exception')) {
    return 'Could not load data from the backend. Please try again.';
  }
  return text;
}
