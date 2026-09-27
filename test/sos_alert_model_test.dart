import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/support_contacts.dart';
import 'package:myride/models/sos_alert_model.dart';
import 'package:myride/services/sos_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The response as `POST /api/customer/sos` actually sends it — `data` is a
/// one-element list, and WhatsApp reports per recipient.
const _payload = r'''
{
  "success": true,
  "message": "SOS alert triggered successfully. Emergency WhatsApp alert prepared.",
  "data": [
    {
      "alertId": "SOS-M1A2B3C4",
      "rideId": "65f01234abcd5678ef901234",
      "customerId": "65f98765dcba4321fe876543",
      "driverId": "65f55555aaaa6666bbbb7777",
      "severity": "CRITICAL",
      "status": "ACTIVE",
      "location": {
        "lat": 17.4485,
        "lng": 78.3745,
        "address": "Near Inorbit Mall, Madhapur, Hyderabad, Telangana"
      },
      "message": "Emergency SOS Alert - I feel unsafe!",
      "whatsapp": {
        "sent": true,
        "messageText": "EMERGENCY SOS ALERT - MYRIDE\n\nDriver: K. Ramesh (9848012345)",
        "emergencyContact": { "name": "Family Member", "phone": "9848012345" },
        "admin": { "phone": "7659938647" },
        "deliveries": [
          {
            "recipient": "CUSTOMER_EMERGENCY_CONTACT",
            "name": "Family Member",
            "phone": "9848012345",
            "success": true,
            "provider": "META_CLOUD_API"
          },
          {
            "recipient": "ADMIN_WHATSAPP",
            "phone": "7659938647",
            "success": true,
            "provider": "META_CLOUD_API"
          }
        ]
      }
    }
  ]
}
''';

Map<String, dynamic> _firstAlert(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  return Map<String, dynamic>.from((decoded['data'] as List).first as Map);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SosAlert.fromJson', () {
    test('reads the sample response', () {
      final alert = SosAlert.fromJson(_firstAlert(_payload));

      expect(alert.alertId, 'SOS-M1A2B3C4');
      expect(alert.rideId, '65f01234abcd5678ef901234');
      expect(alert.status, 'ACTIVE');
      expect(alert.severity, SosSeverity.critical);
      expect(alert.message, 'Emergency SOS Alert - I feel unsafe!');

      expect(alert.location, isNotNull);
      expect(alert.location!.lat, 17.4485);
      expect(alert.location!.lng, 78.3745);
      expect(alert.location!.label,
          'Near Inorbit Mall, Madhapur, Hyderabad, Telangana');
      expect(alert.location!.mapsUrl,
          'https://maps.google.com/?q=17.4485,78.3745');

      expect(alert.whatsApp.sent, isTrue);
      expect(alert.whatsApp.deliveries, hasLength(2));

      final contact = alert.whatsApp.emergencyContact;
      expect(contact, isNotNull);
      expect(contact!.name, 'Family Member');
      expect(contact.phone, '9848012345');
      expect(contact.success, isTrue);
    });

    test('keys the alert by the ride id the app sent', () {
      final alert = SosAlert.fromJson(_firstAlert(_payload), rideId: 'mine');
      expect(alert.rideId, 'mine');
    });

    test('a failed delivery to the contact reads as not reached', () {
      final json = _firstAlert(_payload);
      ((json['whatsapp'] as Map)['deliveries'] as List).first['success'] =
          false;

      final alert = SosAlert.fromJson(json);
      expect(alert.whatsApp.emergencyContact!.success, isFalse);
    });

    test('no contact saved means no contact delivery', () {
      final json = _firstAlert(_payload);
      (json['whatsapp'] as Map)['deliveries'] = [
        {'recipient': 'ADMIN_WHATSAPP', 'phone': '7659938647', 'success': true},
      ];

      expect(SosAlert.fromJson(json).whatsApp.emergencyContact, isNull);
    });

    test('tolerates a bare response', () {
      final alert = SosAlert.fromJson({'alertId': 'SOS-1'});

      expect(alert.alertId, 'SOS-1');
      expect(alert.location, isNull);
      expect(alert.whatsApp.sent, isFalse);
      expect(alert.whatsApp.deliveries, isEmpty);
    });

    test('half a position is no position', () {
      expect(SosLocation.fromJson({'lat': 17.4}), isNull);
      expect(SosLocation.fromJson({'lat': '17.4', 'lng': '78.3'})!.lng, 78.3);
    });

    test('survives a round trip through toJson', () {
      final raisedAt = DateTime(2026, 9, 25, 22, 41);
      final original = SosAlert.fromJson(
        _firstAlert(_payload),
        rideId: 'ride-1',
        raisedAt: raisedAt,
      );

      final copy = SosAlert.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(copy.alertId, original.alertId);
      expect(copy.rideId, 'ride-1');
      expect(copy.raisedAt, raisedAt);
      expect(copy.location!.address, original.location!.address);
      expect(copy.whatsApp.emergencyContact!.success, isTrue);
    });

    test('never writes the WhatsApp message text to disk', () {
      final stored = jsonEncode(SosAlert.fromJson(_firstAlert(_payload)));
      expect(stored, isNot(contains('messageText')));
      expect(stored, isNot(contains('K. Ramesh')));
    });
  });

  group('SosService.restore', () {
    setUp(() => SosService.active.value = null);

    Future<void> store(SosAlert alert) async {
      SharedPreferences.setMockInitialValues({
        SosService.storeKey: jsonEncode(alert.toJson()),
      });
    }

    SosAlert alertFor(String rideId, {DateTime? raisedAt}) => SosAlert.fromJson(
          _firstAlert(_payload),
          rideId: rideId,
          raisedAt: raisedAt ?? DateTime.now(),
        );

    test('finds the alert raised on this ride', () async {
      await store(alertFor('ride-1'));

      final restored = await SosService.restore('ride-1');

      expect(restored?.alertId, 'SOS-M1A2B3C4');
      expect(SosService.active.value?.rideId, 'ride-1');
    });

    test("ignores another ride's alert", () async {
      await store(alertFor('ride-1'));

      expect(await SosService.restore('ride-2'), isNull);
      expect(SosService.active.value, isNull);
    });

    test('drops an alert past its lifetime', () async {
      await store(alertFor(
        'ride-1',
        raisedAt: DateTime.now().subtract(const Duration(hours: 13)),
      ));

      expect(await SosService.restore('ride-1'), isNull);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SosService.storeKey), isNull);
    });

    test('nothing stored is nothing restored', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await SosService.restore('ride-1'), isNull);
    });

    test('an alert already in memory wins', () async {
      SharedPreferences.setMockInitialValues({});
      SosService.active.value = alertFor('ride-1');

      expect((await SosService.restore('ride-1'))?.rideId, 'ride-1');
    });
  });

  group('SupportContacts.smsUriFor', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('encodes spaces as %20, never +', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final uri = SupportContacts.smsUriFor('98480 12345', body: 'I need help');

      expect(uri.toString(), 'sms:9848012345?body=I%20need%20help');
    });

    test('uses & before the body on iOS', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final uri = SupportContacts.smsUriFor('9848012345', body: 'Help');

      expect(uri.toString(), 'sms:9848012345&body=Help');
    });

    test('leaves the recipient to the rider when there is none', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(
        SupportContacts.smsUriFor('', body: 'Hi').toString(),
        'sms:?body=Hi',
      );
    });
  });
}
