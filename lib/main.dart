import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/l10n.dart';
import 'services/api_service/api_client.dart';
import 'services/backend_service.dart';
import 'services/cache_service.dart';
import 'services/data_preloader.dart';
import 'onboarding_screens/connect_screen.dart';
import 'reuseable_widgets/error_with_retry.dart';
import 'dashboard/dashboard_screen.dart';
import 'dashboard/friendly_error.dart';
import 'orbit/orbit_choices.dart';
import 'theme/app_look.dart';
import 'theme/app_look_style.dart';
import 'theme/experimental_mode.dart';
import 'theme/theme_1999.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  // Startup restore calls BackendConnectionService.tryConnect, whose credential
  // exchange (login -> POST /token) has no timeout of its own. A backend that
  // answers the initial probe but stalls on /token would otherwise keep _init
  // awaiting forever, leaving _ready false and the app stranded on the startup
  // spinner with no error banner and no way to reach the connect screen. Bound
  // the restore the same way ConnectContent bounds its onboarding auth calls so
  // a timeout simply falls through to the connect/dashboard gate (which can
  // retry through the already-bounded ConnectContent).
  static const _authTimeout = Duration(seconds: 15);

  // `loadSavedUrl` (SharedPreferences) and `loadCredentials` (secure storage)
  // are platform-channel calls with no timeout of their own. A channel that
  // never replies used to leave `_init` awaiting forever, keeping `_ready`
  // false and stranding the app on the startup spinner with no error banner
  // and no way to reach the connect screen — unlike a *thrown* storage error,
  // which the try/catch below surfaces with Retry / Connect manually. These
  // reads are local and normally near-instant, so a short bound is enough to
  // turn a wedged channel into that same reachable error state.
  static const _storageTimeout = Duration(seconds: 10);

  final _apiClient = ApiClient(baseUrl: 'http://localhost:4464');
  final _backendService = BackendConnectionService();
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _wasConnected = false;
  // Identity (URL + authenticated token) of the session that produced the
  // current DataCache entries. A successful Reconnect goes
  // connected → connecting → connected, so `isConnected` never flips and the
  // transition-based invalidation below is skipped even though the new
  // token/URL means every cached snapshot belongs to the previous session.
  String? _sessionFingerprint;
  // When the connect screen is shown, suppress its automatic probe of the saved
  // URL. Set on an explicit Disconnect (so the fire-and-forget credential
  // deletion cannot silently bounce the user back to the dashboard) and on the
  // "Connect manually instead" escape from a failed startup restore (so the
  // deterministic failure the user is bypassing is not immediately retried).
  bool _skipAutoReconnect = false;
  bool _ready = false;
  String? _initError;
  // Why the startup restore of the saved connection failed, when that restore
  // failed *cleanly* (a rejected login or an unreachable backend) rather than
  // throwing. A thrown failure is shown on the dedicated startup error screen
  // via [_initError]; a clean failure must still be explained, otherwise the
  // app silently drops the user into the connect screen and — because that
  // screen auto-probes the saved URL — immediately re-runs the same doomed
  // restore with no indication of why setup reopened. Carried into
  // ConnectContent as its error banner, with the auto-probe suppressed (see
  // [_skipAutoReconnect]) so the user gets the saved address pre-filled and
  // every recovery path in one deliberate step instead of a second 15s stall.
  String? _restoreError;
  // The startup error screen's "Retry" and "Connect manually instead" buttons
  // are the only connect entry points without a synchronous re-entry guard.
  // Their `onPressed` is evaluated at build time, so a second tap delivered
  // before the next frame rebuilds the button still calls the handler. On
  // "Retry" that launched two overlapping `_init()` restores, racing each
  // other over `loadCredentials` / `loadSavedUrl` / `tryConnect` (which mutate
  // the service's shared URL, token and backendInfo), writing the ApiClient
  // twice and starting two health monitors. A late attempt could then hand the
  // app to a backend the user had already moved on from — the same class of
  // dead-end every other connect/refresh/nav path here guards against with a
  // synchronous flag. Hold this flag from the first tap until the retried
  // `_init` settles; "Connect manually instead" is one-shot and clears the
  // error screen, so it resets the flag itself.
  bool _isStartupActionActive = false;

  @override
  void initState() {
    super.initState();
    _backendService.setApiClient(_apiClient);
    _backendService.addListener(_onConnectionChanged);
    _backendService.onReconnected = () {
      if (mounted) setState(() {});
    };
    ExperimentalMode.instance.addListener(_onLookChanged);
    ExperimentalMode.instance.load();
    OrbitChoices.instance.addListener(_onLookChanged);
    OrbitChoices.instance.load();
    AppLookChoice.instance.addListener(_onLookChanged);
    AppLookChoice.instance.load();
    final language = AppLanguageChoice.instance;
    language.useSystemLocales(WidgetsBinding.instance.platformDispatcher.locales);
    language.addListener(_onLanguageChanged);
    language.load();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  void _onLookChanged() => setState(() {});

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (locales != null) AppLanguageChoice.instance.useSystemLocales(locales);
  }

  /// Rebuilds every widget, because [tr] is not tied to a BuildContext. Giving
  /// the app a new key instead would close the screen the user is on.
  void _onLanguageChanged() {
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    rebuild(context as Element);
  }

  void _onConnectionChanged() {
    // `tryConnect` emits `connecting` at the start of every (re)connection
    // attempt and `failed` when an attempt is rejected — both happen inside the
    // Settings → Reconnect route's own ConnectContent (and on the main
    // onboarding screen). `isConnected` reads false during `connecting`, and a
    // rejected login (wrong password / rotated credentials / unreachable
    // backend) also leaves it false via `failed`. Treating either as a loss
    // would run the popUntil below and yank the user out of the Reconnect /
    // Settings routes mid-attempt, so the login error they need to correct is
    // never shown and the route's own `onConnected` pop later targets a route
    // that is already gone. Ignore both transient attempt states.
    //
    // Genuine connection losses are always reported as `disconnected`: by the
    // health monitor, by an explicit Disconnect, and by a failed unauthorized
    // recovery. Those still pop back to the connect/dashboard gate, so leaving
    // `failed` alone here cannot strand anyone on a stale connection.
    if (_backendService.status == ConnectionStatus.connecting) return;
    if (_backendService.status == ConnectionStatus.failed) {
      // Keep the dashboard mounted (see above), but reconcile a side effect of
      // the rejected attempt before returning. tryConnect repoints the
      // service's currentUrl to its candidate *before* authenticating and never
      // puts it back on failure, while this host deliberately keeps the live
      // token/ApiClient for the original backend. That leaves the service
      // pointing at the rejected backend with this session's still-valid token.
      // The health monitor reads the service's URL, so re-entering Settings
      // (which restarts monitoring) would probe the wrong backend with this
      // token: a 401 recovery can then drop an otherwise healthy session, and a
      // shared password can silently move the app onto the rejected backend.
      _restoreUrlAfterFailedAttempt();

      // A failed *authenticated* probe can leave an orphaned token in the
      // service with no live session to own it. `BackendConnectionService.tryConnect`
      // commits its token as soon as POST /token succeeds, then still checks
      // GET /users/me; a non-200 there (a transient backend error, a redirect,
      // an endpoint that is not up yet) marks the attempt `failed` but leaves
      // the freshly minted token in the service. The same happens when the
      // host-bounded attempt times out *after* /token answered — the source
      // future keeps running and commits the token later. Onboarding's failed
      // login path only clears its spinner and shows an error; it does not roll
      // the service back. A later reachability-only probe ("Test Connection",
      // Retry Auto-Detect, a URL-only QR) carries no credentials, so tryConnect
      // leaves that orphaned token in place and reaches `connected` with it.
      // When that is a genuine false→true flip (no live session was ever opened
      // — e.g. a passkey was the very first probe), the flip handler below reads
      // the service token, copies it into the ApiClient and sets `_wasConnected`,
      // so the home gate swaps the connect screen for a DashboardScreen pointed
      // at a backend the user never signed into. Every request 401s, and the
      // unauthorized recovery bounces back to connect with no login form for
      // that backend — a loop the user cannot escape. Drop the orphaned token
      // here so a token-less probe can never turn it into a session: when there
      // is no live ApiClient session, the token is by definition an orphan.
      //
      // With a live ApiClient session (a rejected Settings → Reconnect), the
      // orphan is the *candidate* backend's freshly minted token, not this
      // session's still-valid one. tryConnect commits that token before the
      // failing /users/me check and never rolls it back, and
      // [_restoreUrlAfterFailedAttempt] above repairs only the URL. Leaving the
      // candidate token in the service desynchronises it from the ApiClient's
      // authoritative live token: the health monitor (restarted when Settings
      // pops, and reading the service token) then probes the live backend with
      // the rejected backend's token. A 401 there runs unauthorized recovery
      // against a session the user never rejected — or, when no stored
      // credentials exist to recover with, drops a perfectly healthy session
      // and pops the user to the connect screen with no login form for the
      // backend they were on. Restore the authoritative live token instead, so
      // monitoring keeps using the token the live ApiClient actually sends.
      // A probe that failed before /token answered leaves the service token
      // unchanged, making this a no-op in that case.
      if (_apiClient.token != null) {
        _backendService.setToken(_apiClient.token);
      } else {
        _backendService.setToken(null);
      }
      return;
    }
    final connected = _backendService.isConnected;

    // Only a genuine connection flip may push a new session's URL/token into
    // the ApiClient from this listener. Every other route into `connected`
    // already performs its own authoritative hand-off: the onboarding login
    // and startup restore arrive as a flip (and `_init`'s `if (ok)` branch sets
    // the same values), a Settings → Reconnect uses the pushed ConnectContent's
    // own `onConnected` (connection_tab.dart) which sets the base URL/token and
    // saves the URL, and a background `_tryRecover` sets the ApiClient token
    // itself before it notifies.
    //
    // Doing it on a *no-flip* notification is unsafe:
    // `BackendConnectionService.tryConnect` mutates shared state, and its
    // source future is deliberately left un-cancelled when the host bounds it
    // with `.timeout`. A saved-session restore whose `/token` POST stalls and
    // then answers minutes later can complete long after the user abandoned it
    // and connected to a different backend. That late `connected` still writes
    // the stale attempt's token into the service, and repointing the ApiClient
    // from it here would silently move the live dashboard onto the rejected
    // backend, where every request 401s with no login form to correct it. Let
    // only real flips through so the ApiClient stays on the session the user
    // actually chose. The fingerprint check below is intentionally outside
    // this guard: an in-place token change still invalidates the cache so the
    // data screens refetch from the current session.
    final isFlip = connected != _wasConnected;

    // A `connected` notification that arrives while the host is in
    // manual-connect mode did NOT come from the connect screen's explicit
    // hand-off (`onConnected` clears this flag before it opens the gate). The
    // main case is a startup restore whose `POST /token` has no timeout of its
    // own: `_init` bounds the restore with `.timeout(_authTimeout)`, but that
    // does not cancel the source future, so a backend that answers the root
    // probe and then stalls on the credential exchange resolves *after*
    // `_init` timed out. If the user used "Connect manually instead" (or an
    // explicit Disconnect) in the meantime, that late success flips the
    // service to `connected` with a fresh token and reaches this listener.
    // Treating it as a genuine flip would set `_wasConnected` and hand the app
    // to a DashboardScreen for the very backend the user explicitly rejected,
    // with no login form to correct it — undoing the escape. Ignore the
    // notification here; a *legitimate* manual connection always finishes its
    // bounded `tryConnect` and calls `onConnected`, which opens the gate and
    // syncs the ApiClient itself (see `_onConnected`).
    if (connected && _skipAutoReconnect) return;

    // A session can change without `isConnected` ever flipping: a successful
    // Settings → Reconnect goes connected → connecting → connected (the
    // `connecting` emit is ignored above), and an unauthorized recovery swaps
    // the token in place. Either way a brand-new authenticated session replaces
    // the old one, so every DataCache entry still describes the previous
    // session. The value-flip check below cannot see that and would leave the
    // new session rendering another backend's agents/stats/settings until their
    // TTLs lapse — with no way to tell they are stale. Drop the cache whenever
    // the session identity changes, independent of the connection flip. The
    // flip path below still covers disconnects, where there is no new token to
    // compare against.
    if (connected) {
      final url = _backendService.currentUrl;
      final token = _backendService.token;
      // Push the service's URL/token into the ApiClient and (re)start health
      // checks only on a real flip. This still closes the two gaps the old
      // unconditional sync handled: a late restore that becomes the *first*
      // authenticated session is a flip (false → true), so the gate sees its
      // token and monitoring starts, and a health-monitor restore after a drop
      // is likewise a flip. A background recovery or a Settings → Reconnect
      // keeps `connected` true across the change and is handed off by its own
      // code path (see the comment above), so neither needs — nor must — be
      // re-pointed here.
      if (isFlip) {
        if (url != null) _apiClient.setBaseUrl(url);
        if (token != null) _backendService.installConnectedSession(_apiClient);
        _backendService.startMonitoring();
      }

      // Invalidate on any session identity change, flip or not. A token swapped
      // in place by an unauthorized recovery changes the fingerprint with no
      // flip, and the mounted data screens must drop their snapshots so they
      // refetch with the new token. Keep this outside the `isFlip` guard: a
      // late stale attempt changes the service token too, and the resulting
      // refetch simply reloads the *current* session's data from the
      // still-correct ApiClient — a harmless extra fetch rather than a hijack.
      final fingerprint = '$url|$token';
      if (fingerprint != _sessionFingerprint) {
        _sessionFingerprint = fingerprint;
        DataCache.instance.invalidateAll();
      }
    }

    if (!isFlip) return;
    _wasConnected = connected;
    if (!connected) {
      // Only the explicit Disconnect action (via _onDisconnect -> disconnect())
      // clears the token. Every other path into `disconnected` — the health
      // monitor's `_setDisconnected`, a failed unauthorized recovery, a backend
      // error — leaves both the service token and the ApiClient token holding
      // the *previous* session's JWT. That turns the next reconnect into a
      // dead-end: a credential-less probe (Retry Auto-Detect, a URL-only QR
      // scan, or the no-credentials saved-URL restore) reaches the backend root
      // with no username/password, so `tryConnect` returns `connected` while
      // leaving that stale token in place. This listener then flips
      // `_wasConnected` back to true and the home gate sees a non-null
      // `_apiClient.token`, swapping the connect screen for a DashboardScreen
      // whose every request 401s. The resulting onUnauthorized recovery either
      // fails and disconnects again (bouncing the user back to connect) or
      // succeeds only if credentials happen to be present — so a user who
      // switched backends by QR/auto-detect is trapped in that loop with no
      // login form to correct it. Drop the token on a genuine disconnect so a
      // new session cannot be entered without authenticating first; a normal
      // reconnect with saved credentials re-obtains a fresh token from
      // `tryConnect` and still goes straight to the dashboard. `failed` is
      // deliberately ignored above, so a rejected Settings -> Reconnect keeps
      // its original token and that dashboard stays usable.
      _backendService.setToken(null);
      _apiClient.setToken(null);
    }
    // DataCache is a process-wide singleton keyed only by names like
    // `dashboard:runtimes` / `stats:*` — it has no notion of which backend or
    // session produced an entry. Drop everything on a genuine connection change
    // (disconnect or a health-monitor drop/restore) so the freshly built
    // dashboard/stats fetch from the current session instead of rendering the
    // previous one's snapshots until their TTLs lapse. The normal
    // restore/connect paths immediately re-prime it via `_prefetchDashboard`,
    // so this costs at most one extra fetch on a drop.
    DataCache.instance.invalidateAll();
    if (!mounted) return;
    // The connect/dashboard gate lives in `home`, but routes pushed on top of
    // it (Settings, Stats) survive a change to `home`. When the connection is
    // genuinely lost or restored, pop back to the root so the user is never
    // stranded on a screen that belongs to the previous connection state.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    });
  }

  /// Repoint the backend service back to the URL the current authenticated
  /// session actually uses after a rejected (re)connect attempt.
  ///
  /// `tryConnect` overwrites `currentUrl` with the candidate URL before it
  /// probes or authenticates, and on every failure path leaves it there. The
  /// service and this host are intentionally kept alive on `failed` so a
  /// rejected Settings → Reconnect does not yank the user out of the form with
  /// the login error still unread. That combination is unsafe for the live
  /// session, though: the ApiClient still targets the original backend (its
  /// base URL is only swapped on a successful hand-off), so the service's
  /// `currentUrl` no longer agrees with the token it holds. The health monitor
  /// and any unauthorized recovery read the service's URL, so once the user
  /// leaves Settings and monitoring restarts they operate against the rejected
  /// backend — a 401 can destroy a healthy session, or a backend sharing the
  /// default credentials can silently switch apps mid-session with no login
  /// form shown for the new backend.
  ///
  /// The failed attempt never persisted its URL (only the success hand-off
  /// calls saveUrl), so the saved URL still holds the genuine session's value.
  /// Re-saving the ApiClient's authoritative base URL is therefore a no-op for
  /// the stored preference and restores the in-memory `currentUrl` as well.
  /// Guard on a live, authenticated session so an onboarding failed probe (no
  /// token) or an explicit Disconnect is left untouched.
  void _restoreUrlAfterFailedAttempt() {
    if (!_wasConnected || _apiClient.token == null) return;
    final current = _backendService.currentUrl;
    final liveUrl = _apiClient.baseUrl;
    if (current == null || current == liveUrl) return;
    // Fire-and-forget like the other best-effort persistence writes: a prefs
    // error must not turn a login rejection into an unhandled exception. saveUrl
    // restores both the saved and in-memory URL once its prefs writes settle,
    // which is well before the user can navigate back into Settings and restart
    // monitoring.
    _backendService.saveUrl(liveUrl).catchError((_) {});
  }

  Future<void> _init() async {
    // A retry clears the previous attempt's explanation; a successful restore
    // returns below before any message is recorded.
    _restoreError = null;
    // Loading the saved URL, reading credentials from secure storage and the
    // restore connection attempt can all fail (platform-channel / secure
    // storage errors are not rare). Previously an exception here aborted the
    // future before `_ready` was ever set, leaving the app stranded on the
    // startup spinner forever with no way to retry. Surface the failure and
    // always leave init so the error state (or the connect screen) can render.
    try {
      await _backendService.loadSavedUrl().timeout(_storageTimeout);
      if (_backendService.savedUrl != null) {
        _apiClient.setBaseUrl(_backendService.savedUrl!);

        final creds =
            await _backendService.loadCredentials().timeout(_storageTimeout);
        if (creds.$1 != null && creds.$2 != null) {
          final ok = await _backendService
              .tryConnect(
                _backendService.savedUrl!,
                username: creds.$1,
                password: creds.$2,
              )
              .timeout(_authTimeout, onTimeout: () => false);
          if (ok) {
            _backendService.installConnectedSession(_apiClient);
            _backendService.startMonitoring();
            _prefetchDashboard();
            return;
          }
          // A reachable backend that rejected the stored password (or a
          // stalled credential exchange) used to fall through silently. Keep
          // the reason so the connect screen can explain why setup reopened.
          // The connect screen this feeds is the manual-entry form, which has
          // host/port fields but NO username/password fields — sign-in lives on
          // the "Backend Found" card, reached through "Test Connection". Telling
          // the user only to "sign in again" named a control that is not on the
          // screen they are looking at, so the recovery step was not discoverable
          // and the error read as a dead-end. "Test Connection" used to sign in
          // directly, so this banner originally pointed at it as the single
          // recovery tap; it is now a reachability-only check that just opens the
          // "Backend Found" card, where the user must still tap Login. Name both
          // steps so the guidance does not stop one tap short of the real
          // sign-in affordance. Reuses the existing error banner — no new widget.
          _restoreError =
              tr('Could not sign in with the saved credentials. Check the address, then tap Test Connection, then tap Login to sign in again.');
        } else {
          final ok = await _backendService
              .tryConnect(_backendService.savedUrl!)
              .timeout(_authTimeout, onTimeout: () => false);
          if (ok) {
            _backendService.startMonitoring();
          } else {
            _restoreError =
                tr('Could not reach the saved backend. Check the address or scan a passkey.');
          }
        }
        if (_restoreError != null) {
          // The restore was already attempted once, with its own 15s bound.
          // Suppress the connect screen's automatic re-probe of the same URL
          // so it does not silently repeat that failure. The saved address
          // stays pre-filled, so reconnecting is still one deliberate tap.
          _skipAutoReconnect = true;
        }
      }
    } catch (e) {
      if (!mounted) return;
      _initError = e.toString();
    } finally {
      // Release the startup-action guard on every outcome — success, a caught
      // error, or a dispose mid-restore — so a later Retry from the error
      // screen is never blocked by a stale flag. Runs before the setState
      // below so the flag is clear by the time the buttons can be tapped.
      _isStartupActionActive = false;
      if (mounted) {
        setState(() => _ready = true);
      }
    }
  }

  void _retryInit() {
    // Ignore a same-frame second tap (see [_isStartupActionActive]). The
    // first tap takes the guard and starts `_init`, whose `finally` releases
    // it; until then this is a no-op, so only one restore ever runs.
    if (_isStartupActionActive) return;
    _isStartupActionActive = true;
    setState(() {
      _ready = false;
      _initError = null;
    });
    _init();
  }

  void _connectManually() {
    // A startup failure (secure storage / SharedPreferences / a stalled
    // restore) can be deterministic, so "Retry" can loop forever. Let the user
    // bypass the restore entirely and reach the connect screen: it has its own
    // auto-detect / manual URL / passkey paths and already tolerates the same
    // storage failures. Keep `_ready` true and drop the error so `build`
    // falls through to the connect/dashboard gate (after abandoning the failed
    // session — see below). Crucially, also suppress the
    // connect screen's automatic probe of the saved URL: that is the very
    // restore being escaped, and re-running it here drops the user straight
    // back into the same failure (or 15s stall) with no manual-entry form. The
    // saved URL stays pre-filled, so connecting is still one deliberate tap.
    if (!mounted) return;
    // A failed restore is not necessarily a *pre-connection* failure.
    // `tryConnect` flips the service to `connected` and stores a fresh token
    // before its final `notifyListeners()`, and that notification runs outside
    // the service's own try/catch. A listener throwing there propagates into
    // `_init`'s catch, which shows this banner even though the service — and
    // this host's `_wasConnected`/`_apiClient.token` (set by
    // `_onConnectionChanged`) — already describe a live session. Merely
    // clearing `_initError` would then make `build` open the dashboard the user
    // is explicitly escaping, with the connect screen never shown: a dead-end
    // with no manual-entry form to correct it. Roll that partial session back
    // through the same path as an explicit Disconnect (token, base URL, health
    // monitor, home gate and cache) before falling through to the connect
    // screen. `disconnect()` keeps the saved URL, so the form stays pre-filled
    // and connecting is still one deliberate tap.
    // A same-frame second tap (see [_isStartupActionActive]) would call
    // `_onDisconnect` again while the first is still tearing the failed
    // session down: duplicate fire-and-forget credential deletions and
    // connection notifications for a single tap. The old code released the
    // guard synchronously right after `setState`, but `setState` only
    // *schedules* the rebuild that removes these buttons — until the next
    // frame the already-built `onPressed` closure still reaches this handler,
    // so the guard covered none of the window it was added for. Hold it until
    // that frame has rebuilt the error screen away instead.
    if (_isStartupActionActive) return;
    _isStartupActionActive = true;
    _onDisconnect();
    setState(() {
      _initError = null;
      _skipAutoReconnect = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The error screen's buttons are gone by now, so no later tap can reach
      // this handler. Unconditional on purpose: this plain field is safe to
      // write even if a connection change disposed the app in the meantime.
      _isStartupActionActive = false;
    });
  }

  Future<void> _prefetchDashboard() async {
    // This is an *authenticated* prefetch: DataPreloader issues /agents/runtime
    // and the settings GETs through this ApiClient, which sends the bearer token
    // and treats a 401 as unauthorized. A backend-service connection is not the
    // same as an authenticated session — `tryConnect` also reports `connected`
    // for a credential-less reachability probe (no username/password), leaving
    // the service with a URL and BackendInfo but no token. If such a token-less
    // connection reaches here, the prefetch's first 401 runs
    // BackendConnectionService's onUnauthorized → _tryRecover, which (with no
    // stored credentials) flips the service to `disconnected`. main.dart then
    // treats that as a genuine connection loss: it clears the session, pops any
    // pushed routes and swaps the home back to the connect screen — yanking the
    // user out of a live connection because of an optional, fire-and-forget
    // optimization, with the reachability-only session they were in now gone.
    // The home gate already requires a token before showing the dashboard, so
    // there is nothing to prefetch until one exists. Skip in that case; the
    // data screens fetch their own data (with their own error states) once a
    // real authenticated session is established. No new widget is involved.
    if (_backendService.token == null) return;
    // This prefetch is fire-and-forget, so it can still be in flight when the
    // session changes underneath it: an explicit Disconnect/Reconnect, or an
    // in-place token swap from an unauthorized recovery. _onConnectionChanged
    // invalidates the cache at that moment, but when these writes finally land
    // they repopulate the process-wide DataCache with the *previous* session's
    // agents/settings (the cache is keyed only by names like
    // `dashboard:runtimes`, with no notion of which backend produced them).
    // The freshly connected dashboard then takes its cached fast-path and
    // renders another backend's data with no way to tell it is stale. Remember
    // the session that started this prefetch and, if it is no longer current
    // (or we are already disconnected) when the writes finish, drop them so the
    // current session fetches its own data instead of inheriting stale entries.
    final fingerprint =
        '${_backendService.currentUrl}|${_backendService.token}';
    // This runs fire-and-forget from both `_init` and `_onConnected`, so there
    // is no caller awaiting it to catch a thrown error. DataPreloader already
    // swallows its own request failures, but the cache writes and the
    // invalidation below can still throw (platform/cache error, or any future
    // change to the preloader). Without a guard here that error escapes as an
    // unhandled async exception — a red overlay on top of a fully booted,
    // working app — for an optimisation the user never asked for. Preloading is
    // best-effort: a missing/stale cache simply makes the next screen do a real
    // fetch (which has its own error state), so swallow any failure and never
    // let it break the connect → dashboard hand-off it is meant to speed up.
    try {
      final preloader = DataPreloader(_apiClient);
      await preloader.preloadDashboardData();
      await preloader.preloadSettingsData();
      if (_sessionFingerprint != fingerprint || !_backendService.isConnected) {
        DataCache.instance.invalidateAll();
      }
    } catch (_) {
      // No user-facing error: the screens fetch their own data on failure.
    }
  }

  void _onConnected() {
    final url = _backendService.currentUrl;
    if (url == null) return;

    _apiClient.setBaseUrl(url);
    final token = _backendService.token;
    if (token != null) {
      _backendService.installConnectedSession(_apiClient);
    }
    _backendService.startMonitoring();
    _prefetchDashboard();
    // This is the explicit hand-off from the connect screen. `_onConnectionChanged`
    // deliberately ignores `connected` notifications while `_skipAutoReconnect`
    // is set (so a late, abandoned restore cannot reopen the dashboard), so a
    // genuine manual connection must open the gate here instead. Opening it in
    // this callback — where we already have the authoritative URL/token, before
    // clearing the flag — keeps the two paths consistent and means a stale
    // restore can never flip `_wasConnected` on its own in manual mode.
    _wasConnected = true;
    _sessionFingerprint = '$url|$token';
    _skipAutoReconnect = false;
    _restoreError = null;
    if (!mounted) return;
    setState(() {});
  }

  void _onDisconnect() {
    _backendService.disconnect();
    _apiClient.setToken(null);
    _apiClient.setBaseUrl('http://localhost:4464');
    // `disconnect` keeps the saved URL (used to pre-fill the connect form) and
    // clears credentials without awaiting. Remember why we are showing the
    // connect screen so it does not auto-probe that saved URL and immediately
    // reconnect — often with credentials the async delete has not removed yet.
    _skipAutoReconnect = true;
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    ExperimentalMode.instance.removeListener(_onLookChanged);
    OrbitChoices.instance.removeListener(_onLookChanged);
    AppLookChoice.instance.removeListener(_onLookChanged);
    AppLanguageChoice.instance.removeListener(_onLanguageChanged);
    WidgetsBinding.instance.removeObserver(this);
    _backendService.removeListener(_onConnectionChanged);
    _backendService.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look1999 =
        ExperimentalMode.instance.value &&
        OrbitChoices.instance.view == ExperimentalView.look1999;
    final look = AppLookChoice.instance.value;
    return MaterialApp(
      title: 'Cognithor',
      locale: AppLanguageChoice.instance.current.locale,
      supportedLocales: [
        for (final language in AppLanguage.values) language.locale,
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      // The 1999 look is one dark room in both system modes.
      theme: look1999 ? Theme1999.data : look.light,
      darkTheme: look1999 ? Theme1999.data : look.dark,
      themeMode: ThemeMode.system,
      builder: (context, child) =>
          FilmLayer1999(enabled: look1999, child: child!),
      home: !_ready
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _initError != null
              ? Scaffold(
                  body: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // `_initError` is a raw platform/storage/network
                          // exception string (`TimeoutException after ...`,
                          // `MissingPluginException(...)`, a socket error).
                          // Rendering it verbatim here reads like a crash and
                          // points at implementation detail instead of the two
                          // real escapes on this screen (Retry / Connect
                          // manually). Translate it with the same helper the
                          // dashboard and stats error states use, so a stalled
                          // or wedged startup restore stays actionable and
                          // consistent with the rest of the app.
                          ErrorWithRetry(
                            icon: Icons.cloud_off,
                            message:
                                tr('Could not initialize: {0}', [friendlyFetchError(_initError!)]),
                            retryLabel: tr('Retry'),
                            onRetry: _retryInit,
                          ),
                          const SizedBox(height: 12),
                          TextButton.icon(
                            onPressed: _connectManually,
                            icon: const Icon(Icons.wifi_find),
                            label: Text(tr('Connect manually instead')),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : ListenableBuilder(
              // React to connection state instead of relying on one-off
              // setState calls: the health monitor can drop (or restore) the
              // connection on its own, and without listening the app would be
              // stranded on the dashboard with no way back to reconnect.
              listenable: _backendService,
              // A reachable backend is not enough to show the dashboard: the
              // health probes used by onboarding (and the no-credentials
              // restore path) flip `isConnected` before a token exists. Routing
              // on connection alone strands the user on a dashboard whose API
              // calls all fail with 401, with no way back except Settings.
              // Require an authenticated session as well.
              //
              // Gate on `_wasConnected` (the last genuine connected/disconnected
              // flip tracked by `_onConnectionChanged`), not the raw
              // `isConnected` getter. `tryConnect` emits `connecting` (and
              // `failed`) around every attempt, during which `isConnected` is
              // false even though the session is still live. `_onConnectionChanged`
              // deliberately ignores those transient states so a Settings →
              // Reconnect attempt does not pop that route — but this builder
              // listens to the same notifier, so reading the raw getter here
              // swapped the app's home to a fresh SetupDialog(ConnectContent)
              // with `autoReconnect: true`. That spawned an unsolicited second
              // probe against the saved URL that raced the user's explicit
              // reconnect: whichever finished last won currentUrl/token, so a
              // backend switch could silently land back on the old backend and
              // fresh credentials could be clobbered by stale saved ones.
              // `_wasConnected` only changes on real flips, so the current home
              // stays put for the duration of an attempt. Startup restore still
              // opens the gate (its `connected` emit sets `_wasConnected`), and
              // the no-token restore path still stays on connect via the token
              // check.
              builder: (context, _) =>
                  _wasConnected && _apiClient.token != null
                  ? DashboardScreen(
                      apiClient: _apiClient,
                      backendService: _backendService,
                      onDisconnect: _onDisconnect,
                    )
                  : _OnboardingBackdrop(
                      child: ConnectContent(
                        backendService: _backendService,
                        onConnected: _onConnected,
                        // An abandoned-but-successful login rolls the service
                        // back through this same guarded disconnect so the
                        // rebuilt connect screen does not auto-probe the
                        // just-rejected saved session (see _login's abandoned
                        // branch). _skipAutoReconnect is cleared only by a
                        // later successful onConnected.
                        onRollback: _onDisconnect,
                        apiClient: _apiClient,
                        initialUrl: _backendService.savedUrl,
                        autoReconnect: !_skipAutoReconnect,
                        // A cleanly failed startup restore is explained in the
                        // connect screen's existing error banner instead of
                        // silently re-probing the saved URL (UX-REVIEW #279).
                        restoreMessage: _restoreError,
                      ),
                    ),
            ),
    );
  }
}

/// The soft primary/tertiary wash shared by the startup splash and the
/// onboarding gate, so the first frame after the engine boots belongs to the
/// same branded surface as the connect card.
BoxDecoration _brandedWash(ColorScheme scheme) {
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        scheme.primaryContainer.withValues(alpha: 0.55),
        scheme.surface,
        scheme.tertiaryContainer.withValues(alpha: 0.35),
      ],
      stops: const [0.0, 0.55, 1.0],
    ),
  );
}

/// Full-screen welcome surface for the unauthenticated gate.
///
/// The previous gate was a `SetupDialog` — a `Colors.black54` scrim with
/// nothing behind it — so the first thing a new user saw was a flat grey
/// screen with a card floating in a void. Render a branded backdrop instead
/// (a soft primary/tertiary wash over the theme surface) with the same
/// 440px card, so onboarding reads as an intentional welcome page in both
/// light and dark themes. Behaviour is unchanged: back is still blocked.
class _OnboardingBackdrop extends StatelessWidget {
  final Widget child;

  const _OnboardingBackdrop({required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: scheme.surface,
        body: DecoratedBox(
          decoration: _brandedWash(scheme),
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Card(
                  margin: const EdgeInsets.all(24),
                  elevation: 12,
                  shadowColor: scheme.shadow.withValues(alpha: 0.20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 36,
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
