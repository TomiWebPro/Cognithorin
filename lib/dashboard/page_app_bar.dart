import 'package:flutter/material.dart';

/// A soft scrim that dissolves scrolled content into a page header.
///
/// An opaque [AppBar] clips the list exactly at its bottom edge, so a row of
/// text that happens to reach it is cut horizontally through the middle of its
/// glyphs and a card's rounded top is sheared flat — which reads as a rendering
/// glitch rather than "there is more content above" (VUX19-11). Painting a
/// short gradient of the header's own colour over the top of the body makes the
/// content fade out under the bar instead of being guillotined, and still keeps
/// the header visually attached to the page.
///
/// A plain linear fade from opaque to clear left the upper half of the clipped
/// line still readable: at the very top of the body the scrim was ~70% opaque,
/// so "This client has no composer…" ghosted under the header at both widths
/// (VUX33-11). The gradient now stays fully opaque for its first [opaqueStop]
/// of the height and only fades in the last stretch, so a line entering the
/// body is hidden under the header instead of showing a faint sliced copy.
///
/// The caller must use the same colour for the header itself (see
/// [PageAppBar.backgroundColor]) and leave at least [defaultHeight] of top
/// padding on the scrollable so the gradient never lightens a card at rest.
class HeaderFade extends StatelessWidget {
  const HeaderFade({
    super.key,
    required this.color,
    this.height = defaultHeight,
  });

  /// The height the body should reserve above its first item.
  ///
  /// Tall enough that the opaque part ([opaqueStop] of it) covers a full line
  /// of body text, which keeps a clipped line from ghosting through.
  static const double defaultHeight = 40;

  /// Fraction of the height painted at full opacity before the fade starts.
  static const double opaqueStop = 0.7;

  /// The header's painted background colour.
  final Color color;

  /// Height of the gradient; defaults to [defaultHeight].
  final double height;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [color, color, color.withValues(alpha: 0)],
              stops: const [0, opaqueStop, 1],
            ),
          ),
        ),
      ),
    );
  }
}

/// A page header whose title shares the left edge of the content it heads.
///
/// A plain [AppBar] paints its title *after* the leading back button (a 56 px
/// toolbar row), so on a page whose cards begin at the 16 px page gutter the
/// heading sat one leading-button width to the right of everything below it —
/// measured as `Token Usage Stats` at x=72 over cards at x=16…24 and, at 390 px,
/// the Agent World title at x=56 over cards at x=16 (VUX19-10).
///
/// Material 3 solves this with the *large* app bar: the leading affordance gets
/// its own compact row and the headline drops to the content inset. This is that
/// layout, minus the collapsing-on-scroll state (which would require turning
/// every page body into a sliver list). The title is still pinned above the
/// content, so it stays visible exactly where the old app bar title was.
class PageAppBar extends StatelessWidget implements PreferredSizeWidget {
  const PageAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.inset = 16,
    this.backgroundColor,
    this.scrolledUnderElevation,
    this.showBack = true,
  });

  /// The page heading, rendered at the content's left inset.
  final String title;

  /// Optional second line under the heading (e.g. "Agent World").
  final String? subtitle;

  /// Trailing controls shown on the heading's top row (refresh etc.).
  final List<Widget> actions;

  /// The left inset of the page content. The heading starts here; the back
  /// affordance is shifted left so its glyph sits on the same edge.
  final double inset;

  /// Optional fixed header colour. Pass this when the body fades its top edge
  /// into the header ([HeaderFade]) so both use the exact same colour; without
  /// it the bar keeps the theme's scrolled-under tint, which differs from the
  /// fade and only matches while the list is moving.
  final Color? backgroundColor;

  /// Optional override for the scrolled-under elevation. A fixed
  /// [backgroundColor] usually wants this at zero so the boundary is the fade,
  /// not a colour change.
  final double? scrolledUnderElevation;

  /// Whether the leading back affordance is shown.
  ///
  /// The dashboard has no route to pop, but it still needs the same header
  /// stack as the Agent World at narrow widths: the world puts its controls on
  /// a compact row above the title, while the dashboard used to paint its title
  /// first and its action row underneath. At 390 px that made the page title
  /// jump vertically between the two routes for no visible reason. With
  /// [showBack] false the compact row holds only the page actions and the title
  /// keeps the content's left inset, so both routes share one header geometry.
  final bool showBack;

  /// A 44 px button box with a 24 px glyph puts the glyph 10 px inside the box.
  /// Shifting the box left by this much lands the arrow on the content edge
  /// while keeping a full-size touch target.
  static const double _backGlyphOffset = 10;
  static const double _rowHeight = 44;
  static const double _titleHeight = 28;
  static const double _subtitleHeight = 16;

  double get _leadingInset => showBack
      ? (inset > _backGlyphOffset ? inset - _backGlyphOffset : 0)
      : inset;

  /// The title sits one back-glyph offset in from the row when the arrow is
  /// present (so the heading aligns with the arrow's glyph, not its box); with
  /// no arrow it starts directly on the content inset.
  double get _titleOffset => showBack ? _backGlyphOffset : 0;

  /// The heading row keeps its old 56 px footprint where there is no subtitle,
  /// and grows by the subtitle line under the Agent World title.
  double get _height =>
      8 + _rowHeight + _titleHeight + (subtitle == null ? 0 : _subtitleHeight);

  @override
  Size get preferredSize => Size.fromHeight(_height);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppBar(
      automaticallyImplyLeading: false,
      toolbarHeight: _height,
      titleSpacing: 0,
      backgroundColor: backgroundColor,
      scrolledUnderElevation: scrolledUnderElevation,
      title: Padding(
        padding: EdgeInsets.fromLTRB(
          _leadingInset,
          0,
          inset > 8 ? inset - 8 : 0,
          0,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: _rowHeight,
              child: Row(
                children: [
                  if (showBack)
                    IconButton(
                      icon: const BackButtonIcon(),
                      tooltip:
                          MaterialLocalizations.of(context).backButtonTooltip,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 44,
                        height: 44,
                      ),
                      onPressed: () => Navigator.maybePop(context),
                    ),
                  const Spacer(),
                  ...actions,
                ],
              ),
            ),
            SizedBox(
              height: _titleHeight,
              child: Padding(
                padding: EdgeInsets.only(left: _titleOffset),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
            ),
            if (subtitle != null)
              SizedBox(
                height: _subtitleHeight,
                child: Padding(
                  padding: EdgeInsets.only(left: _titleOffset),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
