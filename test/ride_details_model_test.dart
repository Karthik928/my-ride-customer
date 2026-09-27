import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/ride_details_model.dart';

/// The completed intercity ride exactly as `GET /api/customers/ride/{id}`
/// returns it, trimmed only of the keys this screen never reads (route
/// breadcrumbs, driver fan-out, search radius).
///
/// Its numbers are the interesting part: most components are 0, the insurance
/// fee is 10, and the final fare is 420 less than the components add up to.
const _payload = '''
{
  "parcelDetails": {
    "receiverName": null,
    "receiverPhone": null,
    "parcelType": "PACKAGE",
    "weightKg": 1,
    "isFragile": false,
    "weightSurcharge": 0,
    "fragileFee": 0
  },
  "pickup": { "address": "01, KRCR Colony Road" },
  "drop": { "address": "Yadagirigutta Sri Lakshmi Narasimha Swamy Devasthanam, Telangana, India" },
  "insurance": {
    "included": true,
    "label": "Trip insurance",
    "amount": 10,
    "coverageAmount": 100000,
    "currency": "INR"
  },
  "_id": "6ab13ae9f1e4a2f6f71e40ff",
  "rideId": "RIDE592787",
  "userId": { "_id": "6a5b", "name": "Vikram Reddy", "phone": "9000001002" },
  "driverId": {
    "_id": "6a9c168a28ea5ce8fc75ac9f",
    "name": "Nisha Thomas",
    "firstName": "Nisha",
    "lastName": "Thomas",
    "phone": "9100002021",
    "rating": 4.5,
    "totalRides": 2,
    "modelColor": "Red",
    "modelName": "Maruti Swift",
    "vehicleNumber": "TS08EQ5678"
  },
  "vehicleId": { "_id": "6a5b", "name": "MINI", "capacity": 4, "vehicleType": "FOUR_WHEELER" },
  "serviceType": "AC",
  "category": "INTERCITY",
  "tripType": "ONE_WAY",
  "scheduledPickupTime": null,
  "returnDate": null,
  "pickupCity": "hyderabad",
  "dropCity": null,
  "pickupPoints": [{ "address": "01, KRCR Colony Road", "label": "", "name": "" }],
  "dropPoints": [{ "address": "Yadagirigutta Sri Lakshmi Narasimha Swamy Devasthanam, Telangana, India", "label": "", "name": "" }],
  "distance": 0,
  "duration": 100,
  "estimatedFare": 1430,
  "finalFare": 1010,
  "rideFare": 1420,
  "rideCharge": 1420,
  "bookingFee": 0,
  "gstPercentage": 0,
  "gstAmount": 0,
  "bookingFeesAndConvenienceCharges": 0,
  "insuranceFee": 10,
  "subscriptionDiscount": 0,
  "tipAmount": 0,
  "tollCharges": 0,
  "parkingCharges": 0,
  "waitingTimeMinutes": 0,
  "waitingCharge": 0,
  "nightCharge": 0,
  "extraKm": 0,
  "extraKmCharge": 0,
  "otp": "2372",
  "status": "COMPLETED",
  "paymentMethod": "ONLINE",
  "walletAmountDeducted": 0,
  "remainingAmountToPay": 1430,
  "paymentStatus": "PAID",
  "cancelledBy": null,
  "cancellationReason": null,
  "driverRating": null,
  "userRating": null,
  "createdAt": "2026-09-21T14:10:49.937Z",
  "startedAt": "2026-09-21T14:12:24.291Z",
  "endedAt": "2026-09-21T14:14:18.537Z",
  "fareDisplay": "1010"
}
''';

RideDetails get _ride =>
    RideDetails.fromJson(jsonDecode(_payload) as Map<String, dynamic>);

List<String> _labels(RideFareBreakup fare) =>
    fare.lines.map((l) => l.label).toList();

void main() {
  group('fare breakup', () {
    test('lists only the components that are not zero', () {
      final fare = _ride.fare;

      expect(_labels(fare), [
        'Ride fare',
        'Booking & convenience fee',
        'Trip insurance',
      ]);

      // Every other component in this response is 0 and must not be a row.
      expect(_labels(fare), isNot(contains('Night charge')));
      expect(_labels(fare), isNot(contains('Waiting charge')));
      expect(_labels(fare), isNot(contains('Toll charges')));
      expect(_labels(fare), isNot(contains('Parking charges')));
      expect(_labels(fare), isNot(contains('GST')));
      expect(_labels(fare), isNot(contains('Tip to driver')));
      expect(_labels(fare), isNot(contains('Subscription discount')));
    });

    test('shows the booking & convenience fee even when it is zero', () {
      final fare = _ride.fare;
      final booking =
          fare.lines.firstWhere((l) => l.label == 'Booking & convenience fee');

      expect(booking.amount, 0);
      expect(booking.formattedAmount, '₹0');
      expect(fare.bookingAndConvenienceCharges, 0);
    });

    test('falls back to the older bookingFee, and never counts both', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': 200,
        'bookingFee': 25,
        'bookingFeesAndConvenienceCharges': 0,
        'finalFare': 225,
      });

      final booking =
          fare.lines.firstWhere((l) => l.label == 'Booking & convenience fee');

      expect(booking.amount, 25);
      expect(fare.subtotal, 225, reason: 'not 250 — the fee is counted once');
      expect(fare.hasAdjustment, isFalse);
    });

    test('the insurance line carries its cover as a note', () {
      final insurance =
          _ride.fare.lines.firstWhere((l) => l.label == 'Trip insurance');

      expect(insurance.amount, 10);
      expect(insurance.note, 'Covers up to ₹1,00,000');
    });

    test('reconciles a final fare the components do not add up to', () {
      final fare = _ride.fare;

      expect(fare.subtotal, 1430, reason: '1420 ride + 0 booking + 10 cover');
      expect(fare.total, 1010, reason: 'finalFare, not estimatedFare');
      expect(fare.adjustment, -420);
      expect(fare.isEstimate, isFalse);

      final line = fare.adjustmentLine!;
      expect(line.label, 'Discount');
      expect(line.isDiscount, isTrue);
      expect(line.formattedAmount, '−₹420');

      // The column the rider reads adds up.
      final shown = [...fare.lines, line].fold<num>(0, (s, l) => s + l.amount);
      expect(shown, fare.total);
    });

    test('no adjustment line when the components already total', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': 100,
        'bookingFeesAndConvenienceCharges': 20,
        'insuranceFee': 10,
        'finalFare': 130,
      });

      expect(fare.hasAdjustment, isFalse);
      expect(fare.adjustmentLine, isNull);
    });

    test('an unsettled ride totals the estimate and says so', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': 300,
        'estimatedFare': 300,
        'finalFare': 0,
      });

      expect(fare.total, 300);
      expect(fare.isEstimate, isTrue);
    });

    test('quantities appear in the label they belong to', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': 100,
        'extraKm': 2.5,
        'extraKmCharge': 40,
        'waitingTimeMinutes': 12,
        'waitingCharge': 30,
        'gstPercentage': 5,
        'gstAmount': 8.5,
        'finalFare': 178.5,
      });

      expect(_labels(fare), containsAll([
        'Extra distance (2.5 km)',
        'Waiting charge (12 min)',
        'GST (5%)',
      ]));
    });

    test('a discount is stored negative so the column sums', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': 500,
        'subscriptionDiscount': 50,
        'finalFare': 450,
      });

      final discount =
          fare.lines.firstWhere((l) => l.label == 'Subscription discount');

      expect(discount.amount, -50);
      expect(discount.isDiscount, isTrue);
      expect(discount.formattedAmount, '−₹50');
      expect(fare.subtotal, 450);
    });

    test('numbers arriving as strings still count', () {
      final fare = RideFareBreakup.fromJson({
        'rideCharge': '120',
        'insuranceFee': '10',
        'finalFare': '130',
      });

      expect(fare.subtotal, 130);
      expect(fare.total, 130);
    });
  });

  group('RideDetails', () {
    test('the driver is the driver, not the rider', () {
      final ride = _ride;

      // userId is the customer ("Vikram Reddy") — reading the driver from
      // there showed riders their own name on every trip.
      expect(ride.driver.name, 'Nisha Thomas');
      expect(ride.driver.phone, '9100002021');
      expect(ride.driver.rating, 4.5);
      expect(ride.driver.totalRides, 2);
    });

    test('the vehicle is assembled from both places it is described', () {
      final vehicle = _ride.vehicle;

      expect(vehicle.displayName, 'Red Maruti Swift');
      expect(vehicle.subtitle, 'MINI · 4 seats');
      expect(vehicle.number, 'TS08EQ5678');
    });

    test('a paid ride shows no amount due, whatever the balance field says', () {
      final payment = _ride.payment;

      expect(payment.isPaid, isTrue);
      expect(payment.remaining, 1430, reason: 'the backend really sends this');
      expect(payment.hasAmountDue, isFalse);
      expect(payment.methodLabel, 'Online payment');
    });

    test('an unpaid ride does show what is left to pay', () {
      final payment = RidePayment.fromJson({
        'paymentMethod': 'CASH',
        'paymentStatus': 'PENDING',
        'remainingAmountToPay': 250,
      });

      expect(payment.hasAmountDue, isTrue);
      expect(payment.methodLabel, 'Cash');
    });

    test('a cab ride is not a parcel, however its parcelDetails read', () {
      final ride = _ride;

      // This INTERCITY ride carries parcelType PACKAGE and weightKg 1.
      expect(ride.parcel.hasContent, isTrue);
      expect(ride.isParcel, isFalse);
    });

    test('status, tags and elapsed time', () {
      final ride = _ride;

      expect(ride.isCompleted, isTrue);
      expect(ride.isActive, isFalse);
      expect(ride.statusLabel, 'Completed');
      expect(ride.tripTags, ['Intercity', 'One Way', 'AC', 'MINI']);
      expect(ride.isInsured, isTrue);
      expect(ride.elapsed, const Duration(minutes: 1, seconds: 54, milliseconds: 246));
    });

    test('route ends are read without repeating them as stops', () {
      final ride = _ride;

      expect(ride.pickupAddress, '01, KRCR Colony Road');
      expect(ride.dropAddress, startsWith('Yadagirigutta'));
      expect(ride.stops, isEmpty);
    });

    test('extra pickup and drop points become stops', () {
      final ride = RideDetails.fromJson({
        'pickup': {'address': 'A'},
        'drop': {'address': 'D'},
        'pickupPoints': [
          {'address': 'A'},
          {'address': 'B'},
        ],
        'dropPoints': [
          {'address': 'C'},
          {'address': 'D'},
        ],
      });

      expect(ride.stops, ['B', 'C']);
    });

    group('the rider\'s rating', () {
      RideDetails withRating(Object? rating) {
        final json = jsonDecode(_payload) as Map<String, dynamic>;
        json['userRating'] = rating;
        return RideDetails.fromJson(json);
      }

      test('an unrated completed ride asks to be rated', () {
        final ride = _ride; // userRating: null, status COMPLETED
        expect(ride.userRating, isNull);
        expect(ride.isRated, isFalse);
        expect(ride.canBeRated, isTrue);
      });

      test('reads a bare score', () {
        final ride = withRating(4);
        expect(ride.userRating, 4);
        expect(ride.canBeRated, isFalse);
      });

      test('reads the rating record, review and all', () {
        final ride = withRating({'rating': 5, 'review': 'Safe driving'});
        expect(ride.userRating, 5);
        expect(ride.userReview, 'Safe driving');
      });

      test('zero is not a rating', () {
        expect(withRating(0).userRating, isNull);
        expect(withRating('0').isRated, isFalse);
      });

      test('a cancelled ride is never asked for one', () {
        final json = jsonDecode(_payload) as Map<String, dynamic>;
        json['status'] = 'CANCELLED';
        expect(RideDetails.fromJson(json).canBeRated, isFalse);
      });
    });

    test('an all-but-empty ride parses rather than throwing', () {
      final ride = RideDetails.fromJson({});

      expect(ride.rideId, '');
      expect(ride.statusLabel, 'Unknown');
      expect(ride.driver.isEmpty, isTrue);
      expect(ride.vehicle.isEmpty, isTrue);
      expect(ride.elapsed, isNull);
      expect(ride.fare.total, 0);
      expect(ride.tripTags, isEmpty);
    });
  });
}
