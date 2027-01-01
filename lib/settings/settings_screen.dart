import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/l10n.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/provider_service.dart';
import '../services/api_service/agent_service.dart';
import '../services/api_service/runtime_service.dart';
import '../services/api_service/stats_service.dart';
import '../services/api_service/settings_service.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/models.dart';
import '../services/backend_service.dart';
import '../services/cache_service.dart';
import '../reuseable_widgets/app_icon.dart';
import '../reuseable_widgets/app_snack_bar.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/settings_checkbox.dart';
import '../reuseable_widgets/shimmer_widget.dart';
import '../reuseable_widgets/state_announcer.dart';
import '../reuseable_widgets/status_indicator.dart';
import '../theme/theme.dart';
import 'provider_form_screen.dart';
import 'model_management_screen.dart';
import 'model_test_provider_service.dart';
import 'fleet_stats_dialog.dart';
import 'agent_section_nav.dart';
import 'tabs/connection_tab.dart';
import 'tabs/providers_tab.dart';
import 'tabs/models_tab.dart';
import 'tabs/agents_tab.dart';
import 'tabs/apps_tab.dart';
import 'tabs/notes_tab.dart';
import 'tabs/diary_tab.dart';
import 'tabs/alarms_tab.dart';
import 'tabs/time_tab.dart';
import 'tabs/security_tab.dart';

/// Width below which the Settings shell stops reserving a fixed 200px sidebar
/// and moves the same destinations into a modal drawer. 600dp is Material's
/// compact breakpoint: on phones the active tab gets the whole viewport, while
/// tablets/desktops keep the permanent, labelled sidebar.
const double _compactNavBreakpoint = 600;

/// The shell's destinations, shared by the wide sidebar and the compact drawer
/// so adding or reordering a tab can never make the two navigations drift.
const _settingsTabs = <_TabItem>[
  _TabItem(icon: Icons.info_outline, label: 'Connection'),
  _TabItem(icon: Icons.cloud, label: 'Providers'),
  _TabItem(icon: Icons.smart_toy, label: 'Models'),
  _TabItem(icon: Icons.person, label: 'Agents'),
  _TabItem(icon: Icons.apps, label: 'Apps'),
  _TabItem(icon: Icons.note, label: 'Notes'),
  _TabItem(icon: Icons.book, label: 'Diary'),
  _TabItem(icon: Icons.alarm, label: 'Alarms'),
  _TabItem(icon: Icons.schedule, label: 'Time'),
  _TabItem(icon: Icons.lock, label: 'Security'),
];

class SettingsScreen extends StatefulWidget {
  /// Index of the Agents destination in [_settingsTabs]. Exposed so a caller
  /// that opens Settings to create/manage an agent can deep-link straight there
  /// instead of leaving the user to discover the tab (UX-REVIEW #519). Keep it
  /// in sync with the order of [_settingsTabs] above.
  static const int agentsTabIndex = 3;

  final ApiClient apiClient;
  final BackendConnectionService backendService;
  final VoidCallback onDisconnect;

  /// Destination selected when the shell first opens; clamped to the valid tab
  /// range in [initState]. Defaults to Connection (index 0), so every existing
  /// entry point is unchanged. The dashboard's "No agents configured" call to
  /// action passes [agentsTabIndex] so its instruction matches where it lands.
  final int initialTabIndex;

  const SettingsScreen({
    super.key,
    required this.apiClient,
    required this.backendService,
    required this.onDisconnect,
    this.initialTabIndex = 0,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late final ProviderService _providerService;
  late final AgentService _agentService;
  late final RuntimeService _runtimeService;
  late final StatsService _statsService;
  late final SettingsService _settingsService;
  late final AppService _appService;
  late final TabController _tabController;

  /// Drives the permanently-mounted wide sidebar. On a short viewport the ten
  /// destinations can exceed the available height, so it needs its own scroll
  /// controller (and a discoverable scrollbar) to reach the lower items (UX-REVIEW #524).
  final ScrollController _sidebarScrollController = ScrollController();

  /// Stable identities for the sidebar destinations, so a tab change driven by
  /// a TabBarView swipe can scroll the newly selected item back into view.
  final List<GlobalKey> _sidebarItemKeys = List<GlobalKey>.generate(
    _settingsTabs.length,
    (_) => GlobalKey(),
  );
  final DataCache _cache = DataCache.instance;

  /// Tab bodies are expensive: several start authenticated loads in initState.
  /// Keep a placeholder until the user first selects a destination, then retain
  /// that mounted body so switching tabs does not discard its local state.
  /// Seeded in [initState] with the initial destination (which may not be 0 when
  /// opened through a deep link) so the lazy [TabBarView] builds the page the
  /// user actually lands on instead of a placeholder.
  final Set<int> _visitedTabs = <int>{};
  int _lastTabIndex = 0;

  final List<ProviderRecord> _providers = [];
  final List<AgentRecord> _agents = [];
  final List<AppRecord> _apps = [];
  bool _loading = true;
  // Below ~720 px the 200 px label rail leaves only ~150 px for the content
  // pane (VUX31-01): words break per-character and the Reconnect/Disconnect
  // buttons collapse to one letter per line. The rail auto-collapses to its
  // 56 px icon form on narrow screens; the toggle below persists the user's
  // explicit choice so re-entering Settings does not re-break the page.
  static const _railPrefKey = 'settings:sidebarExpanded';
  bool _sidebarExpanded = true;

  String? _error;

  /// Whether each core list has completed at least one successful load (from
  /// the backend or from a complete cache). Emptiness is a legitimate loaded
  /// result — a fresh setup has no providers, agents or apps yet — so it must
  /// NOT be used as a proxy for "not loaded yet". The old `isNotEmpty` gate in
  /// `_loadAll` did exactly that: every backend reconnect on an empty-but-loaded
  /// shell flashed the whole Settings shell back into `SettingsShimmer`,
  /// unmounting the active tab (and its scroll position, open dialogs and
  /// in-flight work) for a refresh that changed nothing visible (UX-REVIEW #430).
  /// Per-resource flags preserve the existing full-cache / partial-cache
  /// behaviour while treating "loaded as empty" as loaded.
  bool _providersLoaded = false;
  bool _agentsLoaded = false;
  bool _appsLoaded = false;
  bool get _allListsLoaded => _providersLoaded && _agentsLoaded && _appsLoaded;

  /// The full-screen retry view is shown only when a load failed and not one
  /// list has anything to show. Shared with [_loadAll]'s decision above so the
  /// two cannot drift apart.
  bool get _showingErrorView =>
      _error != null && _providers.isEmpty && _agents.isEmpty && _apps.isEmpty;

  /// Agent handed to a sibling tab when navigating from the Agents tab.
  String? _focusedAgentId;

  /// Bumped on every hand-off so re-selecting the same agent still re-focuses
  /// a tab whose dropdown the user changed in the meantime.
  int _focusToken = 0;

  /// Bumped whenever the Time tab successfully writes /time/config. The Alarms
  /// tab caches that config to validate agent-time alarms against the backend's
  /// clock; without this signal its hint, inline validator and ratio row would
  /// stay stale after a clock change made through the tab's own "Configure
  /// time" shortcut, rejecting genuinely future times (or accepting past ones).
  int _clockVersion = 0;

  /// Bumped when the Security tab successfully changes a backend setting it
  /// owns: the login password (mirrored into `frontend_password`, which drives
  /// the onboarding passkey/QR) as well as token expiry and DB encryption, all
  /// of which the Connection tab displays read-only from GET /settings.
  /// TabBarView keeps that tab alive, so without this signal it would keep
  /// showing stale values until a manual refresh or reconnect.
  int _settingsVersion = 0;

  @override
  void initState() {
    super.initState();
    // The per-model Test buttons on the Models tab and in Model Management
    // probe through this service. Use the body-based test route so models whose
    // names contain '/' (the backend's own seeded openrouter models all do) are
    // reachable — see ModelTestProviderService.
    _providerService = ModelTestProviderService(widget.apiClient);
    _agentService = AgentService(widget.apiClient);
    _runtimeService = RuntimeService(widget.apiClient);
    _statsService = StatsService(widget.apiClient);
    _settingsService = SettingsService(widget.apiClient);
    _appService = AppService(widget.apiClient);
    final initialTab = widget.initialTabIndex.clamp(
      0,
      _settingsTabs.length - 1,
    );
    _tabController = TabController(
      length: _settingsTabs.length,
      vsync: this,
      initialIndex: initialTab,
    );
    // Keep the lazy-tab bookkeeping in step with the controller's starting
    // page: construct that tab immediately, and treat the first notification as
    // a no-op so a deep-linked landing does not duplicate the setState below.
    _visitedTabs.add(initialTab);
    _lastTabIndex = initialTab;
    _tabController.addListener(_onTabChanged);
    _tryLoadFromCache();
    _loadAll();
    _loadRailPref();
    widget.backendService.addListener(_onBackendChanged);
  }

  void _tryLoadFromCache() {
    final cachedProviders = _cache.get<List<ProviderRecord>>(
      'settings:providers',
    );
    final cachedAgents = _cache.get<List<AgentRecord>>('settings:agents');
    final cachedApps = _cache.get<List<AppRecord>>('settings:apps');

    if (cachedProviders != null || cachedAgents != null || cachedApps != null) {
      setState(() {
        if (cachedProviders != null) {
          _providers.addAll(cachedProviders);
          _providersLoaded = true;
        }
        if (cachedAgents != null) {
          _agents.addAll(cachedAgents);
          _agentsLoaded = true;
        }
        if (cachedApps != null) {
          _apps.addAll(cachedApps);
          _appsLoaded = true;
        }
        _loading = false;
      });
    }
  }

  Future<void> _loadRailPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final expanded = prefs.getBool(_railPrefKey);
      if (expanded != null && mounted) {
        setState(() => _sidebarExpanded = expanded);
      }
    } catch (_) {}
  }

  void _onTabChanged() {
    final index = _tabController.index;
    // The controller notifies on every animation frame. Only a real page change
    // can introduce a new tab body or change the sidebar's selected destination.
    if (!mounted || index == _lastTabIndex) return;
    _lastTabIndex = index;
    setState(() => _visitedTabs.add(index));
    _revealSidebarSelection(index);
  }

  /// Bring the selected sidebar destination into view when the tab changes.
  ///
  /// The TabBarView is swipeable, so selection is not only driven by tapping a
  /// sidebar item: on a short viewport (a landscape phone, split screen, a small
  /// desktop window) swiping to Time/Security changed `_tabController.index` and
  /// recoloured a row that sat below the fold, leaving no visible indication of
  /// which tab was active and nothing hinting the sidebar scrolled. This is the
  /// single tab-change hook, so it covers both swipe- and tap-driven changes.
  /// The compact shell has no sidebar, so the key has no context and we bail out.
  void _revealSidebarSelection(int index) {
    if (!mounted || index < 0 || index >= _sidebarItemKeys.length) return;
    final itemContext = _sidebarItemKeys[index].currentContext;
    if (itemContext == null) return;
    final duration = AppMotion.reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    Scrollable.ensureVisible(
      itemContext,
      duration: duration,
      curve: Curves.easeOut,
      alignment: 0.5,
    );
  }

  /// The single tab-switch path for every Settings destination — the wide
  /// sidebar, the compact drawer, and all cross-tab shortcuts.
  ///
  /// `TabController.animateTo` always plays the ~300ms page slide, which
  /// motion-sensitive users have explicitly asked the OS to suppress. Reuse
  /// the shared [AppMotion] policy so those users get an instant index change
  /// (which Flutter documents as *not* animating) instead, while everyone else
  /// keeps the normal transition (UX-REVIEW #344/#352). Routing all call sites
  /// through here means the preference cannot be missed by a future shortcut.
  void _goToTab(int index) {
    if (!mounted) return;
    if (AppMotion.reduceMotion(context)) {
      _tabController.index = index;
    } else {
      _tabController.animateTo(index);
    }
  }

  @override
  void dispose() {
    widget.backendService.removeListener(_onBackendChanged);
    _tabController.dispose();
    _sidebarScrollController.dispose();
    super.dispose();
  }

  void _onBackendChanged() {
    if (widget.backendService.isConnected) {
      _loadAll();
    }
  }

  Future<void> _loadAll() async {
    // A reconnect once every list has loaded (including loaded-as-empty)
    // refreshes quietly in the background, so the active tab, its scroll
    // position and any open dialog stay mounted. A fresh or only partially
    // hydrated shell still takes the full, visible load; so does a failed load
    // retry (UX-REVIEW #430).
    if (!_loading && _allListsLoaded) {
      _refreshInBackground();
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await Future.wait([_loadProviders(), _loadAgents(), _loadApps()]);
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // UX-REVIEW #332: the full-screen retry view used to print the caught
        // exception verbatim (`TimeoutException after 0:00:30.000000: ...`,
        // `SocketException: Connection refused`, a Dart `TypeError`) straight
        // into ErrorWithRetry. Every other shell error surface already routes
        // through [_friendlyError] / AppErrorMessage.friendlyActionError, so
        // this one was the last to leak implementation detail that reads like
        // a crash and is announced badly by assistive technology. Use the same
        // helper here: recognised transport faults get short, actionable
        // wording, while a backend ApiException's own status/detail is kept
        // verbatim so a validation reason stays readable.
        _error = _friendlyError(e);
      });
      // A partial failure — one list failed while another still has rows — keeps
      // `_showingErrorView` false, so the full-screen retry view never appears
      // and the failed tab renders an empty list indistinguishable from a
      // genuinely empty one (UX-REVIEW #205). Keep the good tabs mounted (#430)
      // and surface one themed, spoken error with a Retry action instead,
      // mirroring the quiet reconnect-refresh path's #260 fix.
      if (!_showingErrorView) {
        AppSnackBar.show(
          context,
          message: tr('Could not load all settings — showing available data'),
          kind: AppFeedback.error,
          actionLabel: tr('Retry'),
          onAction: _loadAll,
        );
      }
    }
  }

  /// Quietly refetch all three lists after a reconnect so the active tab, its
  /// scroll position and any open dialog stay mounted (UX-REVIEW #430).
  ///
  /// This used to swallow every failure in `catch (_) {}`. A failed reconnect
  /// refresh therefore left stale providers/agents/apps on screen with no error,
  /// retry or announcement (#260) — the user could not tell the data was out of
  /// date. Keep the existing lists mounted (never set [_error] here, so an empty
  /// but legitimately loaded shell still stays mounted across reconnects) and
  /// surface one themed, spoken feedback message instead. Each loader reports
  /// `false` when it swallowed a failure because it still had rows to show;
  /// `Future.wait` only throws for the genuine empty-list case (which the
  /// initial-load/retry path needs to rethrow into `ErrorWithRetry`).
  Future<void> _refreshInBackground() async {
    var anyFailed = false;
    try {
      final results = await Future.wait<bool>([
        _loadProviders(),
        _loadAgents(),
        _loadApps(),
      ]);
      anyFailed = results.contains(false);
    } catch (_) {
      // An empty list's loader rethrows so the initial load can show its retry
      // view; on the quiet path that is simply a failed refresh.
      anyFailed = true;
    }
    if (anyFailed && mounted) {
      AppSnackBar.show(
        context,
        message: tr('Could not refresh settings — showing last known values'),
        kind: AppFeedback.error,
      );
    }
  }

  /// Returns whether the fetch succeeded. A failure with non-empty cached rows
  /// is reported as `false` rather than rethrown so [Future.wait] can surface it
  /// on the quiet refresh path; the empty case still rethrows for the visible
  /// initial-load/retry view.
  Future<bool> _loadProviders() async {
    try {
      final providers = await _providerService.getProviders();
      _cache.set('settings:providers', providers, group: 'providers');
      if (!mounted) return true;
      setState(() {
        _providers
          ..clear()
          ..addAll(providers);
        _providersLoaded = true;
      });
      return true;
    } catch (_) {
      if (_providers.isEmpty) rethrow;
      return false;
    }
  }

  Future<bool> _loadAgents() async {
    try {
      final agents = await _agentService.getAgents();
      _cache.set('settings:agents', agents, group: 'agents');
      if (!mounted) return true;
      setState(() {
        _agents
          ..clear()
          ..addAll(agents);
        _agentsLoaded = true;
      });
      _ensureFocusedAgentValid(agents);
      return true;
    } catch (_) {
      if (_agents.isEmpty) rethrow;
      return false;
    }
  }

  Future<bool> _loadApps() async {
    try {
      final apps = await _appService.getApps(all: true);
      _cache.set('settings:apps', apps, group: 'apps');
      if (!mounted) return true;
      setState(() {
        _apps
          ..clear()
          ..addAll(apps);
        _appsLoaded = true;
      });
      return true;
    } catch (_) {
      if (_apps.isEmpty) rethrow;
      return false;
    }
  }

  /// All three shell feedback paths used to hand-roll their SnackBar: success
  /// hardcoded `Colors.green.shade600`, error used a bare `colorScheme.error`
  /// background (with the framework's default foreground, no guaranteed
  /// contrast pair), and the navigation hint was a plain SnackBar. None told
  /// assistive technology whether the action succeeded or failed, and the green
  /// failed contrast/ignored dark mode (UX-REVIEW #37 and global #25). Route
  /// them through the shared [AppSnackBar], which maps each kind onto a
  /// guaranteed-contrast `ColorScheme` container/foreground pair, prefixes the
  /// message with a status icon and speaks an explicit `'Success:'` / `'Error:'`
  /// / `'Info:'` label so the outcome is never conveyed by colour alone. All the
  /// messages, actions and call sites are unchanged.
  void _showError(String msg) {
    if (!mounted) return;
    AppSnackBar.show(context, message: msg, kind: AppFeedback.error);
  }

  void _showSuccess(String msg) {
    if (!mounted) return;
    AppSnackBar.show(context, message: msg, kind: AppFeedback.success);
  }

  /// Translate a caught error into short, user-facing wording before it reaches
  /// [_showError] (UX-REVIEW #210). The shell used to hand `e.toString()`
  /// straight to a SnackBar, so a failed write showed a raw
  /// `TimeoutException after ...` / `SocketException: ...` / `TypeError` —
  /// implementation detail that reads like a crash and is announced badly by
  /// assistive technology. The shared helper maps those families to plain,
  /// actionable wording while preserving a backend `ApiException`'s own status
  /// and detail (the rule the data screens already follow); the raw detail is
  /// kept in the debug log only.
  String _friendlyError(Object error) {
    debugPrint('Settings shell action failed: $error');
    return AppErrorMessage.friendlyActionError(error);
  }

  /// An agent action can need a model before any provider/model exists. The old
  /// bare error snackbar only said "add a provider" and left no way to act on it
  /// from the Agents tab — a navigation dead-end. Route to the tab that actually
  /// closes the gap: Providers when nothing is configured yet (models live inside
  /// a provider), Models when providers exist but have no models (the Models
  /// empty state already links on to Providers).
  void _showNoModelsHint() {
    if (!mounted) return;
    final hasProviders = _providers.isNotEmpty;
    AppSnackBar.show(
      context,
      message: hasProviders
          ? tr('No models configured yet — add models to a provider first.')
          : tr('No models available yet — add a provider first.'),
      kind: AppFeedback.info,
      actionLabel: hasProviders ? tr('Models') : tr('Providers'),
      onAction: () => _goToTab(hasProviders ? 2 : 1),
    );
  }

  /// Navigates to an agent-scoped section. Data sections are sibling tabs that
  /// receive [agentId] so they open on that agent's data instead of whichever
  /// agent they happened to remember (usually the first). Context and Runtime
  /// are dialogs rather than tabs, but [AgentSectionNav] now links them too, so
  /// open them here from any of the other views. Callers that are themselves a
  /// dialog pop it before calling this; the shared nav bar does that for us.
  void _openAgentSection(String agentId, String section) {
    // Stats is the dialog counterpart of Context/Runtime: open it filtered to
    // this agent so the jump lands on the clicked agent's numbers. Opening a
    // dialog here is safe even from the Context/Runtime dialogs because those
    // pop themselves before calling this method.
    if (section == 'stats') {
      _viewFleetStats(agentId: agentId);
      return;
    }
    if (section == 'context' || section == 'runtime') {
      for (final agent in _agents) {
        if (agent.agentId != agentId) continue;
        if (section == 'context') {
          _viewContext(agent);
        } else {
          _viewRuntime(agent);
        }
        return;
      }
      return;
    }
    final index = switch (section) {
      'apps' => 4,
      'notes' => 5,
      'diary' => 6,
      'alarms' => 7,
      _ => -1,
    };
    if (index < 0) return;
    setState(() {
      _focusedAgentId = agentId;
      _focusToken++;
    });
    _goToTab(index);
  }

  /// Keeps the cross-tab agent hand-off pointing at a real agent.
  ///
  /// The sibling data tabs seed their dropdown from [_focusedAgentId] and only
  /// re-sync when [_focusToken] changes. If that agent is deleted (here or in
  /// another session) the stale id is no longer among the tab's `agents`, so a
  /// rebuilt dropdown fails Flutter's "value must be one of the items" assert.
  /// Re-point to a surviving agent and bump the token so every tab re-syncs to
  /// a valid selection. When no agents remain, clear the focus; tabs then show
  /// their empty state, and a later load/add re-establishes a valid focus.
  void _ensureFocusedAgentValid(List<AgentRecord> agents) {
    if (agents.isEmpty) {
      if (_focusedAgentId != null) {
        setState(() {
          _focusedAgentId = null;
          _focusToken++;
        });
      }
      return;
    }
    if (_focusedAgentId != null &&
        agents.any((a) => a.agentId == _focusedAgentId)) {
      return;
    }
    setState(() {
      _focusedAgentId = agents.first.agentId;
      _focusToken++;
    });
  }

  Future<void> _deleteAgent(String agentId) async {
    final idx = _agents.indexWhere((a) => a.agentId == agentId);
    if (idx < 0) return;
    final old = _agents[idx];
    setState(() => _agents.removeAt(idx));
    _ensureFocusedAgentValid(_agents);
    try {
      await _agentService.deleteAgent(agentId);
      _cache.invalidateGroup('agents');
      // A disconnect can dispose this shell while the DELETE is in flight;
      // never show feedback through a dead context (UX-REVIEW #360).
      if (!mounted) return;
      _showSuccess(tr('Agent deleted'));
    } catch (e) {
      // UX-REVIEW #281: the old failure path called `_loadAgents()` (which
      // swallows a fetch error when the list is non-empty). When the backend
      // had committed the delete before the response was lost, that reload
      // simply confirmed the agent was gone — leaving it permanently missing
      // with no way to recover it from this screen. Mirror the safe provider-
      // delete rollback (#407): keep the removed record, re-resolve by id after
      // the await (a background reload or another delete can replace/shorten
      // `_agents` in the gap), skip the rollback if a reload already restored
      // it, and clamp the insertion point so a shorter list cannot throw a
      // RangeError. Guard `mounted` first.
      if (!mounted) return;
      setState(() {
        final currentIdx = _agents.indexWhere((a) => a.agentId == agentId);
        if (currentIdx < 0) {
          _agents.insert(idx.clamp(0, _agents.length), old);
        }
      });
      _ensureFocusedAgentValid(_agents);
      // Route the failure through the shared friendly helper (UX-REVIEW #210)
      // so a raw exception never reaches the user; this fix's own scope is
      // keeping the deleted record recoverable after a failed write.
      _showError(_friendlyError(e));
    }
  }

  void _addAgent() {
    // POST /agents rejects a missing name and a max_past_actions below 3, and
    // requires context_window to be an integer. Use a Form with inline
    // validators so bad input is reported here instead of silently falling back
    // to defaults (or, for an empty name, closing nothing and doing nothing).
    // The router also accepts model_ref / backup_model_ref,
    // agent_can_change_max_past_actions and show_time on create — expose them
    // so a new agent is fully configured in one pass instead of requiring an
    // immediate second edit in the Agents tab. (`show_context_window` /
    // `show_notes` / `show_diary` are NOT forwarded by the router, so they are
    // intentionally left out of the payload and the backend applies defaults.)
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final cwCtrl = TextEditingController(text: '1000000');
    final paCtrl = TextEditingController(text: '2000');

    // Reuse the same "provider::model" refs the link dialog builds, so a model
    // picked here is exactly what the Agents tab would have stored later.
    final modelRefs = <String>[];
    for (final p in _providers) {
      for (final m in p.models.keys) {
        modelRefs.add('${p.name}::$m');
      }
    }

    // Local dialog state — StatefulBuilder rebuilds only this dialog subtree.
    String primaryModel = '';
    String backupModel = '';
    bool canChangePa = false;
    bool showTime = true;
    // POST /agents can be rejected (empty name, PA < 3, network blip). Keep the
    // dialog mounted until the write succeeds so a failure does not discard
    // everything the user just typed, and show the error inline for a retry —
    // the same pattern every other create dialog in Settings already uses.
    var saving = false;
    String? error;

    showDialog(
      context: context,
      // UX-REVIEW #304: the optimistic `__temp_…` row is a normal card with
      // live toggles/actions that would PUT/DELETE against a fake id. A tap on
      // the dismissible barrier or a system back popped this dialog while
      // POST /agents was still in flight, exposing that card. Keep the dialog
      // up until its own Create/Cancel actions settle it (Create pops only on
      // success, and keeps the form open with an inline error on failure).
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: !saving,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(tr('Add Agent')),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Name'),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      autofocus: true,
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? tr('Required') : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: cwCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Context Window'),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final value = int.tryParse(v?.trim() ?? '');
                        if (value == null || value < 1) {
                          return tr('Enter a positive whole number');
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: paCtrl,
                      decoration: InputDecoration(
                        labelText: tr('Past Actions Limit (min 3)'),
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      keyboardType: TextInputType.number,
                      validator: (v) {
                        final value = int.tryParse(v?.trim() ?? '');
                        if (value == null || value < 3) {
                          return tr('Must be at least 3');
                        }
                        return null;
                      },
                    ),
                    if (modelRefs.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: primaryModel,
                        // Without isExpanded the closed field lays its selected
                        // item out at intrinsic width inside an unconstrained
                        // Row, so a long `provider::model` ref overflows the
                        // dialog at narrow widths / large OS text scaling.
                        // Expanding constrains the value to the field width.
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('Primary Model'),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem<String>(
                            value: '',
                            child: Text(tr('(none)')),
                          ),
                          for (final ref in modelRefs)
                            DropdownMenuItem<String>(
                              value: ref,
                              child: Text(
                                ref,
                                style: Theme.of(ctx).textTheme.bodyMedium,
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => primaryModel = v ?? ''),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: backupModel,
                        // See the Primary Model field above: keep a long
                        // selected ref inside the field instead of overflowing.
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: tr('Backup Model'),
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem<String>(
                            value: '',
                            child: Text(tr('(none)')),
                          ),
                          for (final ref in modelRefs)
                            DropdownMenuItem<String>(
                              value: ref,
                              child: Text(
                                ref,
                                style: Theme.of(ctx).textTheme.bodyMedium,
                              ),
                            ),
                        ],
                        onChanged: (v) =>
                            setDialogState(() => backupModel = v ?? ''),
                      ),
                    ] else
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          tr('No models available yet — add a provider to link models at creation.'),
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Agent can change past actions'),
                        style: Theme.of(ctx).textTheme.bodyMedium,
                      ),
                      value: canChangePa,
                      onChanged: (v) => setDialogState(() => canChangePa = v),
                    ),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('Time tab'),
                        style: Theme.of(ctx).textTheme.bodyMedium,
                      ),
                      value: showTime,
                      onChanged: (v) => setDialogState(() => showTime = v),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        tr('Failed to create agent: {0}', [error]),
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: Text(tr('Cancel')),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (!formKey.currentState!.validate()) return;
                        final name = nameCtrl.text.trim();
                        final cw = int.tryParse(cwCtrl.text.trim()) ?? 1000000;
                        final pa = int.tryParse(paCtrl.text.trim()) ?? 2000;
                        final primaryRef = primaryModel.isEmpty
                            ? null
                            : primaryModel;
                        final backupRef = backupModel.isEmpty
                            ? null
                            : backupModel;
                        setDialogState(() {
                          saving = true;
                          error = null;
                        });

                        final tempId =
                            '__temp_${DateTime.now().millisecondsSinceEpoch}';
                        final tempAgent = AgentRecord(
                          agentId: tempId,
                          name: name,
                          status: 'active',
                          contextWindow: cw,
                          maxPastActions: pa < 3 ? 3 : pa,
                          modelRef: primaryRef,
                          backupModelRef: backupRef,
                          showContextWindow: true,
                          agentCanChangeMaxPastActions: canChangePa,
                          showNotes: true,
                          showDiary: true,
                          showTime: showTime,
                        );
                        setState(() => _agents.add(tempAgent));

                        try {
                          final agent = await _agentService.createAgent({
                            'name': name,
                            'context_window': cw,
                            'max_past_actions': pa < 3 ? 3 : pa,
                            'agent_can_change_max_past_actions': canChangePa,
                            'show_time': showTime,
                            'model_ref': ?primaryRef,
                            'backup_model_ref': ?backupRef,
                          });
                          _cache.invalidateGroup('agents');
                          if (!mounted) return;
                          setState(() {
                            _agents.removeWhere((a) => a.agentId == tempId);
                            _agents.add(agent);
                          });
                          _ensureFocusedAgentValid(_agents);
                          if (ctx.mounted) Navigator.pop(ctx);
                          _showSuccess(tr('Agent {0} created', [name]));
                        } catch (e) {
                          // UX-REVIEW #360: a disconnect can dispose this shell
                          // while the POST is in flight (the Add-Agent dialog can
                          // be dismissed and the pushed Settings route popped).
                          // The success path already guards at `if (!mounted)`
                          // above; the failure path must not roll the optimistic
                          // row back with `setState` on a disposed State. Mirror
                          // the `_deleteProvider` guard. The dialog's own state is
                          // guarded separately by `ctx.mounted` below.
                          if (!mounted) return;
                          setState(
                            () =>
                                _agents.removeWhere((a) => a.agentId == tempId),
                          );
                          // Keep the dialog mounted with every value intact so the
                          // user can fix the input and retry without retyping it.
                          if (ctx.mounted) {
                            setDialogState(() {
                              saving = false;
                              error = e.toString();
                            });
                          }
                        }
                      },
                child: saving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        // UX-REVIEW #473: honour OS reduce motion for inline
                        // spinners (static in-progress mark instead of a loop).
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: AppMotion.resolvedProgress(ctx, null),
                        ),
                      )
                    : Text(tr('Create')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Returns true only when the backend accepted the write. Failures are
  /// already surfaced here via [_showError] (and the optimistic copy rolled
  /// back), so callers that also show a "saved" message must check the result
  /// instead of reporting success for a rejected 404/422.
  Future<bool> _updateAgentField(
    String agentId,
    Map<String, dynamic> fields,
  ) async {
    final idx = _agents.indexWhere((a) => a.agentId == agentId);
    if (idx < 0) return false;
    final oldAgent = _agents[idx];

    final updated = AgentRecord(
      id: oldAgent.id,
      agentId: oldAgent.agentId,
      name: fields['name'] as String? ?? oldAgent.name,
      status: fields['status'] as String? ?? oldAgent.status,
      contextWindow: fields['context_window'] as int? ?? oldAgent.contextWindow,
      maxPastActions:
          fields['max_past_actions'] as int? ?? oldAgent.maxPastActions,
      modelRef: fields['model_ref'] as String? ?? oldAgent.modelRef,
      backupModelRef:
          fields['backup_model_ref'] as String? ?? oldAgent.backupModelRef,
      showContextWindow:
          fields['show_context_window'] as bool? ?? oldAgent.showContextWindow,
      agentCanChangeMaxPastActions:
          fields['agent_can_change_max_past_actions'] as bool? ??
          oldAgent.agentCanChangeMaxPastActions,
      showNotes: fields['show_notes'] as bool? ?? oldAgent.showNotes,
      showDiary: fields['show_diary'] as bool? ?? oldAgent.showDiary,
      showTime: fields['show_time'] as bool? ?? oldAgent.showTime,
      // The Agents tab renders these two fields (added for GET /agents), so
      // carry them through the optimistic copy. Omitting them blanked both
      // Created/Updated rows for the whole session after any edit — every
      // Rename, status change, CW/PA edit, model link and toggle goes through
      // this method.
      createdAt: oldAgent.createdAt,
      updatedAt: oldAgent.updatedAt,
    );
    setState(() => _agents[idx] = updated);

    try {
      final saved = await _agentService.updateAgent(agentId, fields);
      _cache.invalidateGroup('agents');
      // PUT /agents/{id} returns the full record with a freshly bumped
      // `updated_at` (and the unchanged `created_at`). Fold that authoritative
      // response in so the displayed timestamps reflect the write instead of
      // staying stale until the next reload. Fall back to the previous values
      // if an older backend omits them. Re-find by id: a background reload can
      // reorder/replace the list while the PUT is in flight.
      // The write already succeeded at this point; a lost widget only skips the
      // local fold-in, so still report success to the caller.
      if (!mounted) return true;
      setState(() {
        final currentIdx = _agents.indexWhere((a) => a.agentId == agentId);
        if (currentIdx >= 0) {
          _agents[currentIdx] = AgentRecord(
            id: saved.id,
            agentId: saved.agentId,
            name: saved.name,
            status: saved.status,
            contextWindow: saved.contextWindow,
            maxPastActions: saved.maxPastActions,
            modelRef: saved.modelRef,
            backupModelRef: saved.backupModelRef,
            showContextWindow: saved.showContextWindow,
            agentCanChangeMaxPastActions: saved.agentCanChangeMaxPastActions,
            showNotes: saved.showNotes,
            showDiary: saved.showDiary,
            showTime: saved.showTime,
            createdAt: saved.createdAt ?? oldAgent.createdAt,
            updatedAt: saved.updatedAt ?? oldAgent.updatedAt,
          );
        }
      });
    } catch (e) {
      // Roll back the same way the success branch folds the saved record back
      // in: re-find by id and guard `mounted`. A background reload (heartbeat
      // reconnect, create/delete elsewhere) can reorder or replace _agents while
      // the PUT is in flight — writing `oldAgent` to the captured `idx` would
      // stamp it onto whichever row now sits there, or setState after dispose.
      // Only restore when the optimistic copy is still the live row: if a reload
      // already put authoritative data there, that must not be clobbered by the
      // stale pre-write snapshot.
      if (mounted) {
        final currentIdx = _agents.indexWhere((a) => a.agentId == agentId);
        if (currentIdx >= 0 && identical(_agents[currentIdx], updated)) {
          setState(() => _agents[currentIdx] = oldAgent);
        }
      }
      _showError(_friendlyError(e));
      return false;
    }
    return true;
  }

  /// Reads the authoritative agent record from the backend's single-entity
  /// capability (GET /agents/{agent_id}) before an edit dialog is seeded from
  /// it. The agents list is loaded once per session and cached, so an agent
  /// changed in another session left the cached row stale — the edit dialogs
  /// showed old values. Refresh first, use the fresh record for the dialog and
  /// fold it into the in-memory list so display and optimistic writes agree.
  /// Best-effort: a failed lookup keeps the cached row as a usable fallback
  /// (the dialogs still work offline / during a backend blip).
  Future<AgentRecord> _freshAgentForEdit(AgentRecord cached) async {
    try {
      final fresh = await _agentService.getAgent(cached.agentId);
      if (mounted) {
        final idx = _agents.indexWhere((a) => a.agentId == cached.agentId);
        if (idx >= 0) setState(() => _agents[idx] = fresh);
      }
      return fresh;
    } catch (_) {
      return cached;
    }
  }

  Future<void> _editContextWindow(AgentRecord agent) async {
    agent = await _freshAgentForEdit(agent);
    if (!mounted) return;
    final formKey = GlobalKey<FormState>();
    final cwCtrl = TextEditingController(text: agent.contextWindow.toString());
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Edit Context Window — {0}', [agent.agentId])),
          // Hold this edit to the same rule as the Add Agent form: a positive
          // whole number. The backend only coerces context_window to int (no
          // lower bound), so a typo or 0 would otherwise be persisted and leave
          // the agent with a broken context window. A bare TextField also gave
          // no feedback on bad input — it just closed nothing and did nothing.
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: cwCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Context Window'),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  validator: (v) {
                    final value = int.tryParse(v?.trim() ?? '');
                    if (value == null || value < 1) {
                      return tr('Enter a positive whole number');
                    }
                    return null;
                  },
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('Failed to save: {0}', [error]),
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      final cw = int.parse(cwCtrl.text.trim());
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      // Only report success when the backend actually accepted
                      // the write; _updateAgentField rolls back and shows the
                      // error itself on a 404/422.
                      final ok = await _updateAgentField(agent.agentId, {
                        'context_window': cw,
                      });
                      if (!ctx.mounted) return;
                      if (ok) {
                        Navigator.pop(ctx);
                        _showSuccess(tr('Context window updated'));
                      } else {
                        setDialogState(() {
                          saving = false;
                          error = tr('Could not update the context window');
                        });
                      }
                    },
              child: saving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      // UX-REVIEW #473: honour OS reduce motion for inline
                      // spinners (static in-progress mark instead of a loop).
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: AppMotion.resolvedProgress(ctx, null),
                      ),
                    )
                  : Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editPastActions(AgentRecord agent) async {
    agent = await _freshAgentForEdit(agent);
    if (!mounted) return;
    final formKey = GlobalKey<FormState>();
    final paCtrl = TextEditingController(text: agent.maxPastActions.toString());
    var saving = false;
    String? error;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('Edit Past Actions Limit — {0}', [agent.agentId])),
          // PUT /agents/{id} rejects max_past_actions below 3 (same as POST),
          // so mirror that bound inline instead of silently ignoring bad input.
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: paCtrl,
                  decoration: InputDecoration(
                    labelText: tr('Past Actions (min 3)'),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  keyboardType: TextInputType.number,
                  autofocus: true,
                  validator: (v) {
                    final value = int.tryParse(v?.trim() ?? '');
                    if (value == null || value < 3) {
                      return tr('Must be at least 3');
                    }
                    return null;
                  },
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    tr('Failed to save: {0}', [error]),
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: Text(tr('Cancel')),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      final pa = int.parse(paCtrl.text.trim());
                      setDialogState(() {
                        saving = true;
                        error = null;
                      });
                      final ok = await _updateAgentField(agent.agentId, {
                        'max_past_actions': pa,
                      });
                      if (!ctx.mounted) return;
                      if (ok) {
                        Navigator.pop(ctx);
                        _showSuccess(tr('Past actions limit updated'));
                      } else {
                        setDialogState(() {
                          saving = false;
                          error = tr('Could not update the past actions limit');
                        });
                      }
                    },
              child: saving
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      // UX-REVIEW #473: honour OS reduce motion for inline
                      // spinners (static in-progress mark instead of a loop).
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        value: AppMotion.resolvedProgress(ctx, null),
                      ),
                    )
                  : Text(tr('Save')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _linkModel(AgentRecord agent, {required bool backup}) async {
    agent = await _freshAgentForEdit(agent);
    if (!mounted) return;
    final modelRefs = <String>[];
    for (final p in _providers) {
      for (final m in p.models.keys) {
        modelRefs.add('${p.name}::$m');
      }
    }
    final field = backup ? 'backup_model_ref' : 'model_ref';
    final current = backup ? agent.backupModelRef : agent.modelRef;
    // PUT /agents/{id} persists these refs with COALESCE(?, model_ref): a null
    // keeps the existing link, while an empty string clears it. Expose the
    // clear case explicitly so a linked model can be unlinked from the UI.
    final canUnlink = current != null && current.isNotEmpty;
    if (modelRefs.isEmpty && !canUnlink) {
      _showNoModelsHint();
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(backup ? tr('Link Backup Model') : tr('Link Primary Model')),
        children: [
          if (canUnlink)
            ListTile(
              dense: true,
              leading: const Icon(Icons.link_off, size: 18),
              title: Text(
                tr('None (unlink)'),
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
              selected: false,
              onTap: () async {
                Navigator.pop(ctx);
                final ok = await _updateAgentField(agent.agentId, {field: ''});
                if (ok) _showSuccess(tr('Model unlinked'));
              },
            ),
          if (canUnlink && modelRefs.isNotEmpty) const Divider(height: 1),
          if (modelRefs.isNotEmpty)
            SizedBox(
              height: 300,
              width: double.maxFinite,
              child: ListView.builder(
                itemCount: modelRefs.length,
                itemBuilder: (ctx, i) => ListTile(
                  dense: true,
                  title: Text(
                    modelRefs[i],
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  selected: current == modelRefs[i],
                  onTap: () async {
                    Navigator.pop(ctx);
                    final ok = await _updateAgentField(agent.agentId, {
                      field: modelRefs[i],
                    });
                    if (ok) _showSuccess(tr('Model linked'));
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _viewContext(AgentRecord agent) async {
    try {
      // Read GET /agents/{id}/context directly instead of going through
      // RuntimeService.getAgentContext. That service re-casts both fields with
      // `as String?`, which throws a TypeError on a non-string before this
      // method ever sees the data — so the defensive toString() reads below
      // (and the guard they replace) would never actually run. A stale/cached
      // payload can carry a structured context blob or a numeric timestamp;
      // reading the raw response here lets every field be coerced safely, the
      // same way the two runtime views below read their agent-data endpoints.
      final data = await widget.apiClient.get(
        '/agents/${Uri.encodeComponent(agent.agentId)}/context',
      );
      final contextText = data['context']?.toString() ?? '';
      final lastUpdated = data['last_updated']?.toString();
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Context — {0}', [agent.name])),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (lastUpdated != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        // UX-REVIEW: this Settings-shell context dialog used
                        // to print the backend's raw ISO-8601 string verbatim
                        // (`2026-11-26T10:30:45.123456+00:00`) — a technical
                        // detail that is hard to scan, reads aloud as a stream
                        // of punctuation, and could be mistaken for device-local
                        // time. The dashboard's equivalent "Last updated" line
                        // and the connection/onboarding server-time rows already
                        // route through AppTimeFormat.serverTime (the shared
                        // token authored for exactly this wording), so this one
                        // surface was the last to render the instant differently.
                        // Humanise through that token so one instant has one
                        // wording app-wide, preserving the backend's wall-clock
                        // time and zone; a malformed value degrades to the
                        // neutral fallback instead of leaking raw technical text.
                        tr('Last updated: {0}', [AppTimeFormat.serverTime(lastUpdated)]),
                        // Theme tokens, not raw literals: muted metadata must
                        // resolve from the ambient ColorScheme so it keeps
                        // contrast in dark mode and scales with the OS text
                        // setting (UX-REVIEW theme-token adoption / #24/#74).
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Text(
                    contextText.isEmpty ? tr('No context available') : contextText,
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  // The Context dialog is an agent-data view just like the
                  // Runtime dialog and the Apps/Notes/Diary/Alarms tabs, all of
                  // which offer AgentSectionNav — it was the only one with no
                  // way to reach that agent's other sections without bouncing
                  // back through the Agents tab. Close and hand the agent to
                  // the destination tab, exactly as the Runtime dialog does.
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  Text(
                    tr('Go to agent data'),
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  AgentSectionNav(
                    agentId: agent.agentId,
                    current: 'context',
                    onOpen: (agentId, section) {
                      Navigator.pop(ctx);
                      _openAgentSection(agentId, section);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Close')),
            ),
          ],
        ),
      );
    } catch (e) {
      _showError(_friendlyError(e));
    }
  }

  /// Exposes the backend's agent-runtime capability (GET /agents/{id}/runtime).
  /// The runtime record aggregates recent actions, memory counts, alarms, open
  /// tabs and installed-app counts that are otherwise scattered across tabs or
  /// not visible at all in the settings UI.
  Future<void> _viewRuntime(AgentRecord agent) async {
    try {
      final runtime = await _runtimeService.getAgentRuntime(agent.agentId);
      // The runtime routers read alarms from app.state.alarm_service, but the
      // backend registers that service as app.state.alarm_svc — so runtime.alarms
      // and runtime.alarmsCount come back empty even when the agent has alarms.
      // GET /agents/{id}/alarms is the authoritative, working source; prefer it
      // here so the Runtime view surfaces every alarm the backend offers, and
      // fall back to the runtime payload only if that lookup fails.
      List<AlarmRecord>? agentAlarms;
      try {
        final data = await widget.apiClient.get(
          '/agents/${agent.agentId}/alarms',
        );
        agentAlarms = _alarmRecords(data['alarms']);
      } catch (_) {}
      final alarms = agentAlarms ?? runtime.alarms;
      final alarmsCount = agentAlarms?.length ?? runtime.alarmsCount;
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Runtime — {0}', [agent.name])),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _runtimeSection(tr('Overview'), [
                    _runtimeRow(
                      tr('Context Window'),
                      runtime.contextWindow.toString(),
                    ),
                    _runtimeRow(tr('Notes'), runtime.notesCount.toString()),
                    _runtimeRow(tr('Diary Entries'), runtime.diaryCount.toString()),
                    _runtimeRow(tr('Alarms'), alarmsCount.toString()),
                    _runtimeRow(
                      tr('Apps Installed'),
                      tr('{0} ({1} enabled)', [runtime.installedAppsCount, runtime.enabledAppsCount]),
                    ),
                    _runtimeRow(
                      tr('Open Tabs'),
                      runtime.openTabs.length.toString(),
                    ),
                  ]),
                  if (runtime.latestDiary != null &&
                      runtime.latestDiary!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _runtimeSection(tr('Latest Diary'), [
                      Text(
                        runtime.latestDiary!,
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ]),
                  ],
                  // GET /agents/{id}/runtime returns the agent's notes as full
                  // records (and was meant to do the same for alarms). Surface
                  // both lists here so the dialog shows *which* notes and alarms
                  // an agent has, not just the counts in Overview. Notes come
                  // from the runtime payload; alarms come from the dedicated
                  // /alarms endpoint above because the runtime copy is never
                  // populated by the backend. AgentSectionNav below still jumps
                  // to the full editors.
                  const SizedBox(height: 12),
                  _runtimeSection(tr('Notes ({0})', [runtime.notes.length]), [
                    if (runtime.notes.isEmpty)
                      Text(
                        tr('None'),
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      ...runtime.notes.map(
                        (note) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                note.title.isEmpty ? tr('(untitled)') : note.title,
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              if (note.content.isNotEmpty)
                                Text(
                                  note.content,
                                  style: Theme.of(ctx).textTheme.bodySmall,
                                ),
                              if ((note.createdAt ?? '').isNotEmpty)
                                Text(
                                  note.createdAt!,
                                  style: Theme.of(ctx).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(
                                          ctx,
                                        ).colorScheme.onSurfaceVariant,
                                      ),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  _runtimeSection(tr('Alarms ({0})', [alarms.length]), [
                    if (alarms.isEmpty)
                      Text(
                        tr('None'),
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      ...alarms.map(
                        (alarm) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                alarm.message.isEmpty
                                    ? tr('(no message)')
                                    : alarm.message,
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                '${alarm.alarmTime}'
                                '  ·  ${alarm.timeType}'
                                '${alarm.triggered ? tr('  · triggered') : ''}',
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        ctx,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  _runtimeSection(tr('Recent Actions ({0})', [runtime.recentActions.length]), [
                    if (runtime.recentActions.isEmpty)
                      Text(
                        tr('None'),
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      ...runtime.recentActions.map(
                        (a) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Read role/timestamp through the same defensive
                              // wire reader as summary/content below. A stale or
                              // cached runtime payload can carry these as empty
                              // strings or non-strings; normalising them here
                              // keeps the row consistent with the rest of the
                              // dialog and shows '?' for an empty role instead
                              // of a blank leading space.
                              Text(
                                '${a.role.isEmpty ? '?' : a.role}'
                                '  ${a.createdAt ?? ''}',
                                style: Theme.of(ctx).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(
                                        ctx,
                                      ).colorScheme.onSurfaceVariant,
                                    ),
                              ),
                              const SizedBox(height: 2),
                              // Read the backend's text defensively, just like
                              // the notes/alarms sections above: a stale or
                              // cached payload can carry a non-string summary
                              // or content, and `as String?` throws a type
                              // error (it does not yield null) on one, taking
                              // down the whole Runtime dialog. Falling back
                              // from summary to content also covers an empty
                              // summary, which the old `??` check let blank.
                              Text(
                                a.summary.isNotEmpty ? a.summary : a.content,
                                style: Theme.of(ctx).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  _runtimeSection(tr('Open Tabs ({0})', [runtime.openTabs.length]), [
                    if (runtime.openTabs.isEmpty)
                      Text(
                        tr('None'),
                        style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                          color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                        ),
                      )
                    else
                      ...runtime.openTabs.map(
                        (t) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            _runtimeOpenTabLabel(t),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        ),
                      ),
                  ]),
                  // The runtime dialog is the one place that aggregates this
                  // agent's notes/diary/alarms/apps counts, yet — unlike every
                  // data tab — it offered no way to open those sections for
                  // this agent. Close the dialog and hand the agent to the
                  // destination tab, exactly as the Agents tab's chips do.
                  const SizedBox(height: 12),
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  Text(
                    tr('Go to agent data'),
                    style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  AgentSectionNav(
                    agentId: agent.agentId,
                    current: 'runtime',
                    onOpen: (agentId, section) {
                      Navigator.pop(ctx);
                      _openAgentSection(agentId, section);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Close')),
            ),
          ],
        ),
      );
    } catch (e) {
      _showError(_friendlyError(e));
    }
  }

  /// Exposes the backend's batched runtime capability (GET /agents/runtime).
  /// One call returns recent actions, memory counts, alarms, open tabs and
  /// installed-app counts for every agent — a fleet-wide status view that the
  /// per-agent dialog cannot provide. Tapping a row drills into that agent's
  /// detailed runtime.
  ///
  /// The two per-agent stats capabilities are folded in as best-effort extras:
  /// GET /stats/timing/by-agent and GET /stats/tokens/by-agent. Both routers
  /// accept a `periods` query parameter (1h/3h/12h/24h/7d/all), so the dialog
  /// lets the user pick the window instead of pinning every row to 24h. A
  /// stats outage must never hide the runtime data, so each is fetched and
  /// parsed independently.
  Future<void> _viewFleetRuntime() async {
    try {
      final runtimes = await _runtimeService.getAllRuntimes();
      // The batched /agents/runtime router reads alarms from
      // app.state.alarm_service, but the backend registers that service as
      // app.state.alarm_svc — so every agent's alarms_count comes back 0 even
      // when alarms exist. GET /agents/{id}/alarms is the authoritative, working
      // source (the per-agent Runtime dialog already prefers it). Fetch each
      // agent's alarms best-effort and override the count here, so the fleet
      // overview cannot report a misleading zero. A failed lookup simply keeps
      // the runtime payload's value, matching the per-agent fallback.
      final alarmCounts = <String, int>{};
      await Future.wait(
        runtimes.map((r) async {
          final agentId = r.agent.agentId;
          try {
            final data = await widget.apiClient.get('/agents/$agentId/alarms');
            final alarms = _alarmRecords(data['alarms']);
            if (alarms != null) alarmCounts[agentId] = alarms.length;
          } catch (_) {}
        }),
      );
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => _FleetRuntimeDialog(
          runtimes: runtimes,
          alarmCounts: alarmCounts,
          loadStats: _loadFleetStats,
          onSelectAgent: (agent) {
            Navigator.pop(ctx);
            _viewRuntime(agent);
          },
        ),
      );
    } catch (e) {
      _showError(_friendlyError(e));
    }
  }

  /// Exposes the backend's global stats capabilities (GET /stats/tokens and
  /// GET /stats/timing). Unlike the per-agent Fleet Runtime view, these
  /// aggregate across every agent and accept a period + optional agent_id
  /// filter, so all six windows and a single-agent drill-down are selectable.
  void _viewFleetStats({String? agentId}) {
    showDialog(
      context: context,
      builder: (ctx) => FleetStatsDialog(
        statsService: _statsService,
        agents: _agents,
        // Arriving from another agent-data view via the 'stats' nav chip must
        // open on that agent; the global card still opens on "All agents".
        initialAgentId: agentId,
        // Filtering the global stats to one agent makes the dialog an
        // agent-data view. Offer the same section jump bar every other such
        // view has; pop this dialog first so the destination (a tab or the
        // Context/Runtime dialog) is not opened behind it.
        onOpenAgentSection: (agentId, section) {
          Navigator.of(ctx).pop();
          _openAgentSection(agentId, section);
        },
      ),
    );
  }

  /// Reads one of the nested maps in a `GET /stats/*/by-agent` response
  /// defensively. The router proxies the tracker's nested dicts verbatim with
  /// no validation, so a stale/cached payload (or a hand-edited stats row) can
  /// carry a non-map `agents` or a non-map per-agent entry. `as Map<String,
  /// dynamic>?` throws a TypeError on a wrong type rather than yielding null —
  /// and because the whole fetch sits inside a single try/catch, one malformed
  /// agent would discard the timing/token data for every *other* valid agent
  /// in that window. Skip malformed values so every valid agent still surfaces,
  /// matching the agent-data list readers in the individual tabs.
  static Map<String, dynamic> _statsAgentMap(dynamic value) =>
      value is Map<String, dynamic> ? value : const <String, dynamic>{};

  /// Fetches the per-agent timing and token breakdowns. GET
  /// /stats/timing/by-agent and GET /stats/tokens/by-agent return
  /// `{"agents": {<id>: {<period>: {...}}}}` and accept a comma-separated
  /// `periods` list: every requested window comes back in the same call. The
  /// overview used to request only one window, leaving that backend capability
  /// with no surface here (the global FleetStatsDialog already exposes it).
  /// [compare] asks for every default window in one call per endpoint and keeps
  /// the results keyed by agent id and period. Both paths are best-effort: a
  /// stats outage leaves that breakdown empty without hiding the overview.
  Future<_FleetStats> _loadFleetStats(
    String period, {
    bool compare = false,
  }) async {
    final periods = compare ? _fleetStatPeriods : [period];
    final timing = <String, TimingBreakdown>{};
    final timingByPeriod = <String, Map<String, TimingBreakdown>>{};
    try {
      final stats = await _statsService.getTimingByAgent(periods: periods);
      final agents = _statsAgentMap(stats['agents']);
      for (final entry in agents.entries) {
        final byPeriod = _statsAgentMap(entry.value);
        if (compare) {
          timingByPeriod[entry.key] = {
            for (final p in periods)
              if (byPeriod[p] is Map<String, dynamic>)
                p: TimingBreakdown.fromJson(
                  byPeriod[p] as Map<String, dynamic>,
                ),
          };
        } else {
          final breakdown = byPeriod[period];
          if (breakdown is Map<String, dynamic>) {
            timing[entry.key] = TimingBreakdown.fromJson(breakdown);
          }
        }
      }
    } catch (_) {}

    final tokens = <String, PeriodTokenUsage>{};
    final tokensByPeriod = <String, Map<String, PeriodTokenUsage>>{};
    try {
      final stats = await _statsService.getTokenUsageByAgent(periods: periods);
      final agents = _statsAgentMap(stats['agents']);
      for (final entry in agents.entries) {
        final byPeriod = _statsAgentMap(entry.value);
        if (compare) {
          tokensByPeriod[entry.key] = {
            for (final p in periods)
              if (byPeriod[p] is Map<String, dynamic>)
                p: PeriodTokenUsage.fromJson(
                  byPeriod[p] as Map<String, dynamic>,
                ),
          };
        } else {
          final breakdown = byPeriod[period];
          if (breakdown is Map<String, dynamic>) {
            tokens[entry.key] = PeriodTokenUsage.fromJson(breakdown);
          }
        }
      }
    } catch (_) {}

    return _FleetStats(
      timing: timing,
      tokens: tokens,
      timingByPeriod: timingByPeriod,
      tokensByPeriod: tokensByPeriod,
    );
  }

  Widget _runtimeSection(String title, List<Widget> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        ...children,
      ],
    );
  }

  Widget _runtimeRow(String label, String value) {
    // These were the last two raw `fontSize: 12` literals left in the Settings
    // shell — sibling detail rows and the dialogs around them already inherit
    // the app's single AppTypography scale, so a pinned 12px ignores the OS
    // text-size setting and drifts from every other row (UX-REVIEW #74/#322).
    // `bodySmall` is the same 12sp token, so the change is value-for-value and
    // cannot shift the dialog layout. Keep the label's emphasis via a token
    // copyWith, as the surrounding themed rows do.
    //
    // The two sibling `Text`s were also announced as disconnected nodes ("Notes",
    // then "3"). Fold them into one coherent "$label: $value" phrase — the same
    // contract the shared `DetailRow` (pass 15) gives every other detail row —
    // with the visuals excluded so the phrase is not spoken twice. This is a
    // semantics-only wrapper: the widget tree and layout are unchanged.
    final textTheme = Theme.of(context).textTheme;
    return Semantics(
      container: true,
      label: '$label: $value',
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(value, style: textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }

  /// Reads the alarm list from GET /agents/{id}/alarms defensively.
  ///
  /// The router proxies stored alarm rows verbatim, so a stale/hand-edited row
  /// can carry a non-map element. A bare `as Map<String, dynamic>` throws a
  /// TypeError on such an element (it does not yield null); both runtime views
  /// wrap this read in `catch (_)`, which then discards the *whole* list and
  /// falls back to the runtime payload's alarms — which are always empty due to
  /// the backend's `alarm_service`/`alarm_svc` naming mismatch. One malformed
  /// row would therefore hide every real alarm. Skip bad entries so the valid
  /// ones still surface, and return null only when the payload has no list at
  /// all (preserving the existing fallback). Each entry is parsed to an
  /// [AlarmRecord], whose `fromJson` already coerces scalar echoes.
  static List<AlarmRecord>? _alarmRecords(dynamic value) {
    if (value is! List) return null;
    return value
        .whereType<Map<String, dynamic>>()
        .map(AlarmRecord.fromJson)
        .toList();
  }

  /// Renders one open-tab row of the per-agent Runtime dialog. The two runtime
  /// routers disagree on the keys: GET /agents/{id}/runtime emits
  /// `tab_label`/`is_persistent`, while the batched GET /agents/runtime emits
  /// `label`/`persistent`. [TabRecord.fromJson] already accepts both spellings,
  /// so a cached payload of either shape still renders the human-readable
  /// label; this helper only composes the display string from the typed record.
  static String _runtimeOpenTabLabel(TabRecord tab) {
    final label = tab.tabLabel ?? '';
    final appId = tab.appId;
    final tabId = tab.tabId;
    final name = label.isNotEmpty ? label : (appId.isNotEmpty ? appId : tabId);
    final parts = <String>[name, if (appId.isNotEmpty) appId];
    // [TabRecord.isPersistent] already coerces both router spellings (and a
    // real boolean either way), so a persisted tab keeps its marker here.
    if (tab.isPersistent) {
      parts.add('persistent');
    }
    return parts.join('  ·  ');
  }

  Future<void> _deleteProvider(String name) async {
    final idx = _providers.indexWhere((p) => p.name == name);
    if (idx < 0) return;
    final old = _providers[idx];
    setState(() => _providers.removeAt(idx));
    try {
      await _providerService.deleteProvider(name);
      _cache.invalidateGroup('providers');
      // A disconnect can dispose this shell while the DELETE is in flight;
      // do not show a SnackBar through a dead context (UX-REVIEW #360).
      if (!mounted) return;
      _showSuccess(tr('{0} deleted', [name]));
    } catch (e) {
      // UX-REVIEW #407/#360: `idx` was captured before the await, but a
      // background reload (`_onBackendChanged` → `_loadAll` →
      // `_refreshInBackground`) or another delete can replace/shorten
      // `_providers` in the meantime. Writing `old` back to that stale index
      // corrupts a different row or throws a RangeError if the list shrank.
      // Re-resolve by name, skip the rollback if a reload already restored the
      // provider, and clamp the insertion point so a shorter list cannot make
      // `insert` throw. A disconnect mid-request must not setState on a
      // disposed State either, so guard `mounted` first.
      if (!mounted) return;
      setState(() {
        final currentIdx = _providers.indexWhere((p) => p.name == name);
        if (currentIdx < 0) {
          _providers.insert(idx.clamp(0, _providers.length), old);
        }
      });
      _showError(_friendlyError(e));
    }
  }

  Future<void> _manageModels(ProviderRecord provider) async {
    // This was the last provider editor still seeded straight from the cached
    // list row. The provider list is loaded once per session (and reused from
    // the cache), so models added/removed/renamed in another session left this
    // screen showing stale names and IDs — saving them PUT the whole record
    // back and silently clobbered the newer model set. Read the authoritative
    // record from GET /providers/{name} first, exactly as the provider edit
    // form does, and seed both the editor and its pre-test restore snapshot
    // from that fresh record. Best-effort: a failed lookup keeps the cached row
    // as a usable offline fallback.
    final fresh = await _freshProviderForEdit(provider);
    if (!mounted) return;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => ModelManagementScreen(
          providerName: fresh.name,
          models: fresh.models,
          activeModels: fresh.activeModels,
          provider: fresh,
          providerService: _providerService,
          onSave: _updateProviderModels,
        ),
      ),
    );
    if (result != null && mounted) {
      final models = result['models'] as Map<String, String>;
      final activeModels = result['activeModels'] as Map<String, bool>;
      setState(() {
        final idx = _providers.indexWhere((p) => p.name == fresh.name);
        if (idx >= 0) {
          _providers[idx].models
            ..clear()
            ..addAll(models);
          _providers[idx].activeModels
            ..clear()
            ..addAll(activeModels);
        }
      });
      _loadProviders();
    }
  }

  Future<void> _updateProviderModels(
    String name,
    Map<String, String> models,
    Map<String, bool> activeModels,
  ) async {
    final idx = _providers.indexWhere((p) => p.name == name);
    if (idx < 0) return;
    final updated = ProviderRecord(
      id: _providers[idx].id,
      name: _providers[idx].name,
      apiKey: _providers[idx].apiKey,
      baseUrl: _providers[idx].baseUrl,
      endpointPath: _providers[idx].endpointPath,
      models: models,
      activeModels: activeModels,
      headersTemplate: _providers[idx].headersTemplate,
      authType: _providers[idx].authType,
      authHeaderName: _providers[idx].authHeaderName,
      bodyTemplate: _providers[idx].bodyTemplate,
      responseContentPath: _providers[idx].responseContentPath,
      responseUsageInputPath: _providers[idx].responseUsageInputPath,
      responseUsageOutputPath: _providers[idx].responseUsageOutputPath,
      responseUsageCostPath: _providers[idx].responseUsageCostPath,
      isStreaming: _providers[idx].isStreaming,
      isActive: _providers[idx].isActive,
      maxRetries: _providers[idx].maxRetries,
      timeoutSeconds: _providers[idx].timeoutSeconds,
      maxConcurrent: _providers[idx].maxConcurrent,
    );
    await _providerService.updateProvider(name, updated);
  }

  /// Toggles the backend's `active_models[model]` routing flag directly from
  /// the Models tab. Reuses the full-record PUT in [_updateProviderModels]
  /// (the backend has no dedicated activation route) and refreshes from the
  /// server so the Models row mirrors the persisted state.
  ///
  /// That PUT serialises every provider field, so seed it from the authoritative
  /// GET /providers/{name} record first — exactly like the list's `is_active` /
  /// `is_streaming` toggles and the model/provider editors. The cached list row
  /// was captured at load time; persisting it here would silently clobber any
  /// model set or routing flag changed since then from another session (or by
  /// the backend's own test-model route, which rewrites `active_models` and
  /// `is_active`).
  Future<void> _toggleModelActive(
    String providerName,
    String modelName,
    bool active,
  ) async {
    final idx = _providers.indexWhere((p) => p.name == providerName);
    if (idx < 0) return;
    // [_freshProviderForEdit] folds the authoritative record into
    // _providers[idx], so the full-record PUT below — which reads the other
    // fields back from that same list entry — preserves everything the user
    // did not touch. Best-effort: a failed lookup leaves the cached row usable.
    final fresh = await _freshProviderForEdit(_providers[idx]);
    if (!mounted) return;
    final activeModels = Map<String, bool>.from(fresh.activeModels);
    if (active) {
      activeModels[modelName] = true;
    } else {
      activeModels.remove(modelName);
    }
    await _updateProviderModels(providerName, fresh.models, activeModels);
    await _loadProviders();
  }

  /// Flips the backend's `is_active` router flag from the Providers tab list.
  /// There is no dedicated activation route — PUT /providers/{name} takes the
  /// whole record — so read the authoritative record first (the list is cached
  /// and may be stale), change only `is_active`, and PUT it back so every other
  /// field is preserved. Reload afterwards so the card's resolved active router
  /// and the row's flag reflect what the backend actually persisted.
  ///
  /// Note the flag is a *fallback*: get_active_provider() prefers the first
  /// provider (by name) with a truthy active_models entry, so `is_active` only
  /// decides the router while no model is individually activated. The Providers
  /// info card explains that rule; this action just exposes the flag directly.
  Future<void> _toggleProviderActive(
    ProviderRecord provider,
    bool active,
  ) async {
    final fresh = await _freshProviderForEdit(provider);
    final updated = ProviderRecord(
      id: fresh.id,
      name: fresh.name,
      apiKey: fresh.apiKey,
      baseUrl: fresh.baseUrl,
      endpointPath: fresh.endpointPath,
      models: fresh.models,
      activeModels: fresh.activeModels,
      headersTemplate: fresh.headersTemplate,
      authType: fresh.authType,
      authHeaderName: fresh.authHeaderName,
      bodyTemplate: fresh.bodyTemplate,
      responseContentPath: fresh.responseContentPath,
      responseUsageInputPath: fresh.responseUsageInputPath,
      responseUsageOutputPath: fresh.responseUsageOutputPath,
      responseUsageCostPath: fresh.responseUsageCostPath,
      isStreaming: fresh.isStreaming,
      isActive: active,
      maxRetries: fresh.maxRetries,
      timeoutSeconds: fresh.timeoutSeconds,
      maxConcurrent: fresh.maxConcurrent,
    );
    try {
      await _providerService.updateProvider(fresh.name, updated);
    } catch (e) {
      _showError(tr('Could not update active router: {0}', [_friendlyError(e)]));
    }
    await _loadProviders();
  }

  /// Flips the backend's `is_streaming` router capability from the Providers
  /// list. `HttpProvider.chat` branches on this flag to parse the response as an
  /// SSE stream vs. a single JSON body (endpoint/providers.py), so it decides
  /// whether a provider can be used at all with a streaming-only endpoint. It
  /// used to be reachable only by opening the full Edit form; the list already
  /// shows routing/auth state, so expose the switch right there.
  ///
  /// There is no dedicated activation route — PUT /providers/{name} takes the
  /// whole record — so read the authoritative record first (the list is cached
  /// and may be stale), change only `is_streaming`, and PUT it back so every
  /// other field is preserved. The provider record's `isStreaming` is mutable,
  /// but going through a fresh copy keeps the write consistent with
  /// [_toggleProviderActive] and avoids clobbering a concurrent edit. Reload
  /// afterwards so the row reflects what the backend actually persisted.
  Future<void> _toggleProviderStreaming(
    ProviderRecord provider,
    bool streaming,
  ) async {
    final fresh = await _freshProviderForEdit(provider);
    final updated = ProviderRecord(
      id: fresh.id,
      name: fresh.name,
      apiKey: fresh.apiKey,
      baseUrl: fresh.baseUrl,
      endpointPath: fresh.endpointPath,
      models: fresh.models,
      activeModels: fresh.activeModels,
      headersTemplate: fresh.headersTemplate,
      authType: fresh.authType,
      authHeaderName: fresh.authHeaderName,
      bodyTemplate: fresh.bodyTemplate,
      responseContentPath: fresh.responseContentPath,
      responseUsageInputPath: fresh.responseUsageInputPath,
      responseUsageOutputPath: fresh.responseUsageOutputPath,
      responseUsageCostPath: fresh.responseUsageCostPath,
      isStreaming: streaming,
      isActive: fresh.isActive,
      maxRetries: fresh.maxRetries,
      timeoutSeconds: fresh.timeoutSeconds,
      maxConcurrent: fresh.maxConcurrent,
    );
    try {
      await _providerService.updateProvider(fresh.name, updated);
    } catch (e) {
      _showError(tr('Could not update streaming mode: {0}', [_friendlyError(e)]));
    }
    await _loadProviders();
  }

  /// Reads the authoritative provider record from the backend's single-entity
  /// capability (GET /providers/{name}) before an edit form is seeded from it.
  /// The providers list is loaded once per session and cached, so a provider
  /// changed in another session left the cached row stale — opening the form
  /// showed the old values and saving PUT them straight back, silently
  /// clobbering the newer record. Refresh first, capture the fresh record for
  /// the form, and fold it into the in-memory list so both agree. Best-effort:
  /// a failed lookup keeps the cached row as a usable fallback (the form still
  /// works offline / during a backend blip). The name is read-only on edit, so
  /// `existing.name` is a stable key; encode it in case of unusual names.
  Future<ProviderRecord> _freshProviderForEdit(ProviderRecord cached) async {
    try {
      final data = await widget.apiClient.get(
        '/providers/${Uri.encodeComponent(cached.name)}',
      );
      final fresh = ProviderRecord.fromJson(data);
      if (mounted) {
        final idx = _providers.indexWhere((p) => p.name == cached.name);
        if (idx >= 0) setState(() => _providers[idx] = fresh);
      }
      return fresh;
    } catch (_) {
      return cached;
    }
  }

  Future<void> _openProviderForm(ProviderRecord? existing) async {
    // Seed the edit form from the backend's live record, not the cached list
    // row (see [_freshProviderForEdit]). Adds are unaffected.
    final seed = existing == null
        ? null
        : await _freshProviderForEdit(existing);
    if (existing != null && !mounted) return;
    final result = await Navigator.push<ProviderRecord>(
      context,
      MaterialPageRoute(
        builder: (_) => ProviderFormScreen(
          existing: seed,
          providerService: _providerService,
        ),
      ),
    );
    // ProviderFormScreen already persisted the record before popping. Fold the
    // returned server record into local state instead of POST/PUT-ing twice.
    if (result == null || !mounted) return;
    _cache.invalidateGroup('providers');
    setState(() {
      final idx = _providers.indexWhere((p) => p.name == result.name);
      if (idx >= 0) {
        _providers[idx] = result;
      } else {
        _providers.add(result);
      }
    });
    _showSuccess(tr('{0} saved', [result.name]));
  }

  @override
  Widget build(BuildContext context) {
    // The old shell was a Row with a fixed 200px sidebar at every width, so on
    // a phone the active tab was squeezed into a sliver. Keep that layout where
    // there is room, but below the compact breakpoint move the very same ten
    // destinations into a drawer and give the tab body the full viewport. Both
    // surfaces share [_settingsTabs] and drive the same TabController, so
    // navigation behaviour is identical whichever one the width picks.
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < _compactNavBreakpoint;
        final content = _buildBody();
        // A drawer's hamburger takes the place of the back button, and on the
        // web there is no system back: show both.
        final backAndMenu = compact && Navigator.canPop(context);
        return Scaffold(
          appBar: AppBar(
            leading: backAndMenu
                ? const Row(children: [BackButton(), DrawerButton()])
                : null,
            leadingWidth: backAndMenu ? 2 * kMinInteractiveDimension : null,
            title: Text(tr('Settings')),
          ),
          // Otherwise Scaffold supplies the labelled hamburger button when a
          // drawer is present; the drawer's own destinations are full-width,
          // 56dp tiles with text labels and spoken "Tab N of 10" semantics.
          drawer: compact
              ? _SettingsNavigationDrawer(
                  selectedIndex: _tabController.index,
                  onDestinationSelected: (index) => _goToTab(index),
                )
              : null,
          body: compact
              ? content
              : Row(
                  children: [
                    _buildSidebar(),
                    Expanded(child: content),
                  ],
                ),
        );
      },
    );
  }

  /// The tab body is identical on both layouts; only its surrounding
  /// navigation changes. Kept separate so the breakpoint cannot differentiate
  /// loading/error/visited-tab behaviour between phone and desktop.
  Widget _buildBody() {
    final body = _loading
        ? const SettingsShimmer()
        : _showingErrorView
        ? ErrorWithRetry(message: _error!, onRetry: _loadAll)
        : TabBarView(
            controller: _tabController,
            children: [
              for (int i = 0; i < 10; i++)
                if (_visitedTabs.contains(i))
                  _KeepAliveTab(key: ValueKey(i), child: _buildTab(i))
                else
                  const SizedBox.shrink(),
            ],
          );
    // The shimmer's "Loading settings…" live region unmounts the moment the
    // three lists resolve, leaving screen-reader users with no indication of
    // the outcome (UX-REVIEW #469). Keep one persistent, layout-inert live
    // region beside the swapped body and change only its message on resolution.
    // While loading it is deliberately empty so it does not duplicate the
    // shimmer's own announcement or claim success prematurely. Its 1x1 sibling
    // leaves the resolved tab content's controls fully discoverable/operable.
    return StateAnnouncer(
      message: _loading
          ? ''
          : _error != null
          ? tr('Failed to load settings')
          : tr('Settings loaded'),
      child: body,
    );
  }

  Widget _buildTab(int index) => switch (index) {
    0 => ConnectionTab(
      apiClient: widget.apiClient,
      backendService: widget.backendService,
      settingsService: _settingsService,
      settingsVersion: _settingsVersion,
      onDisconnect: widget.onDisconnect,
      onOpenSecurity: () => _goToTab(9),
    ),
    1 => ProvidersTab(
      providers: _providers,
      providerService: _providerService,
      onDelete: _deleteProvider,
      onEdit: (p) => _openProviderForm(p),
      onAdd: () => _openProviderForm(null),
      onManageModels: _manageModels,
      onToggleActive: _toggleProviderActive,
      onToggleStreaming: _toggleProviderStreaming,
    ),
    2 => ModelsTab(
      providers: _providers,
      providerService: _providerService,
      onReload: _loadProviders,
      onManageModels: _manageModels,
      onToggleActive: _toggleModelActive,
      onOpenProviders: () => _goToTab(1),
    ),
    3 => AgentsTab(
      agents: _agents,
      onDelete: _deleteAgent,
      onAdd: _addAgent,
      onEditContextWindow: _editContextWindow,
      onEditPastActions: _editPastActions,
      onToggleField: _updateAgentField,
      onLinkModel: _linkModel,
      onViewContext: _viewContext,
      onViewRuntime: _viewRuntime,
      onViewFleetRuntime: _viewFleetRuntime,
      onViewFleetStats: () => _viewFleetStats(),
      onOpenAgentSection: _openAgentSection,
    ),
    4 => AppsTab(
      apiClient: widget.apiClient,
      appService: _appService,
      agents: _agents,
      onRefresh: _loadApps,
      initialAgentId: _focusedAgentId,
      focusToken: _focusToken,
      onOpenAgentSection: _openAgentSection,
      onOpenAgents: () => _goToTab(3),
    ),
    5 => NotesTab(
      apiClient: widget.apiClient,
      agents: _agents,
      initialAgentId: _focusedAgentId,
      focusToken: _focusToken,
      onOpenAgentSection: _openAgentSection,
      onOpenAgents: () => _goToTab(3),
    ),
    6 => DiaryTab(
      apiClient: widget.apiClient,
      agents: _agents,
      initialAgentId: _focusedAgentId,
      focusToken: _focusToken,
      onOpenAgentSection: _openAgentSection,
      onOpenAgents: () => _goToTab(3),
    ),
    7 => AlarmsTab(
      apiClient: widget.apiClient,
      agents: _agents,
      initialAgentId: _focusedAgentId,
      focusToken: _focusToken,
      onOpenAgentSection: _openAgentSection,
      onOpenAgents: () => _goToTab(3),
      onOpenTime: () => _goToTab(8),
      clockVersion: _clockVersion,
    ),
    8 => TimeTab(
      apiClient: widget.apiClient,
      onClockChanged: () {
        if (mounted) setState(() => _clockVersion++);
      },
      onOpenAlarms: () => _goToTab(7),
    ),
    9 => SecurityTab(
      settingsService: _settingsService,
      apiClient: widget.apiClient,
      backendService: widget.backendService,
      onSettingsChanged: () {
        if (mounted) setState(() => _settingsVersion++);
      },
    ),
    _ => const SizedBox.shrink(),
  };

  Widget _buildSidebar() {
    final theme = Theme.of(context);
    // The 200ms width/chevron animations used to run unconditionally, so a
    // user who asked the OS to reduce motion still got a slide and a spin on
    // every collapse. Reuse the shared policy (the same one [_goToTab] uses
    // for tab switches) so both become instant under that preference, while
    // everyone else keeps the existing transition unchanged (UX-REVIEW #344).
    final motionDuration = AppMotion.reduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return Material(
      elevation: 1,
      child: AnimatedContainer(
        duration: motionDuration,
        width: _sidebarExpanded ? 200 : 56,
        color: theme.colorScheme.surfaceContainerLow,
        child: Column(
          children: [
            // The collapse affordance used to be a bare 44px InkWell with no
            // accessible name: screen readers announced an unnamed tap target
            // and the 44px height missed the 48dp minimum (UX-REVIEW #38/#67).
            // Mirror the shared widgets' pattern — one labelled, tappable
            // Semantics node with the visual icon + Tooltip excluded so the
            // action is spoken exactly once, and AppSpacing.tapTarget for the
            // hit area. The label flips with state so assistive tech knows what
            // the next tap will do.
            SizedBox(
              height: AppSpacing.tapTarget,
              child: Semantics(
                container: true,
                button: true,
                label: _sidebarExpanded ? tr('Collapse sidebar') : tr('Expand sidebar'),
                onTap: () =>
                    setState(() => _sidebarExpanded = !_sidebarExpanded),
                child: ExcludeSemantics(
                  child: Tooltip(
                    message: _sidebarExpanded
                        ? tr('Collapse sidebar')
                        : tr('Expand sidebar'),
                    child: InkWell(
                      onTap: () =>
                          setState(() => _sidebarExpanded = !_sidebarExpanded),
                      child: Container(
                        alignment: Alignment.center,
                        child: AnimatedRotation(
                          duration: motionDuration,
                          turns: _sidebarExpanded ? 0.0 : 0.5,
                          child: Icon(
                            Icons.chevron_left,
                            size: 22,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              // A scrollbar makes the overflow discoverable on a short viewport;
              // the controller is shared so [Scrollable.ensureVisible] can act on
              // it when a swipe-driven tab change selects a below-the-fold item
              // (UX-REVIEW #524).
              child: Scrollbar(
                controller: _sidebarScrollController,
                child: SingleChildScrollView(
                  controller: _sidebarScrollController,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  // A Column (rather than a lazy ListView) keeps all ten items
                  // mounted, so _revealSidebarSelection can always find the
                  // selected item's context with its GlobalKey even when it is
                  // far below the fold (#524).
                  child: Column(
                    children: [
                      for (int i = 0; i < _settingsTabs.length; i++)
                        _SidebarItem(
                          key: _sidebarItemKeys[i],
                          icon: _settingsTabs[i].icon,
                          label: tr(_settingsTabs[i].label),
                          selected: _tabController.index == i,
                          expanded: _sidebarExpanded,
                          onTap: () => _goToTab(i),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact-width navigation for the Settings shell: the same ten destinations
/// as the wide sidebar, in a modal drawer. Material 3 gives each destination a
/// 56dp (>= 48dp) tile, a visible text label, and a spoken "Tab N of 10,
/// selected" announcement, while [Scaffold] wires the AppBar hamburger button.
class _SettingsNavigationDrawer extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  const _SettingsNavigationDrawer({
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  @override
  Widget build(BuildContext context) {
    return NavigationDrawer(
      selectedIndex: selectedIndex,
      onDestinationSelected: (index) {
        // Close the modal route before animating the underlying TabBarView;
        // using this widget's own context keeps the pop scoped to the drawer.
        Navigator.of(context).pop();
        onDestinationSelected(index);
      },
      children: [
        for (final tab in _settingsTabs)
          NavigationDrawerDestination(
            icon: Icon(tab.icon),
            label: Text(tr(tab.label)),
          ),
      ],
    );
  }
}

/// Retains a Settings destination after its first visit. `TabBarView` otherwise
/// disposes off-screen pages, throwing away dropdown selections, scroll
/// positions and in-flight tab state as soon as the user moves to another tab.
class _KeepAliveTab extends StatefulWidget {
  final Widget child;

  const _KeepAliveTab({super.key, required this.child});

  @override
  State<_KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<_KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(context) {
    super.build(context);
    return widget.child;
  }
}

/// Per-agent stats, keyed by agent id. [timing]/[tokens] hold the single
/// selected window; the [timingByPeriod]/[tokensByPeriod] maps (agent id →
/// window) hold every window returned when compare mode asks the backend for
/// all default periods in one call.
class _FleetStats {
  final Map<String, TimingBreakdown> timing;
  final Map<String, PeriodTokenUsage> tokens;
  final Map<String, Map<String, TimingBreakdown>> timingByPeriod;
  final Map<String, Map<String, PeriodTokenUsage>> tokensByPeriod;
  const _FleetStats({
    required this.timing,
    required this.tokens,
    this.timingByPeriod = const {},
    this.tokensByPeriod = const {},
  });
}

/// Windows offered by the backend stats routers on the by-agent endpoints.
const _fleetStatPeriods = <String>['1h', '3h', '12h', '24h', '7d', 'all'];

/// Fleet runtime dialog with a live period selector. The runtime rows are
/// fetched once by the parent; changing the window refetches only the two
/// best-effort stats breakdowns so the user can compare short and long views
/// without leaving the overview. "Compare all periods" asks those same endpoints
/// for every backend default window in a single call each and shows all of them
/// side by side, instead of reopening the dialog once per window.
class _FleetRuntimeDialog extends StatefulWidget {
  final List<AgentRuntime> runtimes;

  /// Working alarm counts keyed by agent id. The payload's alarms_count is
  /// always 0 (backend reads the wrong app.state service name), so the parent
  /// fetches these from GET /agents/{id}/alarms before opening the dialog.
  final Map<String, int> alarmCounts;
  final Future<_FleetStats> Function(String period, {bool compare}) loadStats;
  final void Function(AgentRecord agent) onSelectAgent;

  const _FleetRuntimeDialog({
    required this.runtimes,
    required this.alarmCounts,
    required this.loadStats,
    required this.onSelectAgent,
  });

  @override
  State<_FleetRuntimeDialog> createState() => _FleetRuntimeDialogState();
}

class _FleetRuntimeDialogState extends State<_FleetRuntimeDialog> {
  String _period = '24h';
  final _customPeriodCtrl = TextEditingController();
  bool _customOpen = false;
  String? _customError;

  /// Mirrors the global FleetStatsDialog's compare mode: request every backend
  /// default window in one call per endpoint and show them side by side.
  bool _compare = false;
  _FleetStats? _stats;
  bool _loadingStats = false;

  @override
  void initState() {
    super.initState();
    _fetchStats();
  }

  @override
  void dispose() {
    _customPeriodCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchStats() async {
    final requestedPeriod = _period;
    final compare = _compare;
    setState(() => _loadingStats = true);
    final stats = await widget.loadStats(requestedPeriod, compare: compare);
    // A faster response for a newer window/mode must not overwrite this one.
    if (!mounted || _period != requestedPeriod || _compare != compare) return;
    setState(() {
      _stats = stats;
      _loadingStats = false;
    });
  }

  void _toggleCompare(bool? value) {
    if (value == null || value == _compare) return;
    setState(() => _compare = value);
    _fetchStats();
  }

  /// One timing row. Extracted so normal and compare mode share the exact same
  /// labels (including the backend's per-window `runs` count and the explicit
  /// "no data" for agents absent from a window).
  String _timingLine(String period, TimingBreakdown? timing) => timing == null
      ? tr('{0} timing: no data', [period])
      : tr('{0} timing  ·  gen {1}  ·  harness {2}  ·  wait {3}  ·  idle {4}%  ·  {5} runs', [period, timing.generatingLabel, timing.harnessLabel, timing.waitLabel, timing.idlePct.toStringAsFixed(0), timing.runs]);

  String _tokenLine(String period, PeriodTokenUsage? tokens) => tokens == null
      ? tr('{0} tokens: no data', [period])
      : tr('{0} tokens  ·  in {1}  ·  out {2}  ·  {3} runs  ·  cost \${4}', [period, tokens.inputTokens, tokens.outputTokens, tokens.runs, tokens.cost.toStringAsFixed(4)]);

  void _changePeriod(String? value) {
    if (value == null) return;
    if (value == customStatsPeriod) {
      setState(() {
        _customOpen = true;
        _customPeriodCtrl.text = _fleetStatPeriods.contains(_period)
            ? ''
            : _period;
        _customError = null;
      });
      return;
    }
    final changed = value != _period;
    setState(() {
      _customOpen = false;
      _period = value;
    });
    if (changed) _fetchStats();
  }

  void _applyCustomPeriod() {
    final text = _customPeriodCtrl.text.trim();
    if (!isValidStatsPeriod(text)) {
      setState(() => _customError = tr('Use 6h, 30d, 0.5h, or all'));
      return;
    }
    final changed = text != _period;
    setState(() {
      _customError = null;
      _customOpen = false;
      _period = text;
    });
    if (changed) _fetchStats();
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    return AlertDialog(
      title: Text(tr('Fleet Runtime Overview')),
      // UX-REVIEW: the stats reload was silent to assistive technology —
      // a window/compare change left the previous window's numbers on screen
      // behind a bare spinner, and nothing announced when fresh data arrived
      // (the same live-region class as #446/#403/#469/#478).
      content: StateAnnouncer(
        message: _loadingStats
            ? tr('Loading statistics…')
            : tr('Statistics for {0} loaded', [_period]),
        child: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // UX-REVIEW (semantics labels / narrow screens): the caption was
              // a standalone `Text` next to a bare dropdown whose only
              // accessible name was the selected value ("24h") — a screen
              // reader focusing the control heard "24h, button" with no
              // indication of what it selects (WCAG 4.1.2), and the single
              // non-wrapping Row overflowed at narrow widths / large text
              // scaling. Merge the caption into the dropdown's own actionable
              // semantics node so the control is announced as "Stats window,
              // 24h, button", and let the caption shrink rather than overflow.
              MergeSemantics(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        tr('Stats window'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    DropdownButton<String>(
                      value: _customOpen || !_fleetStatPeriods.contains(_period)
                          ? customStatsPeriod
                          : _period,
                      items: [
                        for (final period in _fleetStatPeriods)
                          DropdownMenuItem(value: period, child: Text(period)),
                        DropdownMenuItem(
                          value: customStatsPeriod,
                          child: Text(tr('Custom…')),
                        ),
                      ],
                      onChanged: _changePeriod,
                    ),
                    if (_loadingStats) ...[
                      const SizedBox(width: AppSpacing.sm),
                      SizedBox(
                        width: 14,
                        height: 14,
                        // UX-REVIEW #473: honour OS reduce motion for inline
                        // spinners (static in-progress mark instead of a loop).
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: AppMotion.resolvedProgress(context, null),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              // The by-agent routers accept a comma-separated `periods` list and
              // return every window in one response. This toggle exposes that
              // capability instead of forcing one dialog per window (the global
              // stats dialog already offers the same comparison).
              // This used to be an 18x18 `Checkbox` with
              // `materialTapTargetSize: shrinkWrap` and a disconnected sibling
              // `Text`: an 18dp hit area (far below the 48dp minimum) whose
              // semantics node was an unnamed "checkbox". The shared
              // [SettingsCheckbox] keeps the default padded >=48dp target and
              // `MergeSemantics` folds the visible label into the checkbox's own
              // actionable node, so it is spoken as "Compare all periods,
              // checkbox" and tapping the label toggles it too.
              SettingsCheckbox(
                label: tr('Compare all periods'),
                value: _compare,
                onChanged: _toggleCompare,
              ),
              if (_customOpen)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _customPeriodCtrl,
                          decoration: InputDecoration(
                            labelText: tr('Window (e.g. 6h, 30d, 0.5h, all)'),
                            errorText: _customError,
                            isDense: true,
                          ),
                          onSubmitted: (_) => _applyCustomPeriod(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _applyCustomPeriod,
                        child: Text(tr('Apply')),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              if (widget.runtimes.isEmpty)
                Text(tr('No agents configured'))
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: widget.runtimes.length,
                    itemBuilder: (ctx, i) {
                      final r = widget.runtimes[i];
                      final agentId = r.agent.agentId;
                      // Compare mode reads every window from the single per-agent
                      // response; normal mode reads only the selected window.
                      // Agents with no recorded runs in a window are absent from
                      // it, so each row shows an explicit "no data" rather than a
                      // misleading 0.
                      final statLines = <String>[
                        if (_compare)
                          for (final p in _fleetStatPeriods) ...[
                            _timingLine(p, stats?.timingByPeriod[agentId]?[p]),
                            _tokenLine(p, stats?.tokensByPeriod[agentId]?[p]),
                          ]
                        else ...[
                          _timingLine(_period, stats?.timing[agentId]),
                          _tokenLine(_period, stats?.tokens[agentId]),
                        ],
                      ];
                      // GET /agents/runtime returns `latest_diary` (the most
                      // recent entry's content, truncated to 200 chars by the
                      // router) alongside each agent's diary count. The per-agent
                      // Runtime dialog already renders it as "Latest Diary", but
                      // this fleet-wide view dropped it and showed only the count
                      // — leaving a real backend field with no surface here. Show
                      // a compact snippet on the row; the full text (and the
                      // dedicated Diary tab) stays one tap away via onSelectAgent.
                      final latestDiary = r.latestDiary;
                      final diaryLine =
                          latestDiary != null && latestDiary.trim().isNotEmpty
                          ? tr('Diary: {0}', [latestDiary.length > 120 ? '${latestDiary.substring(0, 120)}…' : latestDiary])
                          : null;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          // Match the Agents tab's three-state status display:
                          // idle is sleeping (woken by an alarm), not running.
                          //
                          // This glyph used to carry the agent's status by colour
                          // alone (`Colors.red`/`orange`/`green`), which ignored
                          // dark mode, failed contrast on some schemes and was
                          // invisible to assistive technology (UX-REVIEW #26 /
                          // the colour-only-status family). The shared [AppIcon]
                          // resolves the colour from the ambient [ColorScheme]
                          // through a semantic [StatusTone] (guaranteed contrast
                          // in light and dark), excludes the decorative glyph
                          // from the semantics tree and speaks one labelled
                          // "Status: <label>" node so state is never colour-only.
                          leading: AppIcon(
                            switch (r.agent.status) {
                              'paused' => Icons.pause_circle,
                              'idle' => Icons.nightlight_round,
                              _ => Icons.play_circle,
                            },
                            tone: switch (r.agent.status) {
                              'paused' => StatusTone.danger,
                              'idle' => StatusTone.warning,
                              _ => StatusTone.success,
                            },
                            semanticLabel:
                                tr('Status: {0}', [AppDisplayLabel.status(r.agent.status)]),
                          ),
                          title: Text(
                            r.agent.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            [
                              tr('CW {0}  ·  Notes {1}  ·  Diary {2}  ·  Alarms {3}', [r.contextWindow, r.notesCount, r.diaryCount, widget.alarmCounts[r.agent.agentId] ?? r.alarmsCount]),
                              tr('Apps {0}/{1} enabled  ·  Tabs {2}  ·  Actions {3}', [r.enabledAppsCount, r.installedAppsCount, r.openTabs.length, r.recentActions.length]),
                              ?diaryLine,
                              ...statLines,
                            ].join('\n'),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                          isThreeLine: true,
                          onTap: () => widget.onSelectAgent(r.agent),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Close')),
        ),
      ],
    );
  }
}

class _TabItem {
  final IconData icon;
  final String label;
  const _TabItem({required this.icon, required this.label});
}

class _SidebarItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool expanded;
  final VoidCallback onTap;

  const _SidebarItem({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.expanded,
    required this.onTap,
  });

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  /// The single focusable node for this destination (UX-REVIEW #303). It is
  /// owned by the [InkWell] so Flutter paints the focus highlight on it (see
  /// `InkResponse.handleFocusUpdate`) and keyboard traversal sees exactly one
  /// stop per destination. Created here so it is stable across rebuilds and
  /// disposed with the item; the stable GlobalKeys in [_sidebarItemKeys] keep
  /// the item mounted across ordinary tab-change rebuilds.
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  /// Single activation path for pointer, touch and keyboard. Requesting focus
  /// on pointer activation keeps the visual focus ring in sync with the
  /// selected tab, so a mouse user who then switches to the keyboard continues
  /// from the destination they were on.
  void _activate() {
    if (!_focusNode.hasFocus) _focusNode.requestFocus();
    widget.onTap();
  }

  /// Flutter binds Enter/Space to `ActivateIntent`, which the [InkWell] already
  /// routes to [onTap]. Only the TV / switch-access "select" key needs forwarding
  /// here. The wrapper is intentionally not focusable, so this handler never
  /// creates a second Tab stop beside the InkWell's visible focus node, and
  /// Enter/Space are not counted twice.
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.select) {
      _activate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = widget.selected
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSurfaceVariant;
    // A destination used to be ~40dp tall (10px padding + a 20px icon), with
    // its name only as a sibling `Text` and its selected state conveyed by the
    // container colour alone — screen readers announced an unnamed button and
    // could not tell which tab was active (UX-REVIEW #38/#77, and #67 for the
    // sibling collapse toggle). Follow the shared widgets' pattern: one
    // labelled, tappable Semantics node carrying `selected`, with the visual
    // icon/label and Tooltip excluded so nothing is announced twice. The
    // Container's min-height guarantees a 48dp target in both expanded and
    // icon-only (collapsed) states. The InkWell owns the one focus node
    // (UX-REVIEW #303) so a keyboard user can Tab to the destination and see
    // the focus ring; the non-focusable outer Focus only forwards the
    // "select" key and does not add a second, ring-less Tab stop.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      child: Focus(
        debugLabel: 'Settings tab ${widget.label}',
        canRequestFocus: false,
        onKeyEvent: _onKeyEvent,
        child: Semantics(
          container: true,
          button: true,
          selected: widget.selected,
          label: widget.label,
          onTap: _activate,
          child: ExcludeSemantics(
            child: Tooltip(
              message: widget.label,
              child: Material(
                color: widget.selected
                    ? theme.colorScheme.primaryContainer
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                child: InkWell(
                  focusNode: _focusNode,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
                  onTap: _activate,
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: AppSpacing.tapTarget,
                    ),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xxs,
                    ),
                    child: widget.expanded
                        ? Row(
                            children: [
                              const SizedBox(width: AppSpacing.sm),
                              Icon(widget.icon, size: 20, color: foreground),
                              const SizedBox(width: AppSpacing.sm),
                              // Deliberately left as a bare Text: the label
                              // overflow at large text scaling / mid-animation
                              // is tracked separately as UX-REVIEW #363, and its
                              // tripwire lives in a test owned by another loop.
                              Text(
                                widget.label,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: foreground,
                                ),
                              ),
                            ],
                          )
                        : Icon(widget.icon, size: 20, color: foreground),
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
