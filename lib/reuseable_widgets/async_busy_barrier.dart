import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'loading_indicator.dart';

/// Freezes an interactive region (typically a form) while an async action is
/// in flight.
///
/// Across the audit the same data-loss pattern kept appearing in the save
/// screens: `_saving` gates only the Save button, while every field, toggle,
/// Test/Delete control and FAB stays live (provider_form #476,
/// model_management #475). A user who types, tests or deletes a row while the
/// POST/PUT is in flight sees one state on screen but persists another — the
/// record was snapshotted before the `await`, so the last edits are silently
/// discarded. Crucially, `onPressed: null` on the button cannot stop this:
/// a `TextFormField` that already has focus keeps accepting keystrokes for the
/// whole duration of the request.
///
/// [AsyncBusyBarrier] fixes the whole class in one place:
///
///  * [AbsorbPointer] swallows every pointer/tap event for [child] while
///    [busy], so no field, switch, icon button or FAB can be used mid-write;
///  * [ExcludeFocus] makes the subtree unfocusable while [busy] and *unfocuses*
///    whatever was focused the moment it flipped — the one thing a nulled
///    `onPressed` cannot do, and the reason a focused field otherwise keeps
///    taking input during the request. It is a no-op while idle;
///  * a themed scrim + [LoadingIndicator] visibly explains why the form is
///    frozen (so sighted users do not think the app hung). Colours come from
///    [ColorScheme] for light/dark correctness and the indicator honours the
///    shared reduce-motion policy;
///  * a dedicated 1×1 live-region sibling announces [message] as [busy] turns
///    true, without wrapping [child] in `ExcludeSemantics` (which would strip
///    every control from the semantics tree) — the same technique as
///    `StateAnnouncer`. The form's own semantics stay intact and readable.
///
/// The [child] is a normal subtree whose layout and semantics are preserved;
/// while idle the barrier adds no visual footprint. Place it around the form
/// body and drive [busy] from the screen's saving flag, e.g.:
///
/// ```dart
/// AsyncBusyBarrier(
///   busy: _saving,
///   message: 'Saving…',
///   child: Form(key: _formKey, child: ListView(/* fields */)),
/// )
/// ```
///
/// This is the shared, accessible freeze mechanism those fixes need; the
/// remaining work on #475/#476 (rebuilding the record from current controller
/// values after the await, `Map.from` copies, nulling the AppBar/FAB
/// callbacks) stays with `fe-settings`.
class AsyncBusyBarrier extends StatelessWidget {
  const AsyncBusyBarrier({
    super.key,
    required this.busy,
    required this.message,
    required this.child,
    this.semanticLabel,
  }) : assert(message != '', 'message must not be empty');

  /// Whether the action is currently in flight. When true [child] cannot be
  /// reached by pointer or keyboard and the busy scrim is shown.
  final bool busy;

  /// The visible status phrase shown on the scrim while [busy], e.g.
  /// 'Saving…' or 'Testing connection…'.
  final String message;

  /// The content to freeze. Its layout and its own semantics are untouched.
  final Widget child;

  /// Optional friendlier phrase for the live-region announcement. Defaults to
  /// [message].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Stack(
      // Default StackFit.loose lets the child size itself within the incoming
      // constraints; the scrim then fills exactly the area the child occupies.
      children: [
        ExcludeFocus(
          excluding: busy,
          child: AbsorbPointer(absorbing: busy, child: child),
        ),
        if (busy) ...[
          Positioned.fill(
            child: ExcludeSemantics(
              // The scrim and its spinner are decorative; the announcement is
              // carried by the dedicated live-region sibling below so there is
              // exactly one coherent spoken message.
              child: ColoredBox(
                color: colors.scrim.withValues(alpha: 0.4),
                child: Center(
                  child: Card(
                    color: colors.surfaceContainerHigh,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
                      side: BorderSide(color: colors.outlineVariant),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      child: LoadingIndicator(
                        label: message,
                        message: message,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        // A 1×1 live-region sibling, always present so changing `busy` yields
        // one announcement. It is deliberately NOT an ExcludeSemantics parent
        // of [child] (that would remove the form's controls from the semantics
        // tree). A non-zero box is required: a zero-size node is dropped from
        // the semantics tree entirely.
        Positioned(
          left: 0,
          top: 0,
          child: Semantics(
            container: true,
            liveRegion: true,
            label: busy ? (semanticLabel ?? message) : '',
            child: const SizedBox(width: 1, height: 1),
          ),
        ),
      ],
    );
  }
}
