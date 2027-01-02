import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../dashboard/agent_world_screen.dart';
import '../dashboard/error_copy.dart';
import '../l10n/l10n.dart';
import '../models/model_browser.dart';
import '../models/plans_card.dart';
import '../services/api_service/agent_service.dart';
import '../services/api_service/api_client.dart';
import '../services/api_service/models.dart';
import '../services/api_service/provider_service.dart';
import 'orbit_bar.dart';
import 'orbit_choices.dart';
import 'orbit_composer.dart';
import 'orbit_drawer.dart';
import 'orbit_engine.dart';
import 'orbit_feed.dart';
import 'orbit_model.dart';
import 'orbit_options.dart';
import 'orbit_painter.dart';
import 'orbit_rewriter.dart';
import 'orbit_self.dart';
import 'orbit_world.dart';

/// The whole-screen view of all agents at work: each one a strand, twisting
/// around the middle of the screen, joined by the messages they send.
///
/// Nothing but the picture and its words is on it. A tap on a ball or a name
/// opens that agent's chain of thought and the place to write to it, a tap
/// anywhere else the settings. Whoever likes joins as a strand of their own.
class OrbitScreen extends StatefulWidget {
  const OrbitScreen({super.key, required this.apiClient});

  final ApiClient apiClient;

  @override
  State<OrbitScreen> createState() => _OrbitScreenState();
}

class _OrbitScreenState extends State<OrbitScreen>
    with SingleTickerProviderStateMixin {
  final OrbitEngine _engine = OrbitEngine();
  final OrbitBrush _brush = OrbitBrush();
  final ValueNotifier<int> _frame = ValueNotifier(0);
  late final OrbitFeed _feed = OrbitFeed(
    api: widget.apiClient,
    engine: _engine,
  );
  late final OrbitRewriter _rewriter = OrbitRewriter(
    api: widget.apiClient,
    feed: _feed,
    engine: _engine,
  );
  late final Ticker _ticker = createTicker(_tick);
  final FocusNode _focus = FocusNode();

  Duration _last = Duration.zero;
  String? _opened;
  bool _settings = false, _hint = true, _onBall = false, _still = false;
  Timer? _hintTimer;
  late final AppLifecycleListener _life;

  /// What was written to each agent but not sent yet.
  final Map<String, TextEditingController> _drafts = {};
  final TextEditingController _line = TextEditingController();

  /// Who the line below the strands writes to.
  String? _to;

  // Lowers the number of grains only while that really helps.
  double _slow = 0, _atFirst = 0;
  int _counted = 0;
  bool _settled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_brush.load());
    _feed.start();
    _rewriter.start();
    _ticker.start();
    _life = AppLifecycleListener(
      onHide: () => _rest(hidden: true),
      onShow: () => _rest(hidden: false),
    );
    _hintTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _hint = false);
    });
  }

  bool _hidden = false, _away = false;

  /// Nothing is read or played while nobody can see the view.
  void _rest({bool? hidden, bool? away}) {
    _hidden = hidden ?? _hidden;
    _away = away ?? _away;
    _feed.resting = _hidden || _away;
  }

  /// Agent World has what there is no room for here.
  Future<void> _visitWorld(String id) async {
    _rest(away: true);
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AgentWorldScreen(
          apiClient: widget.apiClient,
          agents: _feed.agents,
          initialAgentId: id,
        ),
      ),
    );
    if (mounted) _rest(away: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    _life.dispose();
    _ticker.dispose();
    _rewriter.dispose();
    _feed.dispose();
    _brush.dispose();
    _frame.dispose();
    _focus.dispose();
    _line.dispose();
    for (final draft in _drafts.values) {
      draft.dispose();
    }
    super.dispose();
  }

  void _tick(Duration now) {
    final gap = (now - _last).inMicroseconds / 1e6;
    _last = now;
    if (gap <= 0) return;
    // With reduced motion the picture stays readable but hardly moves.
    var left = math.min(.25, gap) * (_still ? .25 : 1);
    while (left > 0) {
      _engine.step(math.min(left, 1 / 30));
      left -= 1 / 30;
    }
    _frame.value++;
    _measure(gap);
  }

  /// Lowers the detail step by step while the device cannot keep up, and goes
  /// back to the finest picture when that does not make it any faster, as on a
  /// display that shows only 30 pictures a second.
  void _measure(double gap) {
    // A very long gap means the page was not shown.
    if (_settled || gap > 3) return;
    _slow += gap;
    _counted++;
    if (_counted < 45 && _slow < 1.5) return;
    final mean = _slow / _counted;
    _slow = 0;
    _counted = 0;
    if (_brush.level == 0) {
      if (mean > .027) _brush.level = 1;
      _atFirst = mean;
    } else if (mean < .045 && mean > _atFirst * .88) {
      _settled = true;
      _brush.level = 0;
    } else if (mean > .045) {
      // Only when it really stutters is it worth giving up more.
      _brush.level++;
      _settled = _brush.level == OrbitBrush.levels - 1;
    }
  }

  void _open(String? id) {
    setState(() {
      _opened = id;
      if (id != null && id != OrbitAgent.humanId) _to = id;
      _settings = false;
      _hint = false;
      _engine.rightCovered = id != null;
    });
    _rewriter.open(id == OrbitAgent.humanId ? null : id);
    if (id == null) _focus.requestFocus();
  }

  void _showSettings(bool show) {
    setState(() {
      _settings = show;
      _hint = false;
      _opened = null;
      _engine.rightCovered = false;
    });
    _rewriter.open(null);
    _focus.requestFocus();
  }

  void _tap(TapUpDetails details) {
    final hit = _engine.hit(details.localPosition);
    if (hit != null) return _open(hit.agent.id);
    if (_opened != null) return _open(null);
    _showSettings(true);
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    if (_opened != null) {
      _open(null);
    } else {
      _showSettings(!_settings);
    }
    return KeyEventResult.handled;
  }

  Color _colorOf(String id) {
    if (id == OrbitAgent.humanId) return OrbitChoices.instance.humanColor;
    final f = _engine.find(id);
    if (f == null) return const Color(0xFFACA89C);
    final rgb = f.rgb;
    return Color.fromARGB(255, rgb[0], rgb[1], rgb[2]);
  }

  static final ThemeData _theme = () {
    final base = ThemeData(
      brightness: Brightness.dark,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: const Color(0xFF8A8A8A),
            brightness: Brightness.dark,
            dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
          ).copyWith(
            surface: const Color(0xFF0B0B0C),
            onSurface: const Color(0xFFF1F0EE),
            onSurfaceVariant: const Color(0xFFA3A2A0),
          ),
    );
    return base.copyWith(
      scaffoldBackgroundColor: Colors.black,
      dialogTheme: const DialogThemeData(backgroundColor: Color(0xFF121213)),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: const Color(0xFFE6E5E2),
          selectedForegroundColor: Colors.black,
          side: const BorderSide(color: Color(0xFF3A3A3B)),
        ),
      ),
    );
  }();

  /// The agent works with the new model from its next run on, at the latest; its
  /// strand takes the colour of the new maker.
  Future<void> _chooseModel(BuildContext context, AgentRecord agent) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final service = ProviderService(widget.apiClient);
      final providers = await service.getProviders();
      if (!context.mounted) return;
      final choice = await showModelBrowser(
        context,
        service: service,
        providers: providers,
        choose: true,
        current: agent.modelRef,
        usedBy: (ref) => [
          for (final a in _feed.agents)
            if (a.modelRef == ref) a.name,
        ],
      );
      if (choice == null) return;
      final holds = choice.context;
      await AgentService(widget.apiClient).updateAgent(agent.agentId, {
        'model_ref': choice.ref,
        if (holds != null && holds < agent.contextWindow)
          'context_window': holds,
      });
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(humanErrorCopy(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _theme,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: _key,
        child: Scaffold(
          // The helix stays where it is; only the drawer makes room for a
          // keyboard.
          resizeToAvoidBottomInset: false,
          body: ListenableBuilder(
            listenable: Listenable.merge([
              _feed,
              _rewriter,
              OrbitChoices.instance,
            ]),
            builder: (context, _) => LayoutBuilder(
              builder: (context, box) {
                final size = box.biggest;
                _brush.ratio = MediaQuery.devicePixelRatioOf(context);
                final watching =
                    _opened == OrbitAgent.humanId &&
                    !OrbitChoices.instance.joined;
                _engine
                  ..focused = watching ? null : _opened
                  ..textScale = MediaQuery.textScalerOf(context).scale(1)
                  ..floor = _feed.agents.isEmpty
                      ? 0
                      : OrbitBar.roomFor(_engine.textScale) +
                            MediaQuery.paddingOf(context).bottom
                  ..layout(size);
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Semantics(
                      image: true,
                      label: tr(
                        'The agents as strands winding around each other. Lines between two strands are messages.',
                      ),
                      child: MouseRegion(
                        cursor: _onBall
                            ? SystemMouseCursors.click
                            : MouseCursor.defer,
                        onHover: (event) {
                          final on = _engine.hit(event.localPosition) != null;
                          if (on != _onBall) setState(() => _onBall = on);
                        },
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: _tap,
                          child: RepaintBoundary(
                            child: CustomPaint(
                              size: size,
                              painter: OrbitPainter(
                                engine: _engine,
                                brush: _brush,
                                style: OrbitChoices.instance.style,
                                repaint: _frame,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _frame,
                      builder: (context, _, _) => _Words(
                        engine: _engine,
                        size: size,
                        safe: MediaQuery.paddingOf(context).top,
                        onOpen: _open,
                      ),
                    ),
                    _footer(context, size),
                    _drawer(size),
                    if (_settings) _settingsPanel(context),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// How wide the drawer is. Beside the helix, never over it.
  double _drawerWidth(Size size) => _engine.tight
      ? size.width
      : (size.width / 2 - _engine.radius * 1.25 * _engine.scale - 24).clamp(
          280.0,
          400.0,
        );

  /// The line to write in, and above it what there is to know.
  Widget _footer(BuildContext context, Size size) {
    final String text;
    if (_feed.offline) {
      text = tr('The server is not responding. Trying again…');
    } else if (_feed.loaded && _feed.agents.isEmpty) {
      text = tr('No active agents yet. Create or resume one to see it here.');
    } else if (_hint) {
      text = tr(
        'Tap a ball to follow its thinking or to write to it. Tap anywhere else for settings and the way back.',
      );
    } else if (_feed.hidden > 0) {
      text = tr('{0} {0|agent|agents} not shown', [_feed.hidden]);
    } else {
      text = '';
    }
    final agents = _feed.agents;
    final to =
        agents.where((a) => a.agentId == _to).firstOrNull ?? agents.firstOrNull;
    // It stays below the middle of the helix, also beside an open drawer, and
    // gives way where there is no room beside it.
    final usual = math.max(_engine.tight ? 12.0 : 24.0, (size.width - 560) / 2);
    final beside = _opened == null
        ? usual
        : math.max(usual, _drawerWidth(size) + 16);
    final fits = size.width - 2 * beside >= 240;
    final side = fits ? beside : usual;
    final keys = MediaQuery.viewInsetsOf(context).bottom;
    final free = math.max(keys, MediaQuery.paddingOf(context).bottom);
    return AnimatedPositioned(
      duration: Duration(milliseconds: _still ? 0 : 320),
      curve: Curves.easeOutCubic,
      left: side,
      right: side,
      bottom: free + 14,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IgnorePointer(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 500),
              child: Text(
                text,
                key: ValueKey(text),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFB9B8B5),
                  fontSize: 12.5,
                  shadows: [Shadow(blurRadius: 8), Shadow(blurRadius: 14)],
                ),
              ),
            ),
          ),
          if (to != null && fits) ...[
            if (text.isNotEmpty) const SizedBox(height: 10),
            OrbitBar(
              feed: _feed,
              to: to,
              draft: _line,
              opened: _opened == to.agentId,
              colorOf: _colorOf,
              onChoose: (id) => setState(() => _to = id),
              onOpen: _open,
              onLeave: _focus.requestFocus,
            ),
          ],
        ],
      ),
    );
  }

  Widget _drawer(Size size) {
    final low = _engine.tight;
    final wide = _drawerWidth(size);
    final keys = MediaQuery.viewInsetsOf(context).bottom;
    final room = size.height - keys;
    final high = low ? math.min(size.height * .6, room - 24) : room;
    final id = _opened, self = id == OrbitAgent.humanId;
    final agent = id == null
        ? null
        : _feed.agents.where((a) => a.agentId == id).firstOrNull;
    return AnimatedPositioned(
      duration: Duration(milliseconds: _still ? 0 : 320),
      curve: Curves.easeOutCubic,
      right: agent == null && !self && !low ? -wide : 0,
      bottom: agent == null && !self && low ? -high : keys,
      width: wide,
      height: math.max(0, high),
      child: agent == null && !self
          ? const SizedBox.shrink()
          : Material(
              color: const Color(0xFF0B0B0C),
              shape: Border(
                left: low
                    ? BorderSide.none
                    : const BorderSide(color: Color(0xFF262627)),
                top: low
                    ? const BorderSide(color: Color(0xFF262627))
                    : BorderSide.none,
              ),
              child: SafeArea(
                top: !low,
                left: false,
                child: agent == null
                    ? OrbitSelfDrawer(
                        feed: _feed,
                        colorOf: _colorOf,
                        onOpen: _open,
                        onClose: () => _open(null),
                      )
                    : OrbitDrawer(
                        key: ValueKey(id),
                        name: agent.name,
                        model: (agent.modelRef ?? '').split('::').last,
                        onModel: (context) => _chooseModel(context, agent),
                        color: _colorOf(agent.agentId),
                        trail: _feed.trail(agent.agentId),
                        nameOf: _feed.nameOf,
                        colorOf: _colorOf,
                        rewordedBy: !OrbitChoices.instance.plainWords
                            ? null
                            : _rewriter
                                  .modelOf(agent.agentId)
                                  ?.split('::')
                                  .last,
                        withoutModel: _rewriter.isWithout(agent.agentId),
                        onClose: () => _open(null),
                        world: OrbitWorld(
                          runtime: _feed.runtime(agent.agentId)!,
                          onOpen: () => _visitWorld(agent.agentId),
                        ),
                        composer: OrbitComposer(
                          feed: _feed,
                          id: agent.agentId,
                          draft: _drafts[agent.agentId] ??=
                              TextEditingController(),
                          onSelf: () => _open(OrbitAgent.humanId),
                        ),
                      ),
              ),
            ),
    );
  }

  Widget _settingsPanel(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showSettings(false),
      child: ColoredBox(
        color: const Color(0xB3000000),
        child: Center(
          child: SingleChildScrollView(
            padding:
                const EdgeInsets.all(20) +
                EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
            child: GestureDetector(
              onTap: () {},
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Material(
                  color: theme.colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                    side: const BorderSide(color: Color(0xFF2A2A2B)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            tr('Cursus'),
                            style: theme.textTheme.headlineSmall,
                          ),
                        ),
                        const SizedBox(height: 20),
                        OrbitOptions(apiClient: widget.apiClient),
                        const SizedBox(height: 20),
                        PlansCard(
                          service: ProviderService(widget.apiClient),
                          onChanged: () {},
                        ),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.maybePop(context),
                              child: Text(tr('Back to the app')),
                            ),
                            FilledButton(
                              onPressed: () => _showSettings(false),
                              child: Text(tr('Back to the picture')),
                            ),
                          ],
                        ),
                      ],
                    ),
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

/// Names, current actions and messages. They move with the picture but stay
/// level, so they can always be read.
class _Words extends StatelessWidget {
  const _Words({
    required this.engine,
    required this.size,
    required this.safe,
    required this.onOpen,
  });

  final OrbitEngine engine;
  final Size size;
  final double safe;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final e = engine;
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final m in e.messages) _message(m),
        for (final s in e.stars) _starName(s),
        for (final f in e.figures)
          if (e.time >= f.inAt) _name(f),
      ],
    );
  }

  Widget _message(OrbitMessage m) {
    final e = engine, y = e.toScreen(0, OrbitEngine.top - e.depth(m), 0).dy;
    final age = e.time - m.bornAt, left = e.isLeft(m);
    final seen =
        unit((age - .5) / .7) *
        mix(
          .36,
          1,
          math.exp(-math.pow(math.max(0, age - 3.5) / 9, 1.2).toDouble()),
        ) *
        unit((size.height - math.max(24, e.floor + 24) - y) / 90) *
        mix(.3, 1, e.wake) *
        math.max(m.from.focus, m.to.focus) *
        (e.tight ? (2 * e.textsLeft - 1).abs() : 1) *
        (left || e.tight ? 1 : 1 - e.covered);
    Color dim(Color c, [double much = 1]) =>
        c.withValues(alpha: (unit(seen) * 64).round() / 64 * much);
    final away = size.width / 2 + e.radius * e.scale + e.textGap;
    final tall = 48 * e.textScale;
    return Positioned(
      key: ValueKey(m.id),
      top: y - tall / 2,
      height: tall,
      left: left ? null : away,
      right: left ? away : null,
      width: e.textWidth + e.textLine + 8,
      child: IgnorePointer(
        child: Visibility(
          visible: seen > .004,
          child: Row(
            textDirection: left ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Container(
                width: e.textLine,
                height: 1,
                color: dim(const Color(0xFFFFFFFF), .4),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '${m.from.agent.name} → ${m.to.agent.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: left ? TextAlign.right : TextAlign.left,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: dim(const Color(0xFF9C9B98)),
                        fontSize: 11,
                        height: 1.3,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        m.text,
                        maxLines: e.tight ? 2 : 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: left ? TextAlign.right : TextAlign.left,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color: dim(const Color(0xFFF1F0EE)),
                          fontSize: e.tight ? 12.5 : 14,
                          height: 1.25,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// On a phone only the star at work is named; there is no room for more.
  Widget _starName(OrbitStarFigure s) {
    final e = engine, at = e.toScreen(s.x, s.y, 0);
    final there =
        unit((e.time - s.inAt - .6) / 1.2) *
        (1 - unit((e.time - s.outAt) / 1.2)) *
        mix(e.tight ? 0 : .42, 1, s.work) *
        (s.x > 0 ? 1 - e.covered : 1);
    final width = e.tight ? 76.0 : 130.0;
    return Positioned(
      key: ValueKey(('star', s.star.id, s.inAt)),
      left:
          unit((at.dx - width / 2) / (size.width - width)) *
          (size.width - width),
      // The name makes room for what the star becomes at work.
      top: at.dy + 13 + 31 * ease(math.max(s.work, s.intro(e.time))),
      width: width,
      child: IgnorePointer(
        child: Visibility(
          visible: there > .01,
          child: Text(
            s.star.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: const Color(
                0xFFC9C8C4,
              ).withValues(alpha: (there * 64).round() / 64),
              fontSize: 11,
            ),
          ),
        ),
      ),
    );
  }

  Widget _name(OrbitFigure f) {
    final e = engine, comet = f.isComet;
    final space = e.headGap * e.scale - 14;
    final width = comet ? (e.tight ? 92.0 : 190.0) : math.min(260.0, space);
    final head = comet ? e.cometHead(f) : 0.0;
    final at = comet
        ? e.toScreen(f.side * e.cometX, head, 0)
        : e.toScreen(f.head, OrbitEngine.top, 0);
    var seen = e.nameLight(f) * mix(.5, 1, e.wake) * mix(.3, 1, f.focus);
    if (comet) {
      // Its name stands below the head, where the mark of its maker was.
      seen *= unit(1 - e.wound(f) * 8) * e.cometLight(f);
      if (!f.leaving) seen *= unit((e.time - f.inAt - OrbitEngine.show) / .8);
    }
    Color dim(Color c, [double much = 1]) =>
        c.withValues(alpha: (unit(seen) * 64).round() / 64 * much);
    final rgb = f.rgb;
    final showLine = !e.tight && f.line.isNotEmpty;
    final double left = comet
        ? (at.dx - width / 2)
              .clamp(4.0, math.max(4.0, size.width - width - 4))
              .toDouble()
        : at.dx - width / 2;
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          f.agent.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: dim(const Color(0xFFF1F0EE)),
            fontSize: e.tight ? 13.5 : 15,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        Text(
          f.isHuman ? tr('You') : f.agent.model,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: dim(const Color(0xFF9C9B98)),
            fontSize: 11,
            height: 1.5,
          ),
        ),
        if (!e.tight)
          SizedBox(
            height: 22,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              child: !showLine
                  ? const SizedBox.shrink()
                  : Row(
                      key: ValueKey((f.doing, f.line)),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          orbitSign(f.doing),
                          size: 13,
                          color: dim(
                            Color.fromARGB(255, rgb[0], rgb[1], rgb[2]),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            f.line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: dim(
                                const Color(0xFFF1F0EE),
                                mix(.55, .9, f.lit),
                              ),
                              fontSize: 13,
                              height: 1.3,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
      ],
    );
    return Positioned(
      key: ValueKey(f.agent.id),
      left: left,
      width: width,
      top: comet ? at.dy + 12 : null,
      bottom: comet
          ? null
          : math.min<double>(
              size.height - at.dy + 8,
              size.height - safe - (e.tight ? 44 : 66),
            ),
      child: Visibility(
        visible: seen > .004,
        child: Semantics(
          button: true,
          label: f.isHuman
              ? tr('Your own strand')
              : tr('Show the thinking of {0}', [f.agent.name]),
          child: InkWell(
            onTap: () => onOpen(f.agent.id),
            borderRadius: BorderRadius.circular(4),
            child: text,
          ),
        ),
      ),
    );
  }
}
