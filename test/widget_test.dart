import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/language_notifier.dart';
import 'package:myride/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A smoke test for the root widget.
///
/// This file previously held the commented-out Flutter counter template, which
/// left it with no `main()` — the runner reported it as a failing load on every
/// run, so the suite was permanently red for no reason.
///
/// RiderApp is pumped directly rather than calling main(): main() initialises
/// Firebase and FCM, which need platform channels a widget test does not have.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('RiderApp builds and opens on the splash screen', (tester) async {
    SharedPreferences.setMockInitialValues({});

    await tester.pumpWidget(
      const RiderApp(
        initialThemeMode: ThemeMode.light,
        initialLanguage: AppLanguage.english,
      ),
    );

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(tester.takeException(), isNull);

    // The splash screen holds a 3s timer before it routes onward. Letting it
    // elapse keeps the test from ending with a pending timer, and exercises the
    // first real navigation — with no saved language, that is the language
    // picker.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}
