import 'package:flutter/widgets.dart';

/// Which tab of the shell is showing. The shell keeps every tab alive in an
/// IndexedStack, so a tab's screen can use this to tell whether it is the
/// one on screen.
class ShellTabScope extends InheritedNotifier<ValueNotifier<int>> {
  const ShellTabScope({
    super.key,
    required ValueNotifier<int> tab,
    required super.child,
  }) : super(notifier: tab);

  static const home = 0;
  static const library = 1;
  static const search = 2;
  static const settings = 3;

  /// The selected tab, or null outside the shell. Does not rebuild [context]
  /// when the tab changes.
  static int? selectedOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<ShellTabScope>()
      ?.notifier
      ?.value;
}
