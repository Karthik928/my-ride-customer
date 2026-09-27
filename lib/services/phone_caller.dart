import 'package:flutter/foundation.dart';
import 'package:flutter_phone_direct_caller/flutter_phone_direct_caller.dart';

import '../core/support_contacts.dart';

/// Places a phone call straight away, without stopping at the dialer.
///
/// Only for the SOS: everywhere else a `tel:` link opening the dialer is the
/// right amount of friction. After an SOS has been deliberately sent, a dialer
/// waiting for one more tap is a call that may never be made.
class PhoneCaller {
  PhoneCaller._();

  /// Calls [number] directly. True when the call was started.
  ///
  /// Android asks for the phone-call permission the first time it is needed;
  /// refused, or on a device that cannot make calls, this is false and nothing
  /// has happened. iOS always shows its own "Call …?" confirmation — no app
  /// can skip it — and reports true once it has.
  static Future<bool> call(String number) async {
    final dialable = SupportContacts.normalisePhone(number);
    if (dialable.isEmpty) return false;

    try {
      final started = await FlutterPhoneDirectCaller.callNumber(dialable)
          // A permission prompt left unanswered must not hold the fallback
          // back forever.
          .timeout(const Duration(seconds: 45), onTimeout: () => false);
      return started == true;
    } catch (e) {
      debugPrint('Direct call failed: $e');
      return false;
    }
  }
}
