import 'dart:convert';

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../capabilities/browser/availability_impact.dart';
import '../capabilities/browser/availability_notice.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/models.dart';

/// Create or edit an app in the backend registry.
///
/// Mirrors POST /apps and PUT /apps/{app_id}: the backend builds an AppManifest
/// from these fields (name is required, icon is 1-2 code points, parameters and
/// outputs are AppParameter lists). Kept local to the settings feature so no
/// shared model/service changes are needed.
class AppFormScreen extends StatefulWidget {
  final AppRecord? existing;
  final AppService appService;

  const AppFormScreen({
    super.key,
    this.existing,
    required this.appService,
  });

  @override
  State<AppFormScreen> createState() => _AppFormScreenState();
}

class _AppFormScreenState extends State<AppFormScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _appIdCtrl;
  late final TextEditingController _descriptionCtrl;
  late final TextEditingController _versionCtrl;
  late final TextEditingController _authorCtrl;
  late final TextEditingController _iconCtrl;
  late final TextEditingController _timeoutCtrl;
  late final TextEditingController _directoryCtrl;
  late final TextEditingController _parametersCtrl;
  late final TextEditingController _outputsCtrl;

  bool _requiresConfirmation = false;
  bool _isAvailable = true;
  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _appIdCtrl = TextEditingController(text: e?.appId ?? '');
    _descriptionCtrl = TextEditingController(text: e?.description ?? '');
    _versionCtrl = TextEditingController(
      text: (e != null && e.version.isNotEmpty) ? e.version : '1.0.0',
    );
    _authorCtrl = TextEditingController(
      text: (e != null && e.author.isNotEmpty) ? e.author : 'custom',
    );
    _iconCtrl = TextEditingController(text: e?.icon ?? '◆');
    _timeoutCtrl = TextEditingController(
      text: (e?.timeoutSeconds ?? 30).toString(),
    );
    _directoryCtrl = TextEditingController(text: e?.directory ?? '');
    _parametersCtrl = TextEditingController(text: _initialParams(e));
    _outputsCtrl = TextEditingController(text: _initialParams(e, outputs: true));
    _requiresConfirmation = e?.requiresConfirmation ?? false;
    _isAvailable = e?.isAvailable ?? true;
  }

  String _initialParams(AppRecord? e, {bool outputs = false}) {
    if (e?.manifest == null || e!.manifest!.isEmpty) return '';
    try {
      final manifest = jsonDecode(e.manifest!) as Map<String, dynamic>;
      final key = outputs ? 'outputs' : 'parameters';
      final list = manifest[key] as List<dynamic>?;
      if (list == null || list.isEmpty) return '';
      return const JsonEncoder.withIndent('  ').convert(list);
    } catch (_) {
      return '';
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _appIdCtrl.dispose();
    _descriptionCtrl.dispose();
    _versionCtrl.dispose();
    _authorCtrl.dispose();
    _iconCtrl.dispose();
    _timeoutCtrl.dispose();
    _directoryCtrl.dispose();
    _parametersCtrl.dispose();
    _outputsCtrl.dispose();
    super.dispose();
  }

  static const _paramKeys = {
    'name',
    'type',
    'description',
    'required',
    'default',
    'enum',
  };

  String? _validateParamList(String? text, String label) {
    final trimmed = text?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! List) return tr('{0} must be a JSON list', [label]);
      for (final item in decoded) {
        if (item is! Map) return tr('Every {0} entry must be a JSON object', [label]);
        final keys = item.keys.map((k) => k.toString()).toSet();
        final unknown = keys.difference(_paramKeys);
        if (unknown.isNotEmpty) {
          return tr('Unknown {0} field: {1}', [label, unknown.first]);
        }
        final enumValue = item['enum'];
        if (enumValue != null && enumValue is! List) {
          return tr('{0} "enum" must be a list', [label]);
        }
        final required = item['required'];
        if (required != null && required is! bool) {
          return tr('{0} "required" must be true or false', [label]);
        }
      }
      return null;
    } catch (_) {
      return tr('{0} must be valid JSON', [label]);
    }
  }

  List<Map<String, dynamic>> _parseParamList(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return [];
    final decoded = jsonDecode(trimmed) as List<dynamic>;
    return decoded
        .map((e) => Map<String, dynamic>.from(e as Map<dynamic, dynamic>))
        .toList();
  }

  Map<String, dynamic> _buildBody() {
    final body = <String, dynamic>{
      'name': _nameCtrl.text.trim(),
      'description': _descriptionCtrl.text.trim(),
      'version': _versionCtrl.text.trim(),
      'icon': _iconCtrl.text,
      'requires_confirmation': _requiresConfirmation,
      'timeout_seconds': int.tryParse(_timeoutCtrl.text.trim()) ?? 30,
    };
    if (_isNew) {
      // `author` is only set at registration. PUT /apps/{app_id} does not accept
      // it, so never send it on edit (the field is read-only there too).
      body['author'] = _authorCtrl.text.trim();
      body['app_id'] = _appIdCtrl.text.trim();
      body['directory'] = _directoryCtrl.text.trim().isEmpty
          ? null
          : _directoryCtrl.text.trim();
      body['parameters'] = _parseParamList(_parametersCtrl.text);
      body['outputs'] = _parseParamList(_outputsCtrl.text);
    } else {
      body['is_available'] = _isAvailable;
    }
    return body;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      if (_isNew) {
        await widget.appService.registerApp(_buildBody());
      } else {
        await widget.appService.updateApp(widget.existing!.appId, _buildBody());
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString()),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? tr('Register App') : tr('Edit App')),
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
                validator: (v) => v == null || v.trim().isEmpty
                    ? tr('Required')
                    : null,
              ),
              if (_isNew)
                TextFormField(
                  controller: _appIdCtrl,
                  decoration: InputDecoration(
                    labelText: tr('App ID'),
                    helperText: tr('Optional — derived from the name if left empty'),
                  ),
                ),
              TextFormField(
                controller: _descriptionCtrl,
                decoration: InputDecoration(labelText: tr('Description')),
                maxLines: 2,
              ),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _versionCtrl,
                      decoration: InputDecoration(labelText: tr('Version')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _authorCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Author'),
                        // The backend sets `author` only at registration:
                        // PUT /apps/{app_id} ignores it. Keep the value visible
                        // when editing but read-only, so a change is not
                        // silently discarded after a successful-looking save.
                        helperText: _isNew ? null : tr('Fixed at registration'),
                      ),
                      readOnly: !_isNew,
                    ),
                  ),
                ],
              ),
              TextFormField(
                controller: _iconCtrl,
                decoration: InputDecoration(
                  labelText: tr('Icon'),
                  helperText: tr('One or two characters, or a single emoji'),
                ),
                validator: (v) {
                  final icon = v ?? '';
                  if (icon.isEmpty) return tr('Required');
                  if (icon.trim() != icon) return tr('No leading/trailing spaces');
                  // Mirror the backend's validate_icon(): it counts Unicode
                  // code points (Python len), while Dart's String.length counts
                  // UTF-16 code units. A flag emoji or two single-code-point
                  // emoji is 2 code points (accepted by the backend) but 4
                  // UTF-16 units, so a length check here wrongly blocked them.
                  if (icon.runes.length > 2) {
                    return tr('One or two characters or a single emoji only');
                  }
                  return null;
                },
              ),
            ]),
            _section(tr('Behavior'), [
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _timeoutCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Timeout (sec)'),
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final value = int.tryParse(v?.trim() ?? '');
                        if (value == null || value <= 0) {
                          return tr('Enter a positive number');
                        }
                        return null;
                      },
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                title: Text(tr('Requires confirmation')),
                value: _requiresConfirmation,
                onChanged: (v) => setState(() => _requiresConfirmation = v),
                contentPadding: EdgeInsets.zero,
              ),
              if (!_isNew) ...[
                SwitchListTile(
                  title: Text(tr('Available')),
                  value: _isAvailable,
                  onChanged: (v) => setState(() => _isAvailable = v),
                  contentPadding: EdgeInsets.zero,
                ),
                // The registry flag is a lifecycle switch, not a cosmetic
                // field: clearing it makes the capability unavailable for
                // every agent. State the blast radius here so the change is
                // never silent and the editor agrees with the browser's
                // lifecycle badge. Reuses the shared backend-gap caveat.
                AvailabilityNotice(
                  impact: AvailabilityImpact(available: _isAvailable),
                ),
              ],
            ]),
            if (_isNew)
              _section(tr('Manifest (optional)'), [
                TextFormField(
                  controller: _directoryCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Directory'),
                    helperText: tr('On-disk app directory, if any'),
                  ),
                ),
                TextFormField(
                  controller: _parametersCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Parameters (JSON list)'),
                    helperText: tr('e.g. [{"name":"goal","type":"string"}]'),
                    helperMaxLines: 2,
                  ),
                  maxLines: 4,
                  keyboardType: TextInputType.multiline,
                  validator: (v) => _validateParamList(v, tr('Parameters')),
                ),
                TextFormField(
                  controller: _outputsCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Outputs (JSON list)'),
                    helperText: tr('e.g. [{"name":"result","type":"string"}]'),
                    helperMaxLines: 2,
                  ),
                  maxLines: 4,
                  keyboardType: TextInputType.multiline,
                  validator: (v) => _validateParamList(v, tr('Outputs')),
                ),
              ]),
            const SizedBox(height: 8),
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
                    : Text(_isNew ? tr('Register App') : tr('Save Changes')),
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
      padding: const EdgeInsets.only(bottom: 16),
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
