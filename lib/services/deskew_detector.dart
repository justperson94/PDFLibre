import 'dart:math' as math;
import 'dart:typed_data';

enum DeskewStatus { correction, aligned, uncertain }

/// Clockwise correction in screen coordinates. Uncertain estimates are never
/// applied automatically. This measures straight text baselines, not perspective.
class DeskewEstimate {
  const DeskewEstimate(this.degrees, this.status, {this.confidence = 0});
  final double degrees;
  final DeskewStatus status;
  final double confidence;
  bool get canApply => status == DeskewStatus.correction;
}

/// Bounded, CPU-only projection analysis of an already downscaled BGRA page.
/// Connected-component filtering removes page borders, rules and large pictures.
/// Independent upper/lower estimates must agree before any correction is offered.
class DeskewDetector {
  static const maxAngle = 12.0;

  static DeskewEstimate detect(Uint8List bgra, int width, int height) {
    const uncertain = DeskewEstimate(0, DeskewStatus.uncertain);
    if (width < 100 ||
        height < 100 ||
        width * height > 1600000 ||
        bgra.length != width * height * 4) {
      return uncertain;
    }
    final gray = Uint8List(width * height);
    final histogram = List<int>.filled(256, 0);
    for (var i = 0; i < gray.length; i++) {
      final offset = i * 4;
      final alpha = bgra[offset + 3];
      final luminance =
          (bgra[offset] * 29 +
              bgra[offset + 1] * 150 +
              bgra[offset + 2] * 77) >>
          8;
      gray[i] = 255 - ((255 - luminance) * alpha ~/ 255);
      histogram[gray[i]]++;
    }
    // Otsu threshold, capped so paper shadows do not become foreground.
    final threshold = _threshold(histogram, gray.length).clamp(60, 200);
    final mask = Uint8List(gray.length);
    final borderX = math.max(3, (width * .025).round());
    final borderY = math.max(3, (height * .025).round());
    var ink = 0;
    for (var y = borderY; y < height - borderY; y++) {
      for (var x = borderX; x < width - borderX; x++) {
        final i = y * width + x;
        if (gray[i] <= threshold) {
          mask[i] = 1;
          ink++;
        }
      }
    }
    if (ink < 150 || ink > width * height * .28) return uncertain;
    final queue = Int32List(gray.length);
    final points = <math.Point<double>>[];
    var components = 0;
    for (var start = 0; start < mask.length; start++) {
      if (mask[start] != 1) continue;
      var head = 0, tail = 1;
      queue[0] = start;
      mask[start] = 2;
      var left = width, right = 0, top = height, bottom = 0;
      while (head < tail) {
        final i = queue[head++];
        final x = i % width, y = i ~/ width;
        left = math.min(left, x);
        right = math.max(right, x);
        top = math.min(top, y);
        bottom = math.max(bottom, y);
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (dx == 0 && dy == 0) continue;
            final nx = x + dx, ny = y + dy;
            if (nx < borderX ||
                nx >= width - borderX ||
                ny < borderY ||
                ny >= height - borderY) {
              continue;
            }
            final next = ny * width + nx;
            if (mask[next] == 1) {
              mask[next] = 2;
              queue[tail++] = next;
            }
          }
        }
      }
      final w = right - left + 1, h = bottom - top + 1;
      if (tail < 4 ||
          h < 3 ||
          h > height * .065 ||
          w > width * .2 ||
          w / h > 14 ||
          h / w > 10 ||
          tail / (w * h) < .08) {
        continue;
      }
      components++;
      // Sampling bounds the subsequent angle search even on dense pages.
      final stride = math.max(1, (tail / 100).ceil());
      for (var i = 0; i < tail; i += stride) {
        points.add(
          math.Point(
            (queue[i] % width).toDouble(),
            (queue[i] ~/ width).toDouble(),
          ),
        );
      }
    }
    if (components < 24 || points.length < 250) return uncertain;
    final stride = math.max(1, (points.length / 22000).ceil());
    final sample = [for (var i = 0; i < points.length; i += stride) points[i]];
    final best = _search(sample, width, height, -maxAngle, maxAngle, .5);
    if (best.angle.abs() >= maxAngle - .5) return uncertain;
    final refined = _search(
      sample,
      width,
      height,
      best.angle - .5,
      best.angle + .5,
      .05,
    );
    final sortedScores = [...best.scores]..sort();
    final contrast =
        refined.score / math.max(1, sortedScores[sortedScores.length ~/ 2]);
    if (contrast < 1.35) return uncertain;
    final sortedY = sample.map((p) => p.y).toList()..sort();
    final middle = sortedY[sortedY.length ~/ 2];
    final upper = sample.where((p) => p.y < middle).toList();
    final lower = sample.where((p) => p.y >= middle).toList();
    if (upper.length < 100 || lower.length < 100) return uncertain;
    final a = _search(upper, width, height, -maxAngle, maxAngle, .25);
    final b = _search(lower, width, height, -maxAngle, maxAngle, .25);
    if ((a.angle - refined.angle).abs() > .65 ||
        (b.angle - refined.angle).abs() > .65) {
      return uncertain;
    }
    final correction = (-refined.angle * 10).round() / 10;
    final confidence = ((contrast - 1) / 2).clamp(0.0, 1.0);
    if (correction.abs() < .2) {
      return DeskewEstimate(0, DeskewStatus.aligned, confidence: confidence);
    }
    final originalScore = _score(sample, width, height, 0);
    // Small tilts only slightly improve projection sharpness. Global contrast
    // and agreement between independent halves already guard against texture.
    if (refined.score < originalScore * 1.005) return uncertain;
    return DeskewEstimate(
      correction,
      DeskewStatus.correction,
      confidence: confidence,
    );
  }

  static int _threshold(List<int> hist, int count) {
    var sum = 0;
    for (var i = 0; i < 256; i++) {
      sum += i * hist[i];
    }
    var weight = 0, partial = 0, threshold = 150;
    var best = -1.0;
    for (var i = 0; i < 255; i++) {
      weight += hist[i];
      partial += i * hist[i];
      if (weight == 0 || weight == count) continue;
      final delta = partial / weight - (sum - partial) / (count - weight);
      final score = weight * (count - weight) * delta * delta;
      if (score > best) {
        best = score;
        threshold = i;
      }
    }
    return threshold;
  }

  static ({double angle, double score, List<double> scores}) _search(
    List<math.Point<double>> points,
    int width,
    int height,
    double start,
    double end,
    double step,
  ) {
    var bestAngle = 0.0, bestScore = -1.0;
    final scores = <double>[];
    for (var i = 0; i <= ((end - start) / step).round(); i++) {
      final angle = start + i * step;
      final score = _score(points, width, height, angle);
      scores.add(score);
      if (score > bestScore) {
        bestScore = score;
        bestAngle = angle;
      }
    }
    return (angle: bestAngle, score: bestScore, scores: scores);
  }

  static double _score(
    List<math.Point<double>> points,
    int width,
    int height,
    double degrees,
  ) {
    final slope = math.tan(degrees * math.pi / 180);
    final bins = Float64List(height + width + 4);
    final offset = width / 2;
    for (final point in points) {
      final y = point.y - slope * (point.x - width / 2) + offset;
      final i = y.floor();
      final fraction = y - i;
      if (i < 0 || i + 1 >= bins.length) continue;
      bins[i] += 1 - fraction;
      bins[i + 1] += fraction;
    }
    var score = 0.0;
    for (var i = 1; i < bins.length - 1; i++) {
      final value = bins[i - 1] * .25 + bins[i] * .5 + bins[i + 1] * .25;
      score += value * value;
    }
    return score;
  }
}
