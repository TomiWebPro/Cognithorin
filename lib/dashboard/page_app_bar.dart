import 'package:flutter/material.dart';

/// An opaque scrim that hides content scrolling under a page header.
///
/// An opaque [AppBar] clips the list exactly at its bottom edge, so a row of
/// text that happens to reach it is cut horizontally through the middle of its
/// glyphs and a card's rounded top is sheared flat — which reads as a rendering
/// glitch rather than "there is more content above" (VUX19-11). Painting the
/// header's own colour over the top of the body hides that cut strip, so the
/// header and the body read as one surface.
///
/// This used to be a gradient. The plain fade was still ~70% opaque where a
/// clipped line was cut (VUX33-11), and a later 28 px opaque head plus a
/// 12 px fade still measured 30% alpha / 1.21:1 on the "This client has no
/// composer…" line at 390 px (VUX37 §8), so it became solid. A solid strip
/// hides a full line but shears the line that straddles its edge: VUX53 §9
/// caught `provider does not expose it.` showing only its lower half and a
/// `Check again` label reduced to a fringe. The strip is now a solid head
/// (60% of its height) followed by a fade that reaches fully transparent at
/// the bottom edge, so a line crossing the boundary dissolves into the header
/// rather than being cut through the middle of its glyphs, while a line that
/// begins below the strip is untouched.
///
/// The caller must use the same colour for the header itself (see
/// [PageAppBar.backgroundColor]) and leave at least [defaultHeight] of top
/// padding on the scrollable so the strip never covers a card at rest.
class HeaderScrim extends StatelessWidget {
  const HeaderScrim({
    super.key,
    required this.color,
    this.height = defaultHeight,
  });

  /// The height the body should reserve above its first item.
  ///
  /// Tall enough to hide a full line of body text, so no clipped glyphs peek
  /// out below the strip.
  static const double defaultHeight = 40;

  /// The header's painted background colour.
  final Color color;

  /// Height of the strip; defaults to [defaultHeight].
  final double height;

  /// Where the solid head ends, as a fraction of [height].
  ///
  /// A solid strip hid the glyphs above it, but its bottom edge still met
  /// the next line with a razor cut: at 390 px a scrolled line showed only its
  /// lower half (`provider does not expose it.`) or the bottom fringing of a
  /// button label (VUX53 §9). The last [height] * (1 - this) pixels now fade
  /// the header colour out, so a line crossing the edge dissolves into the
  /// header instead of being sliced in two.
  static const double _solidFraction = 0.6;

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
              stops: const [0, _solidFraction, 1],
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
///
/// That stacked layout only earns its extra height on a phone, where the title
/// genuinely needs the whole width. Once [inset] is a real reading-column inset
/// (wider than a toolbar) there is room for the standard single row: the arrow
/// sits immediately left of the heading and the header is one 56 px bar, the
/// same geometry [AppBar] gives the Agent World at that width. Without this the
/// wide Stats page drew a lone back arrow in an otherwise empty 52 px band
/// above its heading — and, because the stacked layout only shifts the arrow by
/// the button's 10 px padding, the arrow's glyph began 5 px *inside* the
/// 260 px column edge the heading starts on (measured arrow 265…279 over a
/// heading at 260, against the world's arrow at 231…245).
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

  /// Optional fixed header colour. Pass this when the body masks its top edge
  /// with the header colour ([HeaderScrim]) so both use the exact same colour;
  /// without it the bar keeps the theme's scrolled-under tint, which differs
  /// from the strip and only matches while the list is moving.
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

  /// Whether the arrow and the heading can share one standard toolbar row.
  ///
  /// This is the same threshold the Agent World uses to pick its header: an
  /// [inset] larger than a toolbar means the page is drawn in a centred
  /// reading column with a gutter wide enough to hold the back button.
  bool get _compactRow => inset > kToolbarHeight;

  @override
  Size get preferredSize =>
      Size.fromHeight(_compactRow ? kToolbarHeight : _height);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_compactRow) return _buildCompactRow(context, theme);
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

  /// The wide-screen header: one 56 px bar with the back button in the column's
  /// left gutter and the heading on the content inset.
  ///
  /// This mirrors the Agent World's wide header exactly — `leadingWidth` is the
  /// column inset and the button is right-aligned inside it, so the arrow's
  /// glyph sits in the gutter (231…245 over a heading at 260) instead of 5 px
  /// inside the heading's own column.
  Widget _buildCompactRow(BuildContext context, ThemeData theme) {
    return AppBar(
      automaticallyImplyLeading: false,
      leadingWidth: inset,
      leading: showBack
          ? Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                icon: const BackButtonIcon(),
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
                onPressed: () => Navigator.maybePop(context),
              ),
            )
          : null,
      titleSpacing: 0,
      actionsPadding: EdgeInsets.only(right: inset),
      backgroundColor: backgroundColor,
      scrolledUnderElevation: scrolledUnderElevation,
      title: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge,
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
      actions: actions,
    );
  }
}
