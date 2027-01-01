/// Composes the declared agent-settings schema into a renderable surface.
///
/// Core sections (identity, model, context window, memory visibility, status)
/// keep their declared order and are always present. App-contributed sections
/// are split into active and inactive groups: disabling an app hides its
/// section from the active group but keeps its values inspectable, so nothing
/// is deleted and re-enabling can restore them after backend revalidation.
library;

import '../../l10n/l10n.dart';
import 'agent_settings_schema.dart';

/// The only keys `PUT /agents/{agent_id}` actually forwards to the agent
/// service layer. `show_context_window`, `show_notes`, `show_diary`,
/// timestamps, `agent_id` and every `app.*` key are accepted-without-effect or
/// read-only; wiring them to an editor would flip a switch that snaps back on
/// reload. Keep this set as the single source of truth for editability.
const Set<String> backendWritableAgentFields = <String>{
  'name',
  'context_window',
  'max_past_actions',
  'agent_can_change_max_past_actions',
  'show_time',
  'model_ref',
  'backup_model_ref',
  'status',
};

/// Why a field cannot be edited. Drives the read-only badge in the view.
enum ReadOnlyReason {
  derived,
  runtimeOverride,
  locked,
  inactiveApp,
  appScoped,
  backendIgnored,
  unsupportedType,
  unsupportedScope,
  legacyValue,
  neverApplies,
}

extension ReadOnlyReasonLabel on ReadOnlyReason {
  String get label => switch (this) {
        ReadOnlyReason.derived => tr('Derived — cannot be edited'),
        ReadOnlyReason.runtimeOverride =>
          tr('Runtime override — read-only (not persisted)'),
        ReadOnlyReason.locked => tr('Locked by policy'),
        ReadOnlyReason.inactiveApp => tr('Inactive app — does not apply'),
        ReadOnlyReason.appScoped => tr('App setting — no write route yet'),
        ReadOnlyReason.backendIgnored => tr('Read-only — backend ignores this field'),
        ReadOnlyReason.unsupportedType => tr('Read-only — unsupported field type'),
        ReadOnlyReason.unsupportedScope => tr('Read-only — unsupported section scope'),
        ReadOnlyReason.legacyValue => tr('Preserved legacy value — no longer in schema'),
        ReadOnlyReason.neverApplies => tr('Read-only — never applies'),
      };
}

/// A field paired with the editability decision the composer made for it.
class ComposedField {
  final ResolvedSettingsField field;
  final bool canEdit;
  final ReadOnlyReason? readOnlyReason;

  const ComposedField({
    required this.field,
    required this.canEdit,
    this.readOnlyReason,
  });
}

/// A section whose fields have resolved editability.
class ComposedSection {
  final SettingsSection section;
  final List<ComposedField> fields;

  const ComposedSection({required this.section, required this.fields});

  bool get hasEditableFields => fields.any((field) => field.canEdit);
}

/// The composed surface: core sections, active app sections, and the
/// preserved-but-inactive app sections.
class ComposedAgentSettings {
  final int revision;
  final List<ComposedSection> coreSections;
  final List<ComposedSection> activeAppSections;
  final List<ComposedSection> inactiveAppSections;

  /// Sections whose declared scope this host does not understand. They are
  /// kept visible and read-only instead of being relabelled as core or app —
  /// a newer contribution is never silently turned into an editable surface
  /// (CAPABILITY_PLUGIN_API.md §2 rule 3).
  final List<ComposedSection> unsupportedSections;

  /// Preserved values for undeclared (`unknown_fields`) keys. They are owned
  /// by no section and are always read-only: the backend no longer declares a
  /// write route for them, so no editor may be offered.
  final List<ComposedField> preservedFields;

  const ComposedAgentSettings({
    required this.revision,
    required this.coreSections,
    required this.activeAppSections,
    required this.inactiveAppSections,
    this.unsupportedSections = const <ComposedSection>[],
    this.preservedFields = const <ComposedField>[],
  });

  /// Declaration order: core first, then enabled app sections, then inactive
  /// ones, then unsupported contributions. Navigation stays stable when an app
  /// is enabled or disabled.
  Iterable<ComposedSection> get allSections => <ComposedSection>[
        ...coreSections,
        ...activeAppSections,
        ...inactiveAppSections,
        ...unsupportedSections,
      ];
}

/// Turns a declared schema into [ComposedAgentSettings].
///
/// A future backend adapter can inject a different writable-field set; by
/// default editability is governed by [backendWritableAgentFields], the exact
/// keys the current `PUT /agents/{id}` route honours.
class AgentSettingsComposer {
  final Set<String> writableFields;

  const AgentSettingsComposer({this.writableFields = backendWritableAgentFields});

  ComposedAgentSettings compose(AgentSettingsSchema schema) {
    final core = <ComposedSection>[];
    final activeApps = <ComposedSection>[];
    final inactiveApps = <ComposedSection>[];
    final unsupported = <ComposedSection>[];

    for (final section in schema.sections) {
      final composed = _composeSection(section);
      // The backend resolves conditional visibility and returns it as a plain
      // flag (CAPABILITY_PLUGIN_API.md §5.2/§7.1). An *app* section whose fields
      // are all hidden has nothing to render: dropping it avoids a stray empty
      // card or group header for a contribution the backend said does not
      // apply.
      //
      // A CORE section is different. VISION §6 "Agent settings are dynamic
      // too" says core sections (identity, model, context window, memory
      // visibility, status) are *always present*, and §7.3 "Dynamic surfaces,
      // stable navigation" says core panes keep stable positions and every
      // absent surface states why. Silently dropping a core section because a
      // policy hid all its fields would remove the stable backbone of the
      // surface and hide agent state — so it is kept with zero visible fields
      // and the view explains that the backend hid them. The values themselves
      // are still held in [AgentSettingsSchema], never deleted.
      if (composed.fields.isEmpty && section.scope != SettingsScope.core) {
        continue;
      }
      if (section.scope == SettingsScope.unsupported) {
        unsupported.add(composed);
      } else if (section.scope == SettingsScope.core) {
        core.add(composed);
      } else if (section.isActive) {
        activeApps.add(composed);
      } else {
        inactiveApps.add(composed);
      }
    }

    return ComposedAgentSettings(
      revision: schema.revision,
      coreSections: core,
      activeAppSections: activeApps,
      inactiveAppSections: inactiveApps,
      unsupportedSections: unsupported,
      preservedFields: [
        for (final field in schema.preservedFields)
          ComposedField(
            field: field,
            canEdit: false,
            readOnlyReason: ReadOnlyReason.legacyValue,
          ),
      ],
    );
  }

  ComposedSection _composeSection(SettingsSection section) {
    final fields = <ComposedField>[
      for (final field in section.fields)
        if (field.visible)
          ComposedField(
            field: field,
            canEdit: _canEdit(section, field),
            readOnlyReason: _readOnlyReason(section, field),
          ),
    ];
    // Fields render in the backend-declared `order`, not raw map insertion
    // order (CAPABILITY_PLUGIN_API.md §5 `order`, §7.3 stable order from the
    // descriptor). A field with no order sorts after declared ones, and ties
    // keep declaration order so the surface is stable when an app adds or
    // reorders a contribution. Visibility is already resolved above, so a
    // hidden field can never leave a stray gap in the sequence.
    final indexed = fields.asMap().entries.toList();
    indexed.sort((a, b) {
      final ao = a.value.field.order ?? 1 << 30;
      final bo = b.value.field.order ?? 1 << 30;
      final cmp = ao.compareTo(bo);
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
    return ComposedSection(
      section: section,
      fields: [for (final entry in indexed) entry.value],
    );
  }

  /// A field is editable only when it is a core field of a type the backend
  /// writes, is neither locked, derived nor a runtime override, lives in the
  /// writable set, and is a type this client can render. A temporary runtime
  /// override is never persisted (ACHIEVING_VISION.md §5.2), so writing the
  /// agent record cannot change the value actually in effect. An unknown type
  /// must never be offered an editor — that would be the "text box that
  /// corrupts data" the plugin contract forbids (CAPABILITY_PLUGIN_API.md §11).
  ///
  /// `apply: never` is the backend's explicit read-only/derived timing
  /// (ACHIEVING_VISION.md §5.5): the declared value is never put into effect,
  /// so an editor here would let the user "save" a change that can never apply.
  // Only a recognised core scope is editable. An unrecognised scope is never
  // treated as core, even when its key is one the PUT route honours: writing it
  // would apply a setting whose scope this host does not understand.
  bool _canEdit(SettingsSection section, ResolvedSettingsField field) =>
      section.isActive &&
      section.scope == SettingsScope.core &&
      field.isSupportedType &&
      !field.derived &&
      !field.runtimeOverride &&
      !field.locked &&
      !field.legacy &&
      field.apply != 'never' &&
      writableFields.contains(field.key);

  ReadOnlyReason? _readOnlyReason(
    SettingsSection section,
    ResolvedSettingsField field,
  ) {
    // Check the scope before the inactive-app branch: an unsupported section
    // is also inactive, but calling it an "inactive app" would relabel a newer
    // scope as one this host knows (CAPABILITY_PLUGIN_API.md §2 rule 3).
    if (section.scope == SettingsScope.unsupported) {
      return ReadOnlyReason.unsupportedScope;
    }
    if (!section.isActive) return ReadOnlyReason.inactiveApp;
    if (field.legacy) return ReadOnlyReason.legacyValue;
    if (field.derived) return ReadOnlyReason.derived;
    if (field.locked) return ReadOnlyReason.locked;
    // A runtime override is read-only for a different reason than a lock: the
    // backend resolves the effective value from a temporary layer that a PUT
    // cannot touch (ACHIEVING_VISION.md §5.2). It outranks the generic app/ignored
    // reasons below, but a more specific derived or lock reason above still wins.
    if (field.runtimeOverride) return ReadOnlyReason.runtimeOverride;
    if (!field.isSupportedType) return ReadOnlyReason.unsupportedType;
    if (section.scope == SettingsScope.app) return ReadOnlyReason.appScoped;
    if (!writableFields.contains(field.key)) return ReadOnlyReason.backendIgnored;
    // Only a field that would otherwise be editable reaches this point. The
    // backend declared its value never takes effect, so a control here would
    // pretend to save something the runtime will not use. More specific
    // reasons (derived, locked, inactive, backend-ignored) above still win.
    if (field.apply == 'never') return ReadOnlyReason.neverApplies;
    return null;
  }
}
