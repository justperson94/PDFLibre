import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../models/page_correction.dart';

/// Same expanded/fixed canvas geometry used by the PDF content transform.
class CorrectedPage extends StatelessWidget {
  const CorrectedPage({
    super.key,
    required this.child,
    required this.pageSize,
    this.correction,
  });
  final Widget child;
  final Size pageSize;
  final PageCorrection? correction;
  @override
  Widget build(BuildContext context) {
    final angle = (correction?.degrees ?? 0) * math.pi / 180;
    final keep = correction?.keepAll ?? true;
    final w = pageSize.width, h = pageSize.height;
    final width = keep
        ? w * math.cos(angle).abs() + h * math.sin(angle).abs()
        : w;
    final height = keep
        ? h * math.cos(angle).abs() + w * math.sin(angle).abs()
        : h;
    return FittedBox(
      fit: BoxFit.contain,
      child: SizedBox(
        width: width,
        height: height,
        child: ColoredBox(
          color: Colors.white,
          child: ClipRect(
            child: OverflowBox(
              minWidth: w,
              maxWidth: w,
              minHeight: h,
              maxHeight: h,
              child: Transform.rotate(
                angle: angle,
                child: SizedBox(width: w, height: h, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
