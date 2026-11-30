import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdflibre/services/deskew_detector.dart';

img.Image textPage() {
  final page = img.Image(width: 720, height: 1000, numChannels: 4);
  img.fill(page, color: img.ColorRgba8(255, 255, 255, 255));
  for (var line = 0; line < 20; line++) {
    img.drawString(
      page,
      'Scanned document line ${line + 1}: 12345',
      font: img.arial24,
      x: 65,
      y: 90 + line * 39,
      color: img.ColorRgba8(25, 25, 25, 255),
    );
  }
  return page;
}

DeskewEstimate detect(img.Image image) => DeskewDetector.detect(
  image.getBytes(order: img.ChannelOrder.bgra),
  image.width,
  image.height,
);

void main() {
  for (final degrees in [-8.0, -3.4, -.7, .5, .7, 2.8, 7.0]) {
    test('detects $degrees degree scan tilt with the opposite correction', () {
      final rotated = img.copyRotate(
        textPage(),
        angle: degrees,
        interpolation: img.Interpolation.linear,
      );
      final result = detect(rotated);
      expect(result.status, DeskewStatus.correction);
      expect(result.degrees, closeTo(-degrees, .2));
    });
  }
  test('an already level page is not rotated', () {
    expect(detect(textPage()).status, DeskewStatus.aligned);
  });
  test('blank, dark and invalid pages are not rotated', () {
    for (final value in [0, 255]) {
      final page = img.Image(width: 720, height: 1000, numChannels: 4);
      img.fill(page, color: img.ColorRgba8(value, value, value, 255));
      expect(detect(page).status, DeskewStatus.uncertain);
    }
    expect(
      detect(img.Image(width: 1, height: 1, numChannels: 4)).status,
      DeskewStatus.uncertain,
    );
  });
  test('random dark texture has no reliable text direction', () {
    final page = img.Image(width: 720, height: 1000, numChannels: 4);
    img.fill(page, color: img.ColorRgba8(255, 255, 255, 255));
    final random = Random(42);
    for (var i = 0; i < 9000; i++) {
      final x = random.nextInt(700) + 10, y = random.nextInt(980) + 10;
      img.fillRect(
        page,
        x1: x,
        y1: y,
        x2: x + 2,
        y2: y + 3,
        color: img.ColorRgba8(40, 40, 40, 255),
      );
    }
    expect(detect(page).status, DeskewStatus.uncertain);
  });
  test('page borders and table rules alone are not text', () {
    final page = img.Image(width: 720, height: 1000, numChannels: 4);
    img.fill(page, color: img.ColorRgba8(255, 255, 255, 255));
    for (var y = 60; y < 950; y += 50) {
      img.drawLine(
        page,
        x1: 30,
        y1: y,
        x2: 690,
        y2: y,
        color: img.ColorRgba8(0, 0, 0, 255),
        thickness: 2,
      );
    }
    expect(
      detect(img.copyRotate(page, angle: 3)).status,
      DeskewStatus.uncertain,
    );
  });
  test('out of range tilt is left for manual rotation', () {
    expect(
      detect(img.copyRotate(textPage(), angle: 18)).status,
      DeskewStatus.uncertain,
    );
  });
}
