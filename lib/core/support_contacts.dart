import 'package:flutter/foundation.dart';

/// Support and safety contact details.
///
/// The real values now come from `GET /api/customer/help-support` — whenever
/// that is read, [applyRemote] is called with what came back and every caller
/// below starts using it. The constants here are only the cold-start fallback,
/// for the case where nothing has read that endpoint yet (the in-ride SOS
/// sheet on a session where Help & Support was never opened).
///
/// ⚠️ THE FALLBACK VALUES ARE STILL PLACEHOLDERS and must be replaced before
/// release — they are what a rider reaches when the support details have not
/// loaded.
///
/// The emergency services number ([emergencyServices]) is deliberately
/// separate: it is not a placeholder, is never overridden by the backend, and
/// must not be changed as part of that swap.
class SupportContacts {
  const SupportContacts._();

  /// PLACEHOLDER — customer support phone line, used until the backend's own
  /// number has been read.
  static const String fallbackSupportPhone = '1800-123-4567';

  /// PLACEHOLDER — support inbox.
  static const String fallbackSupportEmail = 'support@example.com';

  /// PLACEHOLDER — WhatsApp number in wa.me form (country code, no `+`).
  static const String fallbackSupportWhatsAppNumber = '911800000000';

  /// India's single emergency number. NOT a placeholder — real, and correct.
  static const String emergencyServices = '112';

  /// Subject line used when opening the mail client.
  static const String supportEmailSubject = 'App Support';

  /// Default country code for a number stored without one. The admin console
  /// stores bare 10-digit Indian mobiles, which `wa.me` will not accept.
  static const String defaultCountryCode = '91';

  static String? _remotePhone;
  static String? _remoteEmail;
  static String? _remoteWhatsApp;

  /// Adopts the contact details fetched from the backend.
  ///
  /// Held in memory for the life of the process, not persisted: the point is
  /// that anything dialling support after the details have been read once —
  /// the SOS sheet included — reaches the real line rather than the
  /// placeholder above. Blank values are ignored so clearing one channel in
  /// the admin console cannot wipe the others.
  static void applyRemote({
    String? phone,
    String? email,
    String? whatsAppNumber,
  }) {
    if (phone != null && phone.trim().isNotEmpty) _remotePhone = phone.trim();
    if (email != null && email.trim().isNotEmpty) _remoteEmail = email.trim();
    if (whatsAppNumber != null && whatsAppNumber.trim().isNotEmpty) {
      _remoteWhatsApp = whatsAppNumber.trim();
    }
  }

  static String get supportPhone => _remotePhone ?? fallbackSupportPhone;

  static String get supportEmail => _remoteEmail ?? fallbackSupportEmail;

  static String get supportWhatsAppNumber =>
      _remoteWhatsApp ?? fallbackSupportWhatsAppNumber;

  static Uri get supportPhoneUri => phoneUriFor(supportPhone);

  static Uri get supportEmailUri => emailUriFor(supportEmail);

  static Uri get supportWhatsAppUri => whatsAppUriFor(supportWhatsAppNumber);

  // ── Link builders ──────────────────────────────────────────────────────────

  /// `tel:` does not reliably handle separators, so spaces, dashes and
  /// brackets are stripped. A leading `+` is kept — it is what makes an
  /// international number dial correctly.
  static String normalisePhone(String phone) {
    final trimmed = phone.trim();
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    return trimmed.startsWith('+') ? '+$digits' : digits;
  }

  /// `wa.me` wants the full international number with no `+`. A bare 10-digit
  /// mobile is the common case in the admin console, so it gets the country
  /// code prepended rather than opening a chat that does not exist.
  static String normaliseWhatsApp(String number) {
    final digits = number.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    return digits.length == 10 ? '$defaultCountryCode$digits' : digits;
  }

  static Uri phoneUriFor(String phone) =>
      Uri(scheme: 'tel', path: normalisePhone(phone));

  static Uri emailUriFor(String email, {String subject = supportEmailSubject}) =>
      Uri(
        scheme: 'mailto',
        path: email.trim(),
        queryParameters: {'subject': subject},
      );

  static Uri whatsAppUriFor(String number) =>
      Uri.parse('https://wa.me/${normaliseWhatsApp(number)}');

  /// An `sms:` link with the message already written. [phone] may be empty,
  /// which leaves the rider to pick the recipient.
  ///
  /// Built by hand rather than with `queryParameters`, which encodes spaces as
  /// `+` — and some messaging apps then show the plus signs literally. The
  /// separator differs too: iOS reads the body only after `&`, Android only
  /// after `?`.
  static Uri smsUriFor(String phone, {String body = ''}) {
    final to = normalisePhone(phone);
    if (body.isEmpty) return Uri(scheme: 'sms', path: to);
    final separator = defaultTargetPlatform == TargetPlatform.iOS ? '&' : '?';
    return Uri.parse('sms:$to${separator}body=${Uri.encodeComponent(body)}');
  }
}
