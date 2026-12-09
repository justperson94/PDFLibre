import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdflibre/dialogs/settings/about_section.dart';
import 'package:pdflibre/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_harness.dart';

void main() {
  for (final language in AppLanguage.values) {
    for (final width in [440.0, 320.0]) {
      testWidgets('About fits $language at $width including the OS version', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({});
        final settings = SettingsProvider();
        await settings.setLanguage(language);
        await tester.pumpWidget(
          wrapWithApp(
            Scaffold(
              body: Center(
                child: SizedBox(width: width, child: const AboutSection()),
              ),
            ),
            settings: settings,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.textContaining(Platform.operatingSystemVersion),
          findsOneWidget,
        );
        expect(find.text('github.com/justperson94/PDFLibre'), findsOneWidget);
      });
    }
  }
}
