import 'dart:convert';

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../services/api_service/models.dart';
import '../services/api_service/provider_service.dart';
import 'test_result_format.dart';

class ProviderFormScreen extends StatefulWidget {
  final ProviderRecord? existing;
  final ProviderService providerService;

  const ProviderFormScreen({
    super.key,
    this.existing,
    required this.providerService,
  });

  @override
  State<ProviderFormScreen> createState() => _ProviderFormScreenState();
}

class _ProviderFormScreenState extends State<ProviderFormScreen> {
  // The backend redacts api_key on every GET/PUT response (issue #153) so the
  // live secret never crosses the wire. That sentinel is not a real key — it
  // means "a key is already stored". Treat it as unset in the form so leaving
  // the field blank preserves the stored key and typing a value rotates it.
  static const _redactedApiKey = '***redacted***';

  // HttpProvider.chat only implements bearer/header auth; everything else
  // (including the old `basic` option this form used to offer) falls through
  // to "no Authorization header". Keep the choices in sync with the backend's
  // auth_type enum so the form cannot create a silently broken provider.
  static const _supportedAuthTypes = <String>{'bearer', 'header', 'none'};

  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _endpointPathCtrl;
  late final TextEditingController _bodyTemplateCtrl;
  late final TextEditingController _contentPathCtrl;
  late final TextEditingController _usageInputPathCtrl;
  late final TextEditingController _usageOutputPathCtrl;
  late final TextEditingController _usageCostPathCtrl;
  late final TextEditingController _headerTemplateCtrl;
  late final TextEditingController _authHeaderNameCtrl;
  late final TextEditingController _maxRetriesCtrl;
  late final TextEditingController _timeoutCtrl;
  late final TextEditingController _maxConcurrentCtrl;

  String _authType = 'bearer';
  bool _isStreaming = false;
  bool _isActive = false;
  bool _saving = false;
  bool _testing = false;
  late final bool _hasStoredKey;
  // Issue #153: the backend redacts a stored body_template wholesale, so GET
  // returns the `***redacted***` sentinel instead of the real template. Treat
  // that sentinel as "kept in the backend": leave the field empty (it is not a
  // valid JSON template and used to fail validation, blocking every save of an
  // existing provider) and send '' on save, which the PUT route treats as
  // "keep the stored template".
  late final bool _hasStoredBodyTemplate;
  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _hasStoredKey = e?.apiKey == _redactedApiKey;
    _apiKeyCtrl = TextEditingController(
      text: _hasStoredKey ? '' : (e?.apiKey ?? ''),
    );
    _baseUrlCtrl = TextEditingController(text: e?.baseUrl ?? '');
    _endpointPathCtrl = TextEditingController(
      text: e?.endpointPath ?? '/chat/completions',
    );
    _hasStoredBodyTemplate = e?.bodyTemplate == kRedactedSecret;
    _bodyTemplateCtrl = TextEditingController(
      text: _hasStoredBodyTemplate
          ? ''
          : (e?.bodyTemplate ??
              '{"model": "\${model}", "messages": \${messages_json}, '
                  '"temperature": \${temperature}, "max_tokens": \${max_tokens}}'),
    );
    _contentPathCtrl = TextEditingController(
      text: e?.responseContentPath ?? 'choices.0.message.content',
    );
    _usageInputPathCtrl = TextEditingController(
      text: e?.responseUsageInputPath ?? 'usage.prompt_tokens',
    );
    _usageOutputPathCtrl = TextEditingController(
      text: e?.responseUsageOutputPath ?? 'usage.completion_tokens',
    );
    _usageCostPathCtrl = TextEditingController(text: e?.responseUsageCostPath ?? '');
    _headerTemplateCtrl = TextEditingController(
      text: e?.headersTemplate.entries
              .map((e) => '${e.key}: ${e.value}')
              .join('\n') ??
          '',
    );
    _authHeaderNameCtrl = TextEditingController(text: e?.authHeaderName ?? '');
    _maxRetriesCtrl = TextEditingController(
      text: (e?.maxRetries ?? 3).toString(),
    );
    _timeoutCtrl = TextEditingController(
      text: (e?.timeoutSeconds ?? 60).toString(),
    );
    _maxConcurrentCtrl = TextEditingController(
      text: (e?.maxConcurrent ?? 5).toString(),
    );
    final storedAuthType = e?.authType ?? 'bearer';
    // A provider saved while `basic` was still offered carries an auth_type the
    // backend never implemented: it sends no Authorization header, i.e. it
    // behaves exactly like `none`. DropdownButtonFormField asserts when its
    // initialValue is absent from `items`, so normalise any stale value to
    // `none` (preserving the real-world behaviour) instead of crashing on edit.
    _authType = _supportedAuthTypes.contains(storedAuthType)
        ? storedAuthType
        : 'none';
    _isStreaming = e?.isStreaming ?? false;
    _isActive = e?.isActive ?? false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _apiKeyCtrl.dispose();
    _baseUrlCtrl.dispose();
    _endpointPathCtrl.dispose();
    _bodyTemplateCtrl.dispose();
    _contentPathCtrl.dispose();
    _usageInputPathCtrl.dispose();
    _usageOutputPathCtrl.dispose();
    _usageCostPathCtrl.dispose();
    _headerTemplateCtrl.dispose();
    _authHeaderNameCtrl.dispose();
    _maxRetriesCtrl.dispose();
    _timeoutCtrl.dispose();
    _maxConcurrentCtrl.dispose();
    super.dispose();
  }

  // httpx.Client(base_url=...) in endpoint/providers.py requires an absolute
  // http(s) URL. PUT /providers/{name} stores base_url verbatim, so a bare
  // "localhost:1234" or a typo is saved without complaint and only fails on
  // the first chat request — long after this form reported success. Validate
  // the shape inline, mirroring the other provider-field checks.
  static String? _validateBaseUrl(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return tr('Required');
    final uri = Uri.tryParse(text);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        !uri.hasAuthority ||
        uri.host.isEmpty) {
      return tr('Use an absolute http:// or https:// URL');
    }
    return null;
  }

  // Mirrors the backend's positive-int expectations for these routing knobs.
  // Without this, a typo like "abc" or a negative value silently falls back to
  // the default in _buildRecord(), or is persisted as an unusable value that
  // breaks request routing.
  static String? _validatePositiveInt(String? value) {
    final parsed = int.tryParse(value?.trim() ?? '');
    if (parsed == null || parsed < 1) return tr('Enter a positive whole number');
    return null;
  }

  // HttpProvider._resolved_timeout_seconds() clamps the stored value into
  // [1, MAX_TIMEOUT_SECONDS] (120s in endpoint/providers.py). A larger number
  // is accepted and stored but silently ignored at request time, so reject it
  // here instead of letting the form report a successful save for a timeout
  // the backend will never honour.
  static const _maxTimeoutSeconds = 120;
  static String? _validateTimeout(String? value) {
    final error = _validatePositiveInt(value);
    if (error != null) return error;
    final parsed = int.parse(value!.trim());
    if (parsed > _maxTimeoutSeconds) {
      return tr('Backend caps timeout at {0} seconds', [_maxTimeoutSeconds]);
    }
    return null;
  }

  // HttpProvider.chat() builds the request body with Python's
  // string.Template.substitute() over a fixed substitution map, then parses the
  // result as JSON on *every* chat call. An unknown placeholder raises KeyError
  // and a malformed template raises JSONDecodeError there — both happen long
  // after this form reported a successful save, leaving a provider that looks
  // configured but fails every request. Mirror the backend's substitution keys
  // (including `system_prompt`, which is easy to miss) and validate inline.
  static const _bodyPlaceholders = <String>{
    'model',
    'messages_json',
    'temperature',
    'max_tokens',
    'system_prompt',
  };
  // Anchored to a single character so hasMatch() can't match the empty string.
  static final _templateNameStart = RegExp(r'^[A-Za-z_]$');
  static final _templateNameRest = RegExp(r'^[A-Za-z0-9_]$');

  // HttpProvider.chat() substitutes with Python's string.Template.substitute(),
  // which accepts FOUR forms: '$$' (literal dollar), '$name' and '${name}'
  // (placeholders), and anything else is an invalid placeholder that raises
  // ValueError/KeyError on *every* chat request. Validating only '${...}' let a
  // bare '$top' (common in URL query strings) or a '$schema' JSON key pass this
  // form and break the provider long after it reported "saved". Mirror the
  // backend's full template grammar inline, including the '$$' escape.
  String? _validateBodyTemplate(String? value) {
    final template = value?.trim() ?? '';
    // A stored template comes back redacted; an empty field means "keep the
    // stored template" (PUT ignores an empty body_template) and is valid.
    if (template.isEmpty) return _hasStoredBodyTemplate ? null : tr('Required');

    final substituted = StringBuffer();
    var i = 0;
    while (i < template.length) {
      final ch = template[i];
      if (ch != r'$') {
        substituted.write(ch);
        i++;
        continue;
      }
      // '$$' is the escape for a literal dollar sign.
      if (i + 1 < template.length && template[i + 1] == r'$') {
        substituted.write(r'$');
        i += 2;
        continue;
      }

      String name;
      int end;
      if (i + 1 < template.length && template[i + 1] == '{') {
        final close = template.indexOf('}', i + 2);
        if (close == -1) {
          return tr("Unclosed '\${' placeholder — terminate it with '}'");
        }
        name = template.substring(i + 2, close);
        end = close + 1;
      } else {
        if (i + 1 >= template.length ||
            !_templateNameStart.hasMatch(template[i + 1])) {
          return tr("Invalid '\$' — write '\$\$' for a literal dollar sign");
        }
        var j = i + 2;
        while (j < template.length && _templateNameRest.hasMatch(template[j])) {
          j++;
        }
        name = template.substring(i + 1, j);
        end = j;
      }

      if (!_bodyPlaceholders.contains(name)) {
        return tr('Unknown placeholder \${0}. Allowed: {1}', [name, _bodyPlaceholders.join(', ')]);
      }
      // Substitute representative values the way the backend does.
      // `messages_json` is injected unquoted, so use a JSON list here; the
      // others are scalar values.
      substituted.write(switch (name) {
        'messages_json' => '[]',
        'temperature' => '0.7',
        'max_tokens' => '4096',
        _ => 'model',
      });
      i = end;
    }

    try {
      jsonDecode(substituted.toString());
    } catch (_) {
      return tr('Template must produce valid JSON after substitution');
    }
    return null;
  }

  // PUT /providers/{name} stores endpoint_path verbatim and HttpProvider.chat()
  // then uses it directly as the httpx request URL
  // (`client.stream("POST", url, ...)` in endpoint/providers.py). An empty value
  // posts to the base URL root and a typo is saved without complaint — both
  // only surface as a failure on the first agent chat, long after this form
  // reported "saved". Require a rooted path (the backend's seeded defaults all
  // use one, e.g. /chat/completions) or a fully-qualified http(s) URL.
  static String? _validateEndpointPath(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return tr('Required');
    // httpx percent-encodes raw spaces, so a stray one silently changes the
    // target path rather than failing here. Reject it inline.
    if (text.contains(RegExp(r'\s'))) return tr('Cannot contain spaces');
    if (text.startsWith('/')) return null;
    final uri = Uri.tryParse(text);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      return null;
    }
    return tr('Use a path starting with "/" or an absolute http(s) URL');
  }

  // HttpProvider._navigate() splits a response path on "." and walks dict keys /
  // list indices one segment at a time. A malformed path — leading/trailing dot
  // or a doubled ".." — yields an empty segment that can never match, so the
  // provider silently returns empty content / zero tokens on every request
  // while the form still reported a successful save. Validate the shape here.
  // Usage and cost paths may legitimately be empty (the backend treats a falsy
  // path as "not reported", e.g. ollama's blank usage path), so empty is fine.
  static String? _validateResponsePath(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return null;
    if (text.split('.').any((segment) => segment.isEmpty)) {
      return tr('Use dot-separated keys, e.g. choices.0.message.content');
    }
    return null;
  }

  // `_parseHeaders()` below silently skips any non-empty line that is not
  // "Name: value" (no colon, or an empty name before the colon). Without an
  // inline check, a typo like `X-Api-Key Bearer abc` is accepted, the form
  // reports "saved", and the header quietly never reaches the backend — leaving
  // a provider that fails authentication on every chat request, long after the
  // form reported success. Mirror the parser's rule here so a malformed line is
  // rejected before save, like base_url / endpoint_path / body_template and the
  // response paths already are.
  static String? _validateHeaders(String? value) {
    for (final line in (value ?? '').split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.indexOf(':') <= 0) {
        return tr('One "Name: value" per line — "{0}" has no header name', [trimmed]);
      }
    }
    return null;
  }

  Map<String, String> _parseHeaders() {
    final result = <String, String>{};
    for (final line in _headerTemplateCtrl.text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final colon = trimmed.indexOf(':');
      if (colon > 0) {
        result[trimmed.substring(0, colon).trim()] =
            trimmed.substring(colon + 1).trim();
      }
    }
    return result;
  }

  ProviderRecord _buildRecord() {
    return ProviderRecord(
      id: widget.existing?.id,
      name: _nameCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim().isEmpty
          ? null
          : _apiKeyCtrl.text.trim(),
      baseUrl: _baseUrlCtrl.text.trim(),
      endpointPath: _endpointPathCtrl.text.trim(),
      models: widget.existing?.models ?? {},
      activeModels: widget.existing?.activeModels ?? {},
      headersTemplate: _parseHeaders(),
      authType: _authType,
      // A cleared header name must be sent as '' rather than omitted. The
      // backend's PUT /providers/{name} reads
      // payload.get("auth_header_name", existing.auth_header_name), so an
      // absent key silently keeps the previous custom name — the control
      // looked editable but a reset never persisted. An explicit '' is safe:
      // the backend resolves an empty name to its default x-api-key header
      // (endpoint/providers.py: auth_header_name or "x-api-key"), and toJson()
      // includes the key whenever the value is non-null.
      authHeaderName: _authHeaderNameCtrl.text.trim(),
      bodyTemplate: _bodyTemplateCtrl.text.trim(), // '' keeps the stored one
      responseContentPath: _contentPathCtrl.text.trim(),
      responseUsageInputPath: _usageInputPathCtrl.text.trim(),
      responseUsageOutputPath: _usageOutputPathCtrl.text.trim(),
      // A cleared cost path must be sent as '' rather than omitted. The
      // backend's PUT /providers/{name} reads
      // payload.get("response_usage_cost_path", existing.response_usage_cost_path),
      // so an absent key silently keeps the previous path — clearing this
      // field looked editable but never persisted. An explicit '' is safe:
      // the backend only extracts a cost when the path is truthy
      // (endpoint/providers.py: `if self.record.response_usage_cost_path`), so
      // no cost is read, and toJson() includes the key whenever it is non-null.
      responseUsageCostPath: _usageCostPathCtrl.text.trim(),
      isStreaming: _isStreaming,
      isActive: _isActive,
      maxRetries: int.tryParse(_maxRetriesCtrl.text) ?? 3,
      timeoutSeconds: int.tryParse(_timeoutCtrl.text) ?? 60,
      maxConcurrent: int.tryParse(_maxConcurrentCtrl.text) ?? 5,
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final record = _buildRecord();
      // This form is the single save point: persist here and return the
      // server's record (with its backend-assigned id / redacted key) to the
      // parent, which only folds it into its list and cache.
      final ProviderRecord saved;
      if (_isNew) {
        saved = await widget.providerService.createProvider(record);
      } else {
        saved = await widget.providerService.updateProvider(record.name, record);
      }
      if (!mounted) return;
      Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _test() async {
    // POST /providers/{name}/test probes the *stored* provider by name; there
    // is no route that tests the unsaved values in this form. Use the saved
    // name, not the (possibly edited) Name field: a pending rename would make
    // the backend look up a provider that does not exist and fail with a
    // confusing 404, even though the rename has not been persisted yet. The
    // Test button is only shown when editing an existing provider, so
    // `existing` is always non-null here.
    final savedName = widget.existing!.name;
    setState(() => _testing = true);
    try {
      final result = await widget.providerService.testProvider(savedName);
      if (!mounted) return;
      final available = parseAvailableFlag(result['available']);
      // Tolerate a stringified latency from a cached/older payload. `as num`
      // throws on a String inside build(), which would crash the result dialog.
      final latencyText = formatLatencyMs(result['latency_ms']);
      final error = result['error'];
      // POST /providers/{name}/test also reports when the backend last
      // probed this provider — surface it so a status result is not read as
      // a brand-new measurement when it is a cached health-check value.
      final lastChecked = result['last_checked']?.toString();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Icon(
            available ? Icons.check_circle : Icons.error,
            color: available ? Colors.green : Colors.red,
            size: 40,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                available ? tr('Connection successful') : tr('Connection failed'),
              ),
              if (lastChecked != null && lastChecked.isNotEmpty)
                Text(tr('Last checked: {0}', [lastChecked]),
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
              if (latencyText != null) Text(tr('Latency: {0}', [latencyText])),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error.toString(),
                    style: const TextStyle(fontSize: 13, color: Colors.red),
                  ),
                ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('OK')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString())),
      );
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? tr('Add Provider') : tr('Edit Provider')),
        actions: [
          if (!_isNew)
            TextButton.icon(
              onPressed: _testing ? null : _test,
              icon: _testing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.wifi_find, size: 18),
              label: Text(tr('Test')),
            ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _section(tr('General'), [
              TextFormField(
                controller: _nameCtrl,
                decoration: InputDecoration(labelText: tr('Name *')),
                readOnly: !_isNew,
                validator: (v) =>
                    v == null || v.trim().isEmpty ? tr('Required') : null,
              ),
              TextFormField(
                controller: _baseUrlCtrl,
                decoration: InputDecoration(labelText: tr('Base URL *')),
                validator: _validateBaseUrl,
              ),
              TextFormField(
                controller: _endpointPathCtrl,
                decoration: InputDecoration(
                  labelText: tr('Endpoint Path'),
                  helperText: 'e.g. /chat/completions',
                ),
                validator: _validateEndpointPath,
              ),
              TextFormField(
                controller: _apiKeyCtrl,
                decoration: InputDecoration(
                  labelText: tr('API Key'),
                  helperText: _hasStoredKey
                      ? tr('A key is stored. Leave empty to keep it, or enter a new key to rotate it.')
                      : null,
                  helperMaxLines: 2,
                ),
                obscureText: true,
              ),
              SwitchListTile(
                title: Text(tr('Active provider')),
                subtitle: Text(
                  tr('Route agent requests through this provider when no model is individually activated.'),
                  style: TextStyle(fontSize: 12),
                ),
                value: _isActive,
                onChanged: (v) => setState(() => _isActive = v),
                contentPadding: EdgeInsets.zero,
              ),
            ]),
            _section(tr('Authentication'), [
              DropdownButtonFormField<String>(
                initialValue: _authType,
                decoration: InputDecoration(labelText: tr('Auth Type')),
                items: [
                  DropdownMenuItem(value: 'bearer', child: Text(tr('Bearer Token'))),
                  DropdownMenuItem(value: 'header', child: Text(tr('Custom Header'))),
                  DropdownMenuItem(value: 'none', child: Text(tr('None'))),
                ],
                onChanged: (v) => setState(() => _authType = v ?? 'bearer'),
              ),
              if (_authType == 'header')
                TextFormField(
                  controller: _authHeaderNameCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Auth Header Name'),
                    hintText: 'x-api-key',
                  ),
                ),
            ]),

            _section(tr('Request Mapping'), [
              TextFormField(
                controller: _bodyTemplateCtrl,
                decoration: InputDecoration(
                  labelText: tr('Request Body Template'),
                  helperText:
                      tr('Placeholders: \${model}, \${messages_json}, \${temperature}, \${max_tokens}, \${system_prompt} (optional — extracts system messages when present). Escape a literal \$ as \$\$.'),
                  helperMaxLines: 4,
                ),
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                validator: _validateBodyTemplate,
              ),
              TextFormField(
                controller: _headerTemplateCtrl,
                decoration: InputDecoration(
                  labelText: tr('Custom Headers'),
                  helperText: tr('One "Name: value" per line'),
                ),
                maxLines: 3,
                keyboardType: TextInputType.multiline,
                validator: _validateHeaders,
              ),
            ]),

            _section(tr('Response Mapping'), [
              TextFormField(
                controller: _contentPathCtrl,
                decoration: InputDecoration(
                  labelText: tr('Content JSON Path'),
                  helperText: tr('e.g. choices.0.message.content'),
                ),
                validator: _validateResponsePath,
              ),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _usageInputPathCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Input Tokens Path'),
                        helperText: 'e.g. usage.prompt_tokens',
                      ),
                      validator: _validateResponsePath,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _usageOutputPathCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Output Tokens Path'),
                        helperText: 'e.g. usage.completion_tokens',
                      ),
                      validator: _validateResponsePath,
                    ),
                  ),
                ],
              ),
              TextFormField(
                controller: _usageCostPathCtrl,
                decoration: InputDecoration(
                  labelText: tr('Cost Path (optional)'),
                  helperText: tr('Leave empty if the API reports no cost'),
                ),
                validator: _validateResponsePath,
              ),
            ]),

            _section(tr('Advanced'), [
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _maxRetriesCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Max Retries'),
                      ),
                      keyboardType: TextInputType.number,
                      validator: _validatePositiveInt,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _timeoutCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Timeout (sec)'),
                        helperText: tr('1–{0} seconds', [_maxTimeoutSeconds]),
                      ),
                      keyboardType: TextInputType.number,
                      validator: _validateTimeout,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _maxConcurrentCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Max Concurrent'),
                      ),
                      keyboardType: TextInputType.number,
                      validator: _validatePositiveInt,
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                title: Text(tr('Streaming')),
                value: _isStreaming,
                onChanged: (v) => setState(() => _isStreaming = v),
                contentPadding: EdgeInsets.zero,
              ),
            ]),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_isNew ? tr('Add Provider') : tr('Save Changes')),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          ...children.map((w) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: w,
              )),
        ],
      ),
    );
  }
}
