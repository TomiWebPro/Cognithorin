import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../reuseable_widgets/app_selectable_text.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/alarm_service.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/diary_service.dart';
import '../world/agent_history_screen.dart';
import '../world/player_screen.dart';
import '../services/api_service/models.dart';
import '../services/api_service/note_service.dart';
import '../services/api_service/runtime_service.dart';
import '../services/api_service/time_service.dart';
import '../theme/theme.dart';
import '../world/capabilities_pane.dart';
import '../world/capability_shelf_pane.dart';
import '../world/memory_pane.dart';
import '../world/time_alarms_pane.dart';
import '../world/world_status_pane.dart';
import 'friendly_error.dart';
import 'message_composer.dart';
import 'run_activity_pane.dart';

/// Observes one agent's backend state and exposes bounded run and messaging
/// actions through the typed services.
class AgentWorldScreen extends StatefulWidget {
  final ApiClient apiClient;
  final List<AgentRecord> agents;
  final String? initialAgentId;

  const AgentWorldScreen({
    super.key,
    required this.apiClient,
    required this.agents,
    this.initialAgentId,
  });

  @override
  State<AgentWorldScreen> createState() => _AgentWorldScreenState();
}

class _AgentWorldScreenState extends State<AgentWorldScreen> {
  late final AppService _appService = AppService(widget.apiClient);
  late final RuntimeService _runtimeService = RuntimeService(widget.apiClient);
  late final NotesService _notesService = NotesService(widget.apiClient);
  late final DiaryService _diaryService = DiaryService(widget.apiClient);
  late final TimeService _timeService = TimeService(widget.apiClient);
  late final AlarmService _alarmService = AlarmService(widget.apiClient);

  String? _agentId;
  List<TabRecord> _tabs = <TabRecord>[];
  AgentContext? _context;
  AgentRuntime? _runtime;
  List<NoteRecord> _notes = <NoteRecord>[];
  List<DiaryEntry> _diary = <DiaryEntry>[];
  TimeConfig? _timeConfig;
  List<AlarmRecord> _alarms = <AlarmRecord>[];
  List<AgentAppRecord> _installedApps = <AgentAppRecord>[];
  List<AppRecord> _catalogApps = <AppRecord>[];
  // Declared config schemas are keyed by app id and fetched only for this
  // agent's installations, through AppService.getAppConfigSchema. Each read
  // carries the installation generation so a late a1 schema cannot overwrite
  // b2's after an agent switch or a retry.
  Map<String, AppConfigSchema> _declaredSchemas = <String, AppConfigSchema>{};
  Map<String, String> _schemaErrors = <String, String>{};
  Set<String> _schemaLoading = <String>{};
  bool _tabsLoading = false;
  bool _contextLoading = false;
  bool _runtimeLoading = false;
  bool _notesLoading = false;
  bool _diaryLoading = false;
  bool _timeLoading = false;
  bool _alarmsLoading = false;
  bool _installedLoading = false;
  bool _catalogLoading = false;
  String? _tabsError;
  String? _contextError;
  String? _runtimeError;
  String? _notesError;
  String? _diaryError;
  String? _timeError;
  String? _alarmsError;
  String? _installedError;
  String? _catalogError;
  // A slow response for a previously selected agent must not overwrite the
  // freshly loaded pane after the user switches agents (or taps Retry). Each
  // pane owns a generation so one failing pane cannot reset the other's guard.
  int _tabsGeneration = 0;
  int _contextGeneration = 0;
  int _runtimeGeneration = 0;
  int _notesGeneration = 0;
  int _diaryGeneration = 0;
  int _timeGeneration = 0;
  int _alarmsGeneration = 0;
  int _installedGeneration = 0;
  int _catalogGeneration = 0;

  @override
  void initState() {
    super.initState();
    _agentId = _pickAgent(widget.initialAgentId);
    if (_agentId != null) _loadAll();
  }

  @override
  void didUpdateWidget(AgentWorldScreen old) {
    super.didUpdateWidget(old);
    final exists = _agentId != null &&
        widget.agents.any((a) => a.agentId == _agentId);
    final requested = widget.initialAgentId;
    if (requested != null &&
        requested != old.initialAgentId &&
        widget.agents.any((a) => a.agentId == requested)) {
      // A parent hand-off (e.g. from a dashboard card) wins over the current
      // selection, but a user's own dropdown change is not overwritten by a
      // rebuild that happens to carry the old initial id.
      _selectAgent(requested);
      return;
    }
    if (!exists) {
      final next = _pickAgent(null);
      if (next != null) {
        _selectAgent(next);
      } else {
        _clearPanes();
      }
    }
  }

  String? _pickAgent(String? preferred) {
    if (widget.agents.isEmpty) return null;
    if (preferred != null &&
        widget.agents.any((a) => a.agentId == preferred)) {
      return preferred;
    }
    return widget.agents.first.agentId;
  }

  AgentRecord? get _selectedAgent {
    final id = _agentId;
    if (id == null) return null;
    for (final agent in widget.agents) {
      if (agent.agentId == id) return agent;
    }
    return null;
  }

  void _clearPanes() {
    _tabsGeneration++;
    _contextGeneration++;
    _runtimeGeneration++;
    _notesGeneration++;
    _diaryGeneration++;
    _timeGeneration++;
    _alarmsGeneration++;
    _installedGeneration++;
    _catalogGeneration++;
    _tabs = <TabRecord>[];
    _context = null;
    _runtime = null;
    _notes = <NoteRecord>[];
    _diary = <DiaryEntry>[];
    _timeConfig = null;
    _alarms = <AlarmRecord>[];
    _installedApps = <AgentAppRecord>[];
    _catalogApps = <AppRecord>[];
    _declaredSchemas = <String, AppConfigSchema>{};
    _schemaErrors = <String, String>{};
    _schemaLoading = <String>{};
    _tabsError = null;
    _contextError = null;
    _runtimeError = null;
    _notesError = null;
    _diaryError = null;
    _timeError = null;
    _alarmsError = null;
    _installedError = null;
    _catalogError = null;
    _tabsLoading = false;
    _contextLoading = false;
    _runtimeLoading = false;
    _notesLoading = false;
    _diaryLoading = false;
    _timeLoading = false;
    _alarmsLoading = false;
    _installedLoading = false;
    _catalogLoading = false;
  }

  void _selectAgent(String id) {
    if (id == _agentId) return;
    if (!mounted) return;
    setState(() {
      _agentId = id;
      _clearPanes();
    });
    _loadAll();
  }

  void _loadAll() {
    _loadTabs();
    _loadContext();
    _loadRuntime();
    _loadNotes();
    _loadDiary();
    _loadTime();
    _loadAlarms();
    _loadInstalledApps();
    _loadCatalog();
  }

  Future<void> _loadTabs() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_tabsGeneration;
    if (mounted) {
      setState(() {
        _tabsLoading = true;
        _tabsError = null;
      });
    }
    try {
      final tabs = await _appService.getAgentTabs(agentId);
      if (!mounted || generation != _tabsGeneration) return;
      setState(() {
        _tabs = tabs;
        _tabsLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _tabsGeneration) return;
      setState(() {
        _tabsError = friendlyFetchError(e);
        _tabsLoading = false;
      });
    }
  }

  Future<void> _loadContext() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_contextGeneration;
    if (mounted) {
      setState(() {
        _contextLoading = true;
        _contextError = null;
      });
    }
    try {
      final context = await _runtimeService.getAgentContextTyped(agentId);
      if (!mounted || generation != _contextGeneration) return;
      setState(() {
        _context = context;
        _contextLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _contextGeneration) return;
      setState(() {
        _contextError = friendlyFetchError(e);
        _contextLoading = false;
      });
    }
  }

  /// Loads the backend's aggregate world snapshot (`GET /agents/{id}/runtime`)
  /// through [RuntimeService]. The runtime summary also backfills alarms from
  /// the owner-scoped alarms endpoint inside the service, so no alarm URI is
  /// assembled here. This pane reports only what the backend actually returns;
  /// it never synthesises a live run or an event stream.
  Future<void> _loadRuntime() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_runtimeGeneration;
    if (mounted) {
      setState(() {
        _runtimeLoading = true;
        _runtimeError = null;
      });
    }
    try {
      final runtime = await _runtimeService.getAgentRuntime(agentId);
      if (!mounted || generation != _runtimeGeneration) return;
      setState(() {
        _runtime = runtime;
        _runtimeLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _runtimeGeneration) return;
      setState(() {
        _runtimeError = friendlyFetchError(e);
        _runtimeLoading = false;
      });
    }
  }

  /// Reads the agent's persisted notes through [NotesService]
  /// (`GET /agents/{id}/notes`). Its own generation guard keeps a slow response
  /// from a previous agent from overwriting the newly selected one.
  Future<void> _loadNotes() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_notesGeneration;
    if (mounted) {
      setState(() {
        _notesLoading = true;
        _notesError = null;
      });
    }
    try {
      final notes = await _notesService.getNotes(agentId);
      if (!mounted || generation != _notesGeneration) return;
      setState(() {
        _notes = notes;
        _notesLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _notesGeneration) return;
      setState(() {
        _notesError = friendlyFetchError(e);
        _notesLoading = false;
      });
    }
  }

  /// Reads the agent's diary entries through [DiaryService]
  /// (`GET /agents/{id}/diary`). Independent of notes so one failing tier can
  /// be retried without discarding the other.
  Future<void> _loadDiary() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_diaryGeneration;
    if (mounted) {
      setState(() {
        _diaryLoading = true;
        _diaryError = null;
      });
    }
    try {
      final diary = await _diaryService.getDiary(agentId);
      if (!mounted || generation != _diaryGeneration) return;
      setState(() {
        _diary = diary;
        _diaryLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _diaryGeneration) return;
      setState(() {
        _diaryError = friendlyFetchError(e);
        _diaryLoading = false;
      });
    }
  }

  /// Reads the simulated clock mapping through [TimeService]
  /// (`GET /time/config`). The config is global rather than per-agent, but it
  /// still gets its own generation guard so a slow read cannot overwrite a
  /// retry or a later pane reset.
  Future<void> _loadTime() async {
    final generation = ++_timeGeneration;
    if (mounted) {
      setState(() {
        _timeLoading = true;
        _timeError = null;
      });
    }
    try {
      final config = await _timeService.getConfig();
      if (!mounted || generation != _timeGeneration) return;
      setState(() {
        _timeConfig = config;
        _timeLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _timeGeneration) return;
      setState(() {
        _timeError = friendlyFetchError(e);
        _timeLoading = false;
      });
    }
  }

  /// Reads the selected agent's alarms through [AlarmService]
  /// (`GET /agents/{id}/alarms`). This is an independent snapshot for the
  /// alarms pane; [RuntimeService] separately backfills its own count so the
  /// status pane and this pane can each retry without disturbing the other.
  Future<void> _loadAlarms() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_alarmsGeneration;
    if (mounted) {
      setState(() {
        _alarmsLoading = true;
        _alarmsError = null;
      });
    }
    try {
      final alarms = await _alarmService.getAlarms(agentId);
      if (!mounted || generation != _alarmsGeneration) return;
      setState(() {
        _alarms = alarms;
        _alarmsLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _alarmsGeneration) return;
      setState(() {
        _alarmsError = friendlyFetchError(e);
        _alarmsLoading = false;
      });
    }
  }

  /// Reads the selected agent's installation rows through [AppService]
  /// (`GET /agents/{id}/apps`). Own generation guard: a slow a1 response must
  /// not overwrite the installation list after the user switches to b2.
  Future<void> _loadInstalledApps() async {
    final agentId = _agentId;
    if (agentId == null) return;
    final generation = ++_installedGeneration;
    if (mounted) {
      setState(() {
        _installedLoading = true;
        _installedError = null;
      });
    }
    try {
      final apps = await _appService.getAgentApps(agentId);
      if (!mounted || generation != _installedGeneration) return;
      setState(() {
        _installedApps = apps;
        _installedLoading = false;
      });
      _loadDeclaredSettings(apps);
    } catch (e) {
      if (!mounted || generation != _installedGeneration) return;
      setState(() {
        _installedError = friendlyFetchError(e);
        _installedLoading = false;
      });
    }
  }

  /// Project each installation's manifest-declared config fields from the
  /// backend's own `GET /apps/{app_id}/config-schema` via [AppService]. No field
  /// is invented locally: an app with no declared fields says so, and a failed
  /// read is named instead of silently dropping the surface. Reads are tied to
  /// the installation generation, so switching agents or retrying the list
  /// discards late results from the previous snapshot.
  Future<void> _loadDeclaredSettings(List<AgentAppRecord> apps) async {
    if (apps.isEmpty || !mounted) return;
    final generation = _installedGeneration;
    setState(() {
      _schemaLoading = apps.map((app) => app.appId).toSet();
      _schemaErrors = <String, String>{};
    });
    await Future.wait(
      apps.map((app) => _loadOneDeclaredSchema(app.appId, generation)),
    );
  }

  Future<void> _loadOneDeclaredSchema(String appId, int generation) async {
    try {
      final schema = await _appService.getAppConfigSchema(appId);
      if (!mounted || generation != _installedGeneration) return;
      setState(() {
        _schemaLoading = Set<String>.from(_schemaLoading)..remove(appId);
        _declaredSchemas = Map<String, AppConfigSchema>.from(_declaredSchemas)
          ..[appId] = schema;
        _schemaErrors = Map<String, String>.from(_schemaErrors)..remove(appId);
      });
    } catch (e) {
      if (!mounted || generation != _installedGeneration) return;
      setState(() {
        _schemaLoading = Set<String>.from(_schemaLoading)..remove(appId);
        _schemaErrors = Map<String, String>.from(_schemaErrors)
          ..[appId] = friendlyFetchError(e);
      });
    }
  }

  /// Reads the global app catalog through the same [AppService]
  /// (`GET /apps/all`), using `all: true` so an installed app whose source is
  /// unavailable still resolves to a catalog row and is reported honestly
  /// instead of silently disappearing from the pane. This snapshot is global,
  /// but it has its own generation guard so a pane reset (agent switch or
  /// retry) cannot leave a stale catalog behind.
  Future<void> _loadCatalog() async {
    final generation = ++_catalogGeneration;
    if (mounted) {
      setState(() {
        _catalogLoading = true;
        _catalogError = null;
      });
    }
    try {
      final apps = await _appService.getApps(all: true);
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _catalogApps = apps;
        _catalogLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _catalogGeneration) return;
      setState(() {
        _catalogError = friendlyFetchError(e);
        _catalogLoading = false;
      });
    }
  }

  void _open(Widget screen) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screen));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final agent = _selectedAgent;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Agent World')),
        actions: [
          if (agent != null) ...[
            IconButton(
              tooltip: tr('History'),
              icon: const Icon(Icons.history),
              onPressed: () => _open(AgentHistoryScreen(
                apiClient: widget.apiClient,
                agentId: agent.agentId,
                agentName: agent.name,
              )),
            ),
            IconButton(
              tooltip: tr('Write as yourself'),
              icon: const Icon(Icons.person_outline),
              onPressed: () => _open(PlayerScreen(
                apiClient: widget.apiClient,
                agentId: agent.agentId,
                agentName: agent.name,
              )),
            ),
          ],
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ObserverNotice(agentName: agent?.name ?? ''),
              const SizedBox(height: AppSpacing.md),
              if (widget.agents.isEmpty)
                EmptyState(
                  title: tr('No agents configured'),
                  message: tr('Create an agent in Settings to observe its world.'),
                  icon: Icons.group_off_outlined,
                )
              else ...[
                Semantics(
                  label: tr('Selected agent'),
                  child: DropdownButtonFormField<String>(
                    initialValue: _agentId,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: tr('Agent'),
                      border: OutlineInputBorder(),
                    ),
                    items: widget.agents
                        .map((a) => DropdownMenuItem<String>(
                              value: a.agentId,
                              child: Text(
                                '${a.name} (${a.agentId})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) _selectAgent(value);
                    },
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (_agentId case final String agentId) ...[
                  RunActivityPane(
                    key: ValueKey(agentId),
                    agentId: agentId,
                    apiClient: widget.apiClient,
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                WorldStatusPane(
                  runtime: _runtime,
                  loading: _runtimeLoading,
                  error: _runtimeError,
                  onRetry: _loadRuntime,
                ),
                const SizedBox(height: AppSpacing.md),
                MemoryPane(
                  notes: _notes,
                  notesLoading: _notesLoading,
                  notesError: _notesError,
                  onRetryNotes: _loadNotes,
                  diary: _diary,
                  diaryLoading: _diaryLoading,
                  diaryError: _diaryError,
                  onRetryDiary: _loadDiary,
                  // Past actions are embedded in the runtime snapshot, which
                  // World Status also reads. Reuse that one typed read instead
                  // of inventing a second history fetch or a duplicate row.
                  pastActions: _runtime?.recentActions ?? <RecentAction>[],
                  pastActionsLoading: _runtimeLoading,
                  pastActionsError: _runtimeError,
                  onRetryPastActions: _loadRuntime,
                ),
                const SizedBox(height: AppSpacing.md),
                TimeAlarmsPane(
                  timeConfig: _timeConfig,
                  timeLoading: _timeLoading,
                  timeError: _timeError,
                  onRetryTime: _loadTime,
                  alarms: _alarms,
                  alarmsLoading: _alarmsLoading,
                  alarmsError: _alarmsError,
                  onRetryAlarms: _loadAlarms,
                ),
                const SizedBox(height: AppSpacing.md),
                CapabilitiesPane(
                  installedApps: _installedApps,
                  installedLoading: _installedLoading,
                  installedError: _installedError,
                  onRetryInstalled: _loadInstalledApps,
                  catalogApps: _catalogApps,
                  catalogLoading: _catalogLoading,
                  catalogError: _catalogError,
                  onRetryCatalog: _loadCatalog,
                  declaredSchemas: _declaredSchemas,
                  schemaErrors: _schemaErrors,
                  schemaLoading: _schemaLoading,
                ),
                const SizedBox(height: AppSpacing.md),
                CapabilityShelfPane(
                  catalogApps: _catalogApps,
                  catalogLoading: _catalogLoading,
                  catalogError: _catalogError,
                  installedApps: _installedApps,
                  installedLoading: _installedLoading,
                  installedError: _installedError,
                ),
                const SizedBox(height: AppSpacing.md),
                _MessagesCard(
                  apiClient: widget.apiClient,
                  agentId: _agentId,
                  agentName: agent?.name ?? '',
                ),
                const SizedBox(height: AppSpacing.md),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final panes = <Widget>[
                      _TabsPane(
                        tabs: _tabs,
                        loading: _tabsLoading,
                        error: _tabsError,
                        onRetry: _loadTabs,
                      ),
                      _ContextPane(
                        contextValue: _context,
                        loading: _contextLoading,
                        error: _contextError,
                        onRetry: _loadContext,
                      ),
                    ];
                    if (constraints.maxWidth < 720) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          panes.first,
                          const SizedBox(height: AppSpacing.md),
                          panes.last,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: panes.first),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(child: panes.last),
                      ],
                    );
                  },
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              Text(
                tr('Observation only — tabs are listed, never opened or closed. Mail and chat can be sent through the message composer, which uses the same human-action gateway as the agent.'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ObserverNotice extends StatelessWidget {
  final String agentName;

  const _ObserverNotice({required this.agentName});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: agentName.isEmpty
          ? tr('Agent world observer')
          : tr('Observer for {0}', [agentName]),
      child: ExcludeSemantics(
        child: Card(
          color: theme.colorScheme.primaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                Icon(Icons.visibility,
                    color: theme.colorScheme.onPrimaryContainer),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    agentName.isEmpty
                        ? tr('Agent world observer')
                        : tr('Observing {0}', [agentName]),
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PaneCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Widget> children;

  const _PaneCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall),
                      Text(subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          )),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _MessagesCard extends StatelessWidget {
  final ApiClient apiClient;
  final String? agentId;
  final String agentName;

  const _MessagesCard({
    required this.apiClient,
    required this.agentId,
    required this.agentName,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = agentId;
    return _PaneCard(
      title: tr('Messages'),
      subtitle: tr('Agent mail and chat through the human-action gateway'),
      icon: Icons.forum_outlined,
      children: [
        Text(
          tr('Send and read agent mail and chat as this agent, through the same backend path the agent itself uses. Delivery status and the resulting world changes are shown with each message.'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          icon: const Icon(Icons.edit_outlined),
          label: Text(tr('Open message composer')),
          onPressed: id == null
              ? null
              : () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MessageComposerScreen(
                        apiClient: apiClient,
                        agentId: id,
                        agentName: agentName,
                      ),
                    ),
                  );
                },
        ),
      ],
    );
  }
}

class _TabsPane extends StatelessWidget {
  final List<TabRecord> tabs;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  const _TabsPane({
    required this.tabs,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return _PaneCard(
      title: tr('Open Tabs'),
      subtitle: tr('Tabs the agent currently has open'),
      icon: Icons.tab,
      children: [
        if (loading)
          LoadingIndicator.small(label: tr('Loading open tabs…'))
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (tabs.isEmpty)
          EmptyState(
            title: tr('No open tabs'),
            message: tr('The agent has no tabs open right now.'),
            icon: Icons.inbox_outlined,
          )
        else
          ...tabs.map((tab) => _TabRow(tab: tab)),
      ],
    );
  }
}

/// Read-only row. A tab is described by its label, app id and persistence;
/// there is no open, execute, close or persistence-toggle control here.
class _TabRow extends StatelessWidget {
  final TabRecord tab;

  const _TabRow({required this.tab});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = (tab.tabLabel != null && tab.tabLabel!.trim().isNotEmpty)
        ? tab.tabLabel!
        : (tab.appId.isNotEmpty ? tab.appId : tab.tabId);
    return Semantics(
      container: true,
      label: tr('Open tab {0}, app {1}, {2}, read only', [label, tab.appId, tab.isPersistent ? tr('persistent') : tr('session only')]),
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
            child: Icon(Icons.tab, size: 18, color: theme.colorScheme.primary)),
        title: Text(label, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          tr('App: {0}  ·  Tab: {1}', [tab.appId, tab.tabId]),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: ExcludeSemantics(
          child: tab.isPersistent
              ? Chip(
                  avatar: const Icon(Icons.push_pin, size: 16),
                  label: Text(tr('Persistent'), style: theme.textTheme.labelSmall),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _ContextPane extends StatelessWidget {
  final AgentContext? contextValue;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  const _ContextPane({
    required this.contextValue,
    required this.loading,
    required this.error,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = contextValue;
    return _PaneCard(
      title: tr('Persisted Context'),
      subtitle: tr('What the backend last persisted for this agent'),
      icon: Icons.article_outlined,
      children: [
        if (loading)
          LoadingIndicator.small(label: tr('Loading persisted context…'))
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (value == null || value.context.trim().isEmpty)
          EmptyState(
            title: tr('No persisted context'),
            message: tr('The agent has not saved a context yet.'),
            icon: Icons.article_outlined,
          )
        else ...[
          Text(
            tr('Last updated: {0}', [AppTimeFormat.serverTime(value.lastUpdated)]),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSelectableText(
            value.context,
            role: AppSelectableTextRole.bodyMedium,
            semanticLabel: tr('Persisted agent context: {0}', [value.context]),
          ),
        ],
      ],
    );
  }
}
