import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Google encoded-polyline decoding.
///
/// This was the only live code in services/ride_service.dart, which otherwise
/// held an unused client pointed at a placeholder base URL. The rest of that
/// file is gone; this is a pure function with no API surface, so it lives in
/// core/ rather than masquerading as a service.
class PolylineCodec {
  const PolylineCodec._();

  /// Decodes a Google encoded-polyline string into points.
  static List<LatLng> decode(String encoded) {
    final List<LatLng> points = [];
    int index = 0;
    int lat = 0, lng = 0;

    while (index < encoded.length) {
      int shift = 0, result = 0, b;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20);
      lat += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);

      shift = 0;
      result = 0;
      do {
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1F) << shift;
        shift += 5;
      } while (b >= 0x20);
      lng += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);

      points.add(LatLng(lat / 1e5, lng / 1e5));
    }
    return points;
  }
}
