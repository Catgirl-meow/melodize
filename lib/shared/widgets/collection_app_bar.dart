import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// The title bar of a collection page (Liked songs, Recently added,
/// Downloaded songs). Pushed as its own page it is a medium collapsing bar
/// with Back; shown as a pane of the wide Library it uses the 64 px title bar
/// of the other panes, so the heading keeps its place and weight when
/// switching between Overview, Songs and a collection.
Widget collectionSliverAppBar(
  BuildContext context,
  String title, {
  Color? backgroundColor,
  Color? surfaceTintColor,
}) {
  final isPane = ModalRoute.of(context)?.isFirst ?? false;
  if (isPane) {
    return SliverAppBar(
      pinned: true,
      automaticallyImplyLeading: false,
      toolbarHeight: AppTheme.pageTitleBarHeight,
      titleSpacing: 24,
      scrolledUnderElevation: 0,
      backgroundColor: backgroundColor,
      surfaceTintColor: surfaceTintColor,
      title: Text(title, style: AppTheme.pageTitleStyle(context)),
    );
  }
  return SliverAppBar.medium(
    title: Text(title),
    pinned: true,
    backgroundColor: backgroundColor,
    surfaceTintColor: surfaceTintColor,
  );
}
