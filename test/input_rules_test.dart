import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myride/core/input_rules.dart';

/// Runs a list the way EditableText does: every formatter sees the same
/// [before] as the old value, each one handing its result to the next.
String typed(List<TextInputFormatter> formatters, String before, String after) {
  final old = TextEditingValue(
    text: before,
    selection: TextSelection.collapsed(offset: before.length),
  );
  var value = TextEditingValue(
    text: after,
    selection: TextSelection.collapsed(offset: after.length),
  );
  for (final formatter in formatters) {
    value = formatter.formatEditUpdate(old, value);
  }
  return value.text;
}

void main() {
  group('name formatter', () {
    final name = AppInputFormatters.name();

    test('drops digits and symbols as they are typed', () {
      expect(typed(name, 'Ravi', 'Ravi9'), 'Ravi');
      expect(typed(name, 'Ravi', 'Ravi@'), 'Ravi');
      expect(typed(name, '', 'R4v! Kum@r'), 'Rv Kumr');
    });

    test('keeps the marks real names carry', () {
      expect(typed(name, '', "D'Souza"), "D'Souza");
      expect(typed(name, '', 'Anne-Marie'), 'Anne-Marie');
      expect(typed(name, '', 'Dr. Rao'), 'Dr. Rao');
    });

    test('refuses a leading space and collapses repeats', () {
      expect(typed(name, '', '  Ravi'), 'Ravi');
      expect(typed(name, 'Ravi ', 'Ravi  '), 'Ravi ');
      expect(typed(name, '', 'Ravi   Kumar'), 'Ravi Kumar');
    });

    test('stops at the length cap', () {
      expect(typed(AppInputFormatters.name(maxLength: 5), '', 'Ravindra'),
          'Ravin');
    });
  });

  group('mobile formatter', () {
    final mobile = AppInputFormatters.mobile();

    test('accepts nothing but digits', () {
      expect(typed(mobile, '98765', '98765a'), '98765');
      expect(typed(mobile, '98765', '98765 '), '98765');
      expect(typed(mobile, '', '+91-98765'), '9198765');
    });

    test('refuses a first digit that no Indian mobile starts with', () {
      for (final bad in ['0', '1', '2', '3', '4', '5']) {
        expect(typed(mobile, '', bad), '', reason: 'started with $bad');
      }
      expect(typed(mobile, '', '6'), '6');
      expect(typed(mobile, '', '9'), '9');
    });

    test('caps at ten digits', () {
      expect(typed(mobile, '9876543210', '98765432101'), '9876543210');
    });
  });

  group('validators', () {
    test('name', () {
      expect(AppValidators.name(''), 'Name is required');
      expect(AppValidators.name('', required: false), isNull);
      expect(AppValidators.name('R'), 'Name must be at least 2 letters');
      expect(AppValidators.name('R2'), 'Enter a valid name');
      expect(AppValidators.name('  Ravi Kumar  '), isNull);
      expect(
        AppValidators.name('', label: 'contact name'),
        'Contact name is required',
      );
    });

    test('email', () {
      expect(AppValidators.email(''), 'Email address is required');
      expect(AppValidators.email('ravi@'), 'Enter a valid email address');
      expect(AppValidators.email('ravi@gmail'), 'Enter a valid email address');
      expect(AppValidators.email('@gmail.com'), 'Enter a valid email address');
      expect(AppValidators.email('ravi@gmail.com'), isNull);
      expect(AppValidators.email('ravi.k+ride@mail.co.in'), isNull);
    });

    test('mobile', () {
      expect(AppValidators.mobile(''), 'Mobile number is required');
      expect(AppValidators.mobile('', required: false), isNull);
      expect(AppValidators.mobile('98765'), 'Mobile number must be 10 digits');
      // Only reachable from a server value — the formatter blocks it on entry.
      expect(AppValidators.mobile('5876543210'), 'Enter a valid mobile number');
      expect(AppValidators.mobile('9876543210'), isNull);
      expect(
        AppValidators.mobile('123', label: 'contact number'),
        'Contact number must be 10 digits',
      );
    });
  });
}
