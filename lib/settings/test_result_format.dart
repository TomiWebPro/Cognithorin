/// Formats the `latency_ms` field returned by the backend's provider test
/// routes (POST /providers/{name}/test and /test-model/{model}).
///
/// The routers return a number, but a cached or older payload can carry the
/// duration as a string. `as num` throws a type error on a String (it does not
/// yield null), and these formatters run inside dialog `build()` methods — a
/// bad value would take down the whole test dialog. Parse through toString()
/// like the note-counter and time/stats readers do, and return null when the
/// value is absent or unparseable so callers can omit the row entirely.
String? formatLatencyMs(dynamic value) {
  final ms = num.tryParse(value?.toString() ?? '')?.toDouble();
  if (ms == null) return null;
  return '${ms.toStringAsFixed(0)} ms';
}

/// Reads the `available` flag from the provider/model test routes (POST
/// /providers/{name}/test and /test-model/{model}).
///
/// The routers return a real bool, but a cached or older payload can carry the
/// flag as a string ("true"/"false", or the "1"/"0" some proxies emit). `as
/// bool?` throws a TypeError on a String (it does not yield null), so a single
/// stringified flag discards an otherwise valid probe result and surfaces only
/// a misleading "failed to test" message. Parse the common spellings through
/// toString() and treat anything unrecognised as unavailable, so the dialog
/// still renders with the rest of the diagnostic data.
bool parseAvailableFlag(dynamic value) => parseBoolFlag(value);

/// Reads a boolean wire flag defensively. Every backend router returns real
/// JSON booleans, but a cached/hand-edited payload (or a proxy that stringifies
/// scalars) can carry "true"/"false" or "1"/"0" instead. `as bool?` throws a
/// TypeError on a String — it does not yield null — so one stringified flag in
/// a dialog `build()` or a switch's `value` takes down the whole view. Parse
/// the common spellings through toString(); anything unrecognised is false.
/// Shared by the provider-test readers above and the tab-persistence readers
/// (PATCH /tabs/{id}/persist, runtime `open_tabs`).
bool parseBoolFlag(dynamic value) {
  if (value is bool) return value;
  final raw = value?.toString().trim().toLowerCase();
  return raw == 'true' || raw == '1' || raw == 'yes';
}
