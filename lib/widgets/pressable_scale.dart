import 'package:flutter/material.dart';

import '../theme/expressive.dart';

/// A flat, scale-on-press wrapper.
///
/// Material 3 Expressive gives primary controls a tactile squash instead of a
/// ripple. Pressing snaps down quickly; releasing settles back slowly with the
/// emphasized curve, which reads as "springy" without a physics simulation.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.enabled = true,
    this.pressedScale = 0.93,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final VoidCallback? onLongPress;
  final bool enabled;
  final double pressedScale;
  final String? semanticLabel;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  bool get _interactive =>
      widget.enabled &&
      (widget.onTap != null ||
          widget.onDoubleTap != null ||
          widget.onLongPress != null);

  void _setPressed(bool value) {
    if (!_interactive || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: widget.onTap != null,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _interactive ? (_) => _setPressed(true) : null,
        onTapUp: _interactive ? (_) => _setPressed(false) : null,
        onTapCancel: _interactive ? () => _setPressed(false) : null,
        onLongPress: _interactive ? widget.onLongPress : null,
        onTap: _interactive ? widget.onTap : null,
        onDoubleTap: _interactive ? widget.onDoubleTap : null,
        child: AnimatedScale(
          scale: _pressed ? widget.pressedScale : 1,
          duration: _pressed
              ? Expressive.pressDuration
              : Expressive.settleDuration,
          curve: _pressed ? Expressive.press : Expressive.settle,
          child: widget.child,
        ),
      ),
    );
  }
}
