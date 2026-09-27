import '../core/support_contacts.dart';

/// "BOOKING" → "Booking", "IN_APP" → "In App". Kept local to this file — the
/// ticket models have their own copy for the same reason.
String _titleCase(String value) => value
    .split(RegExp(r'[\s_]+'))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
    .join(' ');

/// One published FAQ from `GET /api/customer/help-support`.
class SupportFaq {
  final String id;
  final String question;
  final String answer;

  /// The backend's own spelling — "BOOKING", "PAYMENTS", "WALLET". Uppercase
  /// is kept as sent: it is the key the category filter groups on, and new
  /// categories can appear without the app being rebuilt.
  final String category;

  /// The order support wants these shown in. Entries without one sort last
  /// rather than jumping to the top of the list.
  final int displayOrder;

  const SupportFaq({
    required this.id,
    required this.question,
    required this.answer,
    required this.category,
    required this.displayOrder,
  });

  factory SupportFaq.fromJson(Map<String, dynamic> json) {
    return SupportFaq(
      id: json['_id']?.toString() ?? '',
      question: json['question']?.toString().trim() ?? '',
      answer: json['answer']?.toString().trim() ?? '',
      category: json['category']?.toString().trim() ?? '',
      displayOrder: _parseOrder(json['displayOrder']),
    );
  }

  /// An entry with no question or no answer is nothing to show — those are
  /// dropped when the list is built rather than rendering an empty row.
  bool get isRenderable => question.isNotEmpty && answer.isNotEmpty;

  /// Stable key for tracking which rows the rider has expanded. Falls back to
  /// the question when the backend sends no id.
  String get key => id.isNotEmpty ? id : question;

  /// What the category chip reads — "PAYMENTS" → "Payments".
  String get categoryLabel =>
      category.isEmpty ? 'General' : _titleCase(category);

  /// Free-text match over both the question and the answer, so searching
  /// "wallet" still finds an entry that only mentions it in the answer.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return question.toLowerCase().contains(q) ||
        answer.toLowerCase().contains(q) ||
        categoryLabel.toLowerCase().contains(q);
  }

  /// Sorts unordered entries last instead of at position zero.
  static int _parseOrder(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parsed = int.tryParse(value?.toString() ?? '');
    return parsed ?? 1 << 30;
  }
}

/// The platform's support contacts and its published FAQ list.
///
/// Every field is optional on the wire — support can clear a channel from the
/// admin console — so each one has a `has…` test and the screens simply leave
/// out whatever is missing rather than showing a row that dials nothing.
class HelpSupportDetails {
  final String platformName;
  final String supportEmail;
  final String supportPhone;
  final String whatsAppNumber;
  final List<SupportFaq> faqs;

  const HelpSupportDetails({
    required this.platformName,
    required this.supportEmail,
    required this.supportPhone,
    required this.whatsAppNumber,
    required this.faqs,
  });

  factory HelpSupportDetails.fromJson(Map<String, dynamic> json) {
    final raw = json['faqs'];

    final faqs = raw is List
        ? raw
            .whereType<Map>()
            .map((f) => SupportFaq.fromJson(Map<String, dynamic>.from(f)))
            .where((f) => f.isRenderable)
            .toList()
        : <SupportFaq>[];

    // Support controls the order through displayOrder — but it is not unique
    // in practice (two entries both sit at 1 today), and Dart's sort is not
    // promised to be stable, so ties fall back to the order the backend sent
    // them in. Without that the list can reshuffle between two reads of the
    // same data.
    final ordered = faqs.indexed.toList()
      ..sort((a, b) {
        final byOrder = a.$2.displayOrder.compareTo(b.$2.displayOrder);
        return byOrder != 0 ? byOrder : a.$1.compareTo(b.$1);
      });

    return HelpSupportDetails(
      platformName: json['platformName']?.toString().trim() ?? '',
      supportEmail: json['supportEmail']?.toString().trim() ?? '',
      supportPhone: json['supportPhone']?.toString().trim() ?? '',
      whatsAppNumber: json['whatsAppNumber']?.toString().trim() ?? '',
      faqs: ordered.map((e) => e.$2).toList(),
    );
  }

  bool get hasEmail => supportEmail.isNotEmpty;

  bool get hasPhone => SupportContacts.normalisePhone(supportPhone).isNotEmpty;

  bool get hasWhatsApp =>
      SupportContacts.normaliseWhatsApp(whatsAppNumber).isNotEmpty;

  /// True when there is no channel at all to offer — the contact card shows
  /// its error state instead of an empty box.
  bool get hasNoContactChannel => !hasEmail && !hasPhone && !hasWhatsApp;

  Uri? get emailUri =>
      hasEmail ? SupportContacts.emailUriFor(supportEmail) : null;

  Uri? get phoneUri =>
      hasPhone ? SupportContacts.phoneUriFor(supportPhone) : null;

  Uri? get whatsAppUri =>
      hasWhatsApp ? SupportContacts.whatsAppUriFor(whatsAppNumber) : null;

  /// The phone number as it should be shown — the raw value, which is what
  /// support typed, not the dial-normalised one.
  String get displayPhone => supportPhone;

  /// Distinct FAQ categories in the order they first appear, which after the
  /// sort above is support's own display order.
  List<String> get categories {
    final seen = <String>[];
    for (final faq in faqs) {
      if (faq.category.isNotEmpty && !seen.contains(faq.category)) {
        seen.add(faq.category);
      }
    }
    return seen;
  }

  static const empty = HelpSupportDetails(
    platformName: '',
    supportEmail: '',
    supportPhone: '',
    whatsAppNumber: '',
    faqs: <SupportFaq>[],
  );
}
