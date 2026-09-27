import '../core/api_exception.dart';
import '../core/network_status.dart';
import '../core/support_contacts.dart';
import '../models/help_support_model.dart';
import '../models/support_ticket_model.dart';
import 'api_service.dart';

/// The backend answered, and refused — "Support ticket not found", "Subject is
/// required", and so on.
///
/// Distinct from the [ApiException] family, which means the request never got
/// an answer at all (offline, timed out, unreadable response). The rider needs
/// those told apart: one is something they can fix, the other is "try again".
class SupportException implements Exception {
  final String message;

  /// The HTTP status behind the refusal, when there was one. Lets a caller
  /// treat a code specially — a 404 on the ticket list means "none yet", not
  /// "something broke".
  final int? statusCode;

  const SupportException(this.message, {this.statusCode});

  bool get isNotFound => statusCode == 404;

  @override
  String toString() => message;
}

/// Reads and writes the rider's support tickets.
///
/// Every call goes through [ApiService], so it shares the app's one HTTP
/// client and the common response handler — which means an expired session
/// logs the rider out through the normal session-expired dialog, and offline
/// and timeout arrive here as the same typed exceptions used everywhere else.
class SupportService {
  SupportService._();

  /// The last help & support payload read in this session.
  ///
  /// Kept so a screen opened a second time can paint its contacts and FAQs
  /// immediately and refresh behind them, instead of showing a spinner over
  /// details that have not changed since the app started.
  static HelpSupportDetails? _cachedHelpSupport;

  static HelpSupportDetails? get cachedHelpSupport => _cachedHelpSupport;

  /// The platform's support contacts and published FAQs.
  ///
  /// The endpoint is public, so [token] is optional — it is sent when the
  /// rider is signed in and left off otherwise. A successful read also
  /// updates [SupportContacts], which is what the in-ride SOS sheet dials, so
  /// opening Help & Support once fixes the number for the rest of the session.
  static Future<HelpSupportDetails> getHelpSupport({String? token}) async {
    final res = await _send(
      (onStatus) => ApiService.getHelpSupport(token: token, onStatus: onStatus),
      fallback: "Couldn't load help and support details.",
    );

    final data = res["data"];
    if (data is! Map) {
      throw const SupportException(
        "Help and support details aren't available right now.",
      );
    }

    final details =
        HelpSupportDetails.fromJson(Map<String, dynamic>.from(data));

    _cachedHelpSupport = details;

    SupportContacts.applyRemote(
      phone: details.supportPhone,
      email: details.supportEmail,
      whatsAppNumber: details.whatsAppNumber,
    );

    return details;
  }

  /// The categories a customer may file under, already filtered to the active
  /// ones. Order is left as the backend sent it — support controls it.
  static Future<List<SupportCategory>> getCategories(String token) async {
    final res = await _send(
      (onStatus) => ApiService.getSupportCategories(token, onStatus: onStatus),
      fallback: "Couldn't load support categories.",
    );

    final raw = res["data"];
    if (raw is! List) return const [];

    return raw
        .whereType<Map>()
        .map((c) => SupportCategory.fromJson(Map<String, dynamic>.from(c)))
        .where((c) => c.isActive && c.code.isNotEmpty)
        .toList();
  }

  /// Raises a ticket and returns it as created — [SupportTicket.ticketId] is
  /// the reference to show the rider and to open the detail screen with.
  ///
  /// [category] is a category *code*. [rideId] attaches a trip, and is left
  /// off entirely when the rider did not pick one.
  static Future<SupportTicket> createTicket({
    required String token,
    required String subject,
    required String description,
    required String category,
    String? rideId,
  }) async {
    final res = await _send(
      (onStatus) => ApiService.createSupportTicket(
        token: token,
        subject: subject,
        description: description,
        category: category,
        rideId: rideId,
        onStatus: onStatus,
      ),
      fallback: "Couldn't create your support ticket.",
    );

    final data = res["data"];
    if (data is! Map) {
      throw const SupportException(
        "Your ticket was created but we couldn't load it. "
        "Check My Support Tickets in a moment.",
      );
    }

    return SupportTicket.fromJson(Map<String, dynamic>.from(data));
  }

  /// One page of the rider's tickets. [statusFilter] is null for "all".
  static Future<SupportTicketPage> getTickets({
    required String token,
    int page = 1,
    int limit = 10,
    String? statusFilter,
  }) async {
    final res = await _send(
      (onStatus) => ApiService.getSupportTickets(
        token,
        page: page,
        limit: limit,
        status: statusFilter,
        onStatus: onStatus,
      ),
      fallback: "Couldn't load your support tickets.",
    );

    final raw = res["data"];

    final tickets = raw is List
        ? raw
            .whereType<Map>()
            .map((t) => SupportTicket.fromJson(Map<String, dynamic>.from(t)))
            .toList()
        : <SupportTicket>[];

    return SupportTicketPage.fromResponse(
      tickets,
      res["pagination"],
      requestedPage: page,
      requestedLimit: limit,
    );
  }

  /// One ticket with its full thread. [ticketId] is the "SUP-…" reference.
  static Future<SupportTicket> getTicket({
    required String token,
    required String ticketId,
  }) async {
    final res = await _send(
      (onStatus) => ApiService.getSupportTicket(
        token: token,
        ticketId: ticketId,
        onStatus: onStatus,
      ),
      fallback: "Couldn't load this support ticket.",
    );

    final data = res["data"];
    if (data is! Map) {
      throw const SupportException(
          "This support ticket is no longer available.");
    }

    return SupportTicket.fromJson(Map<String, dynamic>.from(data));
  }

  /// Posts a reply. The response does not carry the updated thread, so the
  /// caller re-reads the ticket afterwards rather than trusting what comes
  /// back here.
  static Future<void> addMessage({
    required String token,
    required String ticketId,
    required String message,
  }) async {
    await _send(
      (onStatus) => ApiService.addSupportTicketMessage(
        token: token,
        ticketId: ticketId,
        message: message,
        onStatus: onStatus,
      ),
      fallback: "Couldn't send your message.",
    );
  }

  // ── Error mapping ──────────────────────────────────────────────────────────

  /// Runs one request and normalises everything that can go wrong with it.
  ///
  /// The HTTP status is captured before the body is read, which is what makes
  /// a 4xx still recognisable when the body was never JSON to begin with — a
  /// route that is not mounted answers with an HTML error page, and the shared
  /// handler can only report that as "invalid server response". Catching it
  /// here, with the status still in hand, turns it back into the 404 it was.
  ///
  /// This is deliberately kept now that [ApiResponseHandler] checks for a 401
  /// before decoding the body. That central fix covers 401 only; every other
  /// status answered with a non-JSON body — 403, 404, 5xx from a gateway — still
  /// reaches here as a bare `ServerException`, and the status captured below is
  /// the only thing left that can tell them apart. The `statusCode == 401` arm
  /// of [_guard] is the one part the central fix makes redundant; it stays as a
  /// backstop rather than as the mechanism, since the auth path is the worst
  /// place to have exactly one line of defence.
  static Future<Map<String, dynamic>> _send(
    Future<Map<String, dynamic>> Function(void Function(int) onStatus) call, {
    required String fallback,
  }) async {
    int? status;

    try {
      final res = await call((code) => status = code);
      _guard(res, status, fallback: fallback);
      return res;
    } on ApiException catch (e) {
      // Offline and timeout never saw a status and must stay as they are, as
      // must the session-expired signal _guard raises.
      if (e.status == NetworkStatus.serverError && status != null) {
        throw SupportException(
          _readableMessage('', status, fallback),
          statusCode: status,
        );
      }
      rethrow;
    }
  }

  /// Turns a refused response into a [SupportException] the rider can read.
  ///
  /// An expired session is not reported as a refusal. The shared handler has
  /// already started the logout by the time it gets here and handed back an
  /// empty body, so it is re-raised as [SessionExpiredException] and screens
  /// fall silent instead of painting an error behind the session dialog.
  static void _guard(
    Map<String, dynamic> res,
    int? statusCode, {
    required String fallback,
  }) {
    // An empty map is the handler's swallowed response — a 401, or the
    // backend's 200-with-"invalid token" variant. Either way the rider is
    // already being logged out.
    if (res.isEmpty || statusCode == 401) {
      throw const SessionExpiredException();
    }

    if (res["success"] == true) return;

    throw SupportException(
      _readableMessage(res["message"]?.toString() ?? '', statusCode, fallback),
      statusCode: statusCode,
    );
  }

  /// Prefers the backend's own wording — it is what explains a validation
  /// failure — and falls back to plain language for the status codes whose
  /// default messages are unhelpful or absent.
  static String _readableMessage(
    String serverMessage,
    int? statusCode,
    String fallback,
  ) {
    final message = serverMessage.trim();

    if (message.isNotEmpty && !_looksTechnical(message)) return message;

    switch (statusCode) {
      case 403:
        return "You don't have access to this support ticket.";
      case 404:
        return "We couldn't find that support ticket.";
      case 400:
      case 422:
        return message.isNotEmpty
            ? message
            : "Please check the details and try again.";
    }

    if (statusCode != null && statusCode >= 500) {
      return "Our support service is unavailable right now. "
          "Please try again shortly.";
    }

    return fallback;
  }

  /// Stack traces, exception class names and raw driver errors must never be
  /// shown to a rider, however helpfully the backend meant them.
  static bool _looksTechnical(String message) {
    final lower = message.toLowerCase();
    return lower.contains('exception') ||
        lower.contains('stack') ||
        lower.contains('at object.') ||
        lower.contains('econnrefused') ||
        lower.contains('mongo') ||
        lower.contains('cast to objectid') ||
        lower.contains('<!doctype') ||
        message.contains('\n at ');
  }
}
