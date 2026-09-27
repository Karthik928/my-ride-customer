import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/support_contacts.dart';
import 'package:myride/models/help_support_model.dart';

/// The response as `GET /api/customer/help-support` actually sends it, trimmed
/// to three FAQs — deliberately out of displayOrder, which the wire format
/// does not promise to be sorted by.
const _payload = '''
{
  "success": true,
  "message": "Customer help and support details fetched successfully",
  "data": {
    "platformName": "MyRide",
    "supportEmail": "support@myride.in",
    "supportPhone": "9000000000",
    "whatsAppNumber": "7659938647",
    "faqs": [
      {
        "_id": "6ab115f5a89e1b2345678903",
        "question": "How is my ride fare calculated?",
        "answer": "Ride fare is calculated based on the base fare.",
        "category": "FARES",
        "displayOrder": 3
      },
      {
        "_id": "6ab115f5a89e1b2345678901",
        "question": "How do I book a ride on MyRide?",
        "answer": "Open the app and enter your destination.",
        "category": "BOOKING",
        "displayOrder": 1
      },
      {
        "_id": "6ab115f5a89e1b2345678902",
        "question": "What payment methods are supported?",
        "answer": "Cash, wallet, UPI, cards or net banking.",
        "category": "PAYMENTS",
        "displayOrder": 2
      }
    ]
  }
}
''';

HelpSupportDetails _parse(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  return HelpSupportDetails.fromJson(
    Map<String, dynamic>.from(decoded['data'] as Map),
  );
}

void main() {
  group('HelpSupportDetails.fromJson', () {
    test('reads the contacts and orders FAQs by displayOrder', () {
      final details = _parse(_payload);

      expect(details.platformName, 'MyRide');
      expect(details.supportEmail, 'support@myride.in');
      expect(details.supportPhone, '9000000000');
      expect(details.whatsAppNumber, '7659938647');

      expect(
        details.faqs.map((f) => f.category).toList(),
        ['BOOKING', 'PAYMENTS', 'FARES'],
      );
      expect(details.categories, ['BOOKING', 'PAYMENTS', 'FARES']);
    });

    test('drops entries with no question or no answer', () {
      final details = HelpSupportDetails.fromJson({
        'faqs': [
          {'question': 'Real question?', 'answer': 'Real answer.'},
          {'question': 'Missing answer?', 'answer': ''},
          {'question': '', 'answer': 'Orphan answer.'},
        ],
      });

      expect(details.faqs, hasLength(1));
      expect(details.faqs.single.question, 'Real question?');
      // No category: the chip still reads, it just says General.
      expect(details.faqs.single.categoryLabel, 'General');
    });

    test('sorts entries without a displayOrder last', () {
      final details = HelpSupportDetails.fromJson({
        'faqs': [
          {'question': 'No order', 'answer': 'a'},
          {'question': 'Second', 'answer': 'b', 'displayOrder': 2},
          {'question': 'First', 'answer': 'c', 'displayOrder': '1'},
        ],
      });

      expect(
        details.faqs.map((f) => f.question).toList(),
        ['First', 'Second', 'No order'],
      );
    });

    test('entries sharing a displayOrder keep the order they arrived in', () {
      // Live data really does this — two FAQs both sit at displayOrder 1.
      final details = HelpSupportDetails.fromJson({
        'faqs': [
          {'question': 'Safety', 'answer': 'a', 'displayOrder': 1},
          {'question': 'Booking', 'answer': 'b', 'displayOrder': 1},
          {'question': 'Support', 'answer': 'c', 'displayOrder': 2},
          {'question': 'Payments', 'answer': 'd', 'displayOrder': 2},
        ],
      });

      expect(
        details.faqs.map((f) => f.question).toList(),
        ['Safety', 'Booking', 'Support', 'Payments'],
      );
    });

    test('a missing or empty payload is an absence, not a crash', () {
      final details = HelpSupportDetails.fromJson({});

      expect(details.faqs, isEmpty);
      expect(details.categories, isEmpty);
      expect(details.hasNoContactChannel, isTrue);
      expect(details.emailUri, isNull);
      expect(details.phoneUri, isNull);
      expect(details.whatsAppUri, isNull);
    });

    test('a blank channel is left out rather than shown as an empty row', () {
      final details = HelpSupportDetails.fromJson({
        'supportEmail': '  ',
        'supportPhone': '9000000000',
        'whatsAppNumber': '',
      });

      expect(details.hasEmail, isFalse);
      expect(details.hasWhatsApp, isFalse);
      expect(details.hasPhone, isTrue);
      expect(details.hasNoContactChannel, isFalse);
    });
  });

  group('SupportFaq.matches', () {
    final details = _parse(_payload);

    test('searches the answer as well as the question', () {
      final booking = details.faqs.first;

      expect(booking.matches(''), isTrue);
      expect(booking.matches('BOOK'), isTrue);
      expect(booking.matches('destination'), isTrue, reason: 'answer text');
      expect(booking.matches('Booking'), isTrue, reason: 'category label');
      expect(booking.matches('helicopter'), isFalse);
    });
  });

  group('contact links', () {
    test('tel: strips separators and keeps a leading +', () {
      expect(
        SupportContacts.phoneUriFor('1800-123 4567').toString(),
        'tel:18001234567',
      );
      expect(
        SupportContacts.phoneUriFor('+91 90000 00000').toString(),
        'tel:+919000000000',
      );
    });

    test('wa.me gets the country code for a bare 10-digit mobile', () {
      expect(
        SupportContacts.whatsAppUriFor('7659938647').toString(),
        'https://wa.me/917659938647',
      );
      // Already international — left alone.
      expect(
        SupportContacts.whatsAppUriFor('+91 76599 38647').toString(),
        'https://wa.me/917659938647',
      );
    });

    test('mailto carries the support subject', () {
      final uri = SupportContacts.emailUriFor('support@myride.in');

      expect(uri.scheme, 'mailto');
      expect(uri.path, 'support@myride.in');
      expect(uri.queryParameters['subject'],
          SupportContacts.supportEmailSubject);
    });

    test('the fetched details are what the SOS sheet then dials', () {
      final details = _parse(_payload);

      SupportContacts.applyRemote(
        phone: details.supportPhone,
        email: details.supportEmail,
        whatsAppNumber: details.whatsAppNumber,
      );

      expect(SupportContacts.supportPhoneUri.toString(), 'tel:9000000000');
      expect(SupportContacts.supportEmail, 'support@myride.in');

      // A channel cleared in the admin console must not wipe the others.
      SupportContacts.applyRemote(phone: '   ');
      expect(SupportContacts.supportPhone, '9000000000');

      // Emergency services is never overridden by the backend.
      expect(SupportContacts.emergencyServices, '112');
    });
  });
}
