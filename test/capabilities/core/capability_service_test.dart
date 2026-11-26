import 'dart:convert';

import 'package:cognithor_frontend/services/api_service/api_client.dart';
import 'package:cognithor_frontend/services/api_service/capability_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_http.dart';

void main() {
  late FakeHttp fake;
  late CapabilityService service;

  setUp(() {
    fake = FakeHttp();
    service = CapabilityService(ApiClient());
  });

  test('loadCatalog calls GET /apps/all and keeps the raw manifest', () async {
    final manifest = jsonEncode(<String, dynamic>{
      'app_id': 'a',
      'config_schema': [
        <String, dynamic>{'name': 'token', 'type': 'password'},
      ],
    });
    fake.jsonGet('/apps/all', [
      <String, dynamic>{
        'app_id': 'a',
        'name': 'App A',
        'manifest': manifest,
      },
    ]);

    final rows = await withFakeHttp(fake, () => service.loadCatalog());

    expect(fake.requests.single.url.path, '/apps/all');
    expect(rows, hasLength(1));
    expect(rows.single.appId, 'a');
    expect(rows.single.manifest, manifest,
        reason: 'the unvalidated manifest is preserved for the adapter');
  });

  test('loadInstallations calls GET /agents/{id}/apps with an encoded segment',
      () async {
    fake.jsonGet('/agents/agent%20one/apps', [
      <String, dynamic>{
        'agent_id': 'agent one',
        'app_id': 'a',
        'is_enabled': true,
        'config': jsonEncode(<String, dynamic>{'k': 'v'}),
      },
    ]);

    final rows =
        await withFakeHttp(fake, () => service.loadInstallations('agent one'));

    expect(fake.requests.single.url.path, '/agents/agent%20one/apps');
    expect(rows.single.agentId, 'agent one');
    expect(rows.single.appId, 'a');
    expect(rows.single.isEnabled, isTrue);
  });

  test('non-object rows from the unvalidated backend are skipped', () async {
    fake.jsonGet('/apps/all', [
      'not-an-object',
      42,
      <String, dynamic>{'app_id': 'ok', 'name': 'OK'},
    ]);

    final rows = await withFakeHttp(fake, () => service.loadCatalog());

    expect(rows, hasLength(1));
    expect(rows.single.appId, 'ok');
  });

  test('a malformed row cannot take down the whole catalog load', () async {
    // The v1 backend does not validate list rows. A row with a non-string
    // `app_id` (or any other field the strict record factory casts) must be
    // skipped like a non-object row instead of throwing and hiding the valid
    // capabilities behind it.
    fake.jsonGet('/apps/all', [
      <String, dynamic>{'app_id': 123, 'name': 'Bad'},
      <String, dynamic>{'app_id': 'ok', 'name': 'OK'},
    ]);

    final rows = await withFakeHttp(fake, () => service.loadCatalog());

    expect(rows, hasLength(1));
    expect(rows.single.appId, 'ok');
  });

  test('a malformed installation row cannot hide valid installations', () async {
    fake.jsonGet('/agents/agent-1/apps', [
      <String, dynamic>{
        'agent_id': 'agent-1',
        'app_id': 'bad',
        'is_enabled': 'not-a-bool',
      },
      <String, dynamic>{
        'agent_id': 'agent-1',
        'app_id': 'ok',
        'is_enabled': true,
      },
    ]);

    final rows =
        await withFakeHttp(fake, () => service.loadInstallations('agent-1'));

    expect(rows, hasLength(1));
    expect(rows.single.appId, 'ok');
  });
}
