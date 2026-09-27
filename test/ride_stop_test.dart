import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/ride_stop.dart';
import 'package:myride/services/api_service.dart';

/// `POST /api/fare/estimate` with two pickups, as the backend sends it —
/// trimmed to two of its vehicles and the fields the app reads.
const _twoPickupPayload = r'''
{
  "success": true,
  "message": "Fare estimated",
  "city": "hyderabad",
  "cityId": "6a5b5dab7e0883ecefe0933e",
  "category": "CITY",
  "tripType": "ONE_WAY",
  "distance": 35.166,
  "duration": 75,
  "customerWalletBalance": 350,
  "subscription": null,
  "pickupPoints": [
    { "lat": 17.385, "lng": 78.4867, "address": "Pickup 1: RGIA Airport Terminal 1, Hyderabad" },
    { "lat": 17.3616, "lng": 78.401, "address": "Pickup 2: Gachibowli Junction, Hyderabad" }
  ],
  "dropPoints": [
    { "lat": 17.4485, "lng": 78.382, "address": "Drop: HITEC City Cyber Towers, Hyderabad" }
  ],
  "data": [
    {
      "vehicleId": "6a5b5dac7e0883ecefe09345",
      "vehicleName": "SUV",
      "displayName": "SUV - AC",
      "capacity": 6,
      "estimatedFare": 1235,
      "rideFare": 1225,
      "insurance": { "included": true, "label": "Trip insurance", "amount": 10, "coverageAmount": 100000 },
      "insuranceFee": 10,
      "subscriptionDiscount": 0,
      "walletInfo": { "walletBalance": 350, "canUseWallet": true, "walletDeducted": 350, "remainingToPay": 885 },
      "currency": "INR",
      "priceBreakup": { "baseFare": 150, "surgeMultiplier": 1, "totalFare": 1235 }
    },
    {
      "vehicleId": "6a5b5dab7e0883ecefe09341",
      "vehicleName": "BIKE",
      "displayName": "BIKE",
      "capacity": 1,
      "estimatedFare": 402,
      "rideFare": 392,
      "insurance": { "included": true, "label": "Trip insurance", "amount": 10, "coverageAmount": 100000 },
      "insuranceFee": 10,
      "subscriptionDiscount": 0,
      "walletInfo": { "walletBalance": 350, "canUseWallet": true, "walletDeducted": 350, "remainingToPay": 52 },
      "currency": "INR",
      "priceBreakup": { "baseFare": 30, "surgeMultiplier": 1, "totalFare": 402 }
    }
  ],
  "validForSeconds": 300
}
''';

Map<String, dynamic> _decode(String s) => jsonDecode(s) as Map<String, dynamic>;

void main() {
  group('RideStop', () {
    const stop = RideStop(
      lat: 17.3850,
      lng: 78.4867,
      address: 'RGIA Airport Terminal 1, Hyderabad',
    );

    test('toGeoPoint is a GeoJSON Point with longitude first', () {
      expect(stop.toGeoPoint(), {
        'type': 'Point',
        'coordinates': [78.4867, 17.3850],
        'address': 'RGIA Airport Terminal 1, Hyderabad',
      });
    });

    test('toPickupPoint carries coordinates and address, no type', () {
      expect(stop.toPickupPoint(), {
        'coordinates': [78.4867, 17.3850],
        'address': 'RGIA Airport Terminal 1, Hyderabad',
      });
    });

    test('fromJson reads GeoJSON coordinates as [lng, lat]', () {
      final parsed = RideStop.fromJson({
        'address': '01, KRCR Colony Road',
        'label': '',
        'name': '',
        'coordinates': [78.3642149, 17.544147],
      });
      expect(parsed?.lat, 17.544147);
      expect(parsed?.lng, 78.3642149);
      expect(parsed?.address, '01, KRCR Colony Road');
    });

    test('fromJson reads the lat / lng form other flows write', () {
      final parsed = RideStop.fromJson({
        'lat': 17.385,
        'lng': 78.4867,
        'address': 'Parcel pickup',
      });
      expect(parsed?.lat, 17.385);
      expect(parsed?.lng, 78.4867);
    });

    test('fromJson rejects a point with no usable position', () {
      expect(RideStop.fromJson({'address': 'Nowhere'}), isNull);
      expect(RideStop.fromJson({'coordinates': [0, 0]}), isNull);
      expect(RideStop.fromJson('not a point'), isNull);
    });

    test('listFrom keeps order and skips unusable entries', () {
      final stops = RideStop.listFrom([
        {'coordinates': [78.3642149, 17.544147], 'address': 'Pickup 1'},
        {'address': 'No position'},
        {'coordinates': [78.38104539999999, 17.4503676], 'address': 'Pickup 2'},
      ]);
      expect(stops.map((s) => s.address), ['Pickup 1', 'Pickup 2']);
      expect(RideStop.listFrom(null), isEmpty);
    });
  });

  group('ApiService.fareEstimateResult', () {
    test('reads a two-pickup estimate', () {
      final res = ApiService.fareEstimateResult(_decode(_twoPickupPayload));

      expect(res['success'], isTrue);
      expect(res['category'], 'CITY');
      expect(res['cityId'], '6a5b5dab7e0883ecefe0933e');
      // Distance and time cover the whole route, through both pickups.
      expect(res['distance'], 35.166);
      expect(res['duration'], 75);
      expect(res['customerWalletBalance'], 350);
      expect(res['validForSeconds'], 300);

      final vehicles = res['data'] as List;
      expect(vehicles, hasLength(2));
      final suv = vehicles.first as Map;
      expect(suv['vehicleName'], 'SUV');
      expect(suv['estimatedFare'], 1235);
      expect((suv['walletInfo'] as Map)['canUseWallet'], isTrue);
      expect((suv['priceBreakup'] as Map)['surgeMultiplier'], 1);
    });

    test('a failure with no data gives an empty vehicle list', () {
      final res = ApiService.fareEstimateResult(
        _decode('{"success": false, "message": "No vehicles"}'),
      );

      expect(res['success'], isFalse);
      expect(res['message'], 'No vehicles');
      expect(res['data'], isEmpty);
      expect(res['distance'], isNull);
    });
  });
}
