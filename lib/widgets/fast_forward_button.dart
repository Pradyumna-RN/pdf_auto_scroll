import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/expressive.dart';
import '../theme/palette.dart';

/// Fast-forward dock button with three gestures:
///
/// * hold — boosts speed immediately for as long as the finger stays down and
///   returns to the previous state on release;
/// * tap — latches fast-forward on (or off when already latched);
/// * double-tap — opens the speed picker without changing the speed state.
///
/// The pointer handling is deliberately raw: a hold has to engage on touch
/// down, not after a long-press or double-tap timeout, and a quick tap still
/// has to wait briefly to make sure a second tap is not coming.
class FastForwardButton extends StatefulWidget {
  const FastForwardButton({
    super.key,
    required this.enabled,
    required this.active,
    required this.semanticLabel,
    required this.onPressStart,
    required this.onHoldEnd,
    required this.onTapCommitted,
    required this.onDoubleTap,
  });

  final bool enabled;
  final bool active;
  final String semanticLabel;
  final VoidCallback onPressStart;
  final VoidCallback onHoldEnd;
  final VoidCallback onTapCommitted;
  final VoidCallback onDoubleTap;

  @override
  State<FastForwardButton> createState() => _FastForwardButtonState();
}

class _FastForwardButtonState extends State<FastForwardButton> {
  static const Duration _holdDelay = Duration(milliseconds: 300);
  static const Duration _doubleTapWindow = kDoubleTapTimeout;

  Timer? _holdTimer;
  Timer? _tapWindowTimer;
  bool _pressed = false;
  bool _holdReached = false;
  bool _secondPress = false;

  @override
  void dispose() {
    _holdTimer?.cancel();
    _tapWindowTimer?.cancel();
    if (_pressed) {
      // Leaving the screen mid-hold must not leave a momentary preview stuck
      // on in the shared provider. Notify after the tree change to stay safe.
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onHoldEnd());
    }
    super.dispose();
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.enabled || _pressed) return;
    final wasWaitingForSecondTap = _tapWindowTimer != null;
    if (wasWaitingForSecondTap) {
      _tapWindowTimer!.cancel();
      _tapWindowTimer = null;
    }
    _secondPress = wasWaitingForSecondTap;
    _holdTimer?.cancel();
    _holdTimer = Timer(_holdDelay, () {
      _holdTimer = null;
      if (!mounted || !_pressed) return;
      _holdReached = true;
    });
    setState(() {
      _pressed = true;
      _holdReached = false;
    });
    widget.onPressStart();
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (!_pressed) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    final wasHold = _holdReached;
    final wasSecondPress = _secondPress;
    _holdReached = false;
    _secondPress = false;
    setState(() => _pressed = false);

    if (wasHold) {
      // A hold is momentary: release returns to whatever was latched before.
      widget.onHoldEnd();
      return;
    }
    if (wasSecondPress) {
      // Double-tap: drop the preview, undo the first tap's toggle and open the
      // speed picker.
      widget.onHoldEnd();
      widget.onDoubleTap();
      return;
    }

    // Quick tap: commit the toggle now, but remember it briefly so a second
    // tap can undo it and open the picker instead.
    widget.onTapCommitted();
    _tapWindowTimer?.cancel();
    _tapWindowTimer = Timer(_doubleTapWindow, () {
      _tapWindowTimer = null;
    });
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_pressed) return;
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdReached = false;
    _secondPress = false;
    setState(() => _pressed = false);
    widget.onHoldEnd();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<PaletteController>().palette;
    final enabled = widget.enabled;
    final active = widget.active;
    final buttonBg = Color.lerp(palette.navy, palette.tan, 0.17)!;

    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? widget.onTapCommitted : null,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: AnimatedScale(
          scale: _pressed ? 0.9 : 1,
          duration: _pressed
              ? Expressive.pressDuration
              : Expressive.settleDuration,
          curve: _pressed ? Expressive.press : Expressive.settle,
          child: Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active && enabled
                  ? palette.amber
                  : enabled
                  ? buttonBg
                  : buttonBg.withValues(alpha: 0.55),
            ),
            child: Opacity(
              opacity: enabled ? 1 : 0.4,
              child: Icon(
                Icons.fast_forward_rounded,
                size: 26,
                color: active ? palette.navy : palette.tan,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
