import 'package:flutter/material.dart';

/// A [Scaffold] wrapper that keeps its [AppBar] pinned while content scrolls.
///
/// Earlier versions hid the app bar on downward scroll. The top bar is now a
/// stable navigation anchor on every screen, so existing call sites keep using
/// this wrapper while the app bar stays visible.
class HideOnScrollScaffold extends StatelessWidget {
  /// Creates a scaffold that keeps its app bar visible on scroll.
  const HideOnScrollScaffold({
    super.key,
    required this.appBar,
    required this.body,
    this.floatingActionButton,
    this.floatingActionButtonLocation,
    this.backgroundColor,
    this.bottomSheet,
    this.resizeToAvoidBottomInset,
    this.bottomNavigationBar,
    this.drawer,
    this.endDrawer,
    this.persistentFooterButtons,
  });

  /// The [AppBar] pinned at the top.
  final PreferredSizeWidget appBar;

  /// The primary content of the scaffold.
  final Widget body;

  /// An optional floating action button passed through to the inner [Scaffold].
  final Widget? floatingActionButton;

  /// The location of the floating action button.
  final FloatingActionButtonLocation? floatingActionButtonLocation;

  /// The background color of the [Scaffold].
  final Color? backgroundColor;

  /// A persistent bottom sheet displayed at the bottom of the scaffold.
  final Widget? bottomSheet;

  /// Whether the body should resize when the keyboard appears.
  final bool? resizeToAvoidBottomInset;

  /// A bottom navigation bar to display at the bottom of the scaffold.
  final Widget? bottomNavigationBar;

  /// A panel displayed to the side of the body.
  final Widget? drawer;

  /// A panel displayed to the opposite side of the body.
  final Widget? endDrawer;

  /// A set of buttons displayed at the bottom of the scaffold.
  final List<Widget>? persistentFooterButtons;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: appBar,
      backgroundColor: backgroundColor,
      floatingActionButton: floatingActionButton,
      floatingActionButtonLocation: floatingActionButtonLocation,
      bottomSheet: bottomSheet,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      bottomNavigationBar: bottomNavigationBar,
      drawer: drawer,
      endDrawer: endDrawer,
      persistentFooterButtons: persistentFooterButtons,
      body: body,
    );
  }
}
