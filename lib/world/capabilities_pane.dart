import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/models.dart';
import '../theme/theme.dart';

/// A read-only "Installed Capabilities" pane for the Agent World.
///
/// The two inputs are real backend snapshots, both read through the typed
/// service layer (which is backed by [ApiClient]):
///
/// * [installedApps] — this agent's installation rows from
///   `GET /agents/{agent_id}/apps` (`AppService.getAgentApps`). Each row carries
///   the app id, its enabled flag and its install/update timestamps.
/// * [catalogApps] — the global catalog from `GET /apps/all`
///   (`AppService.getApps(all: true)`). The only permission-shaped facts the
///   backend actually exposes are a manifest's `requires_confirmation` and
///   `timeout_seconds`; those are shown as *manifest hints*, never as effective
///   per-installation permissions.
/// * [declaredSchemas] — each installed app's manifest-declared config fields,
///   read from `GET /apps/{app_id}/config-schema` (`AppService.getAppConfigSchema`)
///   by the screen. They are rendered as a read-only projection of the real
///   backend schema: no client-side defaults, validation or app-specific form.
/// * `AgentAppRecord.config` — the config JSON the backend already stores per
///   installation and returns in the same `GET /agents/{agent_id}/apps` rows.
///   It is shown verbatim (schema-labelled where possible, secret fields masked)
///   as stored data, never as a client-invented effective setting.
///
/// The capability API in `CAPABILITY_PLUGIN_API.md` (effective permissions,
/// working roots, allowed hosts, process/network scope, output limits,
/// lifecycle states, revisions) is **not implemented by the backend yet**.
/// Rather than invent it, [_PermissionLimits] names those panes as explicitly
/// unavailable. This is the same honesty rule the world status pane uses for
/// the missing run/event stream.
///
/// There are no controls here: no install, enable, disable, configure or
/// uninstall action, and nothing is pinned. Every call is a GET made by the
/// caller; this widget never builds a URI, header or request body.
/// One decoded key/value pair from an installation's stored config.
///
/// The key is the backend's own config key; no label is invented here. A label
/// is only borrowed when the manifest-declared schema has a field of the same
/// name (see [_StoredConfig]).
class StoredConfigEntry {
  final String key;
  final Object? value;

  const StoredConfigEntry({required this.key, required this.value});
}

/// A read-only view of the raw JSON [AgentAppRecord.config] the backend returns
/// in `GET /agents/{agent_id}/apps`.
///
/// This is *stored* configuration, not the vision's resolved "effective
/// settings" (which would carry source, lock and validation state). Parsing is
/// deliberately total: absent config stays absent, and a malformed or
/// non-object payload becomes an explicit error instead of throwing or being
/// silently dropped. No value is synthesised to make a pane look populated.
class StoredConfigView {
  /// `true` when the backend returned a non-empty config string.
  final bool present;

  /// `null` when the payload decoded to an object; otherwise a short reason.
  final String? error;
  final List<StoredConfigEntry> entries;

  const StoredConfigView._({
    required this.present,
    required this.error,
    required this.entries,
  });

  static const StoredConfigView none = StoredConfigView._(
    present: false,
    error: null,
    entries: <StoredConfigEntry>[],
  );

  static StoredConfigView parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return none;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return StoredConfigView._(
        present: true,
        error: tr('malformed JSON'),
        entries: <StoredConfigEntry>[],
      );
    }
    if (decoded is! Map) {
      return StoredConfigView._(
        present: true,
        error: tr('not a JSON object'),
        entries: <StoredConfigEntry>[],
      );
    }
    final entries = <StoredConfigEntry>[];
    decoded.forEach((key, value) {
      entries.add(StoredConfigEntry(key: key.toString(), value: value));
    });
    // Backend JSON object order is not a contract: render deterministically.
    entries.sort((a, b) => a.key.compareTo(b.key));
    return StoredConfigView._(present: true, error: null, entries: entries);
  }
}

class CapabilitiesPane extends StatelessWidget {
  final List<AgentAppRecord> installedApps;
  final bool installedLoading;
  final String? installedError;
  final VoidCallback onRetryInstalled;

  final List<AppRecord> catalogApps;
  final bool catalogLoading;
  final String? catalogError;
  final VoidCallback onRetryCatalog;

  /// Declared config fields keyed by app id. Supplied by the screen from real
  /// `GET /apps/{app_id}/config-schema` reads; this widget never builds a URI
  /// or invents a field. An absent entry renders nothing, so a pane that has
  /// not (or cannot) load a schema stays honest and unchanged.
  final Map<String, AppConfigSchema> declaredSchemas;
  final Map<String, String> schemaErrors;
  final Set<String> schemaLoading;

  const CapabilitiesPane({
    super.key,
    required this.installedApps,
    required this.installedLoading,
    required this.installedError,
    required this.onRetryInstalled,
    required this.catalogApps,
    required this.catalogLoading,
    required this.catalogError,
    required this.onRetryCatalog,
    this.declaredSchemas = const <String, AppConfigSchema>{},
    this.schemaErrors = const <String, String>{},
    this.schemaLoading = const <String>{},
  });

  /// Match an installation to its catalog descriptor by id only. There is no
  /// app-specific switchboard here: any installed app is looked up the same
  /// way, and an app missing from the catalog degrades to an explicit notice.
  static AppRecord? catalogRecordFor(List<AppRecord> catalog, String appId) {
    for (final record in catalog) {
      if (record.appId == appId) return record;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: tr('Installed capabilities pane, read only'),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.apps_outlined,
                      size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('Installed Capabilities'),
                            style: theme.textTheme.titleSmall),
                        Text(
                          tr('Backend installations and catalog hints — no controls'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (installedLoading)
                LoadingIndicator.small(label: tr('Loading installed apps…'))
              else if (installedError != null)
                ErrorWithRetry(message: installedError!, onRetry: onRetryInstalled)
              else if (installedApps.isEmpty)
                EmptyState(
                  title: tr('No installed apps'),
                  message: tr('This agent has no installed capabilities.'),
                  icon: Icons.apps_outlined,
                )
              else ...[
                _EnabledSummary(apps: installedApps),
                const SizedBox(height: AppSpacing.xs),
                ...installedApps.map(
                  (app) => _InstalledAppRow(
                    installation: app,
                    catalog: catalogRecordFor(catalogApps, app.appId),
                    catalogReady: !catalogLoading && catalogError == null,
                    declaredSchema: declaredSchemas[app.appId],
                    schemaError: schemaErrors[app.appId],
                    schemaLoading: schemaLoading.contains(app.appId),
                  ),
                ),
              ],
              // Catalog metadata is a separate snapshot: a failure there is
              // reported once here while the installation rows stay visible
              // and degrade to "catalog metadata unavailable" (honest, not
              // a blank pane). It is rendered even when the installation list
              // is empty or failed, so one snapshot cannot hide the other's
              // error.
              if (catalogLoading)
                LoadingIndicator.small(label: tr('Loading app catalog…'))
              else if (catalogError != null)
                ErrorWithRetry(message: catalogError!, onRetry: onRetryCatalog),
              const SizedBox(height: AppSpacing.sm),
              const _PermissionLimits(),
            ],
          ),
        ),
      ),
    );
  }
}

/// A count derived only from the installation rows the backend returned. The
/// world status pane shows the backend's own count; this one describes exactly
/// the list rendered below, so a stale snapshot cannot hide a mismatch.
class _EnabledSummary extends StatelessWidget {
  final List<AgentAppRecord> apps;

  const _EnabledSummary({required this.apps});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = apps.where((a) => a.isEnabled).length;
    final text = tr('{0} of {1} installed apps enabled', [enabled, apps.length]);
    return Semantics(
      container: true,
      label: text,
      child: Text(text, style: theme.textTheme.bodyMedium),
    );
  }
}

/// One installation, described by its backend row plus (when resolvable) its
/// catalog descriptor. Read-only: the state chip reports a fact, it is not a
/// toggle, and there is no overflow menu.
class _InstalledAppRow extends StatelessWidget {
  final AgentAppRecord installation;
  final AppRecord? catalog;
  final bool catalogReady;
  final AppConfigSchema? declaredSchema;
  final String? schemaError;
  final bool schemaLoading;

  const _InstalledAppRow({
    required this.installation,
    required this.catalog,
    required this.catalogReady,
    required this.declaredSchema,
    required this.schemaError,
    required this.schemaLoading,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appId = installation.appId;
    final label = (catalog != null && catalog!.name.trim().isNotEmpty)
        ? catalog!.name
        : appId;
    final state = installation.isEnabled ? tr('Enabled') : tr('Disabled');
    final installed = installation.installedAt == null
        ? tr('install date not reported')
        : tr('installed {0}', [AppTimeFormat.serverTime(installation.installedAt)]);

    final hints = <String>[];
    if (!catalogReady) {
      hints.add(tr('Catalog metadata unavailable'));
    } else if (catalog == null) {
      hints.add(tr('No catalog record — source missing'));
    } else {
      if (!catalog!.isAvailable) hints.add(tr('Unavailable in catalog'));
      hints.add(tr('Confirmation: {0}', [catalog!.requiresConfirmation ? 'required' : tr('not required')]));
      hints.add(tr('Timeout: {0}s (manifest hint)', [catalog!.timeoutSeconds]));
    }
    final hintText = hints.join('  ·  ');

    return Semantics(
      container: true,
      label: tr('Installed app {0}, app id {1}, {2}, {3}, {4}, read only', [label, appId, state, hints.join(', '), installed]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(
            installation.isEnabled ? Icons.extension : Icons.extension_off,
            size: 18,
            color: theme.colorScheme.primary,
          ),
        ),
        title: Text(label, style: theme.textTheme.bodyMedium),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('App: {0}  ·  {1}', [appId, installed]),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Text(
              hintText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            // Declared settings are an additional read-only projection of the
            // backend schema. Rendered only when a schema snapshot exists (or
            // is in flight/failed), so a pane without schema reads is unchanged.
            if (schemaLoading || schemaError != null || declaredSchema != null)
              _DeclaredSettings(
                schema: declaredSchema,
                error: schemaError,
                loading: schemaLoading,
              ),
            // The installation row already carries the backend's stored config;
            // show it read-only instead of claiming it is unavailable.
            _StoredConfig(raw: installation.config, schema: declaredSchema),
          ],
        ),
        isThreeLine: true,
        trailing: ExcludeSemantics(
          child: Chip(
            avatar: Icon(
              installation.isEnabled ? Icons.check_circle_outline : Icons.block_outlined,
              size: 16,
            ),
            label: Text(state, style: theme.textTheme.labelSmall),
          ),
        ),
      ),
    );
  }
}

/// Bound any backend-supplied value before it reaches the surface, so a long
/// stored config value cannot turn a read-only row into an unbounded blob.
String _clampText(Object value, [int max = 80]) {
  final text = value.toString();
  return text.length <= max ? text : '${text.substring(0, max)}…';
}

/// The manifest-declared settings of one installed app, rendered as data.
///
/// This is a projection of `GET /apps/{app_id}/config-schema`, not a form:
/// there is no text field, switch, save or validation here. Defaults and enum
/// options are the backend's own values and are shown verbatim (bounded in
/// length) with a read-only semantics label. When the schema read fails, the
/// failure is stated in place rather than silently dropping the surface.
class _DeclaredSettings extends StatelessWidget {
  final AppConfigSchema? schema;
  final String? error;
  final bool loading;

  const _DeclaredSettings({
    required this.schema,
    required this.error,
    required this.loading,
  });

  static String labelFor(AppConfigField field) {
    final label = field.label.trim();
    return label.isNotEmpty ? label : field.name;
  }

  /// One read-only line: name, declared type, constraints and backend default.
  static String summaryFor(AppConfigField field) {
    final parts = <String>[field.type];
    if (field.required) parts.add('required');
    final value = field.defaultValue;
    if (value != null) parts.add(tr('default: {0}', [_clampText(value)]));
    if (field.enumValues.isNotEmpty) {
      parts.add(tr('options: {0}', [_clampText(field.enumValues.join(', '), 60)]));
    }
    return '${labelFor(field)} (${parts.join(' · ')})';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Semantics(
      container: true,
      label: tr('Declared settings, read only'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (loading)
            Text(tr('Loading declared settings…'), style: style)
          else if (error != null)
            Text(tr('Declared settings unavailable: {0}', [error]), style: style)
          else if (schema == null || schema!.fields.isEmpty)
            Text(tr('No config fields declared by this app.'), style: style)
          else ...[
            Text(tr('Declared settings:'), style: style),
            ...schema!.fields.map(
              (field) => Semantics(
                container: true,
                label: tr('Declared setting {0}, {1}, read only', [labelFor(field), summaryFor(field)]),
                child: Text('· ${summaryFor(field)}', style: style),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The configuration actually stored for one installation, rendered as data.
///
/// This is the backend's `config` column from the installation row the screen
/// already loads — not a second fetch and not a client-side default. Keys are
/// paired with labels from the manifest-declared schema when one exists, so the
/// surface stays descriptor-driven with no app-specific identifiers. A field
/// the descriptor marks `secret` is reported as set/not set only: its value is
/// never painted, matching the plugin contract's write-only rule.
class _StoredConfig extends StatelessWidget {
  final String? raw;
  final AppConfigSchema? schema;

  const _StoredConfig({required this.raw, required this.schema});

  AppConfigField? _fieldFor(String key) {
    final fields = schema?.fields;
    if (fields == null) return null;
    for (final field in fields) {
      if (field.name == key) return field;
    }
    return null;
  }

  String _labelFor(String key) {
    final label = _fieldFor(key)?.label.trim() ?? '';
    return label.isNotEmpty ? label : key;
  }

  String _valueFor(StoredConfigEntry entry) {
    final value = entry.value;
    final field = _fieldFor(entry.key);
    final isSecret = field != null && field.type.toLowerCase() == 'secret';
    if (isSecret) {
      return value == null ? tr('not set') : tr('set (value hidden)');
    }
    if (value == null) return 'null';
    return _clampText(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final view = StoredConfigView.parse(raw);
    // A pane without a stored config keeps its previous shape: the surface is
    // only added when the backend actually returned a non-empty config value.
    if (!view.present) return const SizedBox.shrink();

    return Semantics(
      container: true,
      label: tr('Stored configuration, read only'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (view.error != null)
            Text(tr('Stored config unreadable: {0}.', [view.error]), style: style)
          else if (view.entries.isEmpty)
            Text(tr('Stored config: no values saved.'), style: style)
          else ...[
            Text(tr('Stored config:'), style: style),
            ...view.entries.map(
              (entry) => Semantics(
                container: true,
                label: tr('Stored setting {0}: {1}, read only', [_labelFor(entry.key), _valueFor(entry)]),
                child: Text(
                  '· ${_labelFor(entry.key)}: ${_valueFor(entry)}',
                  style: style,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The permissions the vision asks for but the current backend cannot expose.
/// Naming them is required: an omitted permission surface would make the world
/// look complete when it is not.
class _PermissionLimits extends StatelessWidget {
  const _PermissionLimits();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notices = <String>[
      tr("Available above: a confirmation requirement, an execution timeout, the manifest-declared config fields and this agent's stored config values."),
      tr('Resolved effective settings (source, lock and validation state, apply timing) and permission scopes — working roots, allowed hosts, process / network scope and output limits — unavailable: no backend permission API.'),
    ];
    return Semantics(
      container: true,
      label: tr('Permissions: catalog hints only, effective scopes unavailable'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Permissions'), style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          ...notices.map(
            (text) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.block_outlined,
                      size: 16, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      text,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
