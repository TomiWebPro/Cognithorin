import 'package:flutter/material.dart';

import '../reuseable_widgets/app_selectable_text.dart';
import '../reuseable_widgets/empty_state.dart';
import '../reuseable_widgets/error_with_retry.dart';
import '../reuseable_widgets/loading_indicator.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/app_service.dart';
import '../services/api_service/models.dart';
import '../services/api_service/runtime_service.dart';
import '../theme/theme.dart';
import '../world/world_status_pane.dart';
import 'friendly_error.dart';

/// A read-only window into one agent's world.
///
/// This is an *observer*, not a control plane. It composes the panes the
/// backend can actually back today:
///
/// * world status / run honesty from `GET /agents/{agent_id}/runtime`, which
///   also carries memory counts, alarms, installed-app counts and past-action
///   excerpts ([WorldStatusPane]); panes with no backend API — live inference,
///   replayable history, approvals — are shown there as explicitly unavailable
///   rather than silently omitted;
/// * open tabs (`GET /agents/{agent_id}/tabs`) and persisted rebuilt context
///   (`GET /agents/{agent_id}/context`), side by side.
///
/// No open/execute/close-tab, command-sending or settings control is offered:
/// those need backend APIs and a security review first (issue #356 / #354),
/// and adding them here would turn an observation surface into a second source
/// of truth. Nothing fabricates a live run or an event stream.
///
/// Every backend read goes through the typed service layer ([AppService] and
/// [RuntimeService]), both of which are backed by [ApiClient]. No URI, token
/// or encryption handling is duplicated in this widget (issue #359).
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

  String? _agentId;
  List<TabRecord> _tabs = <TabRecord>[];
  AgentContext? _context;
  AgentRuntime? _runtime;
  bool _tabsLoading = false;
  bool _contextLoading = false;
  bool _runtimeLoading = false;
  String? _tabsError;
  String? _contextError;
  String? _runtimeError;
  // A slow response for a previously selected agent must not overwrite the
  // freshly loaded pane after the user switches agents (or taps Retry). Each
  // pane owns a generation so one failing pane cannot reset the other's guard.
  int _tabsGeneration = 0;
  int _contextGeneration = 0;
  int _runtimeGeneration = 0;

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
    _tabs = <TabRecord>[];
    _context = null;
    _runtime = null;
    _tabsError = null;
    _contextError = null;
    _runtimeError = null;
    _tabsLoading = false;
    _contextLoading = false;
    _runtimeLoading = false;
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final agent = _selectedAgent;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Agent World'),
        // No command/menu actions on this route: it exists to show state,
        // never to send commands or mutate the agent's world.
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ReadOnlyNotice(agentName: agent?.name ?? ''),
              const SizedBox(height: AppSpacing.md),
              if (widget.agents.isEmpty)
                const EmptyState(
                  title: 'No agents configured',
                  message: 'Create an agent in Settings to observe its world.',
                  icon: Icons.group_off_outlined,
                )
              else ...[
                Semantics(
                  label: 'Selected agent',
                  child: DropdownButtonFormField<String>(
                    initialValue: _agentId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Agent',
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
                WorldStatusPane(
                  runtime: _runtime,
                  loading: _runtimeLoading,
                  error: _runtimeError,
                  onRetry: _loadRuntime,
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
                'Observation only — tabs are listed, never opened or closed, '
                'and no commands are sent from this screen.',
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

class _ReadOnlyNotice extends StatelessWidget {
  final String agentName;

  const _ReadOnlyNotice({required this.agentName});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      label: agentName.isEmpty
          ? 'Read-only agent world observer'
          : 'Read-only observer for $agentName',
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
                        ? 'Read-only agent world observer'
                        : 'Observing $agentName',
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
      title: 'Open Tabs',
      subtitle: 'Tabs the agent currently has open',
      icon: Icons.tab,
      children: [
        if (loading)
          const LoadingIndicator.small(label: 'Loading open tabs…')
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (tabs.isEmpty)
          const EmptyState(
            title: 'No open tabs',
            message: 'The agent has no tabs open right now.',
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
      label: 'Open tab $label, app ${tab.appId}, '
          '${tab.isPersistent ? 'persistent' : 'session only'}, read only',
      child: ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
            child: Icon(Icons.tab, size: 18, color: theme.colorScheme.primary)),
        title: Text(label, style: theme.textTheme.bodyMedium),
        subtitle: Text(
          'App: ${tab.appId}  ·  Tab: ${tab.tabId}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        trailing: ExcludeSemantics(
          child: tab.isPersistent
              ? Chip(
                  avatar: const Icon(Icons.push_pin, size: 16),
                  label: Text('Persistent', style: theme.textTheme.labelSmall),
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
      title: 'Persisted Context',
      subtitle: 'What the backend last persisted for this agent',
      icon: Icons.article_outlined,
      children: [
        if (loading)
          const LoadingIndicator.small(label: 'Loading persisted context…')
        else if (error != null)
          ErrorWithRetry(message: error!, onRetry: onRetry)
        else if (value == null || value.context.trim().isEmpty)
          const EmptyState(
            title: 'No persisted context',
            message: 'The agent has not saved a context yet.',
            icon: Icons.article_outlined,
          )
        else ...[
          Text(
            'Last updated: ${AppTimeFormat.serverTime(value.lastUpdated)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          AppSelectableText(
            value.context,
            role: AppSelectableTextRole.bodyMedium,
            semanticLabel: 'Persisted agent context: ${value.context}',
          ),
        ],
      ],
    );
  }
}
