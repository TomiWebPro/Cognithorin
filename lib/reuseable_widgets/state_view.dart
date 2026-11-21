import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// A viewport-safe scaffold for full-content state views (empty, error, …).
///
/// A full-page state has two competing layout needs:
///
///  * when its content is short it should sit centred on the screen (the
///    familiar look);
///  * when the content grows — a long error message, a large OS text-scale, a
///    short device, or the on-screen keyboard — a bare `Center` lets the column
///    overflow and clip, pushing the explanatory text and the recovery action
///    off-screen with no way to reach them.
///
/// [EmptyState] and [ErrorWithRetry] had this exact `LayoutBuilder` →
/// `SingleChildScrollView` → `ConstrainedBox(minHeight: viewport)` → `Center` →
/// `Padding` chain duplicated verbatim. [StateView] is that chain in one place:
/// fill at least the available height so short content stays centred, then grow
/// and scroll when the content needs more room. The `hasBoundedHeight` guard
/// keeps it usable in isolation (e.g. a bare widget test with unbounded height).
///
/// It is a pure layout wrapper: [child]'s own semantics are left untouched, so
/// a labelled live region or an actionable recovery button inside it stays
/// discoverable and operable to assistive technology. It is non-interactive and
/// adds no tap target of its own. Import this file to reuse the scaffold for a
/// new full-page state so every state scrolls and centres identically — the
/// full-page loading variant is `LoadingState`, which composes this scaffold
/// with `LoadingIndicator`.
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpacing.xl),
  });

  /// The state content (icon, title, message and optional recovery action).
  /// Its layout and semantics are preserved verbatim.
  final Widget child;

  /// Padding around the content. Defaults to the generous page-level inset from
  /// [AppSpacing] used by the empty/error states.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0,
          ),
          child: Center(child: Padding(padding: padding, child: child)),
        ),
      ),
    );
  }
}
