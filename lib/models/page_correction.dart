/// Clockwise fine rotation relative to the original page, independent of order.
class PageCorrection {
  const PageCorrection(this.degrees, {this.keepAll = true});
  final double degrees;
  final bool keepAll;

  @override
  bool operator ==(Object other) =>
      other is PageCorrection &&
      degrees == other.degrees &&
      keepAll == other.keepAll;
  @override
  int get hashCode => Object.hash(degrees, keepAll);
}
