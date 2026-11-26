import 'package:flutter/material.dart';

/// Announces a changing async *state* message to assistive technology without
/// altering the layout or the semantics of the content it wraps.
///
/// Several screens swap a whole region as a request resolves — a shimmer/spinner
/// becomes a list, an empty state, or an error. Those swaps are silent to screen
/// readers: the "Loading…" live region simply disappears and nothing announces
/// that loading finished or whether it succeeded (dashboard's shimmer → list
/// swap, #446, and the agent-context dialog's spinner → content/error swap,
/// #403; the individual state widgets' own arrival announcements cover the
/// *other* direction but not this one).
///
/// The obvious fix — wrapping the swapped region in a single labelled
/// `Semantics(liveRegion: true)` node with its visuals `ExcludeSemantics`-wrapped
/// — is actively harmful here: the resolved content is full of interactive
/// cards, buttons and links, and excluding its visuals removes every one of
/// those controls from the semantics tree, so the content can be announced but
/// no longer *operated*. Moving focus is equally brittle when the target is
/// rebuilt on every state change.
///
/// [StateAnnouncer] instead overlays a **dedicated, 1×1 live-region sibling**
/// beside the content:
///
///  * only [message] is spoken (as a labelled `liveRegion`), so changing it as
///    the state changes produces exactly one coherent announcement — e.g.
///    "Loading dashboard…" → "Dashboard loaded" / "No agents configured" —
///    with no focus move and no dependence on which branch is currently built;
///  * the [child] is a separate, normal subtree whose own semantics are left
///    completely untouched, so every control inside it stays discoverable and
///    actionable;
///  * a [Stack] with [StackFit.passthrough] means the child receives the exact
///    incoming constraints and the announcer adds no visual size, padding or
///    clipping — the wrapper is layout-inert.
///
/// Place it once around the region that changes, and derive [message] from the
/// current state, e.g.:
///
/// ```dart
/// StateAnnouncer(
///   message: _loading
///       ? 'Loading dashboard…'
///       : _error != null
///           ? 'Failed to load dashboard'
///           : _runtimes.isEmpty
///               ? 'No agents configured'
///               : 'Dashboard loaded',
///   child: _loading ? const DashboardShimmer() : _buildContent(),
/// )
/// ```
///
/// This is a non-interactive, layout-inert wrapper: it adds no tap target of
/// its own. Adopted by the Settings shell (#469) and the dashboard body (#446);
/// per-screen adoption for the remaining sites (notably the agent-context
/// dialog's swap, #403) stays with each owning dept.
class StateAnnouncer extends StatelessWidget {
  const StateAnnouncer({
    super.key,
    required this.message,
    required this.child,
  });

  /// The current state phrase, e.g. 'Loading…', 'Dashboard loaded',
  /// 'No agents configured' or 'Failed to load'. Changing this value updates
  /// the live region and announces the new state exactly once.
  final String message;

  /// The content whose layout and semantics are preserved verbatim.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      // Pass the parent's constraints straight through to the content so the
      // announcer never changes how the child sizes or lays itself out.
      fit: StackFit.passthrough,
      children: [
        child,
        // A dedicated live-region node carries only the announcement. It is
        // deliberately NOT an ExcludeSemantics parent of [child] (which would
        // strip the resolved content's controls from the semantics tree), and
        // it is positioned at the origin with a 1×1 box so it adds no visual
        // footprint. The box must be non-zero: a zero-size (SizedBox.shrink)
        // positioned node is dropped from the semantics tree entirely.
        // [container: true] keeps it a distinct node rather than letting its
        // label merge into an ancestor's. Its label changes with [message],
        // which is what triggers the announcement.
        Positioned(
          left: 0,
          top: 0,
          child: Semantics(
            container: true,
            liveRegion: true,
            label: message,
            child: const SizedBox(width: 1, height: 1),
          ),
        ),
      ],
    );
  }
}
