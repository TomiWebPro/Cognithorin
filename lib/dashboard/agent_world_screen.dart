import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../services/api_service/api_client.dart';
import '../services/api_service/models.dart';
import '../services/api_service/runtime_service.dart';
import '../services/api_service/run_service.dart';
import '../services/run_event_stream.dart';
import 'error_copy.dart';
import 'message_composer.dart';
import 'page_app_bar.dart';

/// The Agent World: a single surface for everything the backend knows about an
/// agent.
///
/// The dashboard used to open a counter-only dialog that reported facts such as
/// "Past Actions 15" (a retention *limit*, not a count) and hid every list the
/// runtime already ships — notes, diary, alarms, tabs, recent actions and the
/// rebuilt context. Selecting an agent must enter its world (VISION.md
/// acceptance criteria 1-3, 9), so this screen renders those real backend rows
/// instead of inventing state, and says honestly which panes the backend does
/// not expose.
class AgentWorldScreen extends StatefulWidget {
  final ApiClient apiClient;

  /// Snapshot the dashboard already holds, painted immediately. It is replaced
  /// by a fresh `/agents/{id}/runtime` response as soon as that lands, so the
  /// route never opens on a spinner when the list is already on screen.
  final AgentRuntime initialRuntime;

  const AgentWorldScreen({
    super.key,
    required this.apiClient,
    required this.initialRuntime,
  });

  @override
  State<AgentWorldScreen> createState() => _AgentWorldScreenState();
}

class _AgentWorldScreenState extends State<AgentWorldScreen> {
  late final RuntimeService _runtimeService;
  late AgentRuntime _runtime;
  // World snapshots complement the separate stream of backend run events.
  late final RunEventPoller _poller;
  List<RunEvent> _liveEvents = [];
  String? _liveError;
  final TextEditingController _goalController = TextEditingController();
  AgentRunRecord? _activeRun;
  late final RunService _runService;
  Timer? _runCheck;
  http.Client? _runStreamClient;
  String? _observedRunId;
  int _runCursor = 0;
  int _visibleRunEvents = 6;
  bool _replayedTerminalRun = false;
  final List<Map<String, dynamic>> _runEvents = [];
  String? _runObservationError;
  bool _startingRun = false;
  String? _runError;

  bool _refreshing = false;
  String? _runtimeError;

  /// 44 px minimum for the world's in-card action pills, matching the header
  /// and card controls instead of Material 3's 36 px default (UX31 §17).
  ///
  /// `VisualDensity.adaptivePlatformDensity` resolves to *compact* on Linux
  /// desktop/web and takes 8 px off a button's painted height, so a 44 px
  /// minimum still drew a 36 px pill. Pin the density to standard so the
  /// requested minimum is the height the user actually gets to tap.
  static final ButtonStyle _actionButtonStyle = OutlinedButton.styleFrom(
    minimumSize: const Size(0, 44),
    visualDensity: VisualDensity.standard,
  );

  /// History rows whose recorded content is disclosed. The runtime ships each
  /// action's full (200-char-truncated) content next to the short summary, but
  /// the world used to paint the summary alone and discard the content, so a
  /// user could not see what the agent actually read, wrote or said
  /// (findings-visual #4). Rows expand in place instead of opening another
  /// screen: the history is a chronological list, and losing your position to
  /// read one entry breaks that reading.
  final Set<int> _expandedHistory = <int>{};

  String? _context;
  String? _contextUpdatedAt;
  /// When the client last completed a context request. The backend's
  /// `last_updated` is only set once context has been rebuilt, so an empty
  /// context had no visible sign that "Check again" ran: the card stayed
  /// byte-identical (findings-visual #5). Stamp every completed request, with
  /// seconds so two checks inside the same minute still look different, so the
  /// empty state can say what the last check saw.
  String? _contextCheckedAt;
  String? _contextError;
  bool _contextLoading = true;

  /// A rebuilt context can be a multi-screen JSON dump when many tabs are open,
  /// which buried Memory, Time, Capabilities and History below ten phone
  /// screens of text (findings-visual-ux #8). Long snapshots open collapsed
  /// behind a fade and an explicit "Show full context" control, so the world
  /// stays scannable without hiding any of the agent's state.
  bool _contextExpanded = false;
  static const int _contextCollapseThreshold = 900;
  static const double _contextCollapsedMaxHeight = 240;

  @override
  void initState() {
    super.initState();
    _runtimeService = RuntimeService(widget.apiClient);
    _runService = RunService(widget.apiClient);
    _runtime = widget.initialRuntime;
    _poller = runtimePoller(
      _runtimeService,
      _runtime.agent.agentId,
      onSnapshot: (snapshot) {
        if (!mounted) return;
        setState(() {
          _runtime = snapshot;
          _runtimeError = null;
          _liveError = null;
        });
      },
      onEvents: (events) {
        if (!mounted) return;
        setState(() {
          _liveEvents = _poller.events;
          _liveError = null;
        });
      },
      onError: (e) {
        if (!mounted) return;
        setState(() {
          _liveError = humanErrorCopy(e, context: 'Live lane');
          if (_poller.lastPollAt == null) _runtimeError = _liveError;
        });
      },
    );
    _poller.start();
    _loadRuntime();
    unawaited(_observeRun());
    _loadContext();
  }

  @override
  void dispose() {
    _poller.dispose();
    _runCheck?.cancel();
    _runStreamClient?.close();
    _goalController.dispose();
    super.dispose();
  }

  Future<void> _loadRuntime() => _poller.poll();

  Future<void> _loadContext() async {
    if (mounted) {
      setState(() {
        _contextLoading = true;
        _contextError = null;
      });
    }
    try {
      final context =
          await _runtimeService.getAgentContext(_runtime.agent.agentId);
      if (!mounted) return;
      setState(() {
        _context = context['context'] as String? ?? '';
        _contextUpdatedAt = context['last_updated'] as String?;
        _contextCheckedAt = DateTime.now().toIso8601String();
        _contextExpanded = false;
        _contextLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _contextError = humanErrorCopy(e, context: 'World context');
        _contextLoading = false;
      });
    }
  }

  /// Pull-to-refresh and the app-bar action both await a reconciled poll plus a
  /// fresh context so the indicator covers real requests.
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await Future.wait([_poller.poll(), _loadContext()]);
    } finally {
      if (mounted) {
        setState(() {
          _refreshing = false;
          _liveEvents = _poller.events;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final a = _runtime.agent;
    // The world is a single centred reading column. On a wide screen the app bar
    // used the screen's leading edge (title at x≈56) while the cards began a few
    // hundred pixels further in, so the header and the content it describes sat
    // on two different left edges (VUX15-07). Move the title to the column's
    // left edge and the refresh action to its right edge once the column is
    // genuinely inset; below that width the default app bar inset is correct.
    const double worldMaxWidth = 920;
    const double pageGutter = 16;
    final double width = MediaQuery.sizeOf(context).width;
    final double columnLeft = width > worldMaxWidth + pageGutter * 2
        ? (width - worldMaxWidth) / 2
        : pageGutter;
    // Narrow screens have no column inset to shift into, so the default app bar
    // left the title one leading-button width right of the cards it heads
    // (VUX19-10). There, stack the back/refresh controls above the title so the
    // title can sit on the same 16 px edge as the cards.
    final bool stackedHeader = columnLeft <= kToolbarHeight;
    final Widget refreshAction = IconButton(
      icon: _refreshing
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      tooltip: 'Refresh agent world',
      style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
      onPressed: _refreshing ? null : _refresh,
    );
    // A fixed header colour is required by the fade below: the theme's
    // scrolled-under tint changes the bar's paint only while scrolling, so a
    // gradient matched to it would show a lighter band at one end of the
    // gesture (VUX19-11).
    final Color headerColor = theme.colorScheme.surface;
    return Scaffold(
      appBar: stackedHeader
          ? PageAppBar(
              title: a.name,
              subtitle: 'Agent World',
              inset: columnLeft,
              actions: [refreshAction],
              backgroundColor: headerColor,
              scrolledUnderElevation: 0,
            )
          : AppBar(
              // On a wide screen the column is inset by hundreds of pixels, so
              // an automatically placed back button stays pinned to the window
              // edge while everything it returns from begins at the column
              // (VUX30 §9: back at x=32, title and cards at x≈268, a 236 px
              // dead band). Give the leading slot the column's width and align
              // the button to its right edge, so the arrow lands immediately
              // left of the title it belongs to. The title then starts exactly
              // on the column's left edge like the cards below it.
              automaticallyImplyLeading: false,
              leadingWidth: columnLeft,
              leading: Align(
                alignment: Alignment.centerRight,
                child: BackButton(
                  style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                ),
              ),
              titleSpacing: 0,
              actionsPadding: EdgeInsets.only(right: columnLeft),
              backgroundColor: headerColor,
              scrolledUnderElevation: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(a.name, overflow: TextOverflow.ellipsis),
                  Text(
                    'Agent World',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              actions: [refreshAction],
            ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              // Reserve the scrim's height above the first card so the strip
              // only ever hides content that is actually scrolling under the
              // bar, never a card at rest.
              padding: const EdgeInsets.fromLTRB(
                16,
                HeaderScrim.defaultHeight,
                16,
                32,
              ),
              children: [
                Center(
                  // Bound the world to a reading column on desktop. The old
                  // detail dialog stretched one label/value row across 1,324 px.
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: worldMaxWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_runtimeError != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _InlineError(
                              message:
                                  'Could not refresh this agent\'s state. Showing the last snapshot.\n$_runtimeError',
                              onRetry: _loadRuntime,
                            ),
                          ),
                        _liveLaneCard(theme),
                        const SizedBox(height: 12),
                        _overviewCard(theme),
                        const SizedBox(height: 12),
                        _tabsCard(theme),
                        const SizedBox(height: 12),
                        _contextCard(theme),
                        const SizedBox(height: 12),
                        _memoryCard(theme),
                        const SizedBox(height: 12),
                        _scheduleCard(theme),
                        const SizedBox(height: 12),
                        _messagesCard(theme),
                        const SizedBox(height: 12),
                        _unexposedCard(theme),
                        const SizedBox(height: 12),
                        _capabilitiesCard(theme),
                        const SizedBox(height: 12),
                        _historyCard(theme),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Content that scrolls under the header is hidden behind an opaque
          // strip instead of being cut mid-glyph (VUX19-11, VUX37 §8).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: HeaderScrim(color: headerColor),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Sections
  // ---------------------------------------------------------------------------

  Widget _overviewCard(ThemeData theme) {
    final a = _runtime.agent;
    return _WorldSection(
      icon: Icons.dashboard_outlined,
      title: 'Overview',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusPill(status: a.status),
              if (a.modelRef != null)
                // A bare Chip exposed the model reference to assistive tech as
                // an unchecked checkbox (findings-visual #6): the chip carries
                // toggle-like semantics even with no callback. It is a static
                // label, so drop the chip's own node and speak it as a fact.
                Semantics(
                  label: 'Model ${a.modelRef}',
                  container: true,
                  child: ExcludeSemantics(
                    child: Chip(
                      avatar: const Icon(Icons.memory, size: 16),
                      label: Text(a.modelRef!),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _FactRow(label: 'Agent ID', value: a.agentId),
          _FactRow(label: 'Context window', value: '${a.contextWindow} tokens'),
          _FactRow(
            label: 'Past action limit',
            value: '${a.maxPastActions}',
            // Keep the retention explanation out of the value: at 360 px the
            // parenthetical pushed "15 (retained by the backend)" onto two
            // lines, so this one row broke the label/value column while the
            // rows above stayed on one line (VUX59 §9). The muted second line
            // below the value keeps the number on its own line at every width.
            note: 'Retained by the backend',
          ),
          if (a.backupModelRef != null)
            _FactRow(label: 'Backup model', value: a.backupModelRef!),
        ],
      ),
    );
  }

  Widget _liveLaneCard(ThemeData theme) {
    final run = _activeRun;
    final isRunning = run != null && !run.isTerminal;
    final status = run == null
        ? 'No run yet'
        : switch (run.status) {
            'running' when run.cancelRequested => 'Stopping',
            'running' => 'Running',
            'completed' => 'Completed',
            'cancelled' => 'Cancelled',
            'failed' => 'Failed',
            'timeout' => 'Timed out',
            'budget' => 'Token budget reached',
            'max_turns' => 'Turn limit reached',
            _ => run.status.replaceAll('_', ' '),
          };
    final colors = theme.colorScheme;
    final failed = run?.status == 'failed' || run?.status == 'timeout';
    final statusBackground = failed
        ? colors.errorContainer
        : isRunning
        ? colors.primaryContainer
        : colors.surfaceContainerHigh;
    final statusForeground = failed
        ? colors.onErrorContainer
        : isRunning
        ? colors.onPrimaryContainer
        : colors.onSurfaceVariant;
    return _WorldSection(
      icon: Icons.sensors,
      title: 'Run activity',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: statusBackground,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        status,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: statusForeground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (run != null && run.goal.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(run.goal, style: theme.textTheme.titleMedium),
                  ],
                  if (run?.error case final String error
                      when error.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      error,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ],
                  if (isRunning) ...[
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: run.cancelRequested ? null : _cancelRun,
                      icon: const Icon(Icons.stop, size: 18),
                      label: Text(
                        run.cancelRequested
                            ? 'Cancellation requested'
                            : 'Cancel run',
                      ),
                      style: _actionButtonStyle,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_runObservationError != null) ...[
            const SizedBox(height: 10),
            _InlineError(
              message: _runObservationError!,
              onRetry: _restartRunObservation,
            ),
          ],
          if (_runEvents.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Timeline', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            for (final event in _runEvents.reversed.take(_visibleRunEvents))
              _runEventTile(theme, event),
            if (_visibleRunEvents < _runEvents.length)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _visibleRunEvents += 12),
                  icon: const Icon(Icons.expand_more),
                  label: Text(
                    'Show older events (${_runEvents.length - _visibleRunEvents})',
                  ),
                ),
              ),
          ] else if (isRunning && _runObservationError == null) ...[
            const SizedBox(height: 10),
            const _Note('Waiting for the first run event.'),
          ],
          if (!isRunning) ...[
            const SizedBox(height: 14),
            if (_runError != null) ...[
              Text(
                _runError!,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
              ),
              const SizedBox(height: 8),
            ],
            TextField(
              controller: _goalController,
              enabled: !_startingRun,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Goal for this agent',
                hintText: 'Summarise the open tabs',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _startingRun ? null : _startRun,
                icon: _startingRun
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow, size: 18),
                label: Text(_startingRun ? 'Starting…' : 'Start run'),
                style: _actionButtonStyle,
              ),
            ),
          ],
          if (isRunning && _runError != null)
            Text(
              _runError!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
            ),
          if (_liveError != null || _liveEvents.isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('World snapshot changes'),
              subtitle: _poller.lastPollAt == null
                  ? null
                  : Text(
                      'Last checked ${_clockTime(_poller.lastPollAt!.toIso8601String())}',
                    ),
              expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_liveError != null)
                  _InlineError(message: _liveError!, onRetry: _loadRuntime),
                for (final event in _liveEvents.reversed.take(5))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_liveIcon(event.kind), size: 18),
                    title: Text(event.summary),
                    subtitle: Text(_clockTime(event.at.toIso8601String())),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _runEventTile(ThemeData theme, Map<String, dynamic> event) {
    final data = event['data'] is Map<String, dynamic>
        ? event['data'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final type = event['type'];
    final (label, icon) = switch (type) {
      'run_started' => ('Run started', Icons.play_circle_outline),
      'run_ended' => ('Run ended', Icons.flag_outlined),
      'turn_started' => ('Turn started', Icons.arrow_forward),
      'turn_ended' => ('Turn ended', Icons.check_circle_outline),
      'inference_started' => ('Inference started', Icons.psychology_outlined),
      'inference_finished' => ('Inference finished', Icons.psychology_outlined),
      'tool_finished' => ('Tool finished', Icons.build_outlined),
      'cancelled' => ('Run cancelled', Icons.stop_circle_outlined),
      'error' => ('Run error', Icons.error_outline),
      _ => (
        type?.toString().replaceAll('_', ' ') ?? 'Run event',
        Icons.circle_outlined,
      ),
    };
    final timestamp = event['ts'];
    final details = <String>[
      if (timestamp is num && timestamp.isFinite)
        _clockTime(
          DateTime.fromMillisecondsSinceEpoch(
            (timestamp * 1000).round(),
            isUtc: true,
          ).toIso8601String(),
        ),
      if (data['turn'] case final int turn) 'Turn $turn',
      for (final key in ['provider', 'model', 'app_id', 'status'])
        if (data[key] case final String value when value.isNotEmpty)
          value.replaceAll('_', ' '),
      if (data['output_tokens'] case final int tokens) '$tokens output tokens',
      if (data['ok'] == false) 'Failed',
    ];
    return ExpansionTile(
      key: ValueKey(event['seq']),
      dense: true,
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(left: 12, right: 12, bottom: 10),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      leading: Icon(
        icon,
        size: 20,
        color: type == 'error' || data['ok'] == false
            ? theme.colorScheme.error
            : theme.colorScheme.primary,
      ),
      title: Text(label),
      subtitle: details.isEmpty ? null : Text(details.join(' · ')),
      children: [
        SelectableText(
          '#${event['seq']}\n${const JsonEncoder.withIndent('  ').convert(data)}',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _tabsCard(ThemeData theme) {
    final tabs = _runtime.openTabs;
    return _WorldSection(
      icon: Icons.tab,
      title: 'Open tabs',
      trailing: Text('${tabs.length}', style: theme.textTheme.labelLarge),
      child: tabs.isEmpty
          ? const _EmptyState(
              icon: Icons.tab_unselected,
              title: 'No open tabs',
              hint:
                  'Tabs appear here after the agent opens an installed app. '
                  'The rebuilt context is assembled from them on the next turn.',
            )
          : Column(
              children: [
                for (final tab in tabs) _tabTile(tab),
              ],
            ),
    );
  }

  /// One open-tab row.
  ///
  /// The backend's internal system tabs carry routing keys such as
  /// `__past_actions__` and often no label, so the card used to lead with an
  /// opaque id (`1166ku`) and repeat the routing key in the subtitle
  /// (VUX68 §4). Humanise the app key for display — a generic transformation,
  /// not a per-app lookup — and keep the raw tab id and app id on the
  /// subtitle so nothing is hidden.
  Widget _tabTile(TabRecord tab) {
    final label = tab.tabLabel?.trim() ?? '';
    final appName = _humanAppName(tab.appId);
    final title = label.isEmpty ? _capitalise(appName) : label;
    final details = 'tab ${tab.tabId} · $appName'
        '${tab.isPersistent ? ' · persistent' : ''}';
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.web_asset, size: 20),
      title: Text(title, overflow: TextOverflow.ellipsis),
      subtitle: Text(details, overflow: TextOverflow.ellipsis),
    );
  }

  /// `__past_actions__` → `past actions`; an id with no separators is shown
  /// as-is so an unknown app is still traceable to its backend key.
  static String _humanAppName(String appId) {
    final trimmed = appId.replaceAll(RegExp(r'^_+|_+$'), '');
    final words =
        trimmed.split('_').where((w) => w.isNotEmpty).join(' ');
    return words.isEmpty ? appId : words;
  }

  static String _capitalise(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

  Widget _contextCard(ThemeData theme) {
    return _WorldSection(
      icon: Icons.description_outlined,
      title: 'Rebuilt context',
      trailing: _contextLoading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      child: _contextLoading
          ? const _Note('Loading the context the agent last saw…')
          : _contextError != null
              ? _InlineError(message: _contextError!, onRetry: _loadContext)
              : (_context ?? '').isEmpty
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _EmptyState(
                          icon: Icons.description_outlined,
                          title: 'No rebuilt context yet',
                          hint:
                              'The backend assembles context from the agent\'s '
                              'tabs, notes and past actions when it runs its '
                              'next turn.',
                        ),
                        if (_contextCheckedAt != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Checked ${_clockTime(_contextCheckedAt)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _loadContext,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Check again'),
                            style: _actionButtonStyle,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_contextUpdatedAt != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Last rebuilt ${_humanTime(_contextUpdatedAt)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        _contextBlock(theme, _context!),
                        if (_context!.length > _contextCollapseThreshold)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: TextButton.icon(
                              onPressed: () => setState(
                                () => _contextExpanded = !_contextExpanded,
                              ),
                              icon: Icon(
                                _contextExpanded
                                    ? Icons.expand_less
                                    : Icons.expand_more,
                                size: 18,
                              ),
                              label: Text(
                                _contextExpanded
                                    ? 'Collapse context'
                                    : 'Show full context '
                                        '(${_context!.length} chars)',
                              ),
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                visualDensity: VisualDensity.standard,
                              ),
                            ),
                          ),
                        if (_runtime.openTabs.isNotEmpty &&
                            _context!.toLowerCase().contains('tabs: none open'))
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.info_outline,
                                  size: 16,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'Stale — this snapshot was rebuilt before '
                                    'the current open tabs. The agent rebuilds '
                                    'context on its next turn.',
                                    style:
                                        theme.textTheme.labelSmall?.copyWith(
                                      color:
                                          theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _loadContext,
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Refresh context'),
                            style: _actionButtonStyle,
                          ),
                        ),
                      ],
                    ),
    );
  }

  /// The rebuilt-context panel. Long snapshots are clipped to a readable
  /// height with a fade at the cut and a control that reveals the whole text,
  /// so the block is bounded on a phone while the full state stays one tap
  /// away (never hidden, per VISION.md complete observability).
  ///
  /// While collapsed the text is not scrollable. A height-bounded
  /// [SelectableText] is itself a scroll viewport, so a wheel or drag over the
  /// panel used to scroll *inside* the fade without moving the page: the top
  /// then painted a line cut through its glyphs with no fade of its own
  /// (VUX68 §3). The collapsed block is a preview, not a scroller — the page
  /// scrolls and "Show full context" reveals the rest.
  Widget _contextBlock(ThemeData theme, String text) {
    final collapsible = text.length > _contextCollapseThreshold;
    final collapsed = collapsible && !_contextExpanded;
    final body = SelectableText(
      text,
      style: const TextStyle(fontSize: 13, height: 1.5),
      scrollPhysics:
          collapsed ? const NeverScrollableScrollPhysics() : null,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRect(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: collapsed ? _contextCollapsedMaxHeight : double.infinity,
          ),
          child: collapsed
              ? ShaderMask(
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black,
                      Colors.black,
                      Colors.transparent,
                    ],
                    stops: [0, 0.86, 1],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: body,
                )
              : body,
        ),
      ),
    );
  }

  Widget _memoryCard(ThemeData theme) {
    final notes = _runtime.notes;
    return _WorldSection(
      icon: Icons.psychology_outlined,
      title: 'Memory',
      trailing: Text(
        'Notes ${_runtime.notesCount} · Diary ${_runtime.diaryCount}',
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Notes', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          if (notes.isEmpty)
            const _EmptyState(
              icon: Icons.note_outlined,
              title: 'No notes',
              hint: 'Notes the agent keeps are listed here.',
            )
          else
            for (final note in notes)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      note.title.isEmpty ? 'Untitled note' : note.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      note.content,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    if (note.createdAt != null)
                      Text(
                        _humanTime(note.createdAt),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
          const Divider(),
          Text('Latest diary', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          if (_runtime.latestDiary == null)
            const _EmptyState(
              icon: Icons.book_outlined,
              title: 'No diary entries',
              hint: 'The agent writes a diary entry after its turns.',
            )
          else
            Text(
              _runtime.latestDiary!,
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
            ),
          if (_runtime.notesCount > notes.length)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Showing ${notes.length} of ${_runtime.notesCount} notes.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _scheduleCard(ThemeData theme) {
    final alarms = _runtime.alarms;
    return _WorldSection(
      icon: Icons.alarm,
      title: 'Time and schedule',
      trailing: Text(
        '${alarms.length} ${alarms.length == 1 ? 'alarm' : 'alarms'}',
        style: theme.textTheme.labelMedium,
      ),
      child: alarms.isEmpty
          ? const _EmptyState(
              icon: Icons.alarm_off,
              title: 'No active alarms',
              hint:
                  'Agent-time and real-time alarms appear here once they are '
                  'created for this agent.',
            )
          : Column(
              children: [
                for (final alarm in alarms)
                  // A plain ListTile centres its leading icon against the
                  // whole two-line title, which dropped the clock to the
                  // message's second line once a long alarm wrapped. A row
                  // with a top-aligned icon keeps it beside the first line.
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          // Keep one icon language: the card header, the
                          // capabilities rows and the rest of the world use
                          // 2 px outline glyphs, so a filled hourglass beside
                          // the outline clock read as an emoji (VUX65 §4).
                          alarm.timeType == 'real'
                              ? Icons.schedule
                              : Icons.hourglass_empty,
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                alarm.message.isEmpty
                                    ? 'Alarm'
                                    : alarm.message,
                                // A one-line cap cut a long alarm message to
                                // "Visual check alarm — verify this long
                                // message re…" at 390 px with no way to read
                                // the rest, and two lines still ended in an
                                // ellipsis for a real reminder. An alarm is
                                // the agent's own text, so it wraps in full
                                // rather than hiding when it must fire.
                                softWrap: true,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_humanTime(alarm.alarmTime)} · '
                                '${alarm.timeType} time'
                                '${alarm.triggered ? ' · triggered' : ''}',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  /// Human messaging (issue #354): the agent can talk through the
  /// communication apps, so the world offers the same path to the user.
  ///
  /// The composer drives the scoped human-action gateway — the same install
  /// gate, handler `execute`, validation, auth and messaging as agent
  /// communication — for `agent_mail` / `agent_chat` only. Non-communication
  /// tools stay observe-only and are never offered.
  Widget _messagesCard(ThemeData theme) {
    return _WorldSection(
      icon: Icons.forum_outlined,
      title: 'Messages',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Send and read agent mail and chat as this agent, through the '
            'same backend path the agent itself uses. Delivery status and '
            'the resulting world changes are shown with each message.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: _actionButtonStyle,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Open message composer'),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => MessageComposerScreen(
                    apiClient: widget.apiClient,
                    agentId: _runtime.agent.agentId,
                    agentName: _runtime.agent.name,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// Panes the vision requires that this backend does not expose yet.
  ///
  /// The world used to jump from Time and schedule straight to Capabilities, so
  /// mailbox, tasks, confirmations, tool-call detail and errors had no presence
  /// at all and the screen looked complete when it was not. VISION.md principle
  /// 2 says every unseen state is "visible or explicitly marked unavailable",
  /// so each pane is listed with a literal "Not exposed" badge and the reason,
  /// and the card says plainly that the absence is in the API, not the agent.
  Widget _unexposedCard(ThemeData theme) {
    // "No message or thread endpoint exists" was false: the backend catalog
    // ships apps whose manifest exposes message tools (Agent Mail and similar),
    // so messaging can exist without a core mailbox endpoint. Say where it
    // would come from and what is actually true of this agent, instead of
    // denying the capability the Apps tab demonstrates two taps away
    // (VUX19-16 / VISION §4).
    return _WorldSection(
      icon: Icons.visibility_off_outlined,
      title: 'Not exposed by this backend',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _UnexposedRow(
            icon: Icons.inbox_outlined,
            title: 'Mailbox',
            detail:
                'There is no built-in mailbox endpoint. Messaging comes from '
                'installed apps that carry message tools — use Messages above '
                'to read and send as this agent.',
          ),
          const _UnexposedRow(
            icon: Icons.checklist_outlined,
            title: 'Tasks and progress',
            detail:
                'The backend exposes no task list, so progress is not shown '
                'here rather than being invented.',
          ),
          const _UnexposedRow(
            icon: Icons.fact_check_outlined,
            title: 'Confirmations',
            detail:
                'No confirmation gate is exposed, so a dangerous tool request '
                'cannot be approved or denied from this screen.',
          ),
          const _UnexposedRow(
            icon: Icons.build_outlined,
            title: 'Tool-call detail',
            detail:
                'Run activity shows tool completion. Full parameters, results '
                'and retry history are not yet available here.',
          ),
          const _UnexposedRow(
            icon: Icons.error_outline,
            title: 'Error history',
            detail:
                'Errors from the observed run appear in Run activity. A separate '
                'runtime error history is unavailable.',
          ),
          const SizedBox(height: 2),
          Text(
            // Keep the close inside three 390 px lines: the old wording
            // stranded `them.` alone at 1440, and a longer rewrite stranded
            // `endpoints.` alone at 390 (VUX31-14). This length ends on a
            // multi-word final line at both widths.
            'These panes are not part of the backend\'s core contract. '
            'Messaging arrives through installed apps; the other panes '
            'appear when the API exposes them.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _capabilitiesCard(ThemeData theme) {
    final total = _runtime.installedAppsCount;
    final enabled = _runtime.enabledAppsCount;
    return _WorldSection(
      icon: Icons.extension_outlined,
      title: 'Capabilities',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _FactRow(label: 'Installed apps', value: '$total'),
          _FactRow(label: 'Enabled apps', value: '$enabled'),
          const SizedBox(height: 6),
          Text(
            total == 0
                ? 'This agent has no apps installed, so it cannot execute app '
                    'actions. Install and enable apps in Settings › Apps.'
                : enabled == 0
                    ? 'Apps are installed but none are enabled, so they are not '
                        'in the agent\'s context. Enable them in Settings › Apps.'
                    : 'Enabled apps contribute their tools, tabs and settings to '
                        'this agent. Inspect or configure them in Settings › Apps.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _observeRun() async {
    if (!mounted || _runStreamClient != null) return;
    final client = http.Client();
    _runStreamClient = client;
    final agentId = _runtime.agent.agentId;
    try {
      final run = await _runService.latestRun(agentId);
      if (!mounted || _runStreamClient != client) return;
      if (run != null) {
        setState(() {
          _activeRun = run;
          _runObservationError = null;
          if (_observedRunId != run.runId) {
            _observedRunId = run.runId;
            _runCursor = 0;
            _visibleRunEvents = 6;
            _runEvents.clear();
            _replayedTerminalRun = false;
          }
        });
        if (!_replayedTerminalRun) {
          await for (final event in _runService.events(agentId, run.runId,
              afterSeq: _runCursor, client: client)) {
            if (!mounted || _runStreamClient != client) return;
            final seq = event['seq'];
            if (event['v'] != 1 || seq is! int || seq <= _runCursor ||
                event['run_id'] != run.runId || event['agent_id'] != agentId) {
              continue;
            }
            setState(() {
              _runCursor = seq;
              _runEvents.add(event);
              if (_runEvents.length > 1000) _runEvents.removeAt(0);
            });
          }
          if (mounted && _runStreamClient == client && run.isTerminal) {
            _replayedTerminalRun = true;
          }
        }
      } else {
        setState(() => _runObservationError = null);
      }
    } catch (error) {
      if (mounted && _runStreamClient == client) {
        setState(() => _runObservationError =
            humanErrorCopy(error, context: 'Run activity'));
      }
    } finally {
      client.close();
      if (mounted && _runStreamClient == client) {
        _runStreamClient = null;
        _runCheck?.cancel();
        _runCheck = Timer(const Duration(seconds: 2), _observeRun);
      }
    }
  }

  void _restartRunObservation() {
    _runCheck?.cancel();
    _runStreamClient?.close();
    _runStreamClient = null;
    unawaited(_observeRun());
  }

  Future<void> _startRun() async {
    if (_startingRun || (_activeRun != null && !_activeRun!.isTerminal)) return;
    final goal = _goalController.text.trim();
    if (goal.isEmpty) {
      setState(() => _runError = 'Enter a goal for the agent to run.');
      return;
    }
    setState(() {
      _startingRun = true;
      _runError = null;
    });
    try {
      final run = await _runService.startRun(_runtime.agent.agentId, goal: goal);
      if (!mounted) return;
      setState(() => _activeRun = run);
      _restartRunObservation();
    } catch (e) {
      if (!mounted) return;
      setState(() => _runError = humanErrorCopy(e, context: 'Agent run'));
    } finally {
      if (mounted) setState(() => _startingRun = false);
    }
  }

  Future<void> _cancelRun() async {
    final run = _activeRun;
    if (run == null || run.isTerminal) return;
    try {
      final cancelled = await RunService(widget.apiClient)
          .cancelRun(_runtime.agent.agentId, run.runId);
      if (!mounted) return;
      if (_activeRun?.runId == run.runId && !_activeRun!.isTerminal) {
        setState(() => _activeRun = cancelled);
      }
      await _poller.poll();
    } catch (e) {
      if (!mounted) return;
      setState(() => _runError = humanErrorCopy(e, context: 'Cancel run'));
    }
  }

  Widget _historyCard(ThemeData theme) {
    final actions = _runtime.recentActions;
    final limit = _runtime.agent.maxPastActions;
    return _WorldSection(
      icon: Icons.history,
      title: 'History',
      trailing: Text(
        '${actions.length} of limit $limit',
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      child: actions.isEmpty
          ? const _EmptyState(
              icon: Icons.history_toggle_off,
              title: 'No recorded actions yet',
              hint:
                  'Past actions are written by the agent runtime after a turn '
                  'and rendered here oldest first.',
            )
          : Column(
              children: [
                for (var i = 0; i < actions.length; i++)
                  _historyRow(theme, actions[i], i),
              ],
            ),
    );
  }

  /// One history entry: role chip, summary, timestamp, and — when the runtime
  /// sent content that differs from the summary — an in-place content
  /// disclosure (findings-visual #4). The whole row is the target so the
  /// affordance is never just a 20 px chevron.
  Widget _historyRow(ThemeData theme, RecentAction action, int index) {
    final summary = action.summary.isNotEmpty ? action.summary : action.content;
    final content = action.content.trim();
    final hasDetail = content.isNotEmpty && content != summary.trim();
    final expanded = _expandedHistory.contains(index);
    final muted = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: hasDetail
            ? () => setState(() {
                  if (!_expandedHistory.remove(index)) {
                    _expandedHistory.add(index);
                  }
                })
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    // The role pill used to size itself to its label, so every
                    // summary began at a different x (`user` 38 px, `assistant`
                    // 66 px) and the timeline read as a ragged column. A floor
                    // on the pill width lines the summaries up while still
                    // letting an unexpectedly long role grow instead of being
                    // clipped (VUX65 §10).
                    constraints: const BoxConstraints(minWidth: 68),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      action.role.isEmpty ? 'action' : action.role,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(summary, style: theme.textTheme.bodyMedium),
                        if (action.createdAt != null)
                          Text(_humanTime(action.createdAt), style: muted),
                      ],
                    ),
                  ),
                  if (hasDetail)
                    Tooltip(
                      message:
                          expanded ? 'Hide action content' : 'Show action content',
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                ],
              ),
              if (hasDetail && expanded)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Recorded content',
                        style: muted?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        content,
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.45),
                      ),
                      if (content.length >= 200) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Truncated by the backend at 200 characters.',
                          style: muted,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Formatting helpers
  // ---------------------------------------------------------------------------

  /// Local wall-clock time with seconds, for "Checked …" feedback where two
  /// checks can land in the same minute.
  static String _clockTime(String? raw) {
    final parsed = raw == null ? null : DateTime.tryParse(raw);
    if (parsed == null) return '';
    final local = parsed.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  /// Render a backend ISO timestamp as readable local time.
  ///
  /// The old dialogs printed `2026-11-27T18:12:47.696352+00:00` (raw, with
  /// microseconds) or wrapped it into five lines at narrow widths. Anything
  /// unparseable (e.g. agent-time alarm strings) is shown verbatim.
  static String _humanTime(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) return raw;
    final local = parsed.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${months[local.month - 1]} ${local.day}, ${local.year} · $hh:$mm';
  }
}

// -----------------------------------------------------------------------------
// Shared pieces
// -----------------------------------------------------------------------------

IconData _liveIcon(String kind) {
  switch (kind) {
    case 'status_changed':
      return Icons.info_outline;
    case 'tabs_changed':
      return Icons.tab;
    case 'memory_changed':
      return Icons.psychology_outlined;
    case 'alarms_changed':
      return Icons.alarm;
    case 'capabilities_changed':
      return Icons.extension_outlined;
    default:
      return Icons.sensors;
  }
}
String _statusLabel(String status) {  switch (status) {
    case 'active':
      return 'Active';
    case 'paused':
      return 'Paused';
    case 'idle':
      return 'Idle';
    default:
      return status;
  }
}

class _WorldSection extends StatelessWidget {
  final IconData icon;
  final String title;
  final Widget? trailing;
  final Widget child;

  const _WorldSection({
    required this.icon,
    required this.title,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) => Row(
                children: [
                  Icon(icon, size: 20, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * 0.45,
                      ),
                      child: trailing!,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      ),
    );
  }
}

class _FactRow extends StatelessWidget {
  final String label;
  final String value;

  /// Optional muted line under the value for a short qualifier that would
  /// otherwise make the value wrap (for example a retention limit's origin).
  final String? note;

  const _FactRow({required this.label, required this.value, this.note});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A fixed label column keeps each value next to its label. The old
          // `Expanded` + end-aligned value pushed the two ends of a 920 px card
          // apart (~850 px of empty space between "Agent ID" and "Flp2V1"), so
          // the rows read as unrelated fragments instead of a label/value pair.
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  style: theme.textTheme.bodySmall,
                ),
                if (note != null)
                  Text(
                    note!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String status;

  const _StatusPill({required this.status});

  Color _dot(String status) {
    switch (status) {
      case 'active':
        return Colors.green;
      case 'paused':
        return Colors.red;
      case 'idle':
        return Colors.orange;
      default:
        return Colors.grey;
    }
  }

  /// Same contrast pair the dashboard card uses: the saturated hue is fine for
  /// the dot but fails as 12 px text on the pale pill.
  Color _text(String status, Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    switch (status) {
      case 'active':
        return isDark ? const Color(0xFFA5D6A7) : const Color(0xFF1B5E20);
      case 'paused':
        return isDark ? const Color(0xFFEF9A9A) : const Color(0xFFB71C1C);
      case 'idle':
        return isDark ? const Color(0xFFFFCC80) : const Color(0xFF8A4B00);
      default:
        return isDark ? const Color(0xFFE0E0E0) : const Color(0xFF424242);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dot = _dot(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: dot.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            _statusLabel(status),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _text(status, theme.brightness),
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final String text;

  const _Note(this.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      text,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        height: 1.4,
      ),
    );
  }
}

/// One vision-required pane the backend does not expose, labelled as such.
class _UnexposedRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String detail;

  const _UnexposedRow({
    required this.icon,
    required this.title,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: theme.colorScheme.outline),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // `Wrap` keeps the badge beside the title on desktop and lets it
                // drop to its own line at 390 px instead of squeezing the name.
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'Not exposed',
                        style: theme.textTheme.labelSmall?.copyWith(
                          // `onSurfaceVariant` on `surfaceContainerHighest`
                          // measured 4.11:1 — below the 4.5:1 AA floor for this
                          // ~11 px uppercase badge. The badge is the honesty
                          // marker for "this client has no data here", so it
                          // must be readable: use the full-contrast text
                          // colour on the same quiet chip fill.
                          color: theme.colorScheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String hint;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.hint,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 22, color: theme.colorScheme.outline),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  hint,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _InlineError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline,
                  size: 18, color: theme.colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onRetry,
              child: const Text('Retry'),
            ),
          ),
        ],
      ),
    );
  }
}
