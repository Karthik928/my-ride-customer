/// Statuses a support ticket moves through, as the backend's schema spells
/// them. Uppercase is not cosmetic — these are sent back as the `status`
/// filter on the list endpoint, which matches exactly.
class SupportTicketStatus {
  SupportTicketStatus._();

  static const open = 'OPEN';
  static const inProgress = 'IN_PROGRESS';
  static const resolved = 'RESOLVED';
  static const closed = 'CLOSED';

  static const all = [open, inProgress, resolved, closed];

  /// "IN_PROGRESS" → "In progress", for display. Falls back to a title-cased
  /// version of anything the backend adds later.
  static String label(String status) {
    switch (status.toUpperCase()) {
      case open:
        return 'Open';
      case inProgress:
        return 'In progress';
      case resolved:
        return 'Resolved';
      case closed:
        return 'Closed';
      default:
        return status.isEmpty ? 'Unknown' : _titleCase(status);
    }
  }

  /// A closed ticket is read-only — the reply composer is disabled for it.
  static bool isClosed(String status) => status.toUpperCase() == closed;
}

/// Who wrote a message on a ticket.
class SupportSenderType {
  SupportSenderType._();

  static const customer = 'CUSTOMER';
  static const admin = 'ADMIN';
}

/// Priorities the backend assigns. The customer never picks one — it comes
/// from the category's `defaultPriority` and whatever support later sets.
class SupportTicketPriority {
  SupportTicketPriority._();

  static const low = 'LOW';
  static const medium = 'MEDIUM';
  static const high = 'HIGH';
  static const urgent = 'URGENT';

  static String label(String priority) =>
      priority.isEmpty ? '' : _titleCase(priority);
}

String _titleCase(String value) => value
    .split(RegExp(r'[\s_]+'))
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
    .join(' ');

/// Reads a date the backend sends as an ISO string. Null when absent or
/// unparseable — every caller renders a dash rather than guessing a date.
DateTime? _parseDate(dynamic value) {
  final raw = value?.toString();
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toLocal();
}

/// A category a ticket can be filed under, as configured by support.
///
/// [code] is what the create endpoint expects in its `category` field —
/// never [id] and never [name].
class SupportCategory {
  final String id;
  final String name;
  final String code;
  final String description;
  final String applicableTo;
  final String defaultPriority;
  final bool isActive;

  const SupportCategory({
    required this.id,
    required this.name,
    required this.code,
    required this.description,
    required this.applicableTo,
    required this.defaultPriority,
    required this.isActive,
  });

  factory SupportCategory.fromJson(Map<String, dynamic> json) {
    return SupportCategory(
      id: json['_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      applicableTo: json['applicableTo']?.toString() ?? '',
      defaultPriority: json['defaultPriority']?.toString() ?? '',
      isActive: json['isActive'] != false,
    );
  }

  /// What to show when a ticket names a [code] the category list no longer
  /// has — "DRIVER_BEHAVIOR" → "Driver Behavior".
  static String labelForCode(String code) =>
      code.isEmpty ? 'General' : _titleCase(code);

  String get displayName => name.isNotEmpty ? name : labelForCode(code);
}

/// One message in a ticket's thread — either the customer's or support's.
class SupportTicketMessage {
  final String id;
  final String senderType;
  final String senderName;
  final String message;
  final DateTime? createdAt;

  const SupportTicketMessage({
    required this.id,
    required this.senderType,
    required this.senderName,
    required this.message,
    this.createdAt,
  });

  factory SupportTicketMessage.fromJson(Map<String, dynamic> json) {
    return SupportTicketMessage(
      id: json['_id']?.toString() ?? '',
      senderType: json['senderType']?.toString().toUpperCase() ?? '',
      senderName: json['senderName']?.toString() ?? '',
      message: json['message']?.toString() ?? '',
      createdAt: _parseDate(json['createdAt']),
    );
  }

  bool get isFromCustomer => senderType == SupportSenderType.customer;

  /// Falls back to a role name when the backend sends an empty `senderName`.
  String get displayName {
    if (senderName.trim().isNotEmpty) return senderName.trim();
    return isFromCustomer ? 'You' : 'Support';
  }
}

/// A customer support ticket.
///
/// [ticketId] is the human reference ("SUP-ABC123") the customer quotes and
/// the one every endpoint path is addressed by; [id] is the Mongo `_id`.
class SupportTicket {
  final String id;
  final String ticketId;
  final String requesterType;
  final String category;
  final String subject;
  final String description;
  final String priority;
  final String status;
  final String resolution;
  final String rideId;
  final List<SupportTicketMessage> messages;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const SupportTicket({
    required this.id,
    required this.ticketId,
    required this.requesterType,
    required this.category,
    required this.subject,
    required this.description,
    required this.priority,
    required this.status,
    required this.resolution,
    required this.rideId,
    required this.messages,
    this.createdAt,
    this.updatedAt,
  });

  factory SupportTicket.fromJson(Map<String, dynamic> json) {
    final rawMessages = json['messages'];

    return SupportTicket(
      id: json['_id']?.toString() ?? '',
      ticketId: json['ticketId']?.toString() ?? '',
      requesterType: json['requesterType']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      subject: json['subject']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      priority: json['priority']?.toString() ?? '',
      status: json['status']?.toString().toUpperCase() ?? '',
      resolution: json['resolution']?.toString() ?? '',
      rideId: _readRideId(json['rideId']),
      messages: rawMessages is List
          ? rawMessages
              .whereType<Map>()
              .map((m) =>
                  SupportTicketMessage.fromJson(Map<String, dynamic>.from(m)))
              .toList()
          : const [],
      createdAt: _parseDate(json['createdAt']),
      updatedAt: _parseDate(json['updatedAt']),
    );
  }

  /// `rideId` arrives as null, as a plain id string, or — when the backend
  /// populates the reference — as the whole ride object.
  static String _readRideId(dynamic value) {
    if (value == null) return '';
    if (value is Map) return value['_id']?.toString() ?? '';
    return value.toString();
  }

  bool get isClosed => SupportTicketStatus.isClosed(status);

  bool get hasRide => rideId.isNotEmpty;

  String get statusLabel => SupportTicketStatus.label(status);

  String get categoryLabel => SupportCategory.labelForCode(category);

  /// The list endpoint answers without `messages`, so a ticket built from it
  /// reports no thread rather than an empty one.
  bool get hasMessages => messages.isNotEmpty;

  /// Sorted oldest-first, which is the order the thread is rendered in. The
  /// backend already sends them that way; this holds regardless.
  List<SupportTicketMessage> get chronologicalMessages {
    final sorted = [...messages];
    sorted.sort((a, b) {
      final left = a.createdAt;
      final right = b.createdAt;
      if (left == null || right == null) return 0;
      return left.compareTo(right);
    });
    return sorted;
  }

  /// Last activity on the ticket, for the "updated" line in the list.
  DateTime? get lastActivityAt => updatedAt ?? createdAt;
}

/// One page of the customer's tickets.
///
/// The backend may answer without a `pagination` object at all, in which case
/// whatever came back is treated as the one and only page.
class SupportTicketPage {
  final List<SupportTicket> tickets;
  final int total;
  final int page;
  final int limit;
  final int totalPages;

  const SupportTicketPage({
    required this.tickets,
    required this.total,
    required this.page,
    required this.limit,
    required this.totalPages,
  });

  factory SupportTicketPage.fromResponse(
    List<SupportTicket> tickets,
    dynamic pagination, {
    required int requestedPage,
    required int requestedLimit,
  }) {
    if (pagination is! Map) {
      return SupportTicketPage(
        tickets: tickets,
        total: tickets.length,
        page: requestedPage,
        limit: requestedLimit,
        totalPages: 1,
      );
    }

    int readInt(String key, int fallback) {
      final value = pagination[key];
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '') ?? fallback;
    }

    return SupportTicketPage(
      tickets: tickets,
      total: readInt('total', tickets.length),
      page: readInt('page', requestedPage),
      limit: readInt('limit', requestedLimit),
      totalPages: readInt('totalPages', 1),
    );
  }

  /// True while there is another page to ask for. Falls back to "the page came
  /// back full" when the backend reported no usable `totalPages`.
  bool get hasMore {
    if (totalPages > 0) return page < totalPages;
    return tickets.length >= limit;
  }
}
