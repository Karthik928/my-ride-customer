import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/screens/create_account_screen.dart';

void main() {
  testWidgets('+91 shows with nothing focused, and no photo upload', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: CreateAccountScreen(phone: '9876543210'),
    ));
    await t.pumpAndSettle();

    expect(find.text('+91'), findsOneWidget);
    expect(find.text('Emergency Contact'), findsOneWidget);
    // No photo step during sign-up: no avatar, no camera badge.
    expect(find.byIcon(Icons.camera_alt_rounded), findsNothing);
    expect(find.byType(CircleAvatar), findsNothing);
    final focusedField = find.byWidgetPredicate(
      (w) => w is EditableText && w.focusNode.hasFocus,
    );
    expect(focusedField, findsNothing);

    final number = find.widgetWithText(TextFormField, '10-digit mobile number');
    await t.ensureVisible(number);
    await t.pumpAndSettle();
    await t.tap(number);
    await t.pumpAndSettle();

    // Focused now — the code is still there, and still only once.
    expect(find.text('+91'), findsOneWidget);
  });
}
