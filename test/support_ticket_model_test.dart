import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/support_ticket_model.dart';
import 'package:myride/services/support_service.dart';

void main() {
  group('SupportException', () {
    test('flags a 404 so callers can show an empty state instead', () {
      const notFound = SupportException("nope", statusCode: 404);

      expect(notFound.isNotFound, isTrue);
    });

    test('does not flag any other refusal as not-found', () {
      expect(
        const SupportException("denied", statusCode: 403).isNotFound,
        isFalse,
      );
      expect(
        const SupportException("bad input", statusCode: 400).isNotFound,
        isFalse,
      );
      // No status at all — an offline or unreadable response.
      expect(const SupportException("boom").isNotFound, isFalse);
    });
  });

  group('SupportCategory', () {
    test('parses the documented category shape', () {
      final category = SupportCategory.fromJson({
        "_id": "CATEGORY_ID",
        "name": "Payment & Refund",
        "code": "PAYMENT",
        "description": "Payment issues and refund requests",
        "applicableTo": "CUSTOMER",
        "defaultPriority": "HIGH",
        "isActive": true,
      });

      expect(category.id, "CATEGORY_ID");
      expect(category.name, "Payment & Refund");
      expect(category.code, "PAYMENT");
      expect(category.description, "Payment issues and refund requests");
      expect(category.defaultPriority, "HIGH");
      expect(category.isActive, isTrue);
      expect(category.displayName, "Payment & Refund");
    });

    test('treats a missing isActive as active', () {
      expect(SupportCategory.fromJson({"code": "SAFETY"}).isActive, isTrue);
    });

    test('falls back to a readable label for an unnamed code', () {
      expect(
        SupportCategory.labelForCode("DRIVER_BEHAVIOR"),
        "Driver Behavior",
      );
      expect(SupportCategory.labelForCode(""), "General");
      expect(
        SupportCategory.fromJson({"code": "FARE_ISSUE"}).displayName,
        "Fare Issue",
      );
    });
  });

  group('SupportTicketStatus', () {
    test('labels every documented status', () {
      expect(SupportTicketStatus.label("OPEN"), "Open");
      expect(SupportTicketStatus.label("IN_PROGRESS"), "In progress");
      expect(SupportTicketStatus.label("RESOLVED"), "Resolved");
      expect(SupportTicketStatus.label("CLOSED"), "Closed");
    });

    test('only CLOSED locks the ticket', () {
      expect(SupportTicketStatus.isClosed("CLOSED"), isTrue);
      expect(SupportTicketStatus.isClosed("closed"), isTrue);
      expect(SupportTicketStatus.isClosed("RESOLVED"), isFalse);
      expect(SupportTicketStatus.isClosed("OPEN"), isFalse);
    });
  });

  group('SupportTicket', () {
    test('parses a created ticket with an empty thread', () {
      final ticket = SupportTicket.fromJson({
        "_id": "TICKET_OBJECT_ID",
        "ticketId": "SUP-ABC123",
        "requesterType": "CUSTOMER",
        "category": "PAYMENT",
        "subject": "Payment issue",
        "description": "I was charged incorrectly for my ride.",
        "priority": "MEDIUM",
        "status": "OPEN",
        "messages": [],
        "rideId": null,
        "createdAt": "2026-09-16T10:00:00.000Z",
        "updatedAt": "2026-09-16T10:00:00.000Z",
      });

      expect(ticket.ticketId, "SUP-ABC123");
      expect(ticket.status, "OPEN");
      expect(ticket.isClosed, isFalse);
      expect(ticket.hasRide, isFalse);
      expect(ticket.rideId, isEmpty);
      expect(ticket.hasMessages, isFalse);
      expect(ticket.categoryLabel, "Payment");
      expect(ticket.createdAt, isNotNull);
    });

    test('reads a rideId sent either as an id or as a populated object', () {
      expect(
        SupportTicket.fromJson({"rideId": "RIDE_ID"}).rideId,
        "RIDE_ID",
      );
      expect(
        SupportTicket.fromJson({
          "rideId": {"_id": "RIDE_ID", "status": "COMPLETED"},
        }).rideId,
        "RIDE_ID",
      );
      expect(SupportTicket.fromJson({"rideId": null}).hasRide, isFalse);
    });

    test('survives a response with every field missing', () {
      final ticket = SupportTicket.fromJson({});

      expect(ticket.ticketId, isEmpty);
      expect(ticket.messages, isEmpty);
      expect(ticket.createdAt, isNull);
      expect(ticket.lastActivityAt, isNull);
      expect(ticket.categoryLabel, "General");
    });

    test('renders the thread oldest-first and tags each sender', () {
      final ticket = SupportTicket.fromJson({
        "ticketId": "SUP-ABC123",
        "status": "IN_PROGRESS",
        "messages": [
          {
            "_id": "MESSAGE_ID_2",
            "senderType": "ADMIN",
            "senderName": "Admin Support",
            "message": "We are checking this issue.",
            "createdAt": "2026-09-16T11:00:00.000Z",
          },
          {
            "_id": "MESSAGE_ID",
            "senderType": "CUSTOMER",
            "senderName": "Customer",
            "message": "I was charged incorrectly for my ride.",
            "createdAt": "2026-09-16T10:00:00.000Z",
          },
        ],
      });

      final thread = ticket.chronologicalMessages;

      expect(thread, hasLength(2));
      expect(thread.first.id, "MESSAGE_ID");
      expect(thread.first.isFromCustomer, isTrue);
      expect(thread.last.id, "MESSAGE_ID_2");
      expect(thread.last.isFromCustomer, isFalse);
      expect(thread.last.displayName, "Admin Support");
    });

    test('names a sender that arrived without one', () {
      final customer = SupportTicketMessage.fromJson({
        "senderType": "CUSTOMER",
        "message": "hi",
      });
      final admin = SupportTicketMessage.fromJson({
        "senderType": "ADMIN",
        "message": "hi",
      });

      expect(customer.displayName, "You");
      expect(admin.displayName, "Support");
    });

    test('ignores a messages array holding something that is not a map', () {
      final ticket = SupportTicket.fromJson({
        "messages": ["not a message", 42],
      });

      expect(ticket.messages, isEmpty);
    });
  });

  group('SupportTicketPage', () {
    List<SupportTicket> ticketsOf(int count) => List.generate(
          count,
          (i) => SupportTicket.fromJson({"ticketId": "SUP-$i"}),
        );

    test('reads the documented pagination object', () {
      final page = SupportTicketPage.fromResponse(
        ticketsOf(1),
        {"total": 1, "page": 1, "limit": 10, "totalPages": 1},
        requestedPage: 1,
        requestedLimit: 10,
      );

      expect(page.total, 1);
      expect(page.page, 1);
      expect(page.totalPages, 1);
      expect(page.hasMore, isFalse);
    });

    test('reports more pages while one is left', () {
      final page = SupportTicketPage.fromResponse(
        ticketsOf(10),
        {"total": 25, "page": 1, "limit": 10, "totalPages": 3},
        requestedPage: 1,
        requestedLimit: 10,
      );

      expect(page.hasMore, isTrue);
    });

    test('treats a response with no pagination object as the only page', () {
      final page = SupportTicketPage.fromResponse(
        ticketsOf(3),
        null,
        requestedPage: 1,
        requestedLimit: 10,
      );

      expect(page.total, 3);
      expect(page.page, 1);
      expect(page.totalPages, 1);
      expect(page.hasMore, isFalse);
    });

    test('falls back to a full page meaning more when totalPages is junk', () {
      final page = SupportTicketPage.fromResponse(
        ticketsOf(10),
        {"total": "unknown", "totalPages": 0},
        requestedPage: 1,
        requestedLimit: 10,
      );

      expect(page.hasMore, isTrue);
    });
  });
}
