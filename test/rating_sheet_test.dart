import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/app_colors.dart';
import 'package:myride/core/theme.dart';
import 'package:myride/widgets/rate_ride_card.dart';
import 'package:myride/widgets/rating_modal.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Opens the sheet from a button and records what it resolves to.
Future<List<int?>> _open(
  WidgetTester tester, {
  int initialStars = 0,
  ThemeMode mode = ThemeMode.light,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final results = <int?>[];
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: mode,
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () async => results.add(await showRatingSheet(
              context,
              rideId: 'ride-1',
              driverName: 'Nisha Thomas',
              vehicle: 'Auto',
              initialStars: initialStars,
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}

Color? _textColor(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('nothing to submit until a star is chosen', (tester) async {
    await _open(tester);

    expect(find.text('How was your ride?'), findsOneWidget);
    expect(find.text('Rate your trip with Nisha Thomas · Auto'), findsOneWidget);
    expect(find.text('Tap a star to rate'), findsOneWidget);
    // Tags and the comment wait for a rating to explain.
    expect(find.text('What went well?'), findsNothing);
    expect(find.byType(TextField), findsNothing);

    final submit = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(submit.onPressed, isNull);
  });

  testWidgets('tags follow the rating, and read clearly', (tester) async {
    await _open(tester);

    await tester.tap(find.bySemanticsLabel('5 stars'));
    await tester.pumpAndSettle();
    expect(find.text('Excellent'), findsOneWidget);
    expect(find.text('What went well?'), findsOneWidget);
    expect(find.text('Safe driving'), findsOneWidget);

    // The bug this replaces: grey label on a grey chip.
    expect(_textColor(tester, 'Safe driving'), AppColors.lightTextPrimary);

    await tester.tap(find.bySemanticsLabel('2 stars'));
    await tester.pumpAndSettle();
    expect(find.text('Below average'), findsOneWidget);
    expect(find.text('What could be better?'), findsOneWidget);
    expect(find.text('Safe driving'), findsNothing);
    expect(find.text('Late pickup'), findsOneWidget);
  });

  testWidgets('chips stay readable in dark mode', (tester) async {
    await _open(tester, initialStars: 5, mode: ThemeMode.dark);
    expect(_textColor(tester, 'Safe driving'), AppColors.darkTextPrimary);
  });

  testWidgets('submits the stars, tags and comment, then says thanks',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => call.method == 'read' ? 'token' : null,
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      null,
    ));

    Map<String, dynamic>? posted;
    final backend = MockClient((request) async {
      posted = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({'success': true, 'message': 'Rating submitted'}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    await http.runWithClient(() async {
      final results = await _open(tester, initialStars: 4);

      await tester.tap(find.text('On time'));
      await tester.tap(find.text('Polite driver'));
      await tester.enterText(find.byType(TextField), 'Very smooth trip');
      await tester.pump();

      await tester.ensureVisible(find.text('Submit rating'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Submit rating'));
      // Reading the token and posting finish in a few microtask hops.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Thanks for your feedback!'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pumpAndSettle();

      expect(posted, {
        'rideId': 'ride-1',
        'rating': 4,
        'review': 'On time, Polite driver. Very smooth trip',
      });
      expect(results, [4]);
    }, () => backend);
  });

  testWidgets('skipping resolves to nothing', (tester) async {
    final results = await _open(tester);
    await tester.tap(find.text('Skip for now'));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });

  group('RateRideCard', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      int? rating,
      bool reviewed = false,
    }) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: RateRideCard(
              rideId: 'ride-1',
              driverName: 'Nisha Thomas',
              rating: rating,
              reviewed: reviewed,
              review: 'Safe driving',
              onRated: (_) {},
            ),
          ),
        ),
      ));
    }

    testWidgets('a star opens the sheet with that rating chosen',
        (tester) async {
      await pumpCard(tester);
      expect(find.text('Rate your ride'), findsOneWidget);
      expect(find.text('How was your trip with Nisha?'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('4 stars'));
      await tester.pumpAndSettle();

      expect(find.text('How was your ride?'), findsOneWidget);
      expect(find.text('Good'), findsOneWidget);
      expect(find.text('What went well?'), findsOneWidget);
    });

    testWidgets('once rated, shows what was given', (tester) async {
      await pumpCard(tester, rating: 4);
      expect(find.text('You rated this ride'), findsOneWidget);
      expect(find.text('Good'), findsOneWidget);
      expect(find.text('“Safe driving”'), findsOneWidget);
      expect(find.text('Rate your ride'), findsNothing);
    });

    testWidgets('reviewed without a score never asks again', (tester) async {
      await pumpCard(tester, reviewed: true);
      expect(find.text('You rated this ride'), findsOneWidget);
      expect(find.text('Thanks for the feedback'), findsOneWidget);
      expect(find.text('Rate your ride'), findsNothing);
    });
  });
}
