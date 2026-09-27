import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/help_support_model.dart';
import 'package:myride/screens/faqs_screen.dart';

/// Handed in through [FaqsScreen.initialFaqs], which is the path Help &
/// Support uses — and the one that makes no network call.
final _faqs = [
  const SupportFaq(
    id: '1',
    question: 'How do I book a ride on MyRide?',
    answer: 'Open the app, enter your destination and tap Book Ride.',
    category: 'BOOKING',
    displayOrder: 1,
  ),
  const SupportFaq(
    id: '2',
    question: 'What payment methods are supported?',
    answer: 'Cash, wallet, UPI, cards or net banking.',
    category: 'PAYMENTS',
    displayOrder: 2,
  ),
];

Future<void> _pumpFaqs(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(home: FaqsScreen(initialFaqs: _faqs)),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists every question with its category chip', (tester) async {
    await _pumpFaqs(tester);

    expect(find.text('How do I book a ride on MyRide?'), findsOneWidget);
    expect(find.text('What payment methods are supported?'), findsOneWidget);
    // "All" plus one chip per category.
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Booking'), findsOneWidget);
    expect(find.text('Payments'), findsOneWidget);
  });

  testWidgets('tapping a question opens its answer', (tester) async {
    await _pumpFaqs(tester);

    // AnimatedCrossFade keeps the closed half in the tree at zero height, so
    // what proves the row opened is the card growing, not the text existing.
    final card = find.byType(FaqTile).at(1);
    final collapsed = tester.getSize(card).height;

    await tester.tap(find.text('What payment methods are supported?'));
    await tester.pumpAndSettle();

    expect(tester.getSize(card).height, greaterThan(collapsed));

    // And it closes again.
    await tester.tap(find.text('What payment methods are supported?'));
    await tester.pumpAndSettle();

    expect(tester.getSize(card).height, collapsed);
  });

  testWidgets('search narrows the list to matching questions', (tester) async {
    await _pumpFaqs(tester);

    await tester.enterText(find.byType(TextField), 'wallet');
    await tester.pumpAndSettle();

    // Matched on the answer text, not the question.
    expect(find.text('What payment methods are supported?'), findsOneWidget);
    expect(find.text('How do I book a ride on MyRide?'), findsNothing);

    await tester.enterText(find.byType(TextField), 'helicopter');
    await tester.pumpAndSettle();

    expect(find.text('No matching questions'), findsOneWidget);
  });

  testWidgets('a category chip filters to that category', (tester) async {
    await _pumpFaqs(tester);

    await tester.tap(find.text('Booking'));
    await tester.pumpAndSettle();

    expect(find.text('How do I book a ride on MyRide?'), findsOneWidget);
    expect(find.text('What payment methods are supported?'), findsNothing);

    // Tapping the selected chip again clears the filter.
    await tester.tap(find.text('Booking'));
    await tester.pumpAndSettle();

    expect(find.text('What payment methods are supported?'), findsOneWidget);
  });
}
