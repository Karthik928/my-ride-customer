import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/sos_alert_model.dart';
import 'package:myride/services/sos_service.dart';
import 'package:myride/widgets/sos_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ride = 'ride-1';

Future<void> _openSheet(WidgetTester tester, {bool rideActive = true}) async {
  // A phone-sized screen, not the 800×600 test default.
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => showSosSheet(
                context,
                SosTripInfo(
                  rideId: _ride,
                  driverName: 'K. Ramesh',
                  driverPlate: 'TS 09 AB 1234',
                  pickup: 'HiTech City',
                  drop: 'Secunderabad',
                  rideActive: rideActive,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );

  await tester.tap(find.text('open'));
  await _settle(tester);
}

/// The SOS button's halo never stops, so pumpAndSettle would never return.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Holds the SOS button for [duration], frame by frame — an animation's first
/// frame only records its start time, so a single long pump would see none of
/// the hold.
Future<void> _holdSos(WidgetTester tester, Duration duration) async {
  const frame = Duration(milliseconds: 50);
  final gesture = await tester.startGesture(tester.getCenter(find.text('SOS')));
  for (var held = Duration.zero; held <= duration; held += frame) {
    await tester.pump(frame);
  }
  await gesture.up();
  await _settle(tester);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SosService.active.value = null;
  });

  testWidgets('a tap alone never starts the countdown', (tester) async {
    await _openSheet(tester);

    await tester.tap(find.text('SOS'));
    await _settle(tester);

    expect(find.text('SENDING SOS'), findsNothing);
    expect(find.text('Keep holding until the ring fills'), findsOneWidget);
  });

  testWidgets('letting go before the ring fills sends nothing', (tester) async {
    await _openSheet(tester);

    await _holdSos(tester, const Duration(milliseconds: 900));

    expect(find.text('SENDING SOS'), findsNothing);
    expect(find.text('Keep holding until the ring fills'), findsOneWidget);
  });

  testWidgets('a full hold starts a countdown that can be cancelled',
      (tester) async {
    await _openSheet(tester);

    await _holdSos(tester, const Duration(milliseconds: 1600));
    expect(find.text('SENDING SOS'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await _settle(tester);
    expect(find.text('4'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await _settle(tester);

    expect(find.text('SENDING SOS'), findsNothing);
    expect(find.text('Cancelled — nothing was sent'), findsOneWidget);

    // Well past where it would have fired — still nothing.
    await tester.pump(const Duration(seconds: 6));
    await _settle(tester);
    expect(find.text('SOS not sent'), findsNothing);
    expect(find.text('Alerting safety team…'), findsNothing);
  });

  testWidgets('back during the countdown cancels it instead of closing',
      (tester) async {
    await _openSheet(tester);
    await _holdSos(tester, const Duration(milliseconds: 1600));

    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(find.text('SENDING SOS'), findsNothing);
    expect(find.text('Cancelled — nothing was sent'), findsOneWidget);
  });

  testWidgets('the countdown sends on its own when it runs out',
      (tester) async {
    await _openSheet(tester);
    await _holdSos(tester, const Duration(milliseconds: 1600));

    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await _settle(tester);
    expect(find.text('Alerting safety team…'), findsOneWidget);

    // Reading the token (for the contact, then for the alert) goes over
    // platform channels, which answer in real time rather than on the test's
    // fake clock.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await _settle(tester);
    }

    // Signed out in tests, so the send is refused — which proves it ran.
    expect(find.text('SOS not sent'), findsOneWidget);
    expect(find.textContaining("You're signed out"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a ride that has ended offers the phone numbers, not SOS',
      (tester) async {
    await _openSheet(tester, rideActive: false);

    expect(find.text('SOS'), findsNothing);
    expect(find.text('SOS alerts work during an active ride.'), findsOneWidget);
    expect(find.text('Call 112'), findsOneWidget);
  });

  testWidgets('an alert already raised on this ride is shown, not re-offered',
      (tester) async {
    SosService.active.value = SosAlert.fromJson(
      {
        'alertId': 'SOS-M1A2B3C4',
        'status': 'ACTIVE',
        'location': {'lat': 17.4485, 'lng': 78.3745, 'address': 'Madhapur'},
        'whatsapp': {
          'sent': true,
          'deliveries': [
            {
              'recipient': 'CUSTOMER_EMERGENCY_CONTACT',
              'name': 'Family Member',
              'phone': '9848012345',
              'success': true,
            },
          ],
        },
      },
      rideId: _ride,
    );

    await _openSheet(tester);

    expect(find.text('SOS ACTIVE'), findsOneWidget);
    expect(find.text('Ref SOS-M1A2B3C4'), findsOneWidget);
    expect(find.text('Alerted on WhatsApp'), findsOneWidget);
    expect(find.text('Madhapur'), findsOneWidget);
    expect(find.text('SOS'), findsNothing);
  });

  group('once sent, reaches the emergency contact from the phone', () {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<String> dialled;
    late List<String> opened;
    late bool callAllowed;

    /// The profile carries the contact; the SOS endpoint answers as it does.
    final backend = MockClient((request) async {
      final path = request.url.path;
      final Object body;
      if (path.endsWith('/api/customers/me')) {
        body = {
          'success': true,
          'data': {
            'name': 'Ayesha Khan',
            'emergencyContact': {
              'name': 'Family Member',
              'phone': '9848012345',
              'relation': 'Father',
            },
          },
        };
      } else if (path.endsWith('/api/customer/sos')) {
        body = {
          'success': true,
          'data': [
            {
              'alertId': 'SOS-M1A2B3C4',
              'status': 'ACTIVE',
              'whatsapp': {
                'sent': true,
                'deliveries': [
                  {
                    'recipient': 'CUSTOMER_EMERGENCY_CONTACT',
                    'name': 'Family Member',
                    'phone': '9848012345',
                    'success': true,
                  },
                ],
              },
            },
          ],
        };
      } else {
        body = {'success': false};
      }
      return http.Response(jsonEncode(body), 200,
          headers: {'content-type': 'application/json'});
    });

    setUp(() {
      dialled = [];
      opened = [];
      callAllowed = true;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async => call.method == 'read' ? 'token' : null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_phone_direct_caller'),
        (call) async {
          dialled.add((call.arguments as Map)['number'] as String);
          return callAllowed;
        },
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/url_launcher'),
        (call) async {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        },
      );
    });

    tearDown(() {
      for (final name in [
        'plugins.it_nomads.com/flutter_secure_storage',
        'flutter_phone_direct_caller',
        'plugins.flutter.io/url_launcher',
      ]) {
        messenger.setMockMethodCallHandler(MethodChannel(name), null);
      }
    });

    Future<void> sendSos(WidgetTester tester) async {
      await _openSheet(tester);
      // Profile and GPS load while the sheet is open.
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await _settle(tester);
      }
      await _holdSos(tester, const Duration(milliseconds: 1600));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 150)),
        );
        await _settle(tester);
      }
    }

    testWidgets('calls them straight away', (tester) async {
      await http.runWithClient(() => sendSos(tester), () => backend);

      expect(dialled, ['9848012345']);
      expect(opened, isEmpty);
      expect(find.text('SOS ACTIVE'), findsOneWidget);
      expect(
        find.text('Alerted on WhatsApp · called from your phone'),
        findsOneWidget,
      );
    });

    testWidgets('opens a text to them when the call is refused',
        (tester) async {
      callAllowed = false;
      await http.runWithClient(() => sendSos(tester), () => backend);

      expect(dialled, ['9848012345']);
      expect(opened, hasLength(1));
      expect(opened.single, startsWith('sms:9848012345'));
      expect(Uri.decodeComponent(opened.single), contains('need help'));
    });
  });
}
