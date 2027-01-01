import 'package:flutter/material.dart';

import '../core/device.dart';

/// A tap target that a TV remote or keyboard can also reach: arrow keys move to it,
/// OK / Enter / Space presses it, and a ring shows where the focus is.
///
/// The ring only appears while a remote or keyboard is being used, never on touch.
class FocusTap extends StatefulWidget {
  const FocusTap({super.key, required this.onTap, required this.child, this.radius = 12, this.autofocus = false, this.color});
  final VoidCallback? onTap;
  final Widget child;
  final double radius;
  final bool autofocus;
  final Color? color;

  @override
  State<FocusTap> createState() => _FocusTapState();
}

class _FocusTapState extends State<FocusTap> {
  bool _ring = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return FocusableActionDetector(
      enabled: widget.onTap != null,
      autofocus: widget.autofocus,
      onShowFocusHighlight: (on) => setState(() => _ring = on),
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onTap?.call()),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedScale(
          // On a TV the focused item also grows a little, so it reads from the sofa.
          scale: _ring && Device.tv ? 1.04 : 1,
          duration: const Duration(milliseconds: 160),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: Border.all(color: _ring ? color : Colors.transparent, width: 2.5),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
