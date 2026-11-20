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
