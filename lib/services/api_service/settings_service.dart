import 'api_client.dart';
import 'models.dart'
    show
        kRedactedSecret,
        AppSettings,
        SecuritySettings,
        UserRecord,
        UserCreateResult,
        PasswordChangeResult,
        TokenRefreshResult,
        SecuritySettingsUpdateResult;

class SettingsService {
  final ApiClient _client;

  SettingsService(this._client);

  Future<Map<String, String>> getSettings() async {
    final data = await _client.get('/settings');
    // The backend stores config values as strings, but keep this consistent
    // with AppSettings.fromJson(): a null must not become the literal "null".
    return data.map((k, v) => MapEntry(k, v?.toString() ?? ''));
  }

  /// Typed variant of [getSettings]: wraps the flat config map in an
  /// [AppSettings], whose getters parse the backend's string-valued keys and
  /// flag the [kRedactedSecret] sentinels. The raw map stays available through
  /// [AppSettings.values] for custom keys added by future backend versions.
  Future<AppSettings> getSettingsTyped() async =>
      AppSettings.fromJson(await _client.get('/settings'));

  /// `PUT /settings`.
  ///
  /// The backend (#153) rejects any write to `secret_key` outright (400) and
  /// ignores redacted echoes of `encryption_key` / `frontend_password`. A GET →
  /// PUT round-trip of [getSettings] would otherwise fail, so strip the keys
  /// the backend will not accept while leaving genuine new values intact.
  Future<Map<String, String>> updateSettings(Map<String, String> values) async {
    final safe = <String, String>{};
    values.forEach((key, value) {
      if (key == 'secret_key') return; // never writable via this endpoint
      if (value == kRedactedSecret) return; // redacted echo, not a change
      safe[key] = value;
    });
    final data = await _client.put('/settings', body: safe);
    return data.map((k, v) => MapEntry(k, v?.toString() ?? ''));
  }

  /// Typed variant of [updateSettings]: parses the returned config map into an
  /// [AppSettings]. Delegates to [updateSettings] so the secret-key/redacted
  /// echo stripping (and the PUT side effects) are preserved.
  Future<AppSettings> updateSettingsTyped(Map<String, String> values) async =>
      AppSettings(await updateSettings(values));

  Future<List<Map<String, dynamic>>> getUsers() async {
    final list = await _client.getList('/settings/users');
    return list.cast<Map<String, dynamic>>();
  }

  /// Typed variant of [getUsers]: parses each `GET /settings/users` row
  /// (`username`, `created_at`) into a [UserRecord].
  Future<List<UserRecord>> getUsersTyped() async =>
      (await getUsers()).map((e) => UserRecord.fromJson(e)).toList();

  Future<Map<String, dynamic>> createUser(
    String username,
    String password,
  ) async {
    return _client.post(
      '/settings/users',
      body: {'username': username, 'password': password},
    );
  }

  /// Typed variant of [createUser]: parses the `POST /settings/users`
  /// acknowledgement (`username`, `created`) into a [UserCreateResult].
  Future<UserCreateResult> createUserTyped(
    String username,
    String password,
  ) async => UserCreateResult.fromJson(await createUser(username, password));

  Future<Map<String, dynamic>> changePassword(
    String oldPassword,
    String newPassword,
  ) async {
    return _client.put(
      '/settings/users/me/password',
      body: {'old_password': oldPassword, 'new_password': newPassword},
    );
  }

  /// Typed variant of [changePassword]: parses the
  /// `PUT /settings/users/me/password` acknowledgement (`updated`) into a
  /// [PasswordChangeResult].
  Future<PasswordChangeResult> changePasswordTyped(
    String oldPassword,
    String newPassword,
  ) async => PasswordChangeResult.fromJson(
    await changePassword(oldPassword, newPassword),
  );

  Future<Map<String, dynamic>> getSecuritySettings() async {
    return _client.get('/settings/security');
  }

  /// Typed variant of [getSecuritySettings].
  ///
  /// The backend returns a string-valued token TTL alongside boolean
  /// capability flags and nullable keyring identifiers; [SecuritySettings]
  /// parses each field to its correct type. [getSecuritySettings] stays raw
  /// for callers that read individual keys. Use
  /// [SecuritySettings.toUpdateBody] to build the string-valued PUT body.
  Future<SecuritySettings> getSecuritySettingsTyped() async =>
      SecuritySettings.fromJson(await getSecuritySettings());

  /// `PUT /settings/security`. Returns the raw acknowledgement so callers can
  /// inspect individual keys; use [updateSecuritySettingsTyped] for a parsed
  /// [SecuritySettingsUpdateResult].
  Future<Map<String, dynamic>> updateSecuritySettings(
    Map<String, String> values,
  ) async => _client.put('/settings/security', body: values);

  /// Typed variant of [updateSecuritySettings]: parses the backend's
  /// `{"updated": bool}` acknowledgement into a [SecuritySettingsUpdateResult].
  Future<SecuritySettingsUpdateResult> updateSecuritySettingsTyped(
    Map<String, String> values,
  ) async => SecuritySettingsUpdateResult.fromJson(
    await updateSecuritySettings(values),
  );

  /// Re-authenticate and replace the bearer token and transport key together.
  Future<Map<String, dynamic>> refreshToken({required String password}) async {
    final previousToken = _client.token;
    final previousUrl = _client.baseUrl;
    final data = await _client.post(
      '/settings/token/refresh',
      body: {'password': password},
      notifyUnauthorized: false,
    );
    if (_client.token != previousToken || _client.baseUrl != previousUrl) {
      throw ApiException(409, 'Session changed while refreshing the token');
    }
    final newToken = data['access_token'] as String?;
    if (newToken != null) {
      _client.installSession(data);
    }
    return data;
  }

  /// Typed variant of [refreshToken]: parses the response into a
  /// [TokenRefreshResult]. Delegates to [refreshToken] so the new JWT is still
  /// installed on [ApiClient] (and its AES key re-derived) as a side effect.
  Future<TokenRefreshResult> refreshTokenTyped({
    required String password,
  }) async =>
      TokenRefreshResult.fromJson(await refreshToken(password: password));
}
