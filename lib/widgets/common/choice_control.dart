import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// A single-choice control with keyboard activation and a readable state.
class ChoiceControl extends StatefulWidget {
  const ChoiceControl({
    super.key,
    required this.selected,
    required this.onTap,
    required this.child,
    this.borderRadius,
  });
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final BorderRadius? borderRadius;

  @override
  State<ChoiceControl> createState() => _ChoiceControlState();
}

class _ChoiceControlState extends State<ChoiceControl> {
  bool _focused = false;
  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(6);
    return Semantics(
      checked: widget.selected,
      inMutuallyExclusiveGroup: true,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: _focused
              ? BorderSide(color: context.colors.accentPrimary, width: 2)
              : BorderSide.none,
        ),
        child: InkWell(
          onTap: widget.onTap,
          onFocusChange: (focused) => setState(() => _focused = focused),
          borderRadius: radius,
          child: widget.child,
        ),
      ),
    );
  }
}
