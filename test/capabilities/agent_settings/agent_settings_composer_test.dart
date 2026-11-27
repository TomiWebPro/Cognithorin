import 'package:cognithor_frontend/capabilities/agent_settings/agent_settings_composer.dart';
import 'package:cognithor_frontend/capabilities/agent_settings/agent_settings_schema.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures/agent_schema_fixture.dart';

ComposedAgentSettings compose([Map<String, dynamic>? map]) =>
    const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(map ?? composedAgentSchemaMap),
    );

ComposedField fieldWith(ComposedAgentSettings composed, String key) => composed
    .allSections
    .expand((section) => section.fields)
    .firstWhere((field) => field.field.key == key);

void main() {
  group('AgentSettingsComposer composition', () {
    test('core sections are always present in declared order', () {
      final composed = compose();

      expect(composed.revision, 12);
      expect(
        composed.coreSections.map((section) => section.section.id),
        [
          'core.identity',
          'core.model',
          'core.context_window',
          'core.memory_visibility',
          'core.status',
        ],
      );
      for (final section in composed.coreSections) {
        expect(section.section.isActive, isTrue);
      }
    });

    test('enabled and disabled app sections are split into groups', () {
      final composed = compose();

      expect(
        composed.activeAppSections.map((section) => section.section.id),
        ['app.example_mail'],
      );
      expect(
        composed.inactiveAppSections.map((section) => section.section.id),
        ['app.legacy_notes'],
      );
      // Stable order: core first, then active apps, then inactive apps.
      expect(
        composed.allSections.map((section) => section.section.id).toList(),
        [
          ...composed.coreSections.map((section) => section.section.id),
          'app.example_mail',
          'app.legacy_notes',
        ],
      );
    });

    test('disabled app values are preserved, not deleted', () {
      final composed = compose();

      final digest = fieldWith(composed, 'app.legacy_notes.digest');
      expect(digest.field.value, isFalse);
      expect(digest.field.source, 'agent_override');
      expect(digest.canEdit, isFalse);
      expect(digest.readOnlyReason, ReadOnlyReason.inactiveApp);
    });

    test('no app sections still yields the full core surface', () {
      final coreOnly = compose({
        'sections': (composedAgentSchemaMap['sections'] as List)
            .where((section) => (section as Map)['scope'] == 'core')
            .toList(),
      });
      expect(coreOnly.coreSections, hasLength(5));
      expect(coreOnly.activeAppSections, isEmpty);
      expect(coreOnly.inactiveAppSections, isEmpty);
    });
  });

  group('inactive section explanation', () {
    ComposedAgentSettings composedWithState(String sectionId, String state) =>
        const AgentSettingsComposer().compose(
          AgentSettingsSchema.fromMap(
            schemaMapWithAppState(sectionId, state),
          ),
        );

    String explanationOf(ComposedAgentSettings composed, String sectionId) =>
        composed.allSections
            .firstWhere((section) => section.section.id == sectionId)
            .section
            .inactiveExplanation;

    test('each declared inactive state states its own reason', () {
      const expected = {
        'disabled': 'disabled — excluded from the agent context',
        'needs_configuration': 'needs configuration — settings must be valid first',
        'unavailable': 'unavailable — source missing or incompatible',
        'updating': 'updating — manifest reconciling',
        'quarantined': 'quarantined — not executable',
        'error': 'error — not executable',
      };
      for (final entry in expected.entries) {
        expect(
          explanationOf(composedWithState('app.legacy_notes', entry.key),
              'app.legacy_notes'),
          entry.value,
          reason: entry.key,
        );
      }
    });

    test('an unknown state is echoed verbatim, never silently relabelled', () {
      expect(
        explanationOf(composedWithState('app.legacy_notes', 'future_state'),
            'app.legacy_notes'),
        'inactive: future_state',
      );
    });

    test('core and enabled app sections have no inactive explanation', () {
      final composed = compose();
      for (final section in composed.coreSections) {
        expect(section.section.inactiveExplanation, isEmpty,
            reason: section.section.id);
      }
      // The fixture's mail section is enabled, so it applies and has nothing
      // to explain even though it is app-scoped.
      expect(explanationOf(composed, 'app.example_mail'), isEmpty);
    });
  });

  group('AgentSettingsComposer editability', () {
    test('only core keys the PUT route honours are editable', () {
      final composed = compose();

      for (final key in const [
        'name',
        'context_window',
        'show_time',
        'agent_can_change_max_past_actions',
        'status',
        'model_ref',
      ]) {
        expect(fieldWith(composed, key).canEdit, isTrue, reason: key);
      }
      // `show_*` visibility flags are echoed by the backend but never written.
      for (final key in const [
        'show_notes',
        'show_diary',
        'show_context_window',
        'agent_id',
        'effective_model',
        'max_past_actions',
        'api_token',
        'app.example_mail.notify_on_message',
      ]) {
        expect(fieldWith(composed, key).canEdit, isFalse, reason: key);
      }
    });

    test('each read-only field states why', () {
      final composed = compose();

      expect(
        fieldWith(composed, 'show_notes').readOnlyReason,
        ReadOnlyReason.backendIgnored,
      );
      expect(
        fieldWith(composed, 'agent_id').readOnlyReason,
        ReadOnlyReason.derived,
      );
      final locked = fieldWith(composed, 'max_past_actions');
      expect(locked.readOnlyReason, ReadOnlyReason.locked);
      expect(locked.field.lockedReason, 'pinned by global policy',
          reason: 'the composer must carry the backend reason through to the view');
      expect(
        fieldWith(composed, 'app.example_mail.notify_on_message').readOnlyReason,
        ReadOnlyReason.appScoped,
      );
      expect(
        fieldWith(composed, 'app.legacy_notes.digest').readOnlyReason,
        ReadOnlyReason.inactiveApp,
      );
      expect(fieldWith(composed, 'name').readOnlyReason, isNull);
    });

    test('a re-enabled app moves its section back to active with values kept',
        () {
      final disabled = compose(schemaMapWithAppState('app.legacy_notes', 'disabled'));
      expect(disabled.inactiveAppSections, hasLength(1));

      final enabled = compose(schemaMapWithAppState('app.legacy_notes', 'enabled'));
      expect(enabled.activeAppSections, hasLength(2));
      expect(enabled.inactiveAppSections, isEmpty);
      final digest = fieldWith(enabled, 'app.legacy_notes.digest');
      expect(digest.field.value, isFalse);
      expect(digest.readOnlyReason, ReadOnlyReason.appScoped);
    });
  });

  group('apply timing and editability', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(neverApplySchemaMap),
    );

    test('a writable key the backend declares apply never is not editable', () {
      final name = fieldWith(composed, 'name');

      expect(name.field.apply, 'never');
      expect(name.field.source, 'agent_override',
          reason: 'it is not derived by source — the timing alone makes it read-only');
      expect(name.canEdit, isFalse);
      expect(name.readOnlyReason, ReadOnlyReason.neverApplies);
    });

    test('a writable key with a normal timing stays editable', () {
      final showTime = fieldWith(composed, 'show_time');

      expect(showTime.field.apply, 'immediate');
      expect(showTime.canEdit, isTrue);
      expect(showTime.readOnlyReason, isNull);
    });

    test('delayed timings still permit the write the PUT route honours', () {
      final delayed = const AgentSettingsComposer().compose(
        AgentSettingsSchema.fromMap(delayedApplySchemaMap),
      );

      // `restart`/`enable`/unknown timings delay *effect*, not the write: the
      // backend still accepts these keys, so they must stay editable. Only
      // `never` (covered above) removes the control.
      for (final key in const ['show_time', 'model_ref', 'name']) {
        expect(fieldWith(delayed, key).canEdit, isTrue, reason: key);
        expect(fieldWith(delayed, key).readOnlyReason, isNull, reason: key);
      }
    });
  });

  group('AgentSettingsSchema parsing', () {
    test('values and sources can be supplied as separate maps', () {
      final schema = AgentSettingsSchema.fromMap(
        const {
          'revision': 3,
          'sections': [
            {
              'id': 'core.identity',
              'scope': 'core',
              'label': 'Identity',
              'fields': [
                {'key': 'name', 'type': 'string', 'label': 'Name'},
              ],
            },
          ],
        },
        values: const {'name': 'Bravo'},
        sources: const {'name': 'agent_override'},
      );

      final field = schema.sections.single.fields.single;
      expect(schema.revision, 3);
      expect(field.value, 'Bravo');
      expect(field.source, 'agent_override');
    });

    test('enum choices come only from the declared options', () {
      final schema = AgentSettingsSchema.fromMap({
        'sections': [
          {
            'id': 'core.status',
            'scope': 'core',
            'label': 'Status',
            'fields': [
              {
                'key': 'status',
                'type': 'enum',
                'label': 'Agent status',
                'value': 'active',
                'source': 'agent_override',
                'options': [
                  {'value': 'active', 'label': 'Active'},
                  {'value': 'paused', 'label': 'Paused'},
                ],
              },
            ],
          },
        ],
      });

      final field = schema.sections.single.fields.single;
      expect(field.options.map((option) => option.label), ['Active', 'Paused']);
      expect(field.optionForValue()?.value, 'active');
    });

    test('an undeclared enum value has no matching option', () {
      final field = ResolvedSettingsField(
        key: 'status',
        type: 'enum',
        label: 'Status',
        value: 'unknown',
        source: 'agent_override',
      );
      expect(field.optionForValue(), isNull);
    });

    test('secret with no value is displayed as not set, never fabricated', () {
      final composed = compose();
      expect(fieldWith(composed, 'api_token').field.displayValue, 'Not set');
      expect(fieldWith(composed, 'context_window').field.displayValue, '4096');
    });

    test('a set secret reads as set even though its value is null', () {
      final composed = compose();
      final notify = fieldWith(composed, 'notify_token');

      expect(notify.field.value, isNull, reason: 'secrets are never returned');
      expect(notify.field.isSet, isTrue);
      expect(notify.field.displayValue, 'Set');
      // A set secret is still not an editable field: there is no write route
      // that echoes it back.
      expect(notify.canEdit, isFalse);
    });
  });

  group('unknown field types', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(unsupportedTypeSchemaMap),
    );

    test('a normally writable key is not editable when its type is unknown', () {
      final field = fieldWith(composed, 'name');

      expect(field.field.isSupportedType, isFalse);
      expect(field.canEdit, isFalse,
          reason: 'an unknown type must never get a text box that corrupts data');
      expect(field.readOnlyReason, ReadOnlyReason.unsupportedType);
    });

    test('unknown types report themselves even outside the writable set', () {
      expect(fieldWith(composed, 'future_flag').readOnlyReason,
          ReadOnlyReason.unsupportedType);
      expect(
        fieldWith(composed, 'app.future_app.payload').readOnlyReason,
        ReadOnlyReason.unsupportedType,
        reason: 'app contributions can carry newer field types too',
      );
    });

    test('all declared types the host supports stay recognised', () {
      for (final type in hostSupportedFieldTypes) {
        final field = ResolvedSettingsField(
          key: 'k_$type',
          type: type,
          label: type,
          source: 'manifest_default',
        );
        expect(field.isSupportedType, isTrue, reason: type);
      }
    });
  });

  group('resolved validation state', () {
    test('valid flag and field-level problems are carried through composition',
        () {
      final composed = const AgentSettingsComposer().compose(
        AgentSettingsSchema.fromMap(invalidValueSchemaMap),
      );

      final window = fieldWith(composed, 'context_window');
      expect(window.field.value, 1, reason: 'the invalid value is preserved');
      expect(window.field.valid, isFalse);
      expect(window.field.problems, ['Window size must be at least 256.']);
      // An invalid but otherwise writable core field stays editable so the
      // user can fix it; the backend revalidates on write.
      expect(window.canEdit, isTrue);

      final address = fieldWith(composed, 'app.example_mail.address');
      expect(address.field.valid, isFalse);
      expect(address.field.problems, ['Reply address must be a valid address.']);
      expect(address.canEdit, isFalse, reason: 'app fields have no write route');
    });

    test('a field with no valid declared stays valid with no problems', () {
      final composed = compose();

      final name = fieldWith(composed, 'name');
      expect(name.field.valid, isTrue);
      expect(name.field.problems, isEmpty);
    });
  });

  group('preserved legacy values', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(preservedLegacyValuesSchemaMap),
    );

    test('unknown_fields are preserved with their resolved values', () {
      expect(
        composed.preservedFields.map((field) => field.field.key),
        ['legacy_flag', 'app.old_mail.reply_to'],
      );
      expect(
        composed.preservedFields.map((field) => field.field.value),
        [true, 'old@example.test'],
      );
      for (final field in composed.preservedFields) {
        expect(field.field.legacy, isTrue, reason: field.field.key);
        expect(field.canEdit, isFalse, reason: field.field.key);
        expect(field.readOnlyReason, ReadOnlyReason.legacyValue);
      }
    });

    test('preserved fields do not leak into the declared sections', () {
      expect(composed.coreSections.single.fields.map((f) => f.field.key),
          ['name']);
      expect(composed.activeAppSections, isEmpty);
      expect(composed.inactiveAppSections, isEmpty);
      expect(() => fieldWith(composed, 'legacy_flag'), throwsStateError);
    });

    test('a schema with no unknown_fields preserves nothing', () {
      expect(compose().preservedFields, isEmpty);
    });

    test('a legacy flag on a declared field also blocks editing', () {
      final legacyDeclared = AgentSettingsSchema.fromMap({
        'sections': [
          {
            'id': 'core.identity',
            'scope': 'core',
            'label': 'Identity',
            'fields': [
              {
                'key': 'name',
                'type': 'string',
                'label': 'Name',
                'value': 'Old',
                'source': 'agent_override',
                'legacy': true,
              },
            ],
          },
        ],
      });
      final field = const AgentSettingsComposer()
          .compose(legacyDeclared)
          .coreSections
          .single
          .fields
          .single;
      expect(field.canEdit, isFalse);
      expect(field.readOnlyReason, ReadOnlyReason.legacyValue);
    });
  });

  group('backend-resolved field visibility', () {
    final schema = AgentSettingsSchema.fromMap(hiddenFieldSchemaMap);
    final composed = const AgentSettingsComposer().compose(schema);

    test('a field the backend hid is absent from the composed surface', () {
      expect(
        composed.coreSections.single.fields.map((field) => field.field.key),
        ['name'],
      );
      expect(() => fieldWith(composed, 'agent_id'), throwsStateError);
      // The app section's only field is hidden, so no empty section is left
      // behind to produce a stray "App-contributed settings" group.
      expect(composed.activeAppSections, isEmpty);
      expect(composed.inactiveAppSections, isEmpty);
    });

    test('hiding a field does not delete its value from the declared schema', () {
      final hidden = schema.sections
          .expand((section) => section.fields)
          .firstWhere((field) => field.key == 'agent_id');

      expect(hidden.visible, isFalse);
      expect(hidden.value, 'a1',
          reason: 'hidden means not shown, not forgotten — the source map still holds it');
    });

    test('a field with no visible flag stays visible and editable', () {
      final name = fieldWith(composed, 'name');
      expect(name.field.visible, isTrue);
      expect(name.canEdit, isTrue);
    });

    test('schemas without visibility flags are unaffected', () {
      expect(compose().coreSections, hasLength(5));
      expect(compose().activeAppSections, hasLength(1));
    });
  });

  group('core sections are always present', () {
    final schema = AgentSettingsSchema.fromMap(allHiddenCoreSectionSchemaMap);
    final composed = const AgentSettingsComposer().compose(schema);

    test('a core section with all fields hidden is kept in declared order', () {
      // VISION §6: core sections (identity, model, context window, memory
      // visibility, status) are always present. Hiding every field must not
      // delete the section from the stable surface.
      expect(
        composed.coreSections.map((section) => section.section.id),
        ['core.identity', 'core.memory_visibility'],
      );
      final hidden = composed.coreSections.last;
      expect(hidden.fields, isEmpty);
      expect(hidden.section.label, 'Memory visibility');
      expect(
        hidden.hasEditableFields,
        isFalse,
        reason: 'an empty section cannot offer an editor',
      );
    });

    test('hiding a core field does not delete its value from the schema', () {
      final showNotes = schema.sections
          .expand((section) => section.fields)
          .firstWhere((field) => field.key == 'show_notes');
      expect(showNotes.visible, isFalse);
      expect(showNotes.value, isTrue);
    });

    test('an app section with all fields hidden is still dropped', () {
      // An empty app contribution genuinely does not apply, so it keeps the
      // earlier behaviour — only core sections are unconditionally present.
      expect(composed.activeAppSections, isEmpty);
      expect(composed.inactiveAppSections, isEmpty);
      expect(composed.allSections.length, 2);
    });
  });

  group('resolved required metadata', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(requiredFieldSchemaMap),
    );

    test('required is carried through for core and app-contributed fields', () {
      expect(fieldWith(composed, 'name').field.required, isTrue);
      expect(
        fieldWith(composed, 'app.example_mail.address').field.required,
        isTrue,
      );
    });

    test('absence of required means optional, so older schemas still work', () {
      expect(fieldWith(composed, 'agent_id').field.required, isFalse);
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.required, isFalse, reason: field.field.key);
      }
    });

    test('required-ness does not change editability or validate locally', () {
      final name = fieldWith(composed, 'name');
      expect(name.field.value, isEmpty, reason: 'the empty value is preserved');
      expect(name.canEdit, isTrue, reason: 'the backend revalidates on write');
      expect(name.readOnlyReason, isNull);
    });
  });

  group('declared deprecation metadata', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(deprecatedFieldSchemaMap),
    );

    test('backend deprecation metadata survives composition verbatim', () {
      final name = fieldWith(composed, 'name');

      expect(name.field.deprecated, isTrue);
      expect(name.field.replacedBy, 'display_name');
      expect(name.field.sunsetAt, '2026-12-31');
      expect(name.field.value, 'Alpha',
          reason: 'a deprecated field still has an effective value');
    });

    test('app-contributed fields can declare deprecation too', () {
      final notify = fieldWith(composed, 'app.example_mail.notify_on_message');

      expect(notify.field.deprecated, isTrue);
      expect(notify.field.replacedBy, isNull,
          reason: 'absent metadata is never invented');
      expect(notify.field.sunsetAt, isNull);
    });

    test('a field without deprecation metadata stays undeprecated', () {
      final agentId = fieldWith(composed, 'agent_id');

      expect(agentId.field.deprecated, isFalse);
      expect(agentId.field.replacedBy, isNull);
      expect(agentId.field.sunsetAt, isNull);
    });

    test('deprecation does not change the backend-driven editability', () {
      // The host reports the declaration; the backend decides when the value
      // stops applying, so it must not silently turn a writable key read-only
      // (or vice versa).
      expect(fieldWith(composed, 'name').canEdit, isTrue);
      expect(fieldWith(composed, 'name').readOnlyReason, isNull);
      expect(
        fieldWith(composed, 'app.example_mail.notify_on_message').readOnlyReason,
        ReadOnlyReason.appScoped,
      );
    });

    test('schemas that omit deprecation metadata are unaffected', () {
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.deprecated, isFalse, reason: field.field.key);
        expect(field.field.replacedBy, isNull, reason: field.field.key);
        expect(field.field.sunsetAt, isNull, reason: field.field.key);
      }
    });
  });

  group('backend change timestamp', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(changedAtSchemaMap),
    );

    test('last_changed_at and updated_at are carried through verbatim', () {
      // A write-only secret never returns its value; the timestamp is the
      // backend's own answer to "set, and when?" and must survive composition.
      expect(fieldWith(composed, 'notify_token').field.lastChangedAt,
          '2026-11-26T10:00:00Z');
      expect(fieldWith(composed, 'api_token').field.lastChangedAt,
          '2026-11-20T08:30:00Z');
    });

    test('a non-string timestamp is ignored rather than coerced', () {
      final field = ResolvedSettingsField.fromMap({
        'key': 'api_token',
        'type': 'secret',
        'last_changed_at': 1732610400,
      });
      expect(field.lastChangedAt, isNull,
          reason: 'the host never fabricates or reformats a date');
    });

    test('schemas without a timestamp get none invented', () {
      expect(fieldWith(composed, 'name').field.lastChangedAt, isNull);
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.lastChangedAt, isNull, reason: field.field.key);
      }
    });
  });

  group('declared field descriptions', () {
    final described = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(describedFieldSchemaMap),
    );

    test('core and app descriptions survive composition verbatim', () {
      // CAPABILITY_PLUGIN_API.md §5 declares `description` on a field
      // descriptor; it is backend-owned and must reach the view unchanged.
      expect(fieldWith(described, 'context_window').field.description,
          'Maximum tokens kept in the rebuilt context.');
      expect(fieldWith(described, 'app.example_mail.address').field.description,
          'Replies are sent from this address.');
    });

    test('a field without a description gets none invented', () {
      expect(fieldWith(described, 'max_past_actions').field.description, isNull);
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.description, isNull, reason: field.field.key);
      }
    });

    test('a non-string description is ignored rather than coerced', () {
      final field = ResolvedSettingsField.fromMap({
        'key': 'context_window',
        'type': 'integer',
        'description': 4096,
      });
      expect(field.description, isNull,
          reason: 'the host never fabricates help text from other types');
    });

    test('a description does not change backend-driven editability', () {
      // The description is explanatory metadata only. A writable core key stays
      // editable and a locked key stays read-only regardless of one.
      expect(fieldWith(described, 'context_window').canEdit, isTrue);
      expect(fieldWith(described, 'app.example_mail.address').canEdit, isFalse);
      expect(fieldWith(described, 'max_past_actions').canEdit, isFalse);
    });
  });

  group('declared field order', () {
    final schema = AgentSettingsSchema.fromMap(declaredOrderSchemaMap);
    final composed = const AgentSettingsComposer().compose(schema);

    test('order is parsed from the descriptor and never fabricated', () {
      final byKey = {
        for (final field in schema.sections.expand((section) => section.fields))
          field.key: field,
      };
      expect(byKey['backup_model_ref']!.order, 10);
      expect(byKey['name']!.order, 20);
      expect(byKey['model_ref']!.order, isNull,
          reason: 'an omitted order stays absent');
      expect(byKey['status']!.order, isNull,
          reason: 'a non-numeric order is ignored, not coerced');
    });

    test('core fields follow declared order, with a stable tie-break', () {
      expect(
        composed.coreSections.single.fields.map((field) => field.field.key),
        [
          'backup_model_ref', // order 10, declared second
          'name', // order 20, declared first
          'context_window', // order 20, declared last — tie keeps declaration order
          'model_ref', // no order — sorts after declared fields
          'status', // invalid order — same as no order, declaration order kept
        ],
      );
    });

    test('app-contributed fields obey the same declared order', () {
      expect(
        composed.activeAppSections.single.fields
            .map((field) => field.field.key),
        ['app.example_mail.first', 'app.example_mail.second'],
      );
    });

    test('ordering does not change editability or any resolved metadata', () {
      final byKey = {
        for (final field
            in composed.coreSections.single.fields) field.field.key: field,
      };
      expect(byKey['backup_model_ref']!.canEdit, isTrue);
      expect(byKey['name']!.canEdit, isTrue);
      // `status` is derived, so it stays read-only regardless of its order.
      expect(byKey['status']!.canEdit, isFalse);
      expect(byKey['status']!.readOnlyReason, ReadOnlyReason.derived);
    });

    test('schemas with no declared order keep declaration order', () {
      // Existing fixtures have no `order`; the default surface must not change.
      expect(
        compose().coreSections.first.fields.map((field) => field.field.key),
        ['name', 'agent_id', 'api_token', 'notify_token'],
      );
    });
  });

  group('declared lock layers', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(lockedBySchemaMap),
    );

    test('locked_by layers survive composition verbatim', () {
      expect(fieldWith(composed, 'max_past_actions').field.lockedBy,
          ['global_policy']);
      expect(
        fieldWith(composed, 'app.example_mail.address').field.lockedBy,
        ['global_policy', 'runtime_override'],
        reason: 'app contributions can declare lock layers too',
      );
      // The prose reason still travels alongside the structured layer.
      expect(fieldWith(composed, 'max_past_actions').field.lockedReason,
          'pinned by global policy');
    });

    test('a field with no declared lock layer gets none invented', () {
      expect(fieldWith(composed, 'context_window').field.lockedBy, isEmpty);
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.lockedBy, isEmpty, reason: field.field.key);
      }
    });

    test('malformed lock layers are skipped, not coerced into layers', () {
      final field = ResolvedSettingsField.fromMap({
        'key': 'x',
        'type': 'string',
        'locked': true,
        'locked_by': ['global_policy', 7, '', null, {'layer': 'x'}],
      });
      expect(field.lockedBy, ['global_policy']);

      final scalar = ResolvedSettingsField.fromMap({
        'key': 'y',
        'type': 'string',
        'locked': true,
        'locked_by': 'global_policy',
      });
      expect(scalar.lockedBy, isEmpty,
          reason: 'a scalar is not a declared list of layers');
    });

    test('lock layers do not change backend-driven editability', () {
      final locked = fieldWith(composed, 'max_past_actions');
      expect(locked.canEdit, isFalse);
      expect(locked.readOnlyReason, ReadOnlyReason.locked);
      expect(fieldWith(composed, 'context_window').canEdit, isTrue);
    });
  });

  group('unsupported section scope', () {
    late ComposedAgentSettings composed;

    setUp(() {
      composed = const AgentSettingsComposer().compose(
        AgentSettingsSchema.fromMap(unsupportedScopeSchemaMap),
      );
    });

    ComposedField futureField(String key) => composed
        .unsupportedSections
        .single
        .fields
        .firstWhere((field) => field.field.key == key);

    test('an unknown scope is kept verbatim, never relabelled as core', () {
      final section = composed.unsupportedSections.single;
      expect(section.section.scope, SettingsScope.unsupported);
      expect(section.section.declaredScope, 'runtime');
      expect(section.section.isActive, isFalse);
      expect(composed.coreSections, hasLength(1));
      expect(composed.coreSections.single.section.id, 'core.identity');
      expect(composed.activeAppSections, isEmpty);
      expect(composed.inactiveAppSections, isEmpty);
      expect(composed.allSections, [composed.coreSections.single, section]);
    });

    test('a writable core key under an unknown scope is never editable', () {
      expect(futureField('name').canEdit, isFalse,
          reason: 'a future scope cannot shadow the writable core name key');
      expect(futureField('name').readOnlyReason,
          ReadOnlyReason.unsupportedScope);
      expect(futureField('runtime.mode').readOnlyReason,
          ReadOnlyReason.unsupportedScope);
      // The real core field is unaffected and keeps its honest editor.
      expect(composed.coreSections.single.fields.single.canEdit, isTrue);
    });

    test('a missing scope still falls back to core for older schemas', () {
      final section = SettingsSection.fromMap({
        'id': 'core.identity',
        'label': 'Identity',
        'fields': const [],
      });
      expect(section.scope, SettingsScope.core);
      expect(section.declaredScope, 'core');
    });

    test('only a declared non-empty scope string becomes unsupported', () {
      for (final raw in [null, 7, '', 'core', 'app']) {
        expect(
          SettingsSection.fromMap({'scope': raw, 'fields': const []}).scope,
          isNot(SettingsScope.unsupported),
          reason: '$raw is not a newer scope declaration',
        );
      }
      expect(
        SettingsSection.fromMap(
          {'scope': 'future_scope', 'fields': const []},
        ).declaredScope,
        'future_scope',
      );
    });
  });

  group('declared enum option labels', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(enumLabelSchemaMap),
    );

    test('a read-only derived enum shows its declared label, not the token', () {
      final mode = fieldWith(composed, 'effective_mode');

      expect(mode.field.value, 'fast');
      expect(mode.field.displayValue, 'Fast',
          reason: 'the backend-declared label explains the effective value');
      expect(mode.canEdit, isFalse);
      expect(mode.readOnlyReason, ReadOnlyReason.derived);
    });

    test('an app-contributed enum shows its declared label', () {
      final digest = fieldWith(composed, 'app.example_mail.digest');

      expect(digest.field.value, 'weekly');
      expect(digest.field.displayValue, 'Weekly');
      expect(digest.canEdit, isFalse);
      expect(digest.readOnlyReason, ReadOnlyReason.appScoped);
    });

    test('a value outside the declared options keeps its raw text', () {
      final status = fieldWith(composed, 'status');

      expect(status.field.optionForValue(), isNull);
      expect(status.field.displayValue, 'future_mode',
          reason: 'the host never fabricates a label the backend did not declare');
    });

    test('labels neither change editability nor invent written values', () {
      // A writable key whose value has a declared label stays composer-editable;
      // the label is display-only and never sent as a write payload.
      final writable = const AgentSettingsComposer().compose(
        AgentSettingsSchema.fromMap(composedAgentSchemaMap),
      );
      final status = fieldWith(writable, 'status');

      expect(status.field.displayValue, 'Active');
      expect(status.canEdit, isTrue);
      expect(status.readOnlyReason, isNull);
    });
  });

  group('backend runtime overrides are read-only', () {
    final composed = const AgentSettingsComposer().compose(
      AgentSettingsSchema.fromMap(runtimeOverrideSchemaMap),
    );

    test('a runtime-sourced core key is read-only though PUT honours its key', () {
      final name = fieldWith(composed, 'name');

      expect(name.field.source, 'runtime_override');
      expect(name.field.value, 'Alpha (runtime)',
          reason: 'the effective value is preserved verbatim');
      expect(name.field.runtimeOverride, isTrue);
      expect(name.canEdit, isFalse,
          reason: 'a PUT cannot change a value a runtime layer keeps overriding');
      expect(name.readOnlyReason, ReadOnlyReason.runtimeOverride);
    });

    test('an agent override of a writable key still gets an editor', () {
      final window = fieldWith(composed, 'context_window');

      expect(window.field.runtimeOverride, isFalse);
      expect(window.canEdit, isTrue);
      expect(window.readOnlyReason, isNull);
    });

    test('a runtime-overridden app field is read-only too', () {
      final notify =
          fieldWith(composed, 'app.example_mail.notify_on_message');

      expect(notify.field.runtimeOverride, isTrue);
      expect(notify.canEdit, isFalse);
      expect(notify.readOnlyReason, ReadOnlyReason.runtimeOverride);
    });

    test('the signal comes only from the declared source', () {
      final runtime = ResolvedSettingsField.fromMap({
        'key': 'name',
        'type': 'string',
        'source': 'runtime_override',
      });
      final agent = ResolvedSettingsField.fromMap({
        'key': 'name',
        'type': 'string',
        'source': 'agent_override',
      });

      expect(runtime.runtimeOverride, isTrue);
      expect(agent.runtimeOverride, isFalse);
      for (final field in compose().allSections.expand((s) => s.fields)) {
        expect(field.field.runtimeOverride, isFalse, reason: field.field.key);
      }
    });
  });
}
