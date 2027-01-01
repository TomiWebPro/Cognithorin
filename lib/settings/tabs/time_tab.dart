import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../l10n/l10n.dart';
import '../../services/api_service/api_client.dart';

class TimeTab extends StatefulWidget {
  final ApiClient apiClient;

  /// Notifies the host that /time/config was successfully written, so tabs that
  /// cache the clock (notably Alarms) can re-read it before validating input.
  final VoidCallback? onClockChanged;

  /// Opens the Alarms tab. Agent-time alarms are validated and fired against
  /// the clock configured here, and the Alarms tab already links back here via
  /// its "Configure time" shortcut — without the reverse link, changing the
  /// clock left no direct way to review or create the alarms it governs.
  final VoidCallback? onOpenAlarms;

  const TimeTab({
    super.key,
    required this.apiClient,
    this.onClockChanged,
    this.onOpenAlarms,
  });

  @override
  State<TimeTab> createState() => _TimeTabState();
}

class _TimeTabState extends State<TimeTab> {
  bool _loading = true;
  bool _saving = false;
  bool _initialized = false;
  Timer? _autoSaveTimer;
  final _realEpochCtrl = TextEditingController();
  final _agentEpochCtrl = TextEditingController();
  /// Exact ratio entered by the user. GET /time/config accepts any positive
  /// float (core/time/time_service.py only rejects ratio <= 0), but the slider
  /// below spans just 0.01–100. Keep the typed value as the source of truth so
  /// ratios outside that window (e.g. 0.001 or 500) are reachable and are not
  /// silently rewritten to a slider-derived approximation on the next save.
  final _ratioCtrl = TextEditingController(text: '1.0');
  final _ratioFormKey = GlobalKey<FormState>();
  /// PUT /time/config validates `real_epoch`/`agent_epoch` with Python's
  /// datetime.fromisoformat and returns a 422 on an unparseable string. The
  /// epoch fields are now directly editable (so an exact UTC offset / seconds
  /// value the backend accepts is reachable), which means a typo must get the
  /// same inline feedback the ratio field already gets instead of producing a
  /// failed write with no explanation.
  final _epochFormKey = GlobalKey<FormState>();
  double _ratioSliderValue = 0.5;

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _realEpochCtrl.dispose();
    _agentEpochCtrl.dispose();
    _ratioCtrl.dispose();
    super.dispose();
  }

  /// Reads the backend's `ratio` defensively. GET /time/config normally sends a
  /// positive float, but a stale/cached or hand-edited payload can carry a
  /// non-numeric, zero, negative or non-finite value. Feeding such a value to
  /// log() in [_loadConfig]/[_silentRefresh] yields -infinity or NaN, and Slider
  /// asserts its value is finite and within [0,1] — a NaN [_ratioSliderValue]
  /// therefore crashes the whole Time tab on build. Fall back to the neutral
  /// 1.0 for those malformed values so the slider stays renderable, while valid
  /// out-of-slider-window ratios (0.001, 500, ...) are preserved exactly, as
  /// they were before.
  static double _wireRatio(dynamic value) {
    final parsed = num.tryParse(value?.toString() ?? '');
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed <= 0) {
      return 1.0;
    }
    return parsed.toDouble();
  }

  /// Mirrors core/time/time_service.set_config, which rejects a non-positive
  /// ratio with ValueError (surfaced as 422 by PUT /time/config). Validate here
  /// so a half-typed or invalid value is never autosaved back to the backend.
  static String? _validateRatio(String? value) {
    final parsed = double.tryParse(value?.trim() ?? '');
    if (parsed == null) return tr('Enter a number');
    // double.tryParse accepts "NaN"/"Infinity"; those would serialise to
    // invalid JSON and are not valid ratios for the backend either.
    if (parsed.isNaN || parsed.isInfinite) return tr('Enter a finite number');
    if (parsed <= 0) return tr('Ratio must be greater than 0');
    return null;
  }

  /// Both epochs are optional on PUT /time/config — an empty value means "keep
  /// the current epoch" and the key is left out of the request body. A non-empty
  /// value must parse as an ISO date-time, matching the backend's
  /// datetime.fromisoformat check (Dart's DateTime.tryParse accepts the same
  /// set of ISO forms the backend stores, including its default
  /// `1970-01-01T00:00:00+00:00`). Rejecting it here avoids a round-trip 422 and
  /// keeps the invalid text in the field so the user can correct it.
  static String? _validateEpoch(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (DateTime.tryParse(text) == null) {
      return tr('Use an ISO date-time, e.g. 2026-01-01T00:00:00Z');
    }
    return null;
  }

  Future<void> _loadConfig() async {
    setState(() => _loading = true);
    try {
      final data = await widget.apiClient.get('/time/config');
      if (!mounted) return;
      setState(() {
        _realEpochCtrl.text = data['real_epoch']?.toString() ?? '';
        _agentEpochCtrl.text = data['agent_epoch']?.toString() ?? '';
        // Tolerate a stringified or malformed ratio from a cached/older
        // payload: the old `num.tryParse(...) ?? 1.0` still let 0/negative/NaN
        // through, which turned the slider value into -inf/NaN below and
        // crashed on build. [_wireRatio] keeps only a positive finite value.
        final ratio = _wireRatio(data['ratio']);
        _ratioSliderValue = ((log(ratio) / ln10) + 2) / 4;
        // The exact backend value, even when it sits outside the slider's
        // 0.01–100 window (the slider is clamped for display only).
        _ratioCtrl.text = ratio.toString();
        _loading = false;
        _initialized = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _initialized = true;
        });
      }
    }
  }

  void _scheduleAutoSave() {
    if (!_initialized) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) _saveConfig(showSnack: false);
    });
  }

  Future<void> _saveConfig({bool showSnack = true}) async {
    // The numeric field is the source of truth: the slider only spans 0.01–100
    // while the backend accepts any positive float. Validate both forms so an
    // invalid value shows inline and is never persisted on autosave. An epoch
    // typo would otherwise be PUT verbatim and rejected with a 422, leaving the
    // field holding bad text with no feedback.
    final ratioText = _ratioCtrl.text.trim();
    final ratioError = _validateRatio(ratioText);
    final epochsValid = _epochFormKey.currentState?.validate() ?? true;
    if (ratioError != null || !epochsValid) {
      _ratioFormKey.currentState?.validate();
      return;
    }
    setState(() => _saving = true);
    try {
      final body = <String, dynamic>{};
      if (_realEpochCtrl.text.trim().isNotEmpty) {
        body['real_epoch'] = _realEpochCtrl.text.trim();
      }
      if (_agentEpochCtrl.text.trim().isNotEmpty) {
        body['agent_epoch'] = _agentEpochCtrl.text.trim();
      }
      body['ratio'] = double.parse(ratioText);
      await widget.apiClient.put('/time/config', body: body);
      if (!mounted) return;
      if (showSnack) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Time config saved')), backgroundColor: Colors.green.shade600),
        );
      }
      // The new clock is live on the backend: tell the host so the Alarms tab
      // re-reads it before its next hint/validation instead of using stale data.
      widget.onClockChanged?.call();
      _silentRefresh();
    } catch (e) {
      if (!mounted) return;
      if (showSnack) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Failed: {0}', [e])), backgroundColor: Theme.of(context).colorScheme.error),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _silentRefresh() async {
    try {
      final data = await widget.apiClient.get('/time/config');
      if (!mounted) return;
      setState(() {
        _realEpochCtrl.text = data['real_epoch']?.toString() ?? '';
        _agentEpochCtrl.text = data['agent_epoch']?.toString() ?? '';
        // Tolerate a stringified or malformed ratio from a cached/older
        // payload: the old `num.tryParse(...) ?? 1.0` still let 0/negative/NaN
        // through, which turned the slider value into -inf/NaN below and
        // crashed on build. [_wireRatio] keeps only a positive finite value.
        final ratio = _wireRatio(data['ratio']);
        _ratioSliderValue = ((log(ratio) / ln10) + 2) / 4;
        // The exact backend value, even when it sits outside the slider's
        // 0.01–100 window (the slider is clamped for display only).
        _ratioCtrl.text = ratio.toString();
      });
    } catch (_) {}
  }

  Future<void> _resetToDefaults() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Reset Time Config')),
        content: Text(tr('Reset time configuration to defaults?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Reset'))),
        ],
      ),
    );
    if (confirm != true) return;

    _autoSaveTimer?.cancel();
    setState(() => _saving = true);
    try {
      await widget.apiClient.put('/time/config', body: {
        'real_epoch': '1970-01-01T00:00:00+00:00',
        'agent_epoch': '1970-01-01T00:00:00+00:00',
        'ratio': 1.0,
      });
      await _silentRefresh();
      if (!mounted) return;
      widget.onClockChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Time config reset to defaults')), backgroundColor: Colors.green.shade600),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Failed: {0}', [e])), backgroundColor: Theme.of(context).colorScheme.error),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickEpoch(TextEditingController controller) async {
    final firstDate = DateTime(1970);
    final lastDate = DateTime(2100);
    final current = DateTime.tryParse(controller.text) ?? DateTime.now();
    // showDatePicker asserts that initialDate lies within [firstDate, lastDate].
    // The backend accepts any ISO epoch, so a value outside the picker's range
    // (e.g. year 2200, or a stale hand-edited row) would crash the dialog.
    // Clamp to the nearest bound instead of taking down the Time tab.
    final initialDate = current.isBefore(firstDate)
        ? firstDate
        : current.isAfter(lastDate)
            ? lastDate
            : current;
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null) return;
    if (!mounted) return;
    // The date/time pickers return the same wall-clock components the helper
    // label renders in UTC, so rebuild the instant in UTC rather than as a
    // local DateTime converted with toUtc(). The latter baked the device
    // offset into a value the backend stores verbatim: picking 12:34 on a
    // UTC+2 device silently wrote 10:34Z, shifting the clock that drives
    // agent-time alarms. Keep the existing seconds too — the picker only edits
    // date/hour/minute, and zeroing them discarded real epoch precision.
    final picked = DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
      current.second,
    );
    setState(() {
      controller.text = picked.toIso8601String();
    });
    _scheduleAutoSave();
  }

  String _formatEpoch(String iso) {
    if (iso.isEmpty) return tr('Not set');
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso;
    // A backend that was never configured reports the Unix epoch, which
    // reads as a broken clock rather than an empty value (VUX31-19). Name
    // the unset state instead of printing 1970.
    if (dt.millisecondsSinceEpoch == 0) return tr('Not set');
    final y = dt.year.toString();
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$y-$mo-$d  $h:$mi:$s UTC';
  }

  Widget _buildEpochPicker({
    required TextEditingController controller,
    required String label,
  }) {
    // The raw ISO string is now directly editable: PUT /time/config accepts any
    // datetime.fromisoformat value (including seconds and a UTC offset), which
    // the calendar button alone could not express. Keep the friendly formatted
    // value as helper text and open the picker from the suffix button.
    return TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        helperText: _formatEpoch(controller.text),
        border: const OutlineInputBorder(),
        isDense: true,
        suffixIcon: IconButton(
          icon: const Icon(Icons.edit_calendar, size: 20),
          tooltip: tr('Pick a date and time'),
          onPressed: () => _pickEpoch(controller),
        ),
      ),
      style: const TextStyle(fontSize: 13),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator: _validateEpoch,
      onChanged: (_) {
        // Refresh the formatted helper line, and only autosave valid input —
        // an invalid epoch must stay put with its inline error, like the ratio.
        setState(() {});
        if (_validateEpoch(controller.text) == null) _scheduleAutoSave();
      },
    );
  }

  Widget _buildRatioSlider() {
    final ratio = pow(10, (_ratioSliderValue * 4) - 2).toDouble();
    // The label reflects the exact value being saved, not just the slider's
    // 0.01–100 approximation (which can differ when a ratio was typed).
    final displayRatio = double.tryParse(_ratioCtrl.text.trim()) ?? ratio;
    String label;
    if (displayRatio < 0.99) {
      label = tr('{0}× slower', [displayRatio.toStringAsFixed(3)]);
    } else if (displayRatio > 1.01) {
      label = tr('{0}× faster', [displayRatio.toStringAsFixed(3)]);
    } else {
      label = tr('1.0× normal');
    }
    return Form(
      key: _ratioFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Time Ratio (real:agent)'), style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('0.01', style: TextStyle(fontSize: 11)),
              Expanded(
                child: Slider(
                  // Defense in depth: even if a future edit seeds this with a
                  // non-finite value, never hand Slider a NaN/infinity (its
                  // range assert would crash the tab). [_wireRatio] already
                  // guarantees finite values on every load/save path.
                  value: _ratioSliderValue.isFinite
                      ? _ratioSliderValue.clamp(0.0, 1.0)
                      : 0.5,
                  min: 0.0,
                  max: 1.0,
                  divisions: 200,
                  onChanged: (v) {
                    // Keep the exact field in sync with the quick selector so
                    // _saveConfig persists precisely what the slider displays.
                    final exact = pow(10, (v * 4) - 2).toDouble();
                    setState(() {
                      _ratioSliderValue = v;
                      _ratioCtrl.text = exact.toString();
                    });
                    _scheduleAutoSave();
                  },
                ),
              ),
              const Text('100', style: TextStyle(fontSize: 11)),
            ],
          ),
          Center(child: Text(label, style: const TextStyle(fontSize: 13))),
          const SizedBox(height: 8),
          TextFormField(
            controller: _ratioCtrl,
            decoration: InputDecoration(
              labelText: tr('Exact ratio'),
              helperText: tr('Any positive number (e.g. 0.001 or 500)'),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: _validateRatio,
            onChanged: (_) {
              // Autosave valid values; invalid ones stay put with an inline
              // error instead of being silently clamped or dropped.
              if (_validateRatio(_ratioCtrl.text) == null) _scheduleAutoSave();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.schedule, size: 20, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Text(tr('Simulated Clock'), style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 16),
                Form(
                  key: _epochFormKey,
                  child: Column(
                    children: [
                      _buildEpochPicker(
                          controller: _realEpochCtrl, label: tr('Real Epoch')),
                      const SizedBox(height: 12),
                      _buildEpochPicker(
                          controller: _agentEpochCtrl, label: tr('Agent Epoch')),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _buildRatioSlider(),
                const SizedBox(height: 16),
                if (_saving)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14, height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(tr('Saving...'), style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _saving ? null : _resetToDefaults,
                    child: Text(tr('Reset to Defaults')),
                  ),
                ),
                // The Alarms tab links here ("Configure time") because agent
                // alarms are checked against this clock; offer the return trip
                // so a clock change can be followed straight to the alarms it
                // governs instead of a sidebar hunt.
                if (widget.onOpenAlarms != null) ...[
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.alarm, size: 14, color: Colors.grey),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          tr('Agent-time alarms fire against this clock'),
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ),
                      TextButton(
                        onPressed: widget.onOpenAlarms,
                        child: Text(tr('View alarms'),
                            style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
