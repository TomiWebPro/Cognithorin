/// Plaintext-HTTP guard for non-loopback backends (Issue #360).
///
/// HTTP is reasonable for loopback development, but the client also accepts
/// arbitrary LAN/remote URLs and posts the username/password to `/token` in
/// plaintext. JWTs and AES envelopes do not protect credentials *before*
/// login, so a network attacker on the path can capture or modify them.
///
/// Policy: `http://` URLs whose host is not loopback require an explicit,
/// visible, per-session development opt-in before any credential is sent.
/// `https://` (and `wss://` for the future event stream) never triggers it.
library;

/// Hosts that are never treated as traversing a network.
bool isLoopbackHost(String host) {
  final h = host.trim().toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  if (h == 'localhost' || h == 'loopback') return true;
  if (h == '127.0.0.1' || h == '::1') return true;
  // 127.0.0.0/8 loopback range, incl. decimal/octal/hex integer forms.
  if (RegExp(r'^127(\.\d{1,3}){3}$').hasMatch(h)) {
    try {
      if (h.split('.').map(int.parse).every((o) => o >= 0 && o <= 255)) {
        return true;
      }
    } catch (_) {
      return false;
    }
  }
  if (h == '2130706433' || h == '0x7f000001') return true;
  if (h == '::ffff:127.0.0.1') return true;
  return false;
}

/// True when [url] would send traffic as plaintext HTTP to a host that is not
/// loopback — i.e. the case that needs the explicit opt-in. Malformed URLs
/// return false so this guard can never strand the existing validation banners.
bool requiresInsecureHttpConfirmation(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return false;
  if (uri.scheme.toLowerCase() != 'http') return false;
  return !isLoopbackHost(uri.host);
}
