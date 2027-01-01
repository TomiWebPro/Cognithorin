/// Human-readable error wording for user-facing error states.
///
/// The app repeatedly surfaces a caught exception verbatim in snackbars and
/// inline banners — `SocketException: Connection refused (errno 111)`,
/// `FormatException: Invalid port`, `HttpException: ...`, a raw `e.toString()`
/// (UX-REVIEW #210, #266, #488). Those strings leak implementation detail, are
/// read aloud badly by assistive technology, and mean nothing to a non-
/// technical user. This helper maps the common exception families to short,
/// actionable wording and, for anything else, strips the noisy `SomeException: `
/// type label while keeping a human-authored message (e.g.
/// `Exception: Name already exists` becomes `Name already exists`).
///
/// It deliberately relies only on [Object.toString] string matching — no
/// `dart:io` types — so it behaves identically on mobile, desktop and web.
/// Callers that need operation-specific context should prepend it, e.g.
/// `'Could not save note: ${AppErrorMessage.friendly(e)}'`.
library;

import '../l10n/l10n.dart';

abstract final class AppErrorMessage {
  /// Neutral wording when an error carries no useful, safe-to-show message.
  static String get generic => tr('Something went wrong. Please try again.');

  /// Converts [error] into a short, friendly, user-facing message.
  ///
  /// A non-null [fallback] is returned only when [error] is null or its text is
  /// empty; recognised exception families get their own stable wording.
  static String friendly(Object? error, {String? fallback}) {
    final text = error?.toString().trim() ?? '';
    if (text.isEmpty) return fallback ?? generic;

    final lower = text.toLowerCase();

    // Certificate / TLS failures first: they are the most specific network
    // class and would otherwise be swept up by the generic connection branch.
    if (_containsAny(lower, const <String>[
      'handshakeexception',
      'tlsexception',
      'certdata',
      'certificate',
      'ssl',
    ])) {
      return tr('Could not establish a secure connection. Check the server address and try again.');
    }

    if (_containsAny(lower, const <String>[
      'timeoutexception',
      'timeout',
    ])) {
      return tr('The request took too long. Please try again.');
    }

    // Reachability failures: socket errors, failed DNS lookups, the `http`
    // package's offline ClientException, etc.
    if (_containsAny(lower, const <String>[
      'socketexception',
      'failed host lookup',
      'connection refused',
      'network is unreachable',
      'no route to host',
      'clientexception',
      'network query failed',
    ])) {
      return tr('Could not reach the server. Check your connection and try again.');
    }

    // Malformed values / JSON: often user input (a port, URL or passkey), so the
    // wording must not claim a server response was at fault. This family is
    // checked BEFORE the generic 4xx/5xx number below: a malformed port or URL
    // such as `FormatException: Invalid port 500` or `... http://host:404/path`
    // contains a 3-digit 4xx/5xx number that is *not* an HTTP status, and must
    // still get the "value not in expected format" wording. The old ordering
    // sent those straight to the status branch and told the user the *server*
    // had a problem when really they had mistyped a port/URL.
    //
    // Detection must cover every way such an error is actually spelled, not just
    // `FormatException`/JSON errors. `ArgumentError.toString()` renders as
    // `Invalid argument(s): <detail>` (e.g. a port `443 out of range`) and a
    // hand-authored URL validation error is commonly `Invalid URL http://…`
    // — neither carries a `FormatException:` marker, so the original four
    // needles let them fall through to the status number below (`...:404` ->
    // "not found", `port 500` -> "server problem"), blaming the server for the
    // user's own typo, and let a bare `Invalid argument(s): …` leak through the
    // generic path verbatim. Match these two forms here so the documented
    // "malformed user input is never a server fault" rule actually holds for
    // them; the returned message is the existing format token below, so no
    // genuine HTTP-status wording changes.
    //
    // The port/host case needs the same treatment even with *no* type prefix.
    // This family's own doc above names "a port" as malformed user input and
    // illustrates it with `FormatException: Invalid port 500` — but the leading
    // `FormatException:` is doing all the matching there. A hand-rolled
    // validation error rendered as a bare `Invalid port 500` (or passed as a
    // plain `String`/`Exception('Invalid port 500')`, which this helper also
    // accepts — see the class doc) matches none of the needles below, falls
    // through to `_httpStatus`, and is wrongly reported as "The server had a
    // problem" for what is really the user's mistyped port. `Invalid host …`
    // is the same class (a malformed connection field, often carrying an
    // address that happens to contain a 4xx/5xx-looking number). Match the two
    // bare phrasings here so the guarantee holds regardless of whether the
    // producer wrapped the detail in a typed exception. The returned message
    // is the existing format token, so genuine HTTP-status wording is
    // unchanged (a real `HttpException: … 500` has none of these phrases).
    if (_containsAny(lower, const <String>[
      'formatexception',
      'jsondecoder',
      '_jsonexception',
      'unexpected character',
      'invalid argument',
      'invalid url',
      'invalid port',
      'invalid host',
    ])) {
      return tr('A value was not in the expected format. Please check it and try again.');
    }

    // A bare connection URL such as `http://host:404/path` or
    // `http://host:443/path` ends in a 3-digit number in the 4xx/5xx range that
    // is a *port*, not an HTTP response status. This family's own doc above
    // cites exactly this form (`... http://host:404/path`) as a malformed value
    // that must never be reported as a server fault, but passes 129/160 only
    // taught it to recognise a *prefix* (`Invalid URL …`, `Invalid port …`,
    // `Invalid host …`). A URL with no such prefix matched none of the needles
    // above, fell through to `_httpStatus`, and was given a response-code wording
    // ("The requested item could not be found." / "The server had a problem.")
    // for what is really a mistyped address — the opposite of this helper's
    // "malformed user input is never a server fault" contract. Port 443 is a
    // valid HTTPS port, so the false attribution also hit a correct URL. Detect
    // the scheme + status-looking-port form here so the format token wins
    // regardless of a prefix. Genuine HTTP exceptions are excluded by the
    // helper below: they name a real `statusCode` and may include a request URI
    // with a numeric port, and must keep their real status wording byte-for-
    // byte (the status branch further down).
    if (_hasStatusLookingUrlPort(lower)) {
      return tr('A value was not in the expected format. Please check it and try again.');
    }

    // A real Dart `TypeError` (a cast/type mismatch, e.g. `note['id'] as
    // String` where the key is null — see the tracker's #501) renders as
    // `type 'Null' is not a subtype of type 'String' in type cast`. It has NO
    // `TypeError: ` prefix, so pass 153's `_typeLabel` regex — which needs a
    // `SomeError: ` label followed by `: ` — cannot match it, and the raw
    // technical string leaked verbatim through this "friendly" surface. That
    // synthetic `TypeError: …` form was what pass 153's probe covered; this is
    // the actual runtime form. It carries no human-authored, safe-to-show
    // message (the whole text is framework-generated), so degrade to the
    // neutral [generic] wording rather than blaming the user's input or the
    // server. Matching the signature in [text] also covers callers that pass
    // `e.toString()` rather than the throwable itself. Distinct from the
    // malformed-input family above: that one maps a recognisable *format*
    // problem to actionable wording; this is an unrecognisable internal type
    // fault with no recovery the user can act on.
    if (text.contains('is not a subtype of type')) return generic;

    // Flutter's plugin exceptions stringify as `Name(args…)` — a bare name and
    // a comma-separated argument list with NO `': '` delimiter
    // (`PlatformException.toString()` is `PlatformException(code, message,
    // details, stacktrace)` and `MissingPluginException.toString()` is
    // `MissingPluginException(message)` — see message_codec.dart:192,214).
    // `_typeLabel` cannot strip that shape, so the raw native code, details and
    // stacktrace currently leak verbatim through this "friendly" surface; worse,
    // a numeric detail (e.g. an HTTP status inside a plugin message) falls into
    // the `_httpStatus` branch below and wrongly blames the server. Handle the
    // shape here, before that branch, keeping only a clean human-authored
    // message when one can be isolated unambiguously and degrading to [generic]
    // otherwise. This covers callers passing either the throwable or its
    // `toString()`, consistent with the rest of this string-only helper.
    if (text.startsWith('PlatformException(') ||
        text.startsWith('MissingPluginException(')) {
      return _friendlyPluginException(text);
    }

    // A 4xx/5xx status embedded in the text gets stable, non-technical wording.
    // Reached only for errors that are not already identified as malformed
    // input above, so a port/status number in a FormatException is not mistaken
    // for a server response code.
    //
    // A real `Error` (Dart's *other* throwable hierarchy — RangeError,
    // StateError, AssertionError, …) is always a LOCAL programming fault, never
    // an HTTP response, so a 4xx/5xx-looking number inside its message is not a
    // status code. The string-only `_httpStatus` heuristic cannot tell a
    // `RangeError …: 404` index from a 404 response, and used to report the
    // former as 'The requested item could not be found.' — blaming the server
    // for a local error. `Error` is in dart:core, so this type check is safe on
    // every platform and needs no dart:io import. Skipping the status branch for
    // Error objects lets them fall through to `_stripTypeLabel`, which already
    // knows how to drop their type label (see the `_typeLabel` doc below).
    //
    // This helper also accepts a *stringified* error (`e.toString()`) — its own
    // class doc names that as a surface it exists to clean up, and callers are
    // being migrated to pass the caught error's text. A String is not `is Error`,
    // so the type check above alone let `RangeError …: 404` / `StateError: … 500`
    // strings fall into `_httpStatus` and be blamed on the server — the exact
    // bug the object check fixed, reintroduced through the documented input
    // path. Detect a leading Error-family type label in [text] too and skip the
    // status branch for it; `_stripTypeLabel` then drops the label and keeps the
    // human-authored message, as it does for Error objects. The match is
    // deliberately restricted to the `Error` hierarchy (not the broader
    // `_typeLabel`, which also matches `Exception`), so a genuine
    // `HttpException: … 404` string keeps its real status wording byte-for-byte.
    final status = (error is Error || _errorTypeLabel.hasMatch(text))
        ? null
        : _httpStatus(text);
    if (status != null) return _statusMessage(status);

    // Unknown error: drop a leading `SomeException: ` label but keep any
    // human-authored message that follows it.
    return _stripTypeLabel(text);
  }

  /// Friendly wording for a failed user action (a Settings create/update/delete,
  /// or an agent-data dialog load) — UX-REVIEW #210.
  ///
  /// [friendly] deliberately collapses any text carrying a 4xx/5xx number —
  /// including `ApiException(500): <backend detail>` — to the generic status
  /// message. That is right for a transport failure, but a backend rejection is
  /// authored detail the user needs ("Name already exists", a validation
  /// reason), so the data screens' `friendlyFetchError` already preserves it.
  /// Use this entry point at action call sites to follow the same rule: keep a
  /// backend exception's own status/detail verbatim, and run every *other*
  /// throwable through [friendly] so a raw `TimeoutException after ...`,
  /// `SocketException: ...`, `FormatException` or Dart `TypeError` never reaches
  /// a SnackBar verbatim. A human-authored message passed as a String is also
  /// friendlified (its type label, if any, is stripped by [friendly]).
  static String friendlyActionError(Object? error) {
    final text = error?.toString().trim() ?? '';
    if (text.startsWith('ApiException(') ||
        text.startsWith('ApiIntegrityException(')) {
      return text;
    }
    return friendly(error);
  }

  static bool _containsAny(String value, List<String> needles) {
    for (final needle in needles) {
      if (value.contains(needle)) return true;
    }
    return false;
  }

  /// Whether [lower] contains a URL whose authority ends in a 3-digit number in
  /// the 4xx/5xx range — a mistaken address/port, not an HTTP response status.
  ///
  /// The regex requires a URL scheme and a `:` followed by exactly three digits
  /// ending the authority (`/` or whitespace/end after it), so ordinary 4-digit
  /// ports (`5000`, `8443`) and non-URL copy never match. A genuine HTTP error
  /// is excluded: it names a real `statusCode` (and may carry a request URI with
  /// its own numeric port), so it must reach the status branch unchanged rather
  /// than be reworded as malformed user input. Checking the lower-cased text
  /// keeps this independent of `dart:io` types and identical on every platform.
  static bool _hasStatusLookingUrlPort(String lower) {
    if (lower.contains('httpexception') || lower.contains('statuscode')) {
      return false;
    }
    return RegExp(r'https?://[^\s/?]*:[45][0-9]{2}(?:/|\s|$)').hasMatch(lower);
  }

  /// The first standalone 3-digit 4xx/5xx code in [text], if any.
  ///
  /// Word boundaries stop a port such as `5000` or `8443` being read as a
  /// status code.
  static int? _httpStatus(String text) {
    final match = RegExp(r'\b(4[0-9]{2}|5[0-9]{2})\b').firstMatch(text);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static String _statusMessage(int status) => switch (status) {
        400 => tr('The request was not valid. Please check it and try again.'),
        401 || 403 =>
          tr('You are not authorised for this action. Please sign in again.'),
        404 => tr('The requested item could not be found.'),
        408 || 429 =>
          tr('The request could not be completed right now. Please try again.'),
        >= 500 => tr('The server had a problem. Please try again shortly.'),
        _ => tr('The request could not be completed. Please try again.'),
      };

  /// Matches a leading exception or error type label such as `Exception: `,
  /// `FormatException: `, `TypeError: ` or `RangeError (index): `, leaving the
  /// human-authored message that follows it.
  ///
  /// Dart has two parallel throwable hierarchies: `Exception` (e.g.
  /// `FormatException`, `HttpException`) and `Error` (e.g. `TypeError`,
  /// `RangeError`, `StateError`, `NoSuchMethodError`, `AssertionError`,
  /// `ConcurrentModificationError`). Both reach `catch` blocks, and a bare
  /// `Error` subclass's `toString()` begins with its own type name, so an
  /// `Exception`-only pattern let that raw technical prefix leak straight
  /// through this "friendly" surface — exactly what this helper exists to
  /// remove. The optional `(scope)` group covers `RangeError`'s
  /// `RangeError (index): …` / `RangeError (length): …` form; `\w*` is
  /// zero-or-more so bare `Exception: ` / `Error: ` prefixes match too.
  /// A message whose leading word merely ends in "Error"/"Exception" but has
  /// no `: ` delimiter still does not match, so ordinary copy is untouched.
  static final RegExp _typeLabel =
      RegExp(r'^\w*(Error|Exception)(\s*\([^)]*\))?: ');

  /// Matches the leading label of a *stringified* Dart `Error` — the type-name
  /// labels of the same hierarchy as [_typeLabel]'s `Error` half (excluding
  /// `Exception`, so a genuine `HttpException: … 404` still reaches the status
  /// branch), plus `StateError.toString()`'s `Bad state: ` prefix. Lets the
  /// status check tell a stringified `RangeError (index): … 404` / `Bad state:
  /// … 500` (a local programming fault) from a real HTTP response code.
  static final RegExp _errorTypeLabel = RegExp(
    r'^(RangeError|StateError|AssertionError|NoSuchMethodError|ConcurrentModificationError|TypeError)'
    r'(\s*\([^)]*\))?: |^Bad state: ',
  );

  static String _stripTypeLabel(String text) {
    final match = _typeLabel.firstMatch(text);
    final stripped = match == null ? text : text.substring(match.end);
    final result = stripped.trim();
    return result.isEmpty ? generic : result;
  }

  /// Best-effort extraction of a plugin exception's human-authored message.
  ///
  /// `MissingPluginException`'s text is framework-generated ("No implementation
  /// found for method … on channel …") with no safe human copy, so it degrades
  /// to [generic]. For `PlatformException(code, message, details, stacktrace)`
  /// the message is kept only for the overwhelmingly common shape where details
  /// and stacktrace are both `null` (file_picker / secure_storage / shared_prefs
  /// normally throw exactly that); a non-null technical payload makes the
  /// comma-separated fields ambiguous, so that case also degrades to [generic]
  /// rather than risk leaking code/details/stacktrace verbatim.
  static String _friendlyPluginException(String text) {
    if (text.startsWith('MissingPluginException(')) return generic;

    const prefix = 'PlatformException(';
    const nullTail = ', null, null)';
    if (!text.endsWith(nullTail)) return generic;

    final inner = text.substring(prefix.length, text.length - nullTail.length);
    final comma = inner.indexOf(', ');
    if (comma < 0) return generic;

    final message = inner.substring(comma + 2).trim();
    if (message.isEmpty || message.toLowerCase() == 'null') return generic;
    return message;
  }
}
