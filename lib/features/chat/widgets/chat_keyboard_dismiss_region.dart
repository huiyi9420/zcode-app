import 'package:flutter/material.dart';

/// Dismisses the composer keyboard only for a downward drag on the chat list.
/// Flutter has no interactive UIKit keyboard transition for a CustomScrollView.
class ChatKeyboardDismissRegion extends StatefulWidget {
  const ChatKeyboardDismissRegion({
    super.key,
    required this.keyboardVisible,
    required this.composerFocus,
    required this.child,
  });

  final bool keyboardVisible;
  final FocusNode composerFocus;
  final Widget child;

  @override
  State<ChatKeyboardDismissRegion> createState() =>
      _ChatKeyboardDismissRegionState();
}

class _ChatKeyboardDismissRegionState extends State<ChatKeyboardDismissRegion> {
  static const _threshold = 24.0;
  double _distance = 0;
  bool _tracking = false;

  @override
  void didUpdateWidget(covariant ChatKeyboardDismissRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.keyboardVisible ||
        oldWidget.composerFocus != widget.composerFocus) {
      _tracking = false;
    }
  }

  bool _handleScroll(ScrollNotification event) {
    // Let nested Markdown tables, inertial scrolling and programmatic jumps
    // pass through. Physical drag delta is independent of reverse: true.
    if (event.depth != 0 || event.metrics.axis != Axis.vertical) return false;
    if (event is ScrollStartNotification) {
      _distance = 0;
      _tracking =
          event.dragDetails != null &&
          widget.keyboardVisible &&
          widget.composerFocus.hasFocus;
      return false;
    }
    if (event is ScrollEndNotification) {
      _tracking = false;
      return false;
    }
    if (!_tracking ||
        !widget.keyboardVisible ||
        !widget.composerFocus.hasFocus) {
      return false;
    }
    final details = switch (event) {
      ScrollUpdateNotification(:final dragDetails) => dragDetails,
      OverscrollNotification(:final dragDetails) => dragDetails,
      _ => null,
    };
    if (details == null) return false;
    _distance += details.delta.dy;
    if (_distance < 0) _distance = 0;
    if (_distance >= _threshold) {
      _tracking = false;
      widget.composerFocus.unfocus();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _handleScroll,
        child: widget.child,
      );
}
