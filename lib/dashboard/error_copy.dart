import 'dart:async';

import 'package:flutter/foundation.dart';

import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';

/// Product copy for a backend failure.
///
/// The dashboard, the Agent World and Stats used to paint `e.toString()` into
/// error surfaces, so the pixels carried developer text such as
/// `ApiException(401): Could not validate credentials` or
/// `ClientException: Failed to fetch, uri=http://…` (VUX33 #8, findings-visual
/// #3). A class name tells the user nothing they can act on; the status and
/// the failing request are what matter. This maps the error to a sentence that
/// says what happened and what to do, and keeps the raw text in the debug log.
///
/// The vision forbids hiding state, not naming exceptions: every branch still
/// says the request failed, and where known it says why (expired session,
/// unreachable host, rejected status).
String humanErrorCopy(Object error, {String? context}) {
  debugPrint('${context ?? 'Backend error'}: $error');
  if (error is ApiIntegrityException) {
    return tr(
      'The saved session key no longer matches this backend. Reconnect in Settings › Connection, then try again.',
    );
  }
  if (error is ApiException) {
    final code = error.statusCode;
    if (code == 401) {
      return tr(
        'Your session has expired or was replaced by another sign-in. Reconnect in Settings › Connection, then try again.',
      );
    }
    if (code == 403) {
      return tr(
        'This account is not allowed to read that from the backend (403).',
      );
    }
    if (code == 404) {
      return tr(
        'The backend no longer has that record (404). Refresh to load the current state.',
      );
    }
    if (code == 409) {
      return tr(
        'That changed elsewhere while this screen was open (409). Refresh and try again.',
      );
    }
    if (code == 429) {
      return tr(
        'The backend is rate-limiting requests (429). Wait a moment, then try again.',
      );
    }
    if (code >= 500) {
      return tr(
        'The backend could not process that request (status {0}). It may still be starting — try again shortly.',
        [code],
      );
    }
    return tr('The backend rejected that request (status {0}).', [code]);
  }
  if (error is TimeoutException) {
    return tr(
      'The backend did not respond in time. Check that it is running, then try again.',
    );
  }
  if (error is FormatException) {
    return tr(
      'The backend sent a response this client could not read. Check that the frontend and backend versions match.',
    );
  }
  final text = error.toString();
  // Web/IO transport failures do not share a common type in Flutter web, so
  // the browser and dart:io classes are matched by name. This is a transport
  // fact, not app state, so a generic sentence is still honest.
  if (text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('Failed to fetch') ||
      text.contains('XMLHttpRequest')) {
    return tr(
      'Could not reach the backend. Check that it is running and the address is right.',
    );
  }
  return tr(
    'Something went wrong while loading this from the backend. Check the connection and try again.',
  );
}
