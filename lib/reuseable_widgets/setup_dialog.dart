import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../theme/theme.dart';

/// A full-screen modal wrapper for the initial backend setup flow.
///
/// It is shown as the app's `home` while no backend is connected, so it has to
/// do more than a regular [Card]:
///
///  * announce itself as a labelled dialog to assistive technology,
///  * derive its scrim and spacing from the ambient [Theme] so it reads
///    correctly in both light and dark schemes, and
///  * remain usable on small phones, with the on-screen keyboard open and at
///    large OS text-scaling — the form scrolls instead of overflowing.
class SetupDialog extends StatelessWidget {
  final Widget child;

  /// The name announced when the dialog appears ("Setup" by default).
  final String semanticLabel;

  const SetupDialog({
    super.key,
    required this.child,
    this.semanticLabel = 'Setup',
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Semantics(
      role: SemanticsRole.dialog,
      // Keep this labelled node distinct from any labelled ancestor container.
      // `scopesRoute`/`explicitChildNodes` bound the node's *children* but do
      // not stop its own label from merging into an ancestor `container`: a
      // `Semantics(container: true, label: 'CARD')` ancestor produced one
      // garbled node labelled "CARD\nSetup" (verified with a semantics-tree
      // dump), so screen readers read a meaningless phrase and lose a
      // browsable "Setup" route node. Every other labelled node in this dept
      // sets `container: true` (passes 108/115); this one was missed.
      container: true,
      // Flutter requires `explicitChildNodes: true` whenever `scopesRoute` is
      // set, otherwise the semantics node asserts while the render object
      // attaches (rendering/object.dart: "explicitChildNodes must be set to
      // true if scopes route is true"). Because this widget is the app's
      // `home` while disconnected, that assertion fired the moment the setup
      // screen was first built in debug/profile builds — a crash on the very
      // first run for any new user — and left the route scope malformed in
      // release builds. The form's own controls (fields, buttons) introduce
      // their own semantics nodes, so making this an explicit boundary keeps
      // them all reachable while correctly scoping/naming the "Setup" route.
      scopesRoute: true,
      explicitChildNodes: true,
      namesRoute: true,
      label: tr(semanticLabel),
      child: PopScope(
        canPop: false,
        child: Material(
          // A theme-derived scrim keeps the modal consistent in both schemes
          // instead of the old hardcoded `Colors.black54`.
          color: colors.scrim.withValues(alpha: 0.54),
          // This widget is MaterialApp.home while disconnected (main.dart), so
          // it has NO Scaffold ancestor to consume MediaQuery.viewInsets. The
          // on-screen keyboard is therefore a *cover*, not an overflow: centring
          // in the full viewport leaves the lower half of the form (passkey
          // field, Apply button) behind the keyboard, and because the scroll
          // view's viewport also extends behind it, focusing a field can never
          // scroll it into view. Deflate the content area by the keyboard inset
          // — exactly what Scaffold does via resizeToAvoidBottomInset — so the
          // scroll viewport ends at the keyboard top: a short form re-centres
          // in the visible region and a tall one scrolls with its bottom
          // reachable. With the keyboard closed the inset is 0, so the pass-131
          // centring below is byte-for-byte unchanged.
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  // NOTE: the gutter padding lives *inside* the min-height box
                  // (on the centred child below), never on the scroll view. With
                  // padding on the scroll view, that padding sits OUTSIDE the
                  // viewport-high box: a short form centred 16dp too low (the box
                  // starts below the top inset) and the scroll extent became
                  // viewport + 2×16, so the whole first-run setup screen was
                  // spuriously draggable by 32dp even when everything fit. Putting
                  // it inside the box matches StateView: short forms centre at the
                  // true midpoint, tall ones still grow and scroll with a gutter.
                  child: ConstrainedBox(
                    // Fill at least the available height so a short form stays
                    // centred, while a tall form is free to grow and scroll.
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Card(
                            // Flat, themed card (border/elevation come from the
                            // app's CardTheme) so it matches every other surface.
                            margin: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(AppSpacing.radiusLg),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpacing.xl),
                              child: child,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
