import 'package:flutter/material.dart';

import 'app_look.dart';

/// Marks a [ThemeData] as one of the looks other than the standard one.
///
/// Screens that add something of their own for a look ask [of]; it is null
/// under the standard themes, so nothing extra is reachable there.
class LookTag extends ThemeExtension<LookTag> {
  const LookTag(this.look);

  final AppLook look;

  static AppLook? of(BuildContext context) =>
      Theme.of(context).extension<LookTag>()?.look;

  @override
  LookTag copyWith() => this;

  @override
  LookTag lerp(LookTag? other, double t) => t < 0.5 ? this : other ?? this;
}
