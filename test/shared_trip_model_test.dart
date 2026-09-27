import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myride/models/ride_status.dart';
import 'package:myride/models/shared_trip_model.dart';
import 'package:myride/widgets/trip_widgets.dart';

/// `GET /api/customers/share-trip/:rideId`, as the backend sends it.
const _sharePayload = r'''
{
  "success": true,
  "message": "Share trip details fetched successfully",
  "data": [
    {
      "shareUrl": "https://apis.myride.co.in/share/ride/NmFiMjVjODNiNzEzZThiMGEyZjEwN2QxOjZhNWI1ZGFjOWIxZDRkZDM2MzZmNTQ1NQ",
      "deepLink": "myride://track-trip?rideId=6ab25c83b713e8b0a2f107d1&customRideId=RIDE592790",
      "text": "Track my MyRide trip #RIDE592790.\nDriver: Ramesh Kumar (9876543210), Vehicle: AP 09 CD 1234.\nLive Tracking: https://apis.myride.co.in/share/ride/NmFiMjVjODNiNzEzZThiMGEyZjEwN2QxOjZhNWI1ZGFjOWIxZDRkZDM2MzZmNTQ1NQ",
      "ride": {
        "rideId": "6ab25c83b713e8b0a2f107d1",
        "customRideId": "RIDE592790",
        "status": "STARTED",
        "pickup": { "address": "1, Bachupally, Hyderabad" },
        "drop": { "address": "Ameerpet Metro Station, Hyderabad" },
        "vehicle": { "name": "Auto" },
        "driver": {
          "id": "6a9c0cc05bf03b9c3c5581db",
          "name": "Ramesh Kumar",
          "phone": "9876543210",
          "vehicleNumber": "AP 09 CD 1234",
          "vehicleModel": "Auto",
          "rating": 4.8
        }
      }
    }
  ]
}
''';

/// `GET /api/public/trip/:rideId`, as the backend sends it.
const _publicPayload = r'''
{
  "success": true,
  "message": "Trip details fetched successfully",
  "data": [
    {
      "rideId": "6ab25c83b713e8b0a2f107d1",
      "customRideId": "RIDE592790",
      "status": "STARTED",
      "passenger": { "name": "Ayesha Khan" },
      "driver": {
        "id": "6a9c0cc05bf03b9c3c5581db",
        "name": "Ramesh Kumar",
        "phone": "9876543210",
        "rating": 4.8,
        "vehicleNumber": "AP 09 CD 1234",
        "vehicleModel": "Auto",
        "vehicleType": "AUTO",
        "liveLocation": {
          "latitude": 17.4435,
          "longitude": 78.3772,
          "updatedAt": "2026-09-23T17:01:00.000Z"
        }
      },
      "pickup": {
        "address": "1, Bachupally, Hyderabad",
        "latitude": 17.5414918,
        "longitude": 78.3668901
      },
      "drop": {
        "address": "Ameerpet Metro Station, Hyderabad",
        "latitude": 17.4354422,
        "longitude": 78.4447281
      }
    }
  ]
}
''';

Map<String, dynamic> _first(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  return Map<String, dynamic>.from((decoded['data'] as List).first as Map);
}

void main() {
  group('ShareTripDetails.fromJson', () {
    test('reads the share payload', () {
      final details = ShareTripDetails.fromJson(_first(_sharePayload));

      expect(details.shareUrl,
          startsWith('https://apis.myride.co.in/share/ride/'));
      expect(details.deepLink, startsWith('myride://track-trip'));
      expect(details.text, contains('#RIDE592790'));
      expect(details.text, contains(details.shareUrl));

      final ride = details.ride;
      expect(ride.customRideId, 'RIDE592790');
      expect(ride.status, RideStatus.ongoing);
      expect(ride.pickupAddress, '1, Bachupally, Hyderabad');
      expect(ride.dropAddress, 'Ameerpet Metro Station, Hyderabad');
      expect(ride.vehicleName, 'Auto');
      expect(ride.driver.name, 'Ramesh Kumar');
      expect(ride.driver.vehicleNumber, 'AP 09 CD 1234');
      expect(ride.driver.rating, 4.8);
    });

    test('never sends a message without the link in it', () {
      final json = _first(_sharePayload)..['text'] = 'Track my trip';
      final details = ShareTripDetails.fromJson(json);
      expect(details.text, 'Track my trip\n${details.shareUrl}');

      final bare = ShareTripDetails.fromJson(
        {'shareUrl': 'https://myride.in/s/abc'},
      );
      expect(bare.text, contains('https://myride.in/s/abc'));
    });
  });

  group('ShareTripDetails.onPublicBase', () {
    const base = 'https://apis.myride.co.in';
    const local =
        'https://apis.myride.co.in/share/ride/NmFiMjVjODNiNzEzZThiMGEyZjEwN2Qx';

    ShareTripDetails withUrl(String url) => ShareTripDetails.fromJson({
          'shareUrl': url,
          'text': 'Track my MyRide trip #RIDE592790.\nLive Tracking: $url',
        });

    test('moves a localhost link onto the app base URL', () {
      final details = withUrl(local).onPublicBase(base);

      expect(
        details.shareUrl,
        '$base/share/ride/NmFiMjVjODNiNzEzZThiMGEyZjEwN2Qx',
      );
      expect(details.text, contains(details.shareUrl));
      expect(details.text, isNot(contains('localhost')));
    });

    test('treats private network addresses as local too', () {
      for (final host in [
        '127.0.0.1:5003',
        '10.0.2.2:5003',
        '192.168.1.20:5003',
        '172.20.0.4',
        'devbox.local',
      ]) {
        expect(
          ShareTripDetails.rebaseLocalUrl('http://$host/share/ride/x', base),
          '$base/share/ride/x',
          reason: host,
        );
      }
    });

    test('keeps the query and ignores a trailing slash on the base', () {
      expect(
        ShareTripDetails.rebaseLocalUrl(
          'https://apis.myride.co.in/share/ride/x?lang=en',
          '$base/',
        ),
        '$base/share/ride/x?lang=en',
      );
    });

    test('leaves a real address alone', () {
      const real = 'https://myride.in/share/ride/x';
      final details = withUrl(real);
      expect(identical(details.onPublicBase(base), details), isTrue);
    });
  });

  group('PublicTrip.fromJson', () {
    test('reads the public payload', () {
      final trip = PublicTrip.fromJson(_first(_publicPayload));

      expect(trip.customRideId, 'RIDE592790');
      expect(trip.passengerName, 'Ayesha Khan');
      expect(trip.isUnderway, isTrue);
      expect(trip.isOver, isFalse);

      final live = trip.driver.liveLocation!;
      expect(live.lat, 17.4435);
      expect(live.lng, 78.3772);
      expect(live.updatedAt, DateTime.utc(2026, 9, 23, 17, 1));

      expect(trip.pickup.hasPosition, isTrue);
      expect(trip.drop.lat, 17.4354422);
      expect(trip.drop.address, 'Ameerpet Metro Station, Hyderabad');
    });

    test('a driver with no position yet has no live location', () {
      final json = _first(_publicPayload);
      (json['driver'] as Map).remove('liveLocation');
      expect(PublicTrip.fromJson(json).driver.liveLocation, isNull);
    });

    test('an ended trip is over', () {
      final json = _first(_publicPayload)..['status'] = 'COMPLETED';
      expect(PublicTrip.fromJson(json).isOver, isTrue);
    });
  });

  group('SharedTripLink.parse', () {
    test('reads the deep link the backend sends', () {
      final link = SharedTripLink.parse(Uri.parse(
        'myride://track-trip?rideId=6ab25c83b713e8b0a2f107d1'
        '&customRideId=RIDE592790',
      ))!;
      expect(link.rideId, '6ab25c83b713e8b0a2f107d1');
      expect(link.customRideId, 'RIDE592790');
    });

    test('ignores anything else', () {
      expect(SharedTripLink.parse(Uri.parse('myride://track-trip')), isNull);
      expect(
          SharedTripLink.parse(Uri.parse('myride://home?rideId=x')), isNull);
      expect(
        SharedTripLink.parse(Uri.parse('https://track-trip/?rideId=x')),
        isNull,
      );
    });
  });

  test('driver initials', () {
    expect(DriverAvatar.initials('Ramesh Kumar'), 'RK');
    expect(DriverAvatar.initials('K. Ramesh'), 'KR');
    expect(DriverAvatar.initials('Ramesh'), 'R');
    expect(DriverAvatar.initials('  '), '?');
  });
}
