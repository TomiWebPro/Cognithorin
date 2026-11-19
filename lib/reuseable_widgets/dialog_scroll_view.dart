import 'package:flutter/material.dart';

/// A viewport-capped, scrollable body for dialogs whose content can grow tall.
///
/// Screens repeatedly drop a `ListView(shrinkWrap: true)` or a tall `Column`
/// straight into `AlertDialog.content`. Inside a `mainAxisSize.min` dialog that
/// content has no height bound, so a long list, a detailed schema, or the
/// on-screen keyboard makes it clip/overflow instead of scrolling. Every such
/// finding proposes the same fix — "wrap in a viewport-constrained
/// `SingleChildScrollView` with `width: double.maxFinite`, mirroring
/// `SetupDialog`'s scroll-safe layout" — but that layout only existed inside
/// the full-screen [SetupDialog], so each screen had to re-derive it.
///
/// [DialogScrollView] packages that pattern into one themed, reusable widget:
///
///  * the height is capped to a fraction of the viewport, so the dialog never
///    grows past the screen (and still leaves room for its title/actions);
///  * the content scrolls, exposing a `Scrollbar` so its scrollability is
///    discoverable instead of silently clipping;
///  * a `SizedBox(width: double.maxFinite)` lets the child use the dialog's full
///    width so label/value rows are not squeezed;
///  * the child's own semantics are left untouched — this is a pure layout
///    wrapper, so screen readers still walk the real list/fields inside it.
///
/// Typical use:
///
/// ```dart
/// AlertDialog(
///   title: Text('Agent diary'),
///   content: DialogScrollView(
///     child: Column(mainAxisSize: MainAxisSize.min, children: entries),
///   ),
///   actions: [TextButton(onPressed: Navigator.of(context).pop, child: const Text('Close'))],
/// )
/// ```
class DialogScrollView extends StatefulWidget {
  const DialogScrollView({
    super.key,
    required this.child,
    this.maxHeightFraction = 0.6,
    this.padding = EdgeInsets.zero,
  });

  /// The (potentially tall) content. Its own semantics are preserved.
  final Widget child;

  /// Maximum height as a fraction of the viewport height. Defaults to 0.6 so a
  /// dialog keeps room for its title and action buttons. Values are clamped to
  /// `(0, 1]`.
  final double maxHeightFraction;

  /// Padding inside the scroll view. Defaults to none because the dialog's
  /// `contentPadding` already supplies the standard gutter.
  final EdgeInsetsGeometry padding;

  @override
  State<DialogScrollView> createState() => _DialogScrollViewState();
}

class _DialogScrollViewState extends State<DialogScrollView> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final requested = widget.maxHeightFraction;
    // Clamp to (0, 1] without relying on num/double clamp inference, falling
    // back to the 0.6 default for a nonsensical value.
    final fraction = requested > 0 && requested <= 1
        ? requested
        : (requested <= 0 ? 0.6 : 1.0);
    final maxHeight = viewportHeight * fraction;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Scrollbar(
        controller: _controller,
        child: SingleChildScrollView(
          controller: _controller,
          padding: widget.padding,
          // Let the child fill the dialog width instead of collapsing to its
          // intrinsic (often narrow) size.
          child: SizedBox(width: double.maxFinite, child: widget.child),
        ),
      ),
    );
  }
}
