import 'package:flutter/material.dart';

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

  /// A 44 px button box with a 24 px glyph puts the glyph 10 px inside the box.
  /// Shifting the box left by this much lands the arrow on the content edge
  /// while keeping a full-size touch target.
  static const double _backGlyphOffset = 10;
  static const double _rowHeight = 44;
  static const double _titleHeight = 28;
  static const double _subtitleHeight = 16;

  double get _leadingInset =>
      inset > _backGlyphOffset ? inset - _backGlyphOffset : 0;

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
                  IconButton(
                    icon: const BackButtonIcon(),
                    tooltip: MaterialLocalizations.of(context).backButtonTooltip,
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
                padding: const EdgeInsets.only(left: _backGlyphOffset),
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
                  padding: const EdgeInsets.only(left: _backGlyphOffset),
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
