import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/backend_service.dart';
import '../services/qr_scanner.dart';
import '../reuseable_widgets/qr_scanner_screen.dart';

class ConnectContent extends StatefulWidget {
  final BackendConnectionService backendService;
  final VoidCallback onConnected;
  final ApiClient apiClient;
  final String? initialUrl;
  /// Whether [initialUrl] should be probed automatically on entry. Startup
  /// restore wants this (it completes the saved-session hand-off), but a
  /// connect screen shown right after an explicit Disconnect does not: the
  /// service keeps the saved URL and clears credentials fire-and-forget, so an
  /// automatic probe can read credentials that have not been deleted yet and
  /// bounce the user straight back to the dashboard against their will.
  final bool autoReconnect;
  /// Undo a connection that succeeded after the user abandoned its card (see
  /// the `abandoned` branch of [_login]). `tryConnect` has already flipped the
  /// service to `connected` and notified the host before this runs, so simply
  /// skipping the UI hand-off is not enough: the host's home gate would open
  /// onto the very backend the user just rejected. The callback lets the host
  /// roll back *its* state too — including suppressing the freshly rebuilt
  /// connect screen's automatic re-probe of the saved URL, which would race
  /// the fire-and-forget credential deletion and re-enter that session.
  /// Optional so a host without such state (a pushed reconnect route, which
  /// takes the other branch) keeps the plain service-level rollback.
  final VoidCallback? onRollback;
  /// Reason a startup restore failed, shown in this screen's existing error
  /// banner on first build. The app host sets this when its boot attempt was
  /// rejected/unreachable and opens the connect screen with [autoReconnect]
  /// false, so the explanation stays visible instead of a silent second probe.
  /// A later test/login overwrites it with that attempt's own result.
  final String? restoreMessage;

  const ConnectContent({
    super.key,
    required this.backendService,
    required this.onConnected,
    required this.apiClient,
    this.initialUrl,
    this.autoReconnect = true,
    this.onRollback,
    this.restoreMessage,
  });

  @override
  State<ConnectContent> createState() => _ConnectContentState();
}

class _ConnectContentState extends State<ConnectContent> {
  // `BackendConnectionService.login` posts to /token with no timeout, so a
  // backend that answers the initial probe but stalls on the credential
  // exchange would otherwise leave this screen spinning forever with no error
  // banner and no retry button. Bound every onboarding call that can reach
  // login so the existing error state always stays reachable.
  static const _authTimeout = Duration(seconds: 15);

  // `loadCredentials` reads FlutterSecureStorage through platform channels with
  // no timeout of its own. A channel that never replies used to leave
  // `_reconnect` awaiting forever with `_isDetecting` still true, so `build`
  // rendered only the spinner — no error banner and no way to reach manual
  // entry, Retry Auto-Detect, camera/file QR or paste-passkey. Bound the read
  // the same way main.dart bounds its storage reads: a timeout throws into the
  // existing catch below and falls through to the unauthenticated probe, which
  // restores the reachable login/error states instead of a stuck spinner.
  static const _storageTimeout = Duration(seconds: 10);

  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passkeyController = TextEditingController();
  bool _isDetecting = false;
  // A manual "Test Connection" probe keeps the editable form mounted and shows
  // its busy state on the button itself, so it must NOT set [_isDetecting]
  // (which swaps the whole form out for the auto-detect spinner). Without this
  // separate flag, tapping the button closed the keyboard, dropped focus/scroll
  // and removed the only in-flight cue on the control the user just tapped;
  // the error banner was then rendered on a freshly rebuilt form rather than
  // the one they were editing. Auto-detect, saved-URL reconnect and queued
  // QR/passkey probes still use [_isDetecting] and the full-form spinner.
  bool _isManualTestActive = false;
  // The "Test Connection" button disables itself with
  // `_isManualTestActive ? null : ...`, but that flag is only set inside
  // `_runTestConnection`'s setState — which schedules a rebuild but does NOT
  // swap the already-built `onPressed`. A second tap delivered before the next
  // frame therefore reaches `_testConnection` again. Unlike a dropped tap,
  // that path *queues* a duplicate probe (see [_isConnectAttemptActive]): when
  // the first probe settles, `_releaseProbeGuard` replays the queued one, which
  // re-probes the same backend and clears the "Backend Found" card the user was
  // about to sign into — the form flashes back (or shows a transient failure)
  // instead of staying on the login card. Worse, that second probe holds the
  // shared tryConnect guard while the freshly-shown card's Login button (which
  // has its own, independent guard) can start a competing authentication.
  // Hold a plain synchronous flag from the tap until `_testConnection` returns
  // so a same-frame second tap is a no-op, matching the guards on every other
  // probe/navigation entry point here. It lives only for the call itself
  // (`_testConnection` returns immediately when it queues), so a legitimately
  // queued QR/passkey probe still runs and still owns the visible busy state.
  // Uses no new widget — the button's existing "Testing..." spinner is kept.
  bool _isManualTestAttemptActive = false;
  bool _isLoggingIn = false;
  // The Login button's `onPressed` is `_isLoggingIn ? null : _login`, evaluated
  // at build time. `_login` sets `_isLoggingIn` via setState, which schedules a
  // rebuild but does not swap the already-built callback: a second tap delivered
  // before the next frame therefore still calls `_login`. Two overlapping logins
  // race the service's shared URL/token/backendInfo and can fire `onConnected`
  // twice (or show a "Backend Found" card for a different backend than the live
  // session) — the same re-entry hazard the connect probes guard against with
  // [_isConnectAttemptActive]. Guard the entry point with a synchronous flag so
  // a tap in the same frame as the first is a no-op; the worker keeps running.
  //
  // This flag ALSO acts as a shared "a tryConnect is in flight" guard for the
  // probe paths. Login and probing call the same BackendConnectionService.tryConnect,
  // which mutates the service's shared URL/token/backendInfo. "Choose Different"
  // stays enabled during a login (it is the escape for a stalled exchange), so
  // a user can abandon a card and immediately paste a passkey whose probe would
  // otherwise overlap the still-running login: the two authenticate different
  // backends, and whichever finishes last leaves currentUrl and token pointing at
  // different sessions. Handing that mismatch to onConnected produces a dashboard
  // whose requests all 401, and the disposal path even persists one backend's
  // credentials under the other's URL — a dead-end that survives a restart.
  // Probe entry points therefore treat this flag as busy and queue instead.
  bool _isLoginAttemptActive = false;
  // The camera scanner is pushed as its own route, so the async gap between
  // the tap and its result is much longer than a network probe. Without a busy
  // flag a second tap pushes a second QrScannerScreen: after one is popped
  // with a code, the other stays open on top of the connect form, hiding the
  // hand-off to the backend with no way to tell why a second camera appeared.
  bool _isScanning = false;
  // The file picker is pushed as a native/OS modal with the same async gap as
  // the camera route. Without a busy flag a second tap starts another
  // `FilePicker.pickFiles` call: two picks can be in flight at once and the one
  // that finishes last wins `_processQrText`, so a stale first selection can
  // silently connect to the wrong backend (or show its error) after the user
  // already picked a different QR. The flag also gives the button the same
  // "Opening..." feedback the camera sibling has instead of looking inert.
  bool _isPickingFile = false;
  // "Apply Passkey" is the one async action on this form with no re-entry guard.
  // Its `onPressed` is evaluated at build time, and a successful apply clears the
  // passkey controller *before* the probe starts. A second tap delivered in the
  // same frame (before the rebuild swaps the button) therefore reads the now-
  // empty field and writes "Enter a passkey to apply." over the form — a bogus
  // error for a passkey that was accepted, which survives onto the "Backend
  // Found" card (that card renders `_error` too) and makes the successful apply
  // look like it failed. Hold a plain synchronous flag for the handler so a same-
  // frame second tap is a no-op; like the camera/file/login guards, it lives only
  // for the call and is cleared in `finally` so a later, deliberate paste still
  // works. The probe itself is serialised by [_isConnectAttemptActive], so no
  // longer-lived busy state is needed here. Uses no new widget.
  bool _isApplyingPasskey = false;
  // A connect attempt — auto-detect or a manual/QR/passkey probe — can still
  // be in flight when a second tap on the same control is delivered before the
  // next frame rebuilds the form into its spinner. The camera, file-picker and
  // login paths all carry re-entry flags; these two did not. Two overlapping
  // `tryConnect` flows mutate the service's shared URL/token/backendInfo and
  // can leave the "Backend Found" card describing a different backend than the
  // live session, or fire `onConnected` twice. Guard both entry points with a
  // single synchronous flag; internal callers that already hold it (auto-
  // detect's deterministic re-probe) use the unguarded worker directly.
  bool _isConnectAttemptActive = false;
  // A QR scan or passkey paste is delivered asynchronously from a pushed route
  // (camera/file scanner) or a text field, so it can land while a connect probe
  // is still in flight — e.g. a saved-URL `_reconnect` that began before the
  // user opened the scanner. `_testConnection`'s re-entry guard would drop that
  // result silently *after* `_processQrText`/`_processPasskey` already updated
  // the fields: no probe, no banner, and (for a scanned URL) no record of the
  // exact address, which a later "Test Connection" would rebuild from the
  // editable host/port fields. Queue the requested probe and run it as soon as
  // the current attempt settles instead of silently losing the user's input.
  bool _hasQueuedProbe = false;
  String? _queuedProbeUrl;
  // Whether the queued probe came from the editable Host/Port fields rather
  // than an explicit URL (a scanned QR or a saved address). Such a probe is
  // replayed with its URL snapshotted at request time, which means it no
  // longer goes through _runTestConnection's `url == null` manual-address
  // validation. Remember its origin so the replay can validate it first (see
  // [_releaseProbeGuard]) — otherwise an out-of-range port (e.g. carried by a
  // passkey, or typed while another probe was in flight) produces a generic
  // "address is invalid" failure from a probe the user never saw start,
  // instead of the specific "Port must be a number..." hint that exists for
  // this input. No new widget — the existing [_validateManualAddress] and
  // [_abortProbeWithError] (which restores the form and its banner) are reused.
  bool _queuedProbeFromFields = false;
  // Replay a queued probe with the semantics it was requested with. A manual
  // "Test Connection" is a reachability-only check that keeps the form mounted;
  // replaying it as a full authenticated probe would silently sign in (and swap
  // the form out for a spinner) once the in-flight login settles.
  bool _queuedProbeAuthenticate = true;
  bool _queuedProbeKeepFormMounted = false;
  // "Retry Auto-Detect" used to call `_autoDetect` directly, which bails the
  // moment [_isConnectAttemptActive] is held. The one time the button stays
  // visible *while* that guard is held is a manual "Test Connection" probe
  // (keepFormMounted keeps the form — and this button — on screen with only the
  // button's own spinner), so tapping it there was silently discarded: no scan,
  // no feedback, and after the test finished the user was left on either the
  // "Backend Found" card or the manual form instead of the fresh scan they
  // asked for. Queue it like a QR/passkey probe and replay it when the guard
  // is released, so the explicit tap is never lost. Uses no new widget.
  bool _hasQueuedAutoDetect = false;
  String? _error;
  // Where the current [_error] should be shown. The passkey field is the last
  // control on the manual form; when it is being used the on-screen keyboard
  // pushes a top-of-form banner out of view, so passkey-originated errors are
  // rendered beside that control instead (see the two `_errorBanner()` sites in
  // `_buildManualEntry`). Every *other* failure on this screen (auto-detect,
  // Test Connection, QR scan, login) belongs to a control higher up the form
  // and must keep the banner at the top, even while the passkey input happens
  // to be revealed — otherwise that failure is written to the bottom of the
  // form, off-screen, and the tap reads as a no-op: the same dead-end the
  // passkey-near banner exists to avoid. Track the source explicitly (rather
  // than inferring it from `_showPasskeyInput`) and reset it whenever a new
  // action starts. Uses only the existing [_errorBanner] widget.
  bool _errorFromPasskey = false;
  bool get _showErrorNearPasskey => _errorFromPasskey && _showPasskeyInput;
  String? _detectedUrl;
  // Snapshot of the backend info obtained by the probe that produced
  // [_detectedUrl]. `BackendConnectionService.backendInfo` is shared mutable
  // state: the health monitor's `_setDisconnected`/a Disconnect clears it, and
  // a later `tryConnect` replaces it. The "Backend Found" card — the only place
  // with editable username/password fields to correct stale credentials — used
  // to read that shared field directly, so clearing it mid-card made `build`
  // fall through to manual entry (which has no credential fields) with no
  // explanation: a dead-end for the stale-credential reconnect path. Hold the
  // info this screen actually probed instead, so the card stays renderable
  // regardless of what the service does afterwards.
  BackendInfo? _detectedInfo;
  OnboardingPasskey? _pendingPasskey;
  bool _showPasskeyInput = false;
  String _detectStatus = '';
  // The exact URL of the most recent explicit target: the saved URL this
  // screen was opened with, or a URL-only QR that was scanned/pasted. The
  // manual form has only host/port fields (no scheme/path), so a "Test
  // Connection" that rebuilds the URL from those fields forces `http://` and
  // drops any path. Remember the exact URL and reuse it in [_manualUrl] while
  // the fields still hold what was pre-filled from it. Without this, a backend
  // reached via an https QR (or hosted under a path) became unreachable from
  // the manual form after "Choose Different" discarded the connected card:
  // re-testing rebuilt `http://host` and failed with a confusing reachability
  // error, with no way to recover the scanned scheme/path — a dead-end on the
  // primary onboarding path. The saved-URL case is the same fix for an explicit
  // Disconnect (whose auto-probe is deliberately suppressed). As soon as the
  // address is retargeted (user edit, a different QR/passkey, auto-detect) the
  // fields no longer match and the normal build path takes over.
  String? _exactTargetUrl;

  // Explicit, visible development opt-in for sending credentials over plain
  // HTTP to a local-network backend. Off by default: a cleartext LAN target is
  // refused until the user deliberately ticks the control shown beside the
  // address. Public cleartext hosts are never eligible, with or without this.
  //
  // The decision is bound to the exact target URL, not kept as a bare bool.
  // Consent to send a password over plain HTTP to LAN backend A is NOT consent
  // to send it to LAN backend B: retargeting (editing Host/Port, a different QR
  // or passkey, auto-detect) changes the URL, so this no longer matches and
  // [_syncCredentialTransport] falls back to refusing credentials for the new
  // target until the user ticks the visible control for *that* backend. As a
  // plain bool it survived every retarget, so a single tick silently unlocked
  // cleartext credentials for every later LAN backend in the session.
  String? _lanCleartextOptInTarget;

  /// Whether the user explicitly opted into cleartext credentials for [url].
  bool _isLanCleartextOptedIn(String url) =>
      _lanCleartextOptInTarget != null && _lanCleartextOptInTarget == url;

  /// Whether [url] is a cleartext local-network target — the only case where
  /// the transport policy allows credentials with an explicit opt-in.
  static bool _needsLanCleartextOptIn(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'http') return false;
    return TransportSecurity.hostZone(url) == NetworkZone.localNetwork;
  }

  /// Push the user's decision to both credential-enforcement points before a
  /// probe or login sends a username/password.
  ///
  /// Every non-loopback cleartext target must configure the policy explicitly,
  /// not just a LAN one. The connection layer treats an *unconfigured* policy
  /// as the historical, permissive default for programmatic callers, so leaving
  /// it untouched for a public cleartext target let the real onboarding flow
  /// POST a plaintext password to an arbitrary host with no opt-in (#360) — the
  /// transport guard only refused it when a test or caller had pre-set the flag
  /// to false. Setting it here makes the decision the user can actually see:
  /// the opt-in control is rendered only for a LAN target, so a public host is
  /// always configured to "refuse" before any bytes leave the device.
  ///
  /// Loopback and HTTPS keep the flag untouched: loopback is always eligible
  /// and HTTPS is encrypted, so neither needs a decision, and this preserves
  /// the contract of callers that drive the connection service directly.
  ///
  /// The value is [_needsLanCleartextOptIn] && [_isLanCleartextOptedIn], so a
  /// retarget to a different backend — or to a public host — resets both
  /// enforcement points to "refuse" even after an opt-in earlier in the session.
  void _syncCredentialTransport(String targetUrl) {
    final uri = Uri.tryParse(targetUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'http') return;
    if (TransportSecurity.hostZone(targetUrl) == NetworkZone.loopback) return;
    final optedIn =
        _needsLanCleartextOptIn(targetUrl) && _isLanCleartextOptedIn(targetUrl);
    widget.apiClient.setAllowLocalNetworkCleartextCredentials(optedIn);
    widget.backendService.setAllowLocalNetworkCleartextCredentials(optedIn);
    // The visible decision must survive a restart: the app host re-posts stored
    // credentials to the saved URL before any screen is shown. Persist the
    // approval for this *exact* URL so that restore can reuse it, and clear it
    // for an unticked box or a public target instead of letting an earlier
    // approval silently authorize a different backend later. Best-effort like
    // the other persistence writes here — a prefs failure must never block a
    // connection attempt.
    widget.backendService
        .saveCleartextOptInTarget(optedIn ? targetUrl : null)
        .catchError((_) {});
  }

  /// The visible opt-in control, rendered only for a cleartext LAN target.
  Widget _buildLanCleartextOptIn(String targetUrl) {
    if (!_needsLanCleartextOptIn(targetUrl)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: CheckboxListTile(
        // Checked only for the URL the user actually approved. A different LAN
        // target renders this unchecked, so the visible control (and the flag
        // it drives) reflects the new backend's permission rather than a stale
        // decision made for a previous address.
        value: _isLanCleartextOptedIn(targetUrl),
        onChanged: (value) => setState(() {
          _lanCleartextOptInTarget = (value ?? false) ? targetUrl : null;
          _syncCredentialTransport(targetUrl);
        }),
        contentPadding: EdgeInsets.zero,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        title: Text(
          lanCleartextOptInLabel,
          style: TextStyle(fontSize: 13),
        ),
        subtitle: Text(
          tr('Development only. Your username and password travel over plain HTTP.'),
          style: TextStyle(fontSize: 12),
        ),
      ),
    );
  }

  /// Whether the "Scan with Camera" affordance can actually work here.
  ///
  /// `mobile_scanner` (6.0.11) ships plugin implementations only for Android,
  /// iOS, macOS and web — there is no Windows or Linux implementation. The
  /// camera button used to be rendered unconditionally, so on desktop a tap
  /// pushed `QrScannerScreen` successfully (the route/widget build fine) but
  /// its `MobileScannerController` then threw `MissingPluginException`
  /// *asynchronously*, outside `_scanWithCamera`'s try/catch (which only wraps
  /// the push) and outside `MobileScanner.errorBuilder` (fed only by
  /// `MobileScannerException`, not a missing-plugin error). The user landed on
  /// a blank "Scan QR Code" page with no error banner and no hint that the
  /// working alternatives — Load QR from File, Paste Passkey, or manual entry
  /// — were still available: a dead-end on the primary onboarding path for
  /// every first-launch desktop user. Hide the affordance where it cannot work;
  /// every other recovery path stays reachable. Uses no new widget.
  bool get _cameraScanningSupported =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void initState() {
    super.initState();
    _usernameController.text = 'admin';
    // The service rehydrates the URL-scoped visible opt-in from SharedPreferences
    // during startup restore (before this screen is built). Seed this screen's
    // own copy from that decision so a reconnect to a previously approved LAN
    // backend keeps its consent. Without this, _syncCredentialTransport saw a
    // null target on the first probe, flipped both credential paths to "refuse"
    // and erased the persisted approval — so an approved backend could not
    // reconnect after a restart. _isLanCleartextOptedIn still compares the exact
    // URL, so a stale decision for a different backend never inherits consent.
    _lanCleartextOptInTarget = widget.backendService.cleartextOptInTarget;
    // Seed the existing error banner with the host's cleanly-failed startup
    // restore so setup reopening is explained rather than silent. This runs
    // before saved-URL validation (so a malformed address keeps its more
    // specific message) and before any probe can clear it; the host suppresses
    // the automatic re-probe in this case. The next test/login overwrites it.
    if (widget.restoreMessage != null) _error = widget.restoreMessage;

    if (widget.initialUrl == null) {
      // [autoReconnect] is false when the host deliberately suppressed
      // automatic probing — an explicit Disconnect, or the "Connect manually
      // instead" escape from a failed startup restore. The saved-URL branch
      // below honours that by skipping its probe, but this branch used to call
      // `_autoDetect()` unconditionally: with no saved URL (a first launch, or
      // a restore whose SharedPreferences read failed) that still fires an
      // automatic probe, silently overriding the user's explicit choice to
      // connect manually. It can flip the service to `connected` and hand the
      // app straight to a dashboard the user just declined, or spend seconds
      // scanning ports before finally showing the manual form. Leave the
      // manual-entry form up instead; "Retry Auto-Detect" stays one tap away
      // for anyone who does want the scan.
      if (widget.autoReconnect) {
        // Defer the first automatic probe until after this frame.
        // `autoDetect()` calls `BackendConnectionService.tryConnect` for every
        // candidate URL, and `tryConnect` calls `notifyListeners()` synchronously
        // before its first `await`. The host gates this screen behind a
        // `ListenableBuilder` on that same service (main.dart), and `initState`
        // runs while that ancestor is still in its build phase. Probing here
        // therefore made the ListenableBuilder's `setState` throw
        // "setState() or markNeedsBuild() called during build" — six red
        // overlays on the first-launch path, with no working connect form.
        // Running the probe in a post-frame callback lands the notification
        // after the build completes; the user-triggered "Retry Auto-Detect"
        // path is already in a button handler and needs no deferral. Hold the
        // busy state synchronously so the manual form does not flash for a
        // frame before the probe's own spinner state is applied.
        _isDetecting = true;
        _detectStatus = tr('Scanning common ports...');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _autoDetect();
        });
      }
      return;
    }

    // The saved URL is loaded from SharedPreferences during startup restore and
    // handed here as [initialUrl]. It can be stale or corrupt (an older build, a
    // partially written prefs value, external tampering) and `Uri.parse` throws
    // FormatException on malformed input. In initState that is an uncaught
    // exception before any UI is built, stranding the user on a blank/crashed
    // screen with no manual entry, scan, passkey or retry. Treat an unparseable
    // or host-less URL as "no usable address": surface it through the existing
    // error banner and leave the manual-entry form up, where every recovery
    // path (manual address, retry auto-detect, camera/file QR, passkey) is still
    // reachable. Deliberately do not auto-probe here so an explicit Disconnect
    // (autoReconnect: false) is never silently undone by a fallback scan.
    final uri = Uri.tryParse(widget.initialUrl!);
    if (uri == null || uri.host.isEmpty) {
      setState(() => _error =
          tr('Saved connection address is invalid. Enter the address manually or scan/paste a passkey.'));
      return;
    }

    _hostController.text = uri.host;
    _portController.text = uri.hasPort ? uri.port.toString() : '';
    // Keep the exact URL so a manual "Test Connection" can preserve its scheme
    // and path while the fields still hold these pre-filled values (see
    // [_manualUrl]). The auto-probe below also uses it verbatim.
    _exactTargetUrl = widget.initialUrl;
    // A known URL means a previous session reached this backend. Reuse that
    // session's stored credentials so the reconnect can finish the
    // authenticated hand-off and go straight back to the dashboard — unless
    // this screen was opened by an explicit Disconnect, where probing would
    // silently undo it. The URL stays pre-filled so "Test Connection" is a
    // single, deliberate tap away.
    if (widget.autoReconnect) _reconnect();
  }

  /// Reconnect to a URL we already know (startup restore or Settings →
  /// Reconnect). The credentials were saved to secure storage on the original
  /// login, so prefill and probe with them: a reachable backend then completes
  /// login via [tryConnect] and calls [onConnected]. Probing with empty fields
  /// stopped at the "Backend Found" login form and forced the user to retype a
  /// password the app already had — a dead-end when the only reason we landed
  /// here was a startup restore that failed because the backend was briefly
  /// unreachable. If no credentials are stored (or storage fails), fall back
  /// to an unauthenticated probe so the manual login form still appears.
  ///
  /// Probe the exact saved URL (rather than rebuilding it from host/port) so
  /// https and any non-default port/path are preserved.
  Future<void> _reconnect() async {
    setState(() {
      _isDetecting = true;
      _detectStatus = tr('Connecting...');
    });

    try {
      final creds = await widget.backendService
          .loadCredentials()
          .timeout(_storageTimeout);
      if (!mounted) return;
      if (creds.$1 != null && creds.$2 != null) {
        _usernameController.text = creds.$1!;
        _passwordController.text = creds.$2!;
      }
    } catch (_) {
      // Secure storage can fail; continue with an unauthenticated probe so the
      // login form remains reachable and the user can enter credentials.
      if (!mounted) return;
    }

    if (!mounted) return;
    await _testConnection(url: widget.initialUrl);
  }

  @override
  void dispose() {
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _passkeyController.dispose();
    super.dispose();
  }

  Future<void> _autoDetect() async {
    // See [_isConnectAttemptActive]: a second tap delivered before the spinner
    // rebuilds the form must not start a second overlapping connect flow. Queue
    // the request instead of dropping it — the button stays visible during a
    // form-mounted "Test Connection" probe, and that tap is an explicit request
    // for a fresh scan that must still run once the current probe settles (see
    // [_hasQueuedAutoDetect]). Callers inside an auto-detect flow that already
    // hold the guard use [_runAutoDetect] directly and never reach here.
    if (_isConnectAttemptActive || _isLoginAttemptActive) {
      // A login is a tryConnect too (see [_isLoginAttemptActive]). Queue the
      // scan behind it — [_login]'s `finally` calls [_releaseProbeGuard], which
      // replays it — rather than probing a different backend concurrently.
      _hasQueuedAutoDetect = true;
      return;
    }
    _isConnectAttemptActive = true;
    try {
      await _runAutoDetect();
    } finally {
      _releaseProbeGuard();
    }
  }

  Future<void> _runAutoDetect() async {
    setState(() {
      _isDetecting = true;
      _error = null;
      _errorFromPasskey = false;
      _detectedUrl = null;
      _detectedInfo = null;
      _detectStatus = tr('Scanning common ports...');
    });

    String? detected;
    try {
      detected = await widget.backendService.autoDetect();
    } catch (e) {
      // `autoDetect` runs connection probes in parallel and notifies listeners
      // on every state change. An error before a probe reaches its own try/catch
      // (platform/network failure, or a throwing listener) can escape here.
      // Without handling it `_isDetecting` stays true forever, stranding the
      // user on the scanning spinner with no error and no way to reach manual
      // entry or Retry. Surface it through the existing error state instead.
      if (!mounted) return;
      setState(() {
        _isDetecting = false;
        _detectStatus = '';
        // `autoDetect` runs connection probes in parallel and notifies listeners
        // on every state change, so the exception escaping here is raw
        // implementation detail (`SocketException: ...`, a throwing listener,
        // etc.). Rendering `$e` verbatim made the primary first-launch connect
        // path fail with a stack-ish message that reads like a crash, while the
        // other probe paths translate their failures through
        // [_friendlyConnectionError] into plain, actionable guidance. Use the
        // same translation here so the error banner stays consistent and every
        // recovery path (manual entry, camera/file QR, passkey) is still framed
        // as the way forward.
        _error = tr('Auto-detection failed: {0}', [_friendlyConnectionError(e.toString())]);
      });
      return;
    }

    if (!mounted) return;

    if (detected != null) {
      // `autoDetect` reports a URL string from a successful probe. `Uri.parse`
      // throws FormatException on a malformed value (the same shape initState
      // already guards against for a saved URL with `Uri.tryParse`). This
      // branch sits outside the try/catch around `autoDetect()` above, so a
      // throw here escaped with `_isDetecting` still true: the screen stayed
      // on the "Scanning common ports..." spinner forever with no error banner
      // and no way to reach manual entry, Retry Auto-Detect, camera/file QR or
      // paste-passkey. Treat an unusable detected address like "no backend
      // found" — surface it through the existing error banner so every
      // recovery path stays reachable. Uses only widgets already on screen.
      final uri = Uri.tryParse(detected);
      if (uri == null || uri.host.isEmpty) {
        setState(() {
          _isDetecting = false;
          _detectStatus = '';
          _error =
              tr('Auto-detection found an invalid address. Enter the address manually or scan/paste a passkey.');
        });
        return;
      }
      // `autoDetect` probes every candidate URL in parallel and leaves the
      // service pointing at whichever probe finished last, which need not be
      // the URL it returns. Re-run a single, deterministic connect against that
      // exact URL so the backend info shown below — and the login that follows
      // — talk to the same backend instead of a stale probe result.
      _hostController.text = uri.host;
      _portController.text = uri.hasPort ? uri.port.toString() : '';
      // Auto-detect produces its own concrete URL (scheme + host + port), so
      // the saved-URL snapshot this screen may have opened with no longer
      // describes the target. Drop it just like the URL-only QR path does
      // (see [_processQrText]) — otherwise, when the detected backend shares
      // the saved URL's host/port (the common case on localhost), [_manualUrl]
      // keeps returning that saved URL's scheme/path on every later
      // "Test Connection" (e.g. after "Choose Different" discarded this card).
      // The detected value is probed explicitly here; rebuilding from the
      // fields (plain http://host:port) is the right fallback for a later test.
      // Uses only existing state — no new widget.
      _exactTargetUrl = null;
      // Repointing to a detected backend is a switch to a different backend,
      // exactly like editing the Host/Port fields, scanning a URL-only QR or
      // tapping "Choose Different" — all of which call _clearCredentials.
      // These .text writes are programmatic (no onChanged), so credentials
      // injected earlier by _reconnect (saved-URL restore) or _processPasskey
      // would otherwise survive into _testConnection below and be sent to this
      // newly discovered host. Those credentials belong to a *different*
      // backend: if it rejects them the user gets a confusing "Authentication
      // failed" with no way to correct it from the manual form, and if the two
      // backends share a password (default `admin`) the app silently logs into
      // the wrong backend, mixing a new session with credentials never entered
      // for it. Drop them so the probe is unauthenticated and the "Backend
      // Found" login card collects credentials for the detected backend.
      _clearCredentials();
      setState(() {
        // A detected backend is a *different* target than any passkey still
        // held in [_pendingPasskey] — e.g. one scanned earlier whose encoded
        // bind address (0.0.0.0/::) was unusable, then followed by a "Retry
        // Auto-Detect" tap. Repointing here must drop it just like "Choose
        // Different" and a URL-only QR do: otherwise the success branch of
        // [_runTestConnection] restores that passkey's username/password onto
        // this detected backend's login card (with a "Passkey loaded" badge),
        // sending another backend's secret to a host it was never entered for
        // — a wrong-backend sign-in with no indication the target changed.
        // Clear it only now that a target was actually found: if auto-detect
        // finds nothing, the passkey must stay the durable source of the
        // secret for the "type the real host" recovery in [_processPasskey].
        // Uses only existing state — no new widget.
        _pendingPasskey = null;
        _detectStatus = tr('Connecting...');
      });
      // This re-probe is part of the auto-detect flow that already holds
      // [_isConnectAttemptActive], so call the unguarded worker directly —
      // going through the guarded entry point would see the flag set and bail.
      await _runTestConnection(url: detected);
      return;
    }

    setState(() {
      _isDetecting = false;
      _detectStatus = '';
      _error =
          tr('No backend found on common ports. Enter address manually or scan/paste a passkey.');
    });
  }

  /// Drop credentials held in the manual-entry controllers. These fields are
  /// filled only for a *specific* backend — the saved URL's stored credentials
  /// in [_reconnect], or a passkey's credentials in [_processPasskey]. The
  /// manual-entry form deliberately has no username/password fields, so once
  /// they are filled the user cannot see or correct them there. If they survive
  /// a switch to a different backend, [_testConnection] reads them again and
  /// authenticates against the new host with the old host's credentials:
  /// a confusing "Authentication failed" with no explanation, and a leak of
  /// one backend's username/password to a server the user just selected. Call
  /// this on every explicit switch to a backend those credentials do not belong
  /// to. It does not disturb an in-flight login: [_login] captures its
  /// username/password before the first await.
  ///
  /// Programmatic `.text =` writes ([_reconnect], [_processPasskey],
  /// [_processQrText]) do not fire a field's `onChanged`, so they still prefill
  /// credentials for their own backend. Only *user* edits of the Host/Port
  /// fields — which retarget the connection — call this via `onChanged`.
  void _clearCredentials() {
    _usernameController.clear();
    _passwordController.clear();
  }

  /// Whether [host] is a bind/placeholder address that cannot be used as a
  /// connection target. The backend encodes its bind address in the onboarding
  /// QR (default `0.0.0.0`), which resolves to the device itself on a phone.
  /// Factored out of [_processPasskey] and reused when deciding whether a
  /// retained passkey still belongs to the backend being probed.
  static bool _isPlaceholderBindHost(String host) {
    final value = host.trim();
    return value.isEmpty ||
        value == '0.0.0.0' ||
        value == '::' ||
        value == '[::]';
  }

  /// Whether [passkey]'s credentials still apply to the backend at [targetUrl].
  ///
  /// A placeholder-host passkey carries the only copy of the secret: the user
  /// types the real host and the passkey must survive editing the fields, so it
  /// always applies. A passkey with a real host is tied to that host alone.
  /// Editing Host/Port deliberately keeps [_pendingPasskey] (the placeholder
  /// recovery needs it) while clearing the credential controllers, so without
  /// this check a later "Test Connection" to a *different* backend restored the
  /// first backend's username/password — and its "Passkey loaded" badge — onto
  /// the new backend's Login card, silently sending that secret to the wrong
  /// host (or showing an unexplainable "Authentication failed"). Compare hosts
  /// only, not ports: correcting a wrong port keeps the same backend and must
  /// keep its credentials. Normalise brackets/case for IPv6 hostnames.
  static bool _passkeyAppliesTo(String targetUrl, OnboardingPasskey passkey) {
    final passkeyHost = passkey.host.trim();
    if (_isPlaceholderBindHost(passkeyHost)) return true;
    final target = Uri.tryParse(targetUrl);
    if (target == null) return false;
    String normalize(String host) =>
        host.toLowerCase().replaceAll('[', '').replaceAll(']', '');
    return normalize(target.host) == normalize(passkeyHost);
  }

  void _processQrText(String text) {
    final scanned = text.trim();
    final uri = Uri.tryParse(scanned);
    // A scanned QR is a new target, not a passkey-field action: any error it
    // produces belongs at the top of the form (see [_errorFromPasskey]).
    _errorFromPasskey = false;
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      // Populate the manual-entry fields for display, but probe/save the exact
      // URL that was scanned. Rebuilding it from host/port forced `http`
      // (silently dropping https), appended a default port for port-less URLs
      // (Uri.port is 80/443 even without an explicit port), and discarded any
      // path/query — each of which pointed the connection at a different
      // endpoint than the one the user scanned, with no way to recover.
      // A URL-only QR carries no credentials. Clear any left over from a
      // passkey or the saved URL so they are not sent to this new backend.
      _clearCredentials();
      _hostController.text = uri.host;
      _portController.text = uri.hasPort ? uri.port.toString() : '';
      // Remember the exact address so a later "Test Connection" from the
      // manual form (e.g. after "Choose Different" discarded this card)
      // preserves the scanned scheme/path instead of rebuilding plain
      // `http://host` from the host/port fields (see [_manualUrl]).
      _exactTargetUrl = scanned;
      _error = null;
      setState(() => _pendingPasskey = null);
      // Probe the exact scanned URL. If another connect attempt is still in
      // flight, queue it rather than letting the re-entry guard drop the scan.
      _requestProbe(url: scanned);
    } else {
      final passkey = OnboardingPasskey.decode(scanned);
      if (passkey != null) {
        _processPasskey(passkey);
      } else {
        setState(() {
          _error = tr('Scanned QR does not contain a valid URL or passkey');
        });
      }
    }
  }

  void _processPasskey(OnboardingPasskey passkey) {
    // Default to a top-of-form error; the placeholder-host branch below
    // opts into the passkey-near banner when it produces guidance about this
    // very field. Every other path (a real host, or a valid pasted passkey)
    // hands off to a probe whose failure must stay visible near its own
    // control (see [_errorFromPasskey]).
    _errorFromPasskey = false;
    // The backend encodes its *bind* address in the onboarding QR (`api_host`,
    // default `0.0.0.0`). A bind address is not a routable destination: on a
    // phone — the intended QR-scanning client — `0.0.0.0`/`::` resolve to the
    // device itself, so probing them can never reach the server. Firing that
    // doomed probe left only a generic "Could not reach the backend" banner
    // over a form pre-filled with the unusable address: a dead-end on the
    // primary onboarding path, since editing the Host field then silently
    // cleared the passkey credentials that were needed to finish the login.
    // Treat these values as the placeholders they are: keep the port, but
    // leave the address empty and surface actionable guidance instead of
    // probing a destination that cannot work.
    final host = passkey.host.trim();
    if (_isPlaceholderBindHost(host)) {
      _detectedUrl = null;
      _detectedInfo = null;
      _hostController.clear();
      _portController.text = passkey.port.toString();
      // This passkey also retargets the connection (its host will be typed in
      // below), so stop reusing the saved URL's exact scheme/path on a later
      // "Test Connection" just as the real-host branch does. The passkey stays
      // the durable source of the credentials in [_pendingPasskey].
      _exactTargetUrl = null;
      // The backend encodes its *bind* address in the QR, and that defaults to
      // 0.0.0.0 — so this is the normal case for a phone scanning the onboarding
      // QR, not a corrupt passkey. The passkey still carries the real
      // username/password, which on a phone are often available ONLY through
      // the QR. Discarding them and asking the user to retype the secret was a
      // dead-end on the primary onboarding path. Keep [_pendingPasskey] as the
      // durable source and restore its credentials onto the "Backend Found"
      // login card once the real address has been entered (see
      // [_runTestConnection]). Editing Host/Port fires _clearCredentials, so
      // filling the controllers here would only vanish on the first keystroke.
      _usernameController.clear();
      _passwordController.clear();
      // Retain the passkey as the durable source of the secret. The comments
      // above promise the credentials will be used once the real address is
      // entered, and [_runTestConnection] restores them onto the "Backend
      // Found" card from [_pendingPasskey] (and shows the "Passkey loaded"
      // badge). Without this assignment that restore block sees null, the
      // login card opens with blank fields and no badge, and a phone that only
      // had the QR has no way to recover a password it never typed — a dead-end
      // on the primary onboarding path. Editing Host/Port cannot drop it:
      // _clearCredentials only clears the two controllers, not this field.
      _pendingPasskey = passkey;
      // This guidance is about the passkey field itself, so keep it beside
      // that control (the user is editing this field with the keyboard open).
      _errorFromPasskey = true;
      _error = host.isEmpty
          ? tr("This passkey has no address. Enter the backend's real IP/host to connect using its credentials.")
          : tr("This passkey uses the placeholder address {0}, which can't be reached from here. Enter the backend's real IP/host to connect using its credentials.", [host]);
      setState(() {});
      return;
    }

    _hostController.text = host;
    _portController.text = passkey.port.toString();
    // A passkey retargets the connection to its own host/port, so the saved-URL
    // snapshot this screen may have opened with no longer describes the target.
    // It carries no scheme/path of its own, so the correct fallback for a later
    // "Test Connection" is rebuilding plain http://host:port from the fields.
    // Without this clear, a passkey whose host/port match the saved URL (common
    // on localhost) leaves [_manualUrl] silently reusing the saved URL's
    // scheme/path — probing the wrong endpoint with no editable way to fix it.
    // Mirrors the URL-only QR path (see [_processQrText]); no new widget.
    _exactTargetUrl = null;
    _usernameController.text = passkey.username;
    _passwordController.text = passkey.password;
    _pendingPasskey = passkey;
    _error = null;
    setState(() {});
    // Probe the passkey's address/credentials. Queue it if a connect attempt
    // is still in flight so the paste is not silently discarded by the guard.
    _requestProbe(useFields: true);
  }

  Future<void> _scanWithCamera() async {
    if (_isScanning) return;
    // A camera scan is a new action with its own failure surface: the
    // top-of-form banner, beside the button the user actually tapped. It is NOT
    // a passkey-field action, so clear that source before probing. Otherwise a
    // scanner/platform error (the catch below) inherits a stale
    // [_errorFromPasskey] from an earlier invalid paste and is rendered beside
    // the passkey field — last on the form, scrolled out of view under the
    // keyboard — where the tap reads as a no-op: the exact dead-end
    // [_errorFromPasskey] exists to prevent. A successful scan resets this too
    // via [_processQrText]. Uses only the existing [_errorBanner].
    _errorFromPasskey = false;
    setState(() => _isScanning = true);

    String? result;
    try {
      result = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => const QrScannerScreen(),
        ),
      );
    } catch (e) {
      // Constructing/pushing the scanner route can fail on an unsupported
      // platform (e.g. no camera plugin implementation on desktop/web — both
      // are target platforms here). The sibling file-picker path already
      // surfaces its platform errors through the error banner; do the same
      // here so the failure is explained and every other recovery path
      // (manual entry, auto-detect, file QR, passkey) stays reachable instead
      // of the tap silently doing nothing.
      if (!mounted) return;
      setState(() {
        // Interpolating `$e` here put raw platform text (`MissingPluginException`,
        // `PlatformException(...)`, a permission error) into the onboarding error
        // banner — implementation detail that reads like a crash and says nothing
        // about the recovery paths still on screen. Every other onboarding failure
        // is translated through a friendly message; do the same here.
        _error = _friendlyQrInputError(e, source: tr('The camera scanner'));
      });
      return;
    } finally {
      // Runs on both the success and error paths, before the result is
      // handled, so a subsequent scan is never blocked by a stale flag.
      // Guard setState: the widget can be disposed while the route is up
      // (e.g. a background connection change swaps the app's home).
      if (mounted) setState(() => _isScanning = false);
    }

    if (!mounted || result == null) return;
    _processQrText(result);
  }

  Future<void> _pickAndScanQr() async {
    if (_isPickingFile) return;
    // Mirror the camera-scan path: a file-QR pick is a new action, so every
    // failure it produces (plugin/platform error, unreadable file path, or an
    // undecodable image) belongs at the top of the form next to the button the
    // user tapped — not beside the passkey field. That field may be revealed
    // and, with the keyboard open, scrolled out of view; leaving a stale
    // passkey-error placement here would hide the pick's error and make the tap
    // look inert. A successful decode resets this via [_processQrText]. Uses
    // only the existing [_errorBanner].
    _errorFromPasskey = false;
    setState(() => _isPickingFile = true);

    try {
      // `pickFiles` can throw (unsupported platform / plugin error) and can also
      // return a non-null result with no files. Neither case was handled: `.single`
      // on an empty list throws a StateError, and a thrown platform error surfaced
      // as an unhandled async exception with no error banner — leaving the user
      // staring at the manual-entry form with no explanation and no retry. Surface
      // real failures through the existing error state while keeping a plain
      // cancellation quiet.
      FilePickerResult? result;
      try {
        result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['png', 'jpg', 'jpeg'],
          // Ask for bytes explicitly: Flutter web has no filesystem path for a
          // picked file, so decoding a path would fail there. Native callers
          // get the bytes too, which keeps one decode path for every platform.
          withData: true,
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          // Mirror the camera scanner's catch: a plugin/platform failure here
          // used to surface as raw `$e`, unlike the friendly text the rest of
          // onboarding shows. Keep the banner consistent and point at the
          // recovery paths that remain available.
          _error = _friendlyQrInputError(e, source: tr('The file picker'));
        });
        return;
      }

      if (!mounted) return;
      // A null/empty pick is a user cancellation, not a failure.
      if (result == null || result.files.isEmpty) return;

      final picked = result.files.first;
      // Prefer the bytes the picker already read: on web a picked file has no
      // path at all, and on native this avoids a second read of the same file.
      // The path fallback keeps native pickers that omit `bytes` working.
      final bytes = picked.bytes;
      final String? text;
      if (bytes != null) {
        text = decodeQrFromBytes(bytes);
      } else {
        final path = picked.path;
        if (path == null) {
          setState(() {
            _error = tr('Could not decode QR code from file');
          });
          return;
        }
        text = await decodeQrFromFile(path);
      }

      if (!mounted) return;

      if (text != null) {
        _processQrText(text);
      } else {
        setState(() {
          _error = tr('Could not decode QR code from file');
        });
      }
    } finally {
      // Runs on every outcome — success, cancellation, error and all the early
      // returns above — so a later pick is never blocked by a stale flag. Guard
      // setState: the widget can be disposed while the OS picker is up (a
      // background connection change swaps the app's home), just like the
      // camera scanner's guard.
      if (mounted) setState(() => _isPickingFile = false);
    }
  }

  Future<void> _applyPasskey() async {
    // Ignore a same-frame second tap (see [_isApplyingPasskey]). The first apply
    // clears the controller, so an unguarded second tap reads an empty field and
    // reports "Enter a passkey to apply." for a passkey that was just accepted —
    // a bogus error that persists onto the "Backend Found" card. Plain field,
    // released in `finally` on every outcome so a later, deliberate apply works.
    if (_isApplyingPasskey) return;
    _isApplyingPasskey = true;
    try {
      final text = _passkeyController.text.trim();
      if (text.isEmpty) {
        // "Apply Passkey" is always enabled once the paste field is revealed. An
        // empty field used to hit a bare `return`, so tapping it produced no
        // feedback at all: no probe, no banner, spinner unchanged — a dead-end
        // with no explanation of why nothing happened. Surface it through the
        // existing error banner (rendered beside the passkey field while it is
        // revealed), keeping every recovery path reachable.
        setState(() {
          _errorFromPasskey = true;
          _error = tr('Enter a passkey to apply.');
        });
        return;
      }

      final passkey = OnboardingPasskey.decode(text);
      if (passkey != null) {
        // The base64 passkey decodes to the account's username *and password*
        // (`OnboardingPasskey.fromJson`), so the pasted blob is itself a live
        // credential. Once it has been decoded successfully, drop the raw text
        // from the input immediately: leaving it there kept the effective secret
        // visible on screen after the probe resolved back to manual entry (and
        // on every later visit to this field), with no way to tell it was still
        // there — a credential sitting in plain sight on the primary onboarding
        // path. The decoded [_pendingPasskey] remains the durable source: it is
        // what restores the username/password onto the "Backend Found" login
        // card ([_runTestConnection]) and survives editing the Host/Port fields,
        // so clearing this controller loses no secret the flow still needs.
        // Only clear on success so an invalid passkey stays visible for the user
        // to correct, with its existing "Invalid passkey format" banner.
        _passkeyController.clear();
        _processPasskey(passkey);
      } else {
        setState(() {
          // Keep this beside the field the user is correcting (keyboard open).
          _errorFromPasskey = true;
          _error = tr('Invalid passkey format');
        });
      }
    } finally {
      _isApplyingPasskey = false;
    }
  }

  /// URL used by the manual "Test Connection" path.
  ///
  /// Both the saved URL (pre-filled by initState) and a URL-only QR populate
  /// only the host/port fields — there is no field for the scheme or path — so
  /// rebuilding from those fields ([_buildUrl]) would force `http://` and drop
  /// any path. Reuse the exact target URL while the fields still hold the
  /// values pre-filled from it, so a backend reached via https (or under a
  /// path) stays reachable from the manual form after an explicit Disconnect
  /// or after "Choose Different" discarded its connected card. Any retarget
  /// — a user edit of Host/Port (which also fires _clearCredentials), a
  /// different QR/passkey or auto-detect — changes those fields and falls
  /// through to [_buildUrl], which handles the freshly entered address.
  String _manualUrl() {
    final saved = _exactTargetUrl;
    if (saved != null) {
      final uri = Uri.tryParse(saved);
      if (uri != null &&
          _hostController.text.trim() == uri.host &&
          _portController.text.trim() ==
              (uri.hasPort ? uri.port.toString() : '')) {
        return saved;
      }
    }
    return _buildUrl();
  }

  String _buildUrl() {
    var host = _hostController.text.trim();
    final port = _portController.text.trim();
    if (host.isEmpty) return '';
    // A user who pastes a full address ("http://192.168.1.100") into the Host
    // field used to get `http://http://192.168.1.100`. Uri.parse accepts that
    // and resolves it to host `http` on port 80 — a silent connection to the
    // wrong endpoint (or a confusing failure) with the real address still
    // sitting in the field. Strip the leading scheme so the manual path always
    // probes the host the user actually entered. Preserve an explicit `https`
    // scheme though: forcing `http` here made a TLS backend that was entered
    // as a full "https://host" URL (or pre-filled from an https target whose
    // fields no longer match [_exactTargetUrl]) unreachable from manual entry,
    // with only a generic "Could not reach the backend" banner to explain it.
    var scheme = 'http';
    final schemeMatch =
        RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*)://').firstMatch(host);
    if (schemeMatch != null) {
      if (schemeMatch.group(1)!.toLowerCase() == 'https') scheme = 'https';
      host = host.substring(schemeMatch.end);
    }
    if (host.isEmpty) return '';

    // Build the URL exactly as before first. This deliberately preserves the
    // common cases verbatim (a hostname/port pair, and a full "host:port"
    // pasted into the Host field with the Port field left blank), both of
    // which Uri.parse accepts without change.
    final built = port.isEmpty ? '$scheme://$host' : '$scheme://$host:$port';
    if (Uri.tryParse(built) != null) return built;

    // The only case that fails to parse is a bracketless IPv6 literal.
    // `Uri.parse('http://[::1]:4464').host` strips the brackets to `::1`, and
    // initState writes that bracketless value into the Host field (as does a
    // QR-scanned or saved IPv6 URL when the user falls back to manual entry).
    // Concatenating it back produced `http://::1:4464`, which Uri.parse rejects
    // with "Invalid port" — so every "Test Connection" tap rebuilt the same
    // unusable URL and an IPv6 backend could never be reached from manual
    // entry, with only a generic invalid-address banner to explain it.
    // Re-bracket the literal (Uri.parse accepts an already-bracketed host too,
    // so that case is untouched) and use it only when it actually parses.
    final bracketed =
        port.isEmpty ? '$scheme://[$host]' : '$scheme://[$host]:$port';
    return Uri.tryParse(bracketed) != null ? bracketed : built;
  }

  /// Validate the manual Host/Port fields before probing. Returns a
  /// user-facing error message, or null when the address is usable. A port
  /// outside 1–65535 makes Uri.parse either throw ("Invalid port" for text) or
  /// build an unreachable URL (e.g. :99999); both previously surfaced as a raw
  /// exception banner with no hint about which field was wrong.
  String? _validateManualAddress() {
    final port = _portController.text.trim();
    if (port.isEmpty) return null;
    final value = int.tryParse(port);
    if (value == null || value < 1 || value > 65535) {
      return tr('Port must be a number between 1 and 65535');
    }
    return null;
  }

  /// Show a pre-flight probe failure and guarantee the branch `build` renders
  /// can actually display it.
  ///
  /// Both callers bail out of [_runTestConnection] before its main setState
  /// (which clears the spinner flags and builds the "Backend Found" card). The
  /// error banner they set lives in the manual-entry form, never in `build`'s
  /// full-form "Connecting..." spinner, so these paths must also clear any
  /// spinner state left over from a probe they superseded or replaced.
  ///
  /// The reachable dead-end this closes: a full-form probe (saved-URL restore,
  /// QR/passkey) is in flight with [_isDetecting] set, and the user taps
  /// "Test Connection" with an empty Host field in the frame before that
  /// probe's spinner rebuilds the form. [_requestProbe]/[_testConnection]
  /// queue the probe with an empty target URL; the in-flight probe then bails
  /// at its [_hasQueuedProbe] check without clearing [_isDetecting] (only the
  /// `keepFormMounted` case is cleared there), and [_releaseProbeGuard] replays
  /// the queued probe. The replay reaches one of these early returns, which
  /// used to set only [_error] — leaving [_isDetecting] true forever. `build`
  /// then kept rendering the "Connecting..." spinner with the error banner (and
  /// every recovery path: manual entry, Retry Auto-Detect, camera/file QR,
  /// paste-passkey) off-screen, a permanent dead-end with no way to recover.
  /// Clearing the spinner flags here restores the manual form so the error and
  /// all its recovery paths are visible. Mirrors the full-form spinner clear in
  /// the main setState below; uses only existing state and the existing
  /// [_errorBanner] — no new widget.
  void _abortProbeWithError(String message) {
    if (!mounted) return;
    setState(() {
      _error = message;
      _isDetecting = false;
      _detectStatus = '';
      _isManualTestActive = false;
    });
  }

  /// Start [url] (or, with [useFields], a probe of the current manual fields)
  /// now, or queue it until any in-flight connect attempt releases its guard.
  /// Keeping the exact URL for the QR path preserves an https scheme/path that
  /// rebuilding it from the editable host/port fields would otherwise drop.
  void _requestProbe({String? url, bool useFields = false}) {
    // A login is a tryConnect too (see [_isLoginAttemptActive]); never let a
    // probe overlap one. Queue behind it and replay from [_login]'s `finally`.
    if (_isConnectAttemptActive || _isLoginAttemptActive) {
      _hasQueuedProbe = true;
      // Snapshot field-based probes at request time: an in-flight probe (auto-
      // detect, for instance) can retarget the address fields before this runs,
      // which would otherwise send a passkey's credentials to its last host.
      _queuedProbeUrl = useFields ? _manualUrl() : url;
      _queuedProbeFromFields = useFields;
      _queuedProbeAuthenticate = true;
      _queuedProbeKeepFormMounted = false;
      return;
    }
    if (useFields) {
      _testConnection();
    } else {
      _testConnection(url: url);
    }
  }

  /// Release the shared connect-probe guard and replay any explicit probe
  /// requests that arrived while it was held. Clear the flag *before* starting
  /// a queued action so it is not rejected by its own guard; clear that action's
  /// queue entry first so a failed probe cannot be retried forever.
  void _releaseProbeGuard() {
    _isConnectAttemptActive = false;
    if (!mounted) return;
    // Snapshot both queued actions. A queued QR/passkey probe wins over a queued
    // auto-detect — it is the more specific, latest user intent — and runs
    // first. Clear its queue entry before starting it so the replay is not
    // rejected by the guard it re-acquires, and so a failed probe cannot be
    // retried forever.
    final queuedUrl = _queuedProbeUrl;
    final hasProbe = _hasQueuedProbe;
    final queuedFromFields = _queuedProbeFromFields;
    final queuedAuthenticate = _queuedProbeAuthenticate;
    final queuedKeepFormMounted = _queuedProbeKeepFormMounted;
    final hasAutoDetect = _hasQueuedAutoDetect;
    _hasQueuedProbe = false;
    _queuedProbeUrl = null;
    _queuedProbeFromFields = false;
    if (hasProbe) {
      // A field-sourced probe is replayed here as an explicit URL, so it skips
      // the `_validateManualAddress()` call `_runTestConnection` makes for a
      // direct field probe. Validate it now so its invalid address still gets
      // the specific inline hint and restores the editable form, instead of
      // firing a doomed request (an out-of-range port throws a FormatException
      // in tryConnect) and surfacing a generic failure for an attempt the user
      // never saw start. Reuses [_validateManualAddress] and
      // [_abortProbeWithError] — no new widget.
      final addressError =
          queuedFromFields ? _validateManualAddress() : null;
      if (addressError != null) {
        _abortProbeWithError(addressError);
      } else {
        // Leave the auto-detect request queued. Starting the scan here would
        // just hit the guard [queuedUrl]'s probe is about to re-acquire, and
        // clearing the flag would silently drop the explicit "Retry Auto-
        // Detect" tap — no scan, no feedback — when both taps landed during
        // the same probe. That probe's own `finally` calls this method again
        // once it settles, replaying the scan whatever the probe's outcome, so
        // no explicit tap is lost. If the screen was disposed mid-probe (a
        // successful login swapped the home), the flag dies with the State and
        // the early `!mounted` return above skips the replay — there is
        // nothing left to drive.
        _testConnection(
          url: queuedUrl,
          authenticate: queuedAuthenticate,
          keepFormMounted: queuedKeepFormMounted,
        );
        return;
      }
    }
    // No probe to run first: clear and replay the auto-detect request now.
    _hasQueuedAutoDetect = false;
    if (hasAutoDetect) {
      _autoDetect();
    }
  }

  /// Restore the backend service's current URL to the live session's backend
  /// after a successful *unauthenticated* reachability probe.
  ///
  /// `tryConnect` repoints the service's currentUrl to whatever host it probes,
  /// even when no credentials are sent. A plain "Test Connection" against a
  /// different backend while a session is already live (Settings → Reconnect)
  /// therefore leaves currentUrl on the merely-tested host while the live
  /// session's token and the ApiClient still target the real backend. No new
  /// session is handed off in this case — `onConnected` is gated on an
  /// authenticated probe — so nothing else corrects the mismatch. That is
  /// unsafe: the health monitor probes the *service's* URL, so within seconds
  /// it sends the live token to the tested host; a 401 there runs _tryRecover,
  /// which either drops an otherwise healthy session or silently signs into
  /// the wrong backend with no login form left to correct it. Restore the
  /// authoritative URL so monitoring keeps probing the session the user is
  /// actually connected to. Guard on a live token so the onboarding home (no
  /// session, placeholder base URL) is untouched — there a successful
  /// unauthenticated probe must keep the tested URL so the following Login
  /// authenticates against it. saveUrl restores both the saved preference and
  /// the in-memory currentUrl. Best-effort like every other persistence write
  /// here: a prefs failure must not escape as an unhandled async exception.
  void _restoreLiveServiceUrl() {
    final liveUrl = widget.apiClient.baseUrl;
    if (widget.apiClient.token != null &&
        liveUrl.isNotEmpty &&
        widget.backendService.currentUrl != liveUrl) {
      widget.backendService.saveUrl(liveUrl).catchError((_) {});
    }
  }

  /// Guarded entry point for the manual form's "Test Connection" button.
  ///
  /// [_isManualTestActive] greys the button out only on the next frame, so a
  /// second tap in the same frame still reaches this handler and queues a
  /// duplicate probe behind the first (see [_isManualTestAttemptActive]).
  /// Hold a synchronous flag for the call so that second tap is a no-op; the
  /// worker's own busy flag and queue remain unchanged. Cleared in `finally`
  /// on every outcome — including the queued path, where `_testConnection`
  /// returns right away — so a later, deliberate tap is never blocked.
  Future<void> _startManualTest() async {
    if (_isManualTestAttemptActive) return;
    _isManualTestAttemptActive = true;
    try {
      await _testConnection(authenticate: false, keepFormMounted: true);
    } finally {
      _isManualTestAttemptActive = false;
    }
  }

  /// Probe [url] (or the manual fields) without necessarily signing in.
  ///
  /// [authenticate] is false only for the manual "Test Connection" button: that
  /// control promises a reachability check, so it must not silently persist
  /// credentials and hand the app to the dashboard when the username/password
  /// controllers happen to be populated (a saved-URL restore, a passkey, or the
  /// leftover of an abandoned attempt). Those controllers are not even visible
  /// on the manual-entry form, so the user cannot see or correct what would be
  /// sent — the silent sign-in reads as a dead-end ("I only tested; why did it
  /// log me into a different backend?"). A successful unauthenticated probe
  /// still lands on the "Backend Found" card, whose explicit Login is the single
  /// consistent sign-in entry point (UX-REVIEW #518).
  ///
  /// Every other caller leaves [authenticate] at its default: the saved-URL
  /// restore and passkey paths rely on probing with prefilled credentials to go
  /// straight back to the dashboard, and re-running those through the plain
  /// login card would force the user to retype a secret the app already has.
  Future<void> _testConnection({
    String? url,
    bool authenticate = true,
    bool keepFormMounted = false,
  }) async {
    // Mutual exclusion with login: both paths call tryConnect and mutate the
    // service's shared session state. A probe requested while a login is in
    // flight (e.g. a passkey pasted after "Choose Different") must wait rather
    // than race it; replay it with its original semantics once login settles.
    if (_isConnectAttemptActive || _isLoginAttemptActive) {
      _hasQueuedProbe = true;
      // A field-based probe has no explicit URL: snapshot the address now so a
      // later retarget cannot redirect the replay to a different backend.
      _queuedProbeUrl = url ?? _manualUrl();
      _queuedProbeFromFields = url == null;
      _queuedProbeAuthenticate = authenticate;
      _queuedProbeKeepFormMounted = keepFormMounted;
      return;
    }
    _isConnectAttemptActive = true;
    try {
      await _runTestConnection(
        url: url,
        authenticate: authenticate,
        keepFormMounted: keepFormMounted,
      );
    } finally {
      _releaseProbeGuard();
    }
  }

  Future<void> _runTestConnection({
    String? url,
    bool authenticate = true,
    bool keepFormMounted = false,
  }) async {
    // A probe is a new action: any failure it produces belongs to the control
    // that started it (Test Connection / Login / a QR), never to the passkey
    // field merely because that field is revealed (see [_errorFromPasskey]).
    _errorFromPasskey = false;
    // Only the manual/passkey path builds its URL from the editable fields;
    // explicit URLs (auto-detect, saved restore, scanned QR) are already
    // well-formed and must not be blocked by manual-field validation.
    if (url == null) {
      final addressError = _validateManualAddress();
      if (addressError != null) {
        _abortProbeWithError(addressError);
        return;
      }
    }
    final targetUrl = url ?? _manualUrl();
    if (targetUrl.isEmpty) {
      // An empty address used to be a silent no-op. That is a dead-end on all
      // three paths that reach here: "Test Connection" with blank host/port, a
      // scanned QR with no usable host, and a pasted passkey whose decoded JSON
      // has a missing/empty `host` (OnboardingPasskey defaults it to ''). In
      // each case `_pendingPasskey`/the form is updated as if the attempt were
      // accepted, but no probe runs and no feedback is shown — the user is left
      // staring at an unchanged form with no idea why nothing happened. Surface
      // it through the existing error banner, keeping manual entry, Retry
      // Auto-Detect, camera/file QR and paste-passkey all reachable.
      _abortProbeWithError(
          tr('Enter a backend address (IP / host) or scan/paste a passkey.'));
      return;
    }
    // Apply the user's visible decision to both credential paths before any
    // probe that may carry a username/password reaches the transport guard.
    _syncCredentialTransport(targetUrl);

    setState(() {
      if (keepFormMounted) {
        // Manual reachability check: keep the host/port fields (and the error
        // banner they own) mounted and drive the button's busy state instead.
        _isManualTestActive = true;
        // This probe deliberately does NOT use the full-form spinner, so clear
        // any spinner state left behind by a form-swapping probe it superseded.
        // A manual "Test Connection" can be queued behind a form-swapping probe
        // (a saved-URL/QR/passkey probe that set [_isDetecting]) when the button
        // is tapped in the frame before that probe's spinner rebuilds the form.
        // When the superseded probe then discovers [_hasQueuedProbe], its early
        // return skips the setState that normally clears [_isDetecting], and
        // [_releaseProbeGuard] replays this queued probe with keepFormMounted —
        // which drives only the button spinner. Without clearing here, the
        // replay finishes with [_isDetecting] still true and build keeps showing
        // the full-form "Connecting..." spinner: no manual entry, no error
        // banner, and no way to reach auto-detect, QR or passkey again — a
        // dead-end on the primary onboarding path. This setState runs in the
        // same synchronous replay chain as the superseded probe's early return,
        // so no intermediate frame shows a stale spinner. Uses only existing
        // state — no new widget.
        _isDetecting = false;
        _detectStatus = '';
      } else {
        _isDetecting = true;
        _detectStatus = tr('Connecting...');
      }
      _error = null;
      // A new probe supersedes any "Backend Found" card left by an earlier one.
      // Clearing the card here — rather than relying on every caller to have
      // done so first — guarantees it can never describe a backend this probe
      // did not actually reach. Without this, a re-probe that fails without
      // credentials (a fresh URL-only QR or a plain "Test Connection") set only
      // `_error` in its failure branch (`creds == null`, so the branch that
      // refreshes `_detectedUrl`/`_detectedInfo` was skipped), leaving the old
      // card on screen. The user then saw the new failure banner over a card
      // naming the *previous* backend's address/name and offering a Login
      // button for it — with no way to tell which backend the error belonged
      // to, and a stale sign-in path still one tap away. The intended
      // stale-credentials recovery is unaffected: that failure path repopulates
      // both fields from the freshly probed `infoFromThisProbe` below.
      _detectedUrl = null;
      _detectedInfo = null;
    });

    final username = _usernameController.text.trim();
    // A password is a secret and may legitimately contain leading/trailing
    // whitespace. Trimming it here silently rewrote the credential before it
    // reached `tryConnect`, and the trimmed value was also what got persisted
    // via `saveCredentials` below — so an account whose password had
    // surrounding spaces could never authenticate again (not on this device,
    // nor after a saved-session restore), with only a generic "Connection
    // failed" banner to explain it. Pass the raw value through; reserve
    // `.trim()` for the username/host/port, where whitespace is insignificant.
    final password = _passwordController.text;
    // A plain connectivity test never authenticates or persists anything — even
    // if the (hidden on this form) credential controllers are populated. Only a
    // caller that is explicitly restoring a session (saved URL / passkey) or an
    // explicit Login on the "Backend Found" card sends credentials. Without the
    // [authenticate] gate, "Test Connection" silently wrote a password to secure
    // storage and navigated to the dashboard, with no "signing in" cue and no
    // way to correct a credential the user never typed on this form (UX-REVIEW
    // #518). The unauthenticated probe still reaches the login card on success.
    final creds = authenticate && username.isNotEmpty && password.isNotEmpty
        ? (username, password)
        : null;

    // `tryConnect` catches its own HTTP errors, but its opening
    // `notifyListeners` runs outside that try/catch — a throwing listener
    // (the same scenario `_autoDetect` guards) escapes as a thrown error, and
    // `Future.timeout` rethrows source errors rather than swallowing them.
    // Without a catch here `_isDetecting` would stay true forever, stranding
    // the user on the "Connecting..." spinner with no error banner and no way
    // back to manual entry. Treat a throw like a failed probe so the existing
    // error state (and its retry/manual-entry paths) stays reachable — mirroring
    // the guard `_login` already applies to the same call.
    // `tryConnect` only *replaces* `backendInfo` once a probe reaches the
    // backend root; on a non-200 or an unreachable host it leaves whatever
    // object was there from a previous probe untouched. Remember the object we
    // start with so we can tell whether *this* attempt actually obtained info.
    // Without that check a failed probe to a new address (e.g. a scanned QR or
    // a pasted passkey after "Choose Different") still sees the previous
    // backend's info below and is rendered as a false "Backend Found" card —
    // the new URL paired with the old backend's name/version and a login form
    // for a host that never answered.
    final previousInfo = widget.backendService.backendInfo;

    bool success;
    String? thrownError;
    try {
      success = await widget.backendService
          .tryConnect(
            targetUrl,
            username: creds?.$1,
            password: creds?.$2,
          )
          .timeout(_authTimeout, onTimeout: () => false);
    } catch (e) {
      success = false;
      thrownError = e.toString();
    }

    // A late success can finish after this *whole screen* has been disposed:
    // the pushed Settings → Reconnect route (connection_tab.dart) has an AppBar
    // back button, so the user can leave while the credential exchange is in
    // flight. `tryConnect` has already flipped the service to `connected` with
    // a fresh URL/token, but because the app was already connected that is an
    // in-place reconnect (connected → connecting → connected, not a flip), so
    // main.dart deliberately does NOT repoint the ApiClient from its listener.
    // The pushed route's own `onConnected` — the only other code that sets the
    // new base URL here — is skipped by this early return, leaving the previous
    // backend's base URL paired with the new token: every request 401s, and
    // with the route gone there is no login form left to correct it. Reconcile
    // from the authoritative service state before returning, exactly as the
    // sibling `_runLogin` path does (see its equivalent `!mounted` block).
    // Harmless on the onboarding home, where main.dart's flip listener already
    // set both values.
    //
    // Only an *authenticated* probe (creds carried) produces a fresh session
    // whose URL/token must be handed to the ApiClient here. A plain
    // "Test Connection" (authenticate: false) carries no credentials, so
    // `tryConnect` leaves the previous session's token in the service while
    // repointing its currentUrl to the merely-tested host. Reconciling that
    // result on disposal paired the tested base URL with the *old* session's
    // token; the dashboard then 401s on every request with the reconnect route
    // gone and no login form to correct it — a dead-end. There is no new
    // session to hand off in that case, so leave the ApiClient on the live one.
    if (!mounted) {
      if (success && creds != null) {
        final currentUrl = widget.backendService.currentUrl;
        final token = widget.backendService.token;
        if (currentUrl != null) widget.apiClient.setBaseUrl(currentUrl);
        if (token != null) widget.backendService.installConnectedSession(widget.apiClient);
        // Leaving the reconnect route mid-attempt also skips that route's own
        // `onConnected`, which is the normal place that persists the new
        // session's URL/credentials. Reconciling the in-memory ApiClient above
        // keeps the *current* session usable, but without these writes the
        // successful reconnect is forgotten on restart: startup restore reads
        // the pre-reconnect URL from SharedPreferences and drops the user back
        // onto the backend they just switched away from, with no explanation.
        // Persist the authoritative session from the service (the same values
        // the hand-off path writes) so leaving mid-attempt behaves like a
        // completed reconnect. Best-effort like every other persistence write
        // here: a prefs/secure-storage failure must not escape as an unhandled
        // async exception from this disposed State.
        if (currentUrl != null) {
          widget.backendService.saveUrl(currentUrl).catchError((_) {});
          widget.backendService
              .saveCredentials(creds.$1, creds.$2)
              .catchError((_) {});
        }
      } else if (success) {
        // Backing out of a pushed Reconnect route after a successful
        // unauthenticated probe leaves tryConnect's tested URL in the service
        // with no session hand-off. Restore the live backend so the health
        // monitor (restarted when Settings pops) keeps probing the session the
        // user is still connected to (see _restoreLiveServiceUrl).
        _restoreLiveServiceUrl();
      }
      return;
    }

    // A QR/paste result can land while this probe is in flight and be parked by
    // [_requestProbe]. Its target is the user's *latest* choice, so this probe's
    // result is now stale. Committing it anyway — persisting its URL/credentials
    // and especially calling onConnected — would swap the app's home to a
    // dashboard and dispose this State before `_testConnection`'s `finally`
    // reaches [_releaseProbeGuard], whose `!mounted` check then drops the queued
    // probe with no banner and no navigation. The user lands on the older
    // backend even though they just scanned/pasted a different one.
    //
    // This window is reachable without any unusual timing: a slow QR image
    // decode keeps the manual form visible (`_isPickingFile` only disables its
    // own button), so "Test Connection" can start a probe while decoding is
    // still in flight; when the decode finishes, [_processQrText] queues its URL
    // behind that probe. Bail out here instead: leave this widget mounted so
    // [_releaseProbeGuard] runs the queued probe as soon as the guard is freed.
    // `_isDetecting` stays true through the hand-off — the queued probe resets
    // it — so the spinner does not flash the manual form in between. Skip the
    // failure path too: a stale "Connection failed" for the superseded target
    // would be written over the form just before the newer probe starts.
    // [_runLogin] carries the equivalent abandoned-attempt check for the card's
    // Login button; probes had no such check.
    if (_hasQueuedProbe) {
      // A manual test that is being superseded must not leave its button stuck
      // on "Testing..." after the queued QR/passkey probe settles: that probe
      // takes [_isConnectAttemptActive] again and uses the full-form spinner,
      // so nothing else would clear this flag. Both setStates land before the
      // next frame, so the form does not flash back in between.
      if (keepFormMounted && mounted) {
        setState(() => _isManualTestActive = false);
      }
      // Skipping the UI hand-off above is not enough when this probe was
      // *authenticated*: `tryConnect` has already flipped the service to
      // `connected` with the abandoned backend's URL/token and notified
      // main.dart. Its home is a ListenableBuilder on that very service, so the
      // flip alone opens the DashboardScreen for the rejected backend on the
      // next frame — disposing this State before `finally` can run the queued
      // probe. The user asked for a different backend (QR/paste) and is instead
      // stranded on the old one with no login form to correct it.
      //
      // Reconcile the side effect `tryConnect` already committed before
      // bailing, exactly as `_runLogin`'s abandoned-success branch does:
      //  * On the onboarding home (nothing to pop to), roll the service and
      //    host state back so the gate stays on this connect screen and the
      //    queued probe can complete. `onRollback` is main.dart's guarded
      //    disconnect (it also suppresses the rebuilt screen's auto-probe);
      //    the plain service disconnect is the fallback for a host without it.
      //  * On a pushed Settings → Reconnect route there is an existing session
      //    to preserve, so keep the in-place migration but bring the ApiClient
      //    with it — otherwise the new token is paired with the old base URL
      //    and every request 401s with no form left to fix it.
      // A failed probe never flips the service, so it needs no reconciliation.
      if (success && creds != null) {
        if (!Navigator.of(context).canPop()) {
          if (widget.onRollback != null) {
            widget.onRollback!();
          } else {
            widget.backendService.disconnect();
          }
        } else {
          final currentUrl = widget.backendService.currentUrl;
          final token = widget.backendService.token;
          if (currentUrl != null) widget.apiClient.setBaseUrl(currentUrl);
          if (token != null) widget.backendService.installConnectedSession(widget.apiClient);
        }
      } else if (success) {
        // A successful *unauthenticated* probe that is being superseded by a
        // queued QR/passkey probe still left tryConnect's merely-tested URL in
        // the service: tryConnect repoints currentUrl to the candidate before
        // it probes, and a reachability check carries no credentials to hand
        // off as a new session. Without restoring the live URL here the health
        // monitor keeps probing the tested host with this session's still-valid
        // token until the queued probe settles — a 401 there runs unauthorized
        // recovery, which can drop an otherwise healthy session or silently
        // move the app onto a backend that shares the credentials, with no
        // login form left to correct it. The normal success path restores the
        // URL for exactly this case (see the `creds == null` branch below); the
        // abandoned path must do the same so both outcomes agree. No-op on the
        // onboarding home (no live token) and when the URL is unchanged.
        // Best-effort like every other persistence write here: a prefs failure
        // must not escape as an unhandled async exception from this path. Uses
        // only the existing helper — no new widget.
        _restoreLiveServiceUrl();
      }
      return;
    }

    // tryConnect builds a brand-new BackendInfo whenever the root probe
    // succeeds, so an identity change means the metadata on the service now
    // belongs to [targetUrl]. If the object is unchanged, the probe never
    // reached the root and the info (if any) is stale from another backend.
    final infoFromThisProbe =
        !identical(previousInfo, widget.backendService.backendInfo);

    // An authenticated probe finishes the same hand-off `_login` does: swap the
    // app's home to the dashboard (main.dart) or pop the Settings reconnect
    // route (connection_tab.dart). Both actions dispose *this* ConnectContent,
    // so they must run only after our own setState has committed. Calling
    // `onConnected` from inside the setState callback let the ancestor rebuild
    // unmount this State mid-setState, leaving setState to mark a deactivated
    // element dirty — a fragile connect→navigation hand-off that could throw.
    // `_login` already calls onConnected after setState for exactly this reason.
    final didConnect = success && creds != null;

    setState(() {
      if (keepFormMounted) {
        _isManualTestActive = false;
      } else {
        _isDetecting = false;
        _detectStatus = '';
      }
      if (success) {
        _detectedUrl = targetUrl;
        // tryConnect built a brand-new BackendInfo for this URL, so snapshot it
        // now — before any external health check/disconnect can clear the
        // service's copy — to keep the card below renderable.
        _detectedInfo = widget.backendService.backendInfo;
        // A passkey may have arrived with a bind placeholder (0.0.0.0/::) and
        // no usable host. The user then typed the real address and reached this
        // card through a plain reachability probe (authenticate: false), so the
        // credential controllers are empty — and editing the Host/Port fields
        // cleared anything prefilled earlier. Restore the secret from the
        // retained passkey so the card's Login button can authenticate without
        // asking the user to retype a password that only existed in the QR.
        //
        // Only when the passkey still belongs to this target. "Choose
        // Different" and a URL-only QR clear [_pendingPasskey], but a user can
        // also retarget by editing Host/Port: that clears the credential
        // controllers while deliberately keeping the passkey (required by the
        // placeholder recovery above). Without the check, a passkey for a real
        // host that failed once would have its secret restored onto a *different*
        // backend reached by a later "Test Connection" (see [_passkeyAppliesTo]).
        final pending = _pendingPasskey;
        if (pending != null && _passkeyAppliesTo(targetUrl, pending)) {
          _usernameController.text = pending.username;
          _passwordController.text = pending.password;
        }
        if (creds != null) {
          // Best-effort persistence: the authenticated session is already live
          // once tryConnect returned a token, so a secure-storage / prefs
          // failure here must not keep onConnected from finishing the hand-off.
          // Handle the futures' errors so they can't surface as unhandled async
          // exceptions; the writes only affect automatic restore next launch.
          widget.backendService
              .saveCredentials(creds.$1, creds.$2)
              .catchError((_) {});
          widget.backendService.saveUrl(targetUrl).catchError((_) {});
          widget.apiClient.setBaseUrl(targetUrl);
          widget.backendService.installConnectedSession(widget.apiClient);
        } else {
          // A successful *unauthenticated* probe (plain "Test Connection")
          // carries no session to hand off. tryConnect still repointed the
          // service URL to the merely-tested host, so restore it to the live
          // session's backend (see _restoreLiveServiceUrl). No-op when there
          // is no live session (onboarding home) or the URL is unchanged.
          _restoreLiveServiceUrl();
        }
      } else {
        // `BackendConnectionService.tryConnect` catches network/parse failures
        // and stores their raw `e.toString()` in `error` (an unreachable host
        // becomes "SocketException: OS Error: Connection refused ...", a bad
        // address "FormatException: Invalid port", a stalled call
        // "TimeoutException after ..."). Rendering that verbatim in the banner
        // exposes implementation detail and reads like a crash instead of
        // telling the user what to fix. Translate the exception shapes the
        // connect flow actually produces into plain guidance; the service's
        // own short messages (status codes, auth failures) pass through as-is.
        _error = _friendlyConnectionError(thrownError ?? widget.backendService.error);
        // A reachable backend that rejects the stored/prefilled credentials
        // (e.g. a rotated password) used to drop us into manual entry, which
        // has only host/port fields — a dead-end with no way to correct the
        // credentials that just failed. When this probe actually reached the
        // root (fresh [infoFromThisProbe]) and had credentials to try, route to
        // the "Backend Found" login card instead: it has editable
        // username/password fields and renders this error banner, letting the
        // user sign in with fresh credentials and finish the hand-off via
        // `_login` → `onConnected`. Requiring a fresh object (not merely a
        // non-null one) is what keeps a failed probe to a different address
        // from reusing an earlier backend's info in that login card.
        if (creds != null && infoFromThisProbe) {
          _detectedUrl = targetUrl;
          _detectedInfo = widget.backendService.backendInfo;
        }
        // A failed probe repoints the service's currentUrl to the tested host
        // just like a successful one does: tryConnect sets its candidate URL
        // before it probes and never puts it back on failure. The success
        // branches above restore the live session's URL (see
        // [_restoreLiveServiceUrl]) so the health monitor keeps probing the
        // backend the user is actually connected to — the failure branch must
        // do the same. Without it, a rejected/timed-out "Test Connection" to a
        // different host (e.g. Settings → Reconnect → Choose Different) leaves
        // monitoring aimed at merely-tested host C with this session's token.
        // The next health probe 401s there and unauthorized recovery either
        // drops the otherwise healthy session or silently signs into C with no
        // login form left to correct it — a dead-end. main.dart cannot cover
        // this window: its URL-repair runs only on a `failed` notification, not
        // during the `connecting` state a bounded timeout leaves behind. No-op
        // on the onboarding home (no live token) or when the URL is unchanged;
        // best-effort so a prefs failure cannot escape as an unhandled async
        // exception. Uses the existing helper — no new widget.
        _restoreLiveServiceUrl();
      }
    });

    if (didConnect) widget.onConnected();
  }

  /// Guarded entry point for the "Backend Found" card's Login button. See
  /// [_isLoginAttemptActive]: the `_isLoggingIn`-based `onPressed` guard is only
  /// rebuilt on the next frame, so a same-frame second tap would otherwise start
  /// a second overlapping `tryConnect`. Delegate to the unguarded worker and keep
  /// the flag set for the worker's whole lifetime — including after "Choose
  /// Different" clears [_isLoggingIn] as an escape hatch — so an abandoned-but-
  /// still-in-flight login cannot be joined by another one.
  Future<void> _login() async {
    if (_isLoginAttemptActive) return;
    _isLoginAttemptActive = true;
    try {
      await _runLogin();
    } finally {
      _isLoginAttemptActive = false;
      // A probe requested while the login was in flight was queued by
      // [_requestProbe]/[_testConnection] (a login is a tryConnect too). Replay
      // it now that no tryConnect is in flight so the deliberate tap is not
      // lost; with no queued action this only clears the shared guard. Guard-
      // free on purpose: this is a plain field, and the early `!mounted` return
      // inside [_releaseProbeGuard] skips the replay if a successful hand-off
      // already disposed this screen.
      _releaseProbeGuard();
    }
  }

  Future<void> _runLogin() async {
    final url = _detectedUrl;
    if (url == null) return;
    // The Login button is where the user actually enters a password, so the
    // opt-in state shown on this card must govern the credential POST too.
    _syncCredentialTransport(url);

    final username = _usernameController.text.trim();
    // Mirror `_testConnection`: never trim the secret. Trimming here rewrote a
    // password with leading/trailing spaces before `tryConnect` sent it, and
    // the same rewritten value was persisted below — leaving a user with such
    // a password permanently unable to sign in and seeing only the generic
    // "Login failed" banner. Keep the credential byte-for-byte as entered.
    final password = _passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = tr('Username and password are required'));
      return;
    }

    setState(() {
      _isLoggingIn = true;
      _error = null;
    });

    bool connected;
    // Keep *why* the login failed, not just that it failed. A timeout throws
    // into the catch below; `tryConnect` records probe-level failures (an
    // unreachable host, a bad status, a root-probe socket error) in the
    // service's `error`. The failure banner uses this to tell a reachability
    // problem apart from a rejected credential instead of always blaming the
    // password (see the failure branch below).
    Object? failureReason;
    try {
      // Re-probe with the freshly entered credentials instead of calling
      // `login` directly. `login` only stores a token; it leaves the service in
      // the `failed` state set by the rejected probe that showed this card (the
      // stale-credentials reconnect path). The app's connect/dashboard gate
      // requires `isConnected`, so onConnected would be ignored and the user
      // stranded on this card until a health probe happened to flip the state
      // seconds later — or forever if that probe failed. `tryConnect` completes
      // the authenticated hand-off and puts the service back in `connected`,
      // notifying listeners so the gate opens. This mirrors `_testConnection`,
      // which already relies on tryConnect to finish the same hand-off.
      connected = await widget.backendService
          .tryConnect(url, username: username, password: password)
          .timeout(_authTimeout);
    } catch (e) {
      // A timeout (or any unexpected platform error) is just a failed login:
      // fall through to the error banner so the user can retry or reselect a
      // backend instead of staring at an endless "Logging in..." spinner.
      // Capture the thrown value so the banner can distinguish a stalled/
      // unreachable backend (reachability guidance) from bad credentials.
      connected = false;
      failureReason = e;
    }

    // "Choose Different" stays enabled while Login is in flight, so the user
    // can abandon this backend mid-request. That clears `_detectedUrl` but does
    // NOT dispose this widget, so the `mounted` check alone cannot detect it.
    // Without an identity check the abandoned login still finishes the hand-off
    // below — navigating into the backend the user just rejected — or writes a
    // misleading "Login failed" banner onto the manual-entry form for a
    // different backend. Discard the *UI* hand-off for a card that is no longer
    // shown, but do not leave the side effects `tryConnect` already committed
    // behind (see the abandoned-success handling below).
    //
    // A successful login can also finish after this *whole screen* has been
    // disposed: the pushed Settings → Reconnect route (connection_tab.dart) has
    // an AppBar back button, so the user can leave while the credential
    // exchange is in flight. `tryConnect` has already flipped the service to
    // `connected` with a fresh URL/token, and main.dart deliberately does NOT
    // repoint the ApiClient on an in-place reconnect (connected → connecting →
    // connected is not a flip), so `onConnected()` below — the only place this
    // path also sets the new base URL — never runs. Leaving it undone pairs the
    // previous backend's base URL with the new token: every request 401s, and
    // with this route gone there is no login form left to correct it.
    // Reconcile from the authoritative service state *here*, before bailing
    // out, so a late success still lands on one coherent session. This used to
    // live in a second `!mounted` check further down, which this early return
    // made unreachable. On the onboarding home it is redundant (main.dart's
    // flip listener already set them), so it is harmless there.
    if (!mounted) {
      if (connected) {
        final currentUrl = widget.backendService.currentUrl;
        final token = widget.backendService.token;
        if (currentUrl != null) widget.apiClient.setBaseUrl(currentUrl);
        if (token != null) widget.backendService.installConnectedSession(widget.apiClient);
        // The normal success path persists credentials/URL only after this
        // early return, and the pushed reconnect route's `onConnected` is
        // skipped when this State was disposed mid-login (e.g. the user backed
        // out while the credential exchange was in flight). A successful login
        // whose widget is gone would then survive only in memory: the next
        // launch restores the pre-login backend. Persist the authoritative
        // session here so leaving the route mid-login still sticks. Best-effort
        // like the persistence in the normal path — a storage failure must not
        // surface as an unhandled async exception from a disposed State.
        if (currentUrl != null) {
          widget.backendService.saveUrl(currentUrl).catchError((_) {});
          widget.backendService
              .saveCredentials(username, password)
              .catchError((_) {});
        }
      }
      return;
    }
    final abandoned = _detectedUrl != url;

    if (connected) {
      if (abandoned) {
        // The login finished successfully after the user tapped "Choose
        // Different". `tryConnect` has *already* flipped the service to
        // connected with a new URL/token and notified main.dart, whose home gate
        // and session-fingerprint cache invalidation react to that regardless of
        // what we do here. Simply returning would therefore strand the app in a
        // phantom-connected state: the service/main think a session is live, but
        // the ApiClient never got the new token or monitoring (we skip the
        // hand-off below), so every request would 401 and no health check runs.
        //
        // Keep the original intent — do NOT navigate into the backend the user
        // rejected and do NOT persist its credentials — but reconcile the
        // already-committed service mutation with the UI:
        //  * On the onboarding home (nothing to pop to), roll the service back
        //    so it agrees with the connect screen still on display.
        //  * On a pushed Settings → Reconnect route there is an existing
        //    session to preserve, so keep the service migration but bring the
        //    ApiClient with it. `_login` only sets the token (the base URL is
        //    normally set by `onConnected`, which we skip here); leaving the
        //    new token paired with the old base URL breaks every encrypted
        //    request. Guard the `context`/`Navigator` use behind `mounted`.
        if (!Navigator.of(context).canPop()) {
          // On the onboarding home the host must roll back its own session
          // state as well. Calling disconnect() on the service alone notifies
          // the host's connection listener, which rebuilds this connect screen
          // from scratch with auto-probe enabled: that races the deferred
          // credential deletion and lands straight back in the rejected
          // backend (or loops between the two). The host's callback clears the
          // token/base URL and sets its skip-auto-reconnect flag so the
          // rebuilt screen shows the saved URL pre-filled but probes only on a
          // deliberate tap. Keep the plain service rollback as the fallback.
          if (widget.onRollback != null) {
            widget.onRollback!();
          } else {
            widget.backendService.disconnect();
          }
        } else {
          final currentUrl = widget.backendService.currentUrl;
          final token = widget.backendService.token;
          if (currentUrl != null) widget.apiClient.setBaseUrl(currentUrl);
          if (token != null) widget.backendService.installConnectedSession(widget.apiClient);
        }
        return;
      }
      final token = widget.backendService.token;
      if (token != null) widget.backendService.installConnectedSession(widget.apiClient);
      // Hand the successful login off *before any await*. `tryConnect` has
      // already notified main.dart's connection listener and this builder's
      // ListenableBuilder with `connected`, so as soon as the token above is
      // set the home gate flips to DashboardScreen and disposes this widget on
      // the next frame. Awaiting secure-storage / prefs writes first gave that
      // rebuild a frame to dispose us; the identity guard below then bailed out
      // and skipped `onConnected` entirely — leaving health monitoring
      // unstarted (backend drops go undetected) and, on the Settings →
      // Reconnect route, the login dialog unpopped. Mirror `_testConnection`:
      // commit the hand-off with no await in between, then persist best-effort.
      // The abandoned-login case was reconciled above; a login that reaches
      // here still belongs to the card on screen, and nothing UI-related
      // happens between that check and this hand-off.
      setState(() => _isLoggingIn = false);
      widget.onConnected();
      // Persistence is best-effort: the authenticated session is already live
      // in memory and the hand-off above is done, so a secure-storage /
      // SharedPreferences failure cannot strand the user on a spinner. Await
      // inside a catch so the error stays handled; after `onConnected` this
      // State may already be disposed (onboarding swaps the home), but these
      // writes touch no UI and are safe to finish on a disposed State.
      try {
        await widget.backendService.saveCredentials(username, password);
        await widget.backendService.saveUrl(url);
      } catch (_) {
        // Credentials just won't be restored automatically next launch; the
        // current session still works.
      }
    } else {
      // A failed login for a card the user already abandoned must not write a
      // misleading "Login failed" banner onto the manual-entry form for a
      // different backend. "Choose Different" already cleared the busy flag;
      // otherwise clear it here so a later login is not left with a
      // permanently disabled button.
      if (abandoned) {
        if (mounted) setState(() => _isLoggingIn = false);
      } else {
        setState(() {
          _isLoggingIn = false;
          // A failed login is not always bad credentials. The backend can go
          // unreachable between the reachability probe and the token exchange
          // (a timeout caught above, or a socket/status failure `tryConnect`
          // recorded in the service's `error`), and `login()` itself swallows
          // transport exceptions and reports them as "Authentication failed".
          // Always telling the user to "check credentials" in that case drove
          // them into a retry loop of retyping a password that was correct,
          // with no hint that reachability was the real problem. Translate a
          // non-auth failure through the same friendly helper the connect
          // probes use so the banner gives actionable guidance; keep the
          // credential hint only for an actual authentication rejection. The
          // existing error banner on this card renders either message — no
          // new widget (UX-REVIEW #531).
          final reason = failureReason?.toString() ?? widget.backendService.error;
          final isAuthRejection = (reason ?? '').toLowerCase().contains('authentication');
          _error = isAuthRejection
              ? tr('Login failed. Check your username and password, and that the backend is still reachable.')
              : tr('Login failed — {0}', [_friendlyConnectionError(reason)]);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.psychology,
            size: 48,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 12),
          Text(
            'Cognithor',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(
            tr('Connect to your backend'),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 24),
          if (_isDetecting)
            Column(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(_detectStatus),
              ],
            )
          else if (_detectedUrl != null && _detectedInfo != null)
            _buildConnectedCard()
          else
            _buildManualEntry(),
        ],
      ),
    );
  }

  Widget _buildConnectedCard() {
    final info = _detectedInfo!;

    return Column(
      children: [
        Icon(Icons.check_circle, color: Colors.green.shade600, size: 48),
        const SizedBox(height: 8),
        Text(
          tr('Backend Found'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        // A reachable backend's address can be long (an IPv6 literal, a
        // hostname with a path, or simply a large OS text-scaling setting).
        // This card lives inside the 440px setup dialog, so a bare `Text`
        // here had no way to shrink an unbreakable URL: it overflowed the
        // Column with a RenderFlex error (clipping the address in release),
        // leaving the user unable to read which backend was actually found.
        // Bound it to two ellipsised lines — the same overflow-safe pattern
        // already used by this card's `_infoRow` below and the dashboard's
        // connected-URL label — so the Login / Choose Different actions can
        // never be pushed out of reach. Uses only widgets already on screen.
        Text(
          _detectedUrl!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
        // Keep the badge in sync with the credential restore in
        // [_runTestConnection]: a passkey retained from a different backend
        // must not claim to be "loaded" on this card (its credentials are no
        // longer applied), while a placeholder-host passkey still qualifies
        // after the real address was typed in.
        if (_pendingPasskey != null &&
            _passkeyAppliesTo(_detectedUrl!, _pendingPasskey!)) ...[
          const SizedBox(height: 4),
          Text(
            tr('Passkey loaded'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.green.shade600,
                ),
          ),
        ],
        const Divider(height: 24),
        _infoRow(tr('Name'), info.message),
        _infoRow(tr('Version'), info.version),
        _infoRow(tr('Status'), info.status),
        _infoRow(tr('Time'), info.timestamp),
        const SizedBox(height: 16),
        // Login failures set `_error`, but this connected view is a different
        // branch from manual entry — without rendering it here a bad login
        // just resets the button and strands the user with no explanation.
        if (_error != null) _errorBanner(),
        TextField(
          controller: _usernameController,
          decoration: InputDecoration(
            labelText: tr('Username'),
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          // A username is an exact credential, not prose. The default
          // `TextCapitalization.sentence` capitalises the first character of a
          // typed name (`admin` -> `Admin`) and autocorrect/suggestions can
          // rewrite it, yet the only feedback is a generic "Login failed" with
          // no hint that the keyboard changed what was sent. Keep it
          // byte-for-byte as entered, matching the raw-password handling in
          // [_runLogin]/[_runTestConnection]. Uses only this field's existing
          // properties — no new widget needed.
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.none,
          // Let password managers fill and update the credential. Without a
          // hint this card's username/password are invisible to autofill, so a
          // user with a rotated or non-default secret had to retype it on every
          // login; a typo surfaced only as a generic "Login failed" (UX-REVIEW
          // #97). Autofill writes fire `onChanged` on the controller, which
          // updates the value [_runLogin] reads — no new widget or state.
          autofillHints: const [AutofillHints.username],
          style: const TextStyle(fontSize: 14),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _passwordController,
          decoration: InputDecoration(
            labelText: tr('Password'),
            border: OutlineInputBorder(),
            isDense: true,
            contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          ),
          obscureText: true,
          // The keyboard must not rewrite a secret before we send it: the
          // default `TextCapitalization.sentence` capitalises the first
          // character of a typed password (`hunter2` -> `Hunter2`) and
          // autocorrect/suggestions can alter an obscured value, yet the user
          // only ever sees the generic "Login failed" banner with no hint that
          // the input was changed. Keep this byte-for-byte as typed so `_login`
          // authenticates (and persists) the real credential.
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.none,
          // Pair with the username hint above so a password manager can fill
          // both fields in one action (UX-REVIEW #97), keeping [_runLogin]'s
          // raw-password handling intact — the secret is never trimmed and
          // autofill writes go straight into the controller it reads.
          autofillHints: const [AutofillHints.password],
          style: const TextStyle(fontSize: 14),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _isLoggingIn ? null : _login,
          icon: _isLoggingIn
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.login),
          label: Text(_isLoggingIn ? tr('Logging in...') : tr('Login')),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => setState(() {
            _detectedUrl = null;
            _detectedInfo = null;
            _pendingPasskey = null;
            _error = null;
            _errorFromPasskey = false;
            // "Choose Different" means the credentials on this card belong to
            // a backend the user is rejecting. Drop them so the next probe of
            // a different backend does not silently reuse them — the manual
            // entry form has no credential fields, so leaving them populated
            // would send this backend's username/password to the new host with
            // no way for the user to notice or correct it. An in-flight login
            // is unaffected: `_login` captured its credentials before awaiting.
            _clearCredentials();
            // A login may still be in flight for the card being abandoned. Its
            // identity guard discards the stale result, but the spinner flag is
            // left set — clear it here so a later "Backend Found" card can log
            // in instead of showing a permanently disabled Login button. This
            // action is deliberately kept enabled during login as the escape
            // hatch for a slow/stalled request; the guards in `_login` make it
            // safe to use at any point.
            _isLoggingIn = false;
          }),
          icon: const Icon(Icons.close, size: 18),
          label: Text(tr('Choose Different')),
        ),
        // Last, so the Login and Choose Different controls keep their positions.
        _buildLanCleartextOptIn(_detectedUrl!),
      ],
    );
  }

  Widget _buildManualEntry() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The error banner normally lives at the top of this scrollable form.
        // The passkey field is the last control at the bottom — the primary
        // recovery path for a phone that only has the onboarding QR. When that
        // field is focused the keyboard is open and the form is scrolled to the
        // bottom, so a banner rendered only up here is off-screen: "Apply
        // Passkey" failures (an invalid/empty passkey, or a bind-placeholder
        // host needing a real address) produced no visible feedback — a dead-end
        // on onboarding. Those passkey-originated errors are rendered beside
        // that control instead (below), while the field is revealed.
        //
        // Crucially, revealing the passkey field must NOT relocate every other
        // error: a failed "Test Connection", auto-detect or QR scan belongs to
        // a control higher up the form, and with the banner parked at the
        // bottom it would be off-screen while the user is at those controls —
        // the very dead-end the passkey-near banner exists to prevent.
        // [_showErrorNearPasskey] keys off the error's *source*, so exactly one
        // banner is shown: here for general errors, below for passkey errors.
        // When the passkey input is hidden, everything renders here. Uses only
        // the existing [_errorBanner] widget.
        if (_error != null && !_showErrorNearPasskey) _errorBanner(),
        Text(
          tr('Manual Entry'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        Text(
          tr('Backend on another computer? Use the "Other devices" address it printed when it started.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _hostController,
                decoration: InputDecoration(
                  labelText: tr('IP / Host'),
                  hintText: '192.168.1.100',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                // A host is an exact address, not prose. With the default
                // TextInputType.text the mobile keyboard (the intended client
                // for QR onboarding) offers word suggestions and applies
                // `TextCapitalization.sentence`, so a typed hostname such as
                // `myhost.local` silently becomes `Myhost.local`. That mangled
                // value flows into _buildUrl()/tryConnect and fails with only a
                // generic "Could not reach the backend" banner, while the wrong
                // address sits in the field looking plausible — an onboarding
                // dead-end on the primary connect path. Use the URL keyboard and
                // disable rewriting so the address reaches _buildUrl()
                // byte-for-byte. Uses only this field's existing properties.
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.none,
                // Editing the address targets a different backend. The manual
                // form has no credential fields, so any username/password still
                // in these controllers came from a passkey or the saved URL and
                // belongs to the *old* backend. Drop them here — otherwise
                // "Test Connection" silently sends the old backend's credentials
                // to the new host: a leak and a confusing "Authentication failed"
                // the user cannot correct from this form. Programmatic .text
                // writes (_reconnect/_processPasskey) don't fire onChanged.
                onChanged: (_) => _clearCredentials(),
                style: const TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 100,
              child: TextField(
                controller: _portController,
                // The backend's canonical default is 0.0.0.0:4464 (the
                // README, api_service/database.py's `api_port`, and this
                // app's own ApiClient base URL / first auto-detect URL all
                // agree on 4464). The old '8000' hint sent first-time manual
                // entrants to a port the default server does not listen on:
                // "Test Connection" then produced only a generic reachability
                // failure, with nothing pointing at the stale suggestion as
                // the cause (UX-REVIEW #71). Auto-detect still probes both
                // ports for non-default setups. Uses only this field's
                // existing hint — no new widget.
                decoration: InputDecoration(
                  labelText: tr('Port'),
                  hintText: '4464',
                  border: OutlineInputBorder(),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                keyboardType: TextInputType.number,
                // Keep the field numeric so a stray letter cannot produce a
                // malformed `http://host:abc` URL and a raw FormatException.
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                // Retargeting the port is a switch to a different endpoint, so
                // credentials prefilled for the previous host/port must go with
                // it (see the Host field's onChanged). A programmatic .text
                // write does not fire this, so passkey/saved-URL prefill is safe.
                onChanged: (_) => _clearCredentials(),
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          // A reachability check, not a sign-in: do not consume the (hidden)
          // credential controllers. A successful probe shows the "Backend
          // Found" card with its explicit Login button instead. See #518 and
          // the [authenticate] docs on [_testConnection].
          //
          // Keep the form mounted while this probe runs (keepFormMounted) so
          // the address the user just typed stays on screen, the keyboard and
          // focus are not lost, and the in-flight cue lives on this button —
          // not on a full-form spinner that unmounts it. On failure the error
          // banner is rendered by this very form, right where the input was.
          onPressed: _isManualTestActive ? null : _startManualTest,
          icon: _isManualTestActive
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_find, size: 18),
          label: Text(_isManualTestActive ? tr('Testing...') : tr('Test Connection')),
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: _autoDetect,
          icon: const Icon(Icons.refresh, size: 18),
          label: Text(tr('Retry Auto-Detect')),
        ),
        if (_cameraScanningSupported) ...[
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: _isScanning ? null : _scanWithCamera,
            icon: const Icon(Icons.camera_alt, size: 18),
            label: Text(_isScanning ? tr('Opening camera...') : tr('Scan with Camera')),
          ),
        ],
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: _isPickingFile ? null : _pickAndScanQr,
          icon: const Icon(Icons.folder_open, size: 18),
          label: Text(_isPickingFile ? tr('Opening file picker...') : tr('Load QR from File')),
        ),
        const SizedBox(height: 4),
        TextButton.icon(
          onPressed: () =>
              setState(() => _showPasskeyInput = !_showPasskeyInput),
          icon: const Icon(Icons.vpn_key, size: 18),
          label: Text(tr('Paste Passkey')),
        ),
        if (_showPasskeyInput) ...[
          const SizedBox(height: 8),
          TextField(
            controller: _passkeyController,
            decoration: InputDecoration(
              labelText: tr('Paste passkey here'),
              hintText: tr('Base64-encoded passkey from server'),
              border: OutlineInputBorder(),
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
            maxLines: 3,
            // A base64 passkey is case-sensitive and unbreakable by a human.
            // The default `TextCapitalization.sentence` would upper-case its
            // first character and autocorrect/suggestions could rewrite it, so
            // `_applyPasskey` would only report "Invalid passkey format" with
            // no hint that the keyboard mangled a correctly typed passkey.
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.none,
            style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _applyPasskey,
            icon: const Icon(Icons.key, size: 18),
            label: Text(tr('Apply Passkey')),
          ),
          // Surface passkey failures here, beside the control that produced
          // them (see the top-of-form banner's comment). The passkey field is
          // the last control on this form, so with the keyboard open a banner
          // at the top is scrolled out of view and "Apply Passkey" looked inert.
          // Only passkey-originated errors land here ([_showErrorNearPasskey]);
          // general errors stay at the top even while this field is revealed,
          // so a failed Test Connection / auto-detect / QR scan is not written
          // off-screen. This is the same [_errorBanner] widget — exactly one of
          // the two sites renders for any given error.
          if (_error != null && _showErrorNearPasskey) ...[
            const SizedBox(height: 8),
            _errorBanner(),
          ],
        ],
        // Render last so the opt-in never shifts the existing connect controls
        // off-screen (the passkey field is the other bottom-anchored control).
        _buildLanCleartextOptIn(_manualUrl()),
      ],
    );
  }

  /// Label of the visible cleartext-LAN development opt-in. Shared with the
  /// refusal guidance below so the banner can name the exact control the user
  /// must tick, and it cannot drift from the checkbox when either is reworded.
  static String get lanCleartextOptInLabel =>
      tr('Allow unencrypted connection to this local backend');

  /// Turn a raw connection failure into a short, user-facing message.
  ///
  /// [message] is either an exception's `toString()` (from a throwing listener
  /// caught in `_testConnection`, or `backendService.error` for a failure its
  /// own `tryConnect` caught) or one of the service's already-friendly strings.
  /// Only exception text is rewritten; known short messages such as
  /// "Server returned status 404" / "Authentication failed" / "Connection lost"
  /// pass through unchanged so no useful detail is lost. An unknown exception
  /// still gets a generic, actionable message rather than a raw stack-ish
  /// string, and every recovery path (manual entry, Retry Auto-Detect, camera /
  /// file QR, passkey) stays reachable from the banner's view.
  String _friendlyConnectionError(String? message) {
    if (message == null || message.isEmpty) return tr('Connection failed');
    final lower = message.toLowerCase();
    // #360: the transport guard refuses a plaintext password before a socket is
    // opened. Its exception text is precise for logs and tests, but on screen
    // it names the internal zone and — for a public host — tells the user to
    // enable the "local-network development opt-in", a control this screen
    // deliberately does NOT render for public targets. Translate it into an
    // accurate action the user can actually take here. The service keeps the
    // exact exception in `error`, so no diagnostic is lost.
    if (lower.contains('refusing to send credentials')) {
      if (lower.contains('publicnetwork')) {
        return tr('Plain-text sign-in is blocked for this public address. Use an HTTPS backend URL, or connect to a local-network backend.');
      }
      return tr('Plain-text sign-in to this local backend requires the "{0}" option.', [lanCleartextOptInLabel]);
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return tr('The backend did not respond in time. Check the address and try again.');
    }
    if (lower.contains('socketexception') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable') ||
        lower.contains('failed host lookup') ||
        lower.contains('no route to host') ||
        lower.contains('connection reset') ||
        lower.contains('httpexception')) {
      return tr('Could not reach the backend. Check the address and that it is running.');
    }
    if (lower.contains('format') ||
        lower.contains('invalid port') ||
        lower.contains('invalid url')) {
      return tr('The backend address is invalid. Check the host and port.');
    }
    if (lower.contains('handshake') ||
        lower.contains('certificate') ||
        lower.contains('tls') ||
        lower.contains('ssl')) {
      return tr('Could not establish a secure connection to the backend.');
    }
    // Any other exception text is implementation detail — never surface it
    // verbatim. Dart network/parse errors all end in "Exception", while the
    // service's short messages ("Server returned status 404", "API error: 500",
    // "Authentication failed", "Connection lost") do not, so they fall through
    // unchanged.
    //
    // A raw Dart `Error` is not an `Exception`, so its `toString()` never
    // carries the word "Exception" and the check below alone cannot translate
    // it. `BackendConnectionService.tryConnect` decodes the root probe with
    // `jsonDecode(response.body) as Map<String, dynamic>` and calls
    // `notifyListeners()` outside its own try/catch, so a reverse proxy or a
    // version-skewed backend that answers 200 with a JSON list (or a throwing
    // listener) throws a TypeError/StateError whose text was written verbatim
    // into this banner: "type 'List<dynamic>' is not a subtype of type
    // 'Map<String, dynamic>' in type cast", "Bad state: ...", etc. — framework
    // jargon that reads like a crash on the primary first-launch path, with
    // no hint that the manual-entry/QR/passkey recovery paths are still on
    // screen. The dashboard, stats and context dialogs already translate these
    // same shapes (see `friendlyFetchError`), and that helper's string
    // patterns cover the already-stringified value this banner receives here.
    // Match them so every connect failure stays actionable. Short backend
    // messages carry none of these markers and still pass through unchanged.
    // Uses only the existing [_errorBanner] — no new widget or string in the
    // common path.
    if (lower.contains('exception') ||
        lower.contains('is not a subtype of type') ||
        RegExp(r'(bad state:|rangeerror:|nosuchmethoderror:|unsupported operation:|'
                r'invalid argument\(s\)|assertion failed:|concurrent modification)')
            .hasMatch(lower)) {
      return tr('Connection failed. Check the address and try again.');
    }
    return tr(message);
  }

  /// Turn a raw platform/plugin failure from a QR *input* path — pushing the
  /// camera scanner route, or opening the OS file picker — into short,
  /// actionable guidance for the error banner. Both calls can fail on a target
  /// platform without the plugin (desktop/web) or when access is denied, and
  /// their catches used to interpolate `$e` verbatim: `MissingPluginException`,
  /// `PlatformException(...)` and similar implementation detail reads like a
  /// crash and gives no hint that manual entry, the other QR option or
  /// paste-passkey are still available. Translate the shapes these calls
  /// actually produce so the banner stays consistent with the friendly
  /// connection errors on this screen. [source] names the failed control so the
  /// message can be specific; a plain cancellation never reaches this helper.
  String _friendlyQrInputError(Object error, {required String source}) {
    final text = error.toString().toLowerCase();
    if (text.contains('permission') ||
        text.contains('denied') ||
        text.contains('unauthorized')) {
      return tr('{0} was denied access. Enter the address manually, use the other QR option, or paste a passkey instead.', [source]);
    }
    if (text.contains('missingpluginexception') ||
        text.contains('platformexception') ||
        text.contains('unsupported') ||
        text.contains('not implemented') ||
        text.contains('not supported') ||
        text.contains('no implementation')) {
      return tr('{0} is not available on this device. Enter the address manually or paste a passkey instead.', [source]);
    }
    return tr('Could not open {0}. Enter the address manually or paste a passkey instead.', [source]);
  }

  Widget _errorBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(
            Icons.warning,
            size: 18,
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    // The values here come straight from the backend's `/` response (message,
    // version, status, timestamp) and are unbounded in length. A bare `Text`
    // as the second child of a `Row` has no width constraint, so a long value
    // (e.g. an ISO-8601 timestamp) clips or throws a render-overflow error at
    // narrow widths or large OS text-scaling — in the 440px-wide SetupDialog
    // with its 32px horizontal padding there is little slack. Mirror
    // home_screen's `_infoRow`: let the value flex, right-align it and use
    // theme text tokens so it soft-wraps (ellipsising a single unbreakable
    // token) instead of overflowing the card.
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: theme.textTheme.labelLarge),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
