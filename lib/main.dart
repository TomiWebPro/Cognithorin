import 'package:flutter/material.dart';
import 'services/api_service/api_client.dart';
import 'services/backend_service.dart';
import 'services/cache_service.dart';
import 'services/data_preloader.dart';
import 'onboarding_screens/connect_screen.dart';
import 'reuseable_widgets/error_with_retry.dart';
import 'dashboard/dashboard_screen.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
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

  @override
  void initState() {
    super.initState();
    _backendService.setApiClient(_apiClient);
    _backendService.addListener(_onConnectionChanged);
    _backendService.onReconnected = () {
      if (mounted) setState(() {});
    };
    _init();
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
    if (_backendService.status == ConnectionStatus.connecting ||
        _backendService.status == ConnectionStatus.failed) {
      return;
    }
    final connected = _backendService.isConnected;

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
      final fingerprint =
          '${_backendService.currentUrl}|${_backendService.token}';
      if (fingerprint != _sessionFingerprint) {
        _sessionFingerprint = fingerprint;
        DataCache.instance.invalidateAll();
      }
    }

    if (connected == _wasConnected) return;
    _wasConnected = connected;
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

  Future<void> _init() async {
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
            _apiClient.setToken(_backendService.token);
            _backendService.startMonitoring();
            _prefetchDashboard();
            return;
          }
        } else {
          final ok = await _backendService
              .tryConnect(_backendService.savedUrl!)
              .timeout(_authTimeout, onTimeout: () => false);
          if (ok) {
            _backendService.startMonitoring();
          }
        }
      }
    } catch (e) {
      if (!mounted) return;
      _initError = e.toString();
    } finally {
      if (mounted) {
        setState(() => _ready = true);
      }
    }
  }

  void _retryInit() {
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
    // storage failures. Keep `_ready` true and just drop the error so `build`
    // falls through to the connect/dashboard gate. Crucially, also suppress the
    // connect screen's automatic probe of the saved URL: that is the very
    // restore being escaped, and re-running it here drops the user straight
    // back into the same failure (or 15s stall) with no manual-entry form. The
    // saved URL stays pre-filled, so connecting is still one deliberate tap.
    if (!mounted) return;
    setState(() {
      _initError = null;
      _skipAutoReconnect = true;
    });
  }

  Future<void> _prefetchDashboard() async {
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
    final preloader = DataPreloader(_apiClient);
    await preloader.preloadDashboardData();
    await preloader.preloadSettingsData();
    if (_sessionFingerprint != fingerprint || !_backendService.isConnected) {
      DataCache.instance.invalidateAll();
    }
  }

  void _onConnected() {
    final url = _backendService.currentUrl;
    if (url == null) return;

    _apiClient.setBaseUrl(url);
    final token = _backendService.token;
    if (token != null) {
      _apiClient.setToken(token);
    }
    _backendService.startMonitoring();
    _prefetchDashboard();
    _skipAutoReconnect = false;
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
    _backendService.removeListener(_onConnectionChanged);
    _backendService.disconnect();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Resolve the schemes first so the card tokens below can refer to the same
    // palette the MaterialApp uses. M3 paints cards in surfaceContainerLow,
    // which is *darker* than the page's surface: at 1.05:1 fill and a 1.18:1
    // 8 %-purple edge, every card read as inset instead of raised (VUX63 §3).
    // Give cards the lightest surface container and outlineVariant as a real
    // edge, so a card is delineated from the page rather than shaded into it.
    final lightScheme = ColorScheme.fromSeed(
      seedColor: Colors.deepPurple,
      brightness: Brightness.light,
    );
    final darkScheme = ColorScheme.fromSeed(
      seedColor: Colors.deepPurple,
      brightness: Brightness.dark,
    );
    return MaterialApp(
      title: 'Cognithor',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: lightScheme,
        useMaterial3: true,
        cardTheme: CardThemeData(
          elevation: 0,
          color: lightScheme.surfaceContainerLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: lightScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          elevation: 0,
          scrolledUnderElevation: 1,
          // A scrolling list is clipped exactly at the bar's bottom edge, so on
          // the world screen a card's rounded top was sheared flat under the bar
          // with no seam (VUX15-05): it read as a rendering glitch, not as
          // "there is more content above". A one-pixel bottom edge makes the
          // boundary deliberate and keeps scrolled-under content legible.
          shape: Border(
            bottom: BorderSide(color: Color(0x1F673AB7), width: 1),
          ),
        ),
        textTheme: const TextTheme(
          titleLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.3),
          titleMedium: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
          titleSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.1),
          bodyLarge: TextStyle(letterSpacing: 0),
          bodyMedium: TextStyle(letterSpacing: 0),
          labelSmall: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.3),
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: darkScheme,
        useMaterial3: true,
        cardTheme: CardThemeData(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: Colors.deepPurple.withValues(alpha: 0.15),
            ),
          ),
          clipBehavior: Clip.antiAlias,
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          elevation: 0,
          scrolledUnderElevation: 1,
          shape: Border(
            bottom: BorderSide(color: Color(0x33B39DDB), width: 1),
          ),
        ),
        textTheme: const TextTheme(
          titleLarge: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.3),
          titleMedium: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.2),
          titleSmall: TextStyle(fontWeight: FontWeight.w600, letterSpacing: -0.1),
          bodyLarge: TextStyle(letterSpacing: 0),
          bodyMedium: TextStyle(letterSpacing: 0),
          labelSmall: TextStyle(fontWeight: FontWeight.w500, letterSpacing: 0.3),
        ),
      ),
      themeMode: ThemeMode.system,
      home: !_ready
          ? const _StartupSplash()
          : _initError != null
              ? Scaffold(
                  body: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ErrorWithRetry(
                            icon: Icons.cloud_off,
                            message: 'Could not initialize: $_initError',
                            retryLabel: 'Retry',
                            onRetry: _retryInit,
                          ),
                          const SizedBox(height: 12),
                          TextButton.icon(
                            onPressed: _connectManually,
                            icon: const Icon(Icons.wifi_find),
                            label: const Text('Connect manually instead'),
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
                        apiClient: _apiClient,
                        initialUrl: _backendService.savedUrl,
                        autoReconnect: !_skipAutoReconnect,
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

/// Branded startup surface while the saved session is restored.
///
/// The first `_ready == false` frame used to be a bare white `Scaffold` with a
/// lone `CircularProgressIndicator` — on a real reload that is a white viewport
/// with a single ~4 px dot in the middle (findings-visual #7), which reads as a
/// stalled or broken page for as long as the restore probe runs. Mirror the
/// connect card's icon, name and wash so the startup is recognisably
/// Cognithor, and say what is happening instead of showing an anonymous dot.
class _StartupSplash extends StatelessWidget {
  const _StartupSplash();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: DecoratedBox(
        decoration: _brandedWash(scheme),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.psychology, size: 48, color: scheme.primary),
              const SizedBox(height: 12),
              Text(
                'Cognithor',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 4),
              Text(
                'Restoring your session…',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 24),
              const SizedBox(
                width: 120,
                child: LinearProgressIndicator(),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
