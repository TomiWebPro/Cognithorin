import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../dashboard/error_copy.dart';
import '../l10n/l10n.dart';
import '../services/api_service/catalog.dart';
import '../services/api_service/provider_service.dart';

/// Lets agents answer on a subscription the user has already. ChatGPT is signed
/// in to on OpenAI's own page; Claude answers through Claude Code, where the
/// user signs in. Nothing is shown where the server knows no subscriptions or
/// the user may not set them up.
class PlansCard extends StatefulWidget {
  const PlansCard({super.key, required this.service, required this.onChanged});

  final ProviderService service;

  /// Called when a provider was added.
  final VoidCallback onChanged;

  @override
  State<PlansCard> createState() => _PlansCardState();
}

class _PlansCardState extends State<PlansCard> {
  Plans? _plans;
  Object? _failed;
  bool _busy = false;

  /// OpenAI's page, when the server could not open it itself.
  String? _page;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    _again?.cancel();
    try {
      final plans = await widget.service.getPlans();
      if (!mounted) return;
      final before = _plans;
      setState(() => _plans = plans);
      if (plans.chatGpt.waiting) {
        _again = Timer(const Duration(seconds: 2), _look);
        return;
      }
      _page = null;
      if (before != null && before.chatGpt.waiting && plans.chatGpt.ready) {
        widget.onChanged();
      }
    } catch (error) {
      // Older servers do not know the question, and not everyone may ask it.
      debugPrint('No subscriptions: $error');
      if (mounted && (_plans?.chatGpt.waiting ?? false)) {
        _again = Timer(const Duration(seconds: 4), _look);
      }
    }
  }

  Future<void> _do(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _failed = null;
    });
    try {
      await work();
      await _look();
    } catch (error) {
      if (mounted) setState(() => _failed = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn({bool otherAccount = false}) => _do(() async {
    final page = await widget.service.signInToChatGpt(
      otherAccount: otherAccount,
    );
    _page = page.opened ? null : page.url;
  });

  @override
  Widget build(BuildContext context) {
    final plans = _plans, failed = _failed, page = _page;
    if (plans == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final gpt = plans.chatGpt, claude = plans.claudeCode;
    final problem = _problem(gpt);
    Widget button(String text, Future<void> Function() press) =>
        TextButton(onPressed: _busy ? null : press, child: Text(text));
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Use your subscription'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            _Plan(
              name: 'ChatGPT',
              about: gpt.waiting
                  ? tr('Finish signing in in the browser')
                  : gpt.ready
                  ? gpt.account ?? tr('Signed in')
                  : tr('Agents work on your plan'),
              quiet: quiet,
              action: gpt.waiting
                  ? button(tr('Open it again'), _signIn)
                  : gpt.ready
                  ? button(
                      tr('Sign out'),
                      () => _do(widget.service.signOutOfChatGpt),
                    )
                  : button(tr('Continue with ChatGPT'), _signIn),
            ),
            if (problem != null && !gpt.waiting)
              _Beside(
                children: [
                  Text(
                    problem,
                    style: quiet?.copyWith(color: theme.colorScheme.error),
                  ),
                  if (gpt.otherAccount)
                    button(
                      tr('Use this account'),
                      () => _signIn(otherAccount: true),
                    ),
                ],
              ),
            if (page != null && gpt.waiting)
              _Beside(
                children: [
                  Text(
                    tr(
                      'Open the address in a browser on the computer Cognithor runs on.',
                    ),
                    style: quiet,
                  ),
                  button(
                    tr('Copy'),
                    () => Clipboard.setData(ClipboardData(text: page)),
                  ),
                ],
              ),
            _Plan(
              name: 'Claude Code',
              about: !claude.installed
                  ? tr('Not installed on this computer')
                  : !claude.signedIn
                  ? tr('Sign in there first: {0}', ['claude auth login'])
                  : !claude.onPlan
                  ? tr('Signed in with an API key, not with a plan')
                  : claude.account ?? tr('Signed in'),
              quiet: quiet,
              action: claude.signedIn && claude.provider == null
                  ? button(
                      tr('Connect'),
                      () => _do(() async {
                        await widget.service.connectClaudeCode();
                        widget.onChanged();
                      }),
                    )
                  : claude.signedIn
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(tr('Connected'), style: quiet),
                    )
                  : button(tr('Check again'), () => _do(() async {})),
            ),
            if (failed != null)
              Text(
                humanErrorCopy(failed),
                style: quiet?.copyWith(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  static String? _problem(PlanStatus gpt) {
    final said = gpt.problem;
    if (gpt.signedIn && !gpt.allowed || (said ?? '').contains('not allowed')) {
      return tr('ChatGPT was not allowed to share the plan');
    }
    if (said == null) return null;
    if (gpt.otherAccount) return tr('That is another ChatGPT account');
    if (said.contains('in time')) {
      return tr('The sign-in was not finished in time');
    }
    return tr('The sign-in did not work. Try again.');
  }
}

class _Plan extends StatelessWidget {
  const _Plan({
    required this.name,
    required this.about,
    required this.quiet,
    required this.action,
  });

  final String name, about;
  final TextStyle? quiet;
  final Widget action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: _Beside(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: Theme.of(context).textTheme.bodyMedium),
            Text(about, style: quiet),
          ],
        ),
        action,
      ],
    ),
  );
}

/// A text and its button at the other end of the line, or below the text where
/// the line is too short for both.
class _Beside extends StatelessWidget {
  const _Beside({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 48, minWidth: double.infinity),
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runAlignment: WrapAlignment.center,
      spacing: 8,
      children: children,
    ),
  );
}
