import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/env.dart';

/// One Google Places autocomplete prediction.
class PlaceResult {
  final String placeId;
  final String mainText;
  final String secondaryText;

  /// Straight-line distance from the `origin` passed to [autocomplete], in
  /// metres. Null when no origin was supplied or Google omitted it.
  final int? distanceMeters;

  const PlaceResult({
    required this.placeId,
    required this.mainText,
    required this.secondaryText,
    this.distanceMeters,
  });

  String get fullText =>
      secondaryText.isNotEmpty ? '$mainText, $secondaryText' : mainText;
}

class PlaceLatLng {
  final double lat;
  final double lng;
  const PlaceLatLng(this.lat, this.lng);
}

/// One place from a text search. Unlike an autocomplete prediction this already
/// carries coordinates, so acting on it needs no follow-up details call.
class PlaceSearchResult {
  final String placeId;
  final String name;

  /// Google's `formatted_address` — usually does not repeat [name].
  final String address;
  final double lat;
  final double lng;

  /// 0 when the place has no rating.
  final double rating;
  final int ratingCount;

  const PlaceSearchResult({
    required this.placeId,
    required this.name,
    required this.address,
    required this.lat,
    required this.lng,
    required this.rating,
    required this.ratingCount,
  });
}

/// Google Places / Geocoding client.
///
/// Note: `search_screen.dart` still carries its own private copy of this;
/// migrating it here is a safe follow-up.
class PlacesService {
  PlacesService._();

  static const _autocompleteBase =
      'https://maps.googleapis.com/maps/api/place/autocomplete/json';
  static const _detailsBase =
      'https://maps.googleapis.com/maps/api/place/details/json';
  static const _geocodeBase =
      'https://maps.googleapis.com/maps/api/geocode/json';
  static const _textSearchBase =
      'https://maps.googleapis.com/maps/api/place/textsearch/json';
  static const _nearbyBase =
      'https://maps.googleapis.com/maps/api/place/nearbysearch/json';

  /// Autocomplete predictions for [input].
  ///
  /// Pass [originLat]/[originLng] to bias results towards the rider and to have
  /// Google return `distance_meters` on each prediction — that is what lets
  /// callers show a distance badge or sort nearest-first.
  static Future<List<PlaceResult>> autocomplete(
    String input, {
    String? sessionToken,
    String country = 'in',
    int limit = 8,
    double? originLat,
    double? originLng,
    int biasRadiusMeters = 40000,
  }) async {
    if (input.trim().length < 3) return [];
    final hasOrigin = originLat != null && originLng != null;
    final uri = Uri.parse(_autocompleteBase).replace(queryParameters: {
      'input': input.trim(),
      'key': Env.googleMapsKey,
      'components': 'country:$country',
      'language': 'en',
      if (hasOrigin) 'origin': '$originLat,$originLng',
      if (hasOrigin) 'location': '$originLat,$originLng',
      if (hasOrigin) 'radius': '$biasRadiusMeters',
      if (sessionToken != null) 'sessiontoken': sessionToken,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return [];
      return (data['predictions'] as List).take(limit).map((p) {
        final s = p['structured_formatting'] as Map<String, dynamic>? ?? {};
        return PlaceResult(
          placeId: p['place_id']?.toString() ?? '',
          mainText: s['main_text']?.toString() ?? '',
          secondaryText: s['secondary_text']?.toString() ?? '',
          distanceMeters: (p['distance_meters'] as num?)?.toInt(),
        );
      }).toList();
    } catch (e) {
      debugPrint('Autocomplete error: $e');
      return [];
    }
  }

  /// Places matching [keyword] around a point, **nearest first**.
  ///
  /// Uses `rankby=distance`, so Google itself orders the results by straight
  /// line distance — no radius is sent (the two are mutually exclusive).
  /// Results carry coordinates, so a tap needs no follow-up details call.
  static Future<List<PlaceSearchResult>> nearbyByKeyword(
    String keyword, {
    required double lat,
    required double lng,
    int limit = 20,
  }) async {
    if (keyword.trim().isEmpty) return const [];
    final uri = Uri.parse(_nearbyBase).replace(queryParameters: {
      'keyword': keyword.trim(),
      'location': '$lat,$lng',
      'rankby': 'distance',
      'key': Env.googleMapsKey,
      'language': 'en',
    });

    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return const [];

      final results = data['results'];
      if (results is! List) return const [];

      final parsed = <PlaceSearchResult>[];
      for (final raw in results.take(limit)) {
        if (raw is! Map) continue;
        final loc = (raw['geometry'] as Map?)?['location'];
        if (loc is! Map) continue;
        final rLat = loc['lat'], rLng = loc['lng'];
        if (rLat is! num || rLng is! num) continue;

        final name = raw['name']?.toString() ?? '';
        if (name.isEmpty) continue;

        parsed.add(
          PlaceSearchResult(
            placeId: raw['place_id']?.toString() ?? '',
            name: name,
            // Nearby search returns `vicinity`, not `formatted_address`.
            address: raw['vicinity']?.toString() ??
                raw['formatted_address']?.toString() ??
                '',
            lat: rLat.toDouble(),
            lng: rLng.toDouble(),
            rating: (raw['rating'] as num?)?.toDouble() ?? 0,
            ratingCount: (raw['user_ratings_total'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      return parsed;
    } catch (e) {
      debugPrint('Nearby search error: $e');
      return const [];
    }
  }

  static Future<PlaceLatLng?> getLatLng(
    String placeId, {
    required String sessionToken,
  }) async {
    final uri = Uri.parse(_detailsBase).replace(queryParameters: {
      'place_id': placeId,
      'key': Env.googleMapsKey,
      'fields': 'geometry',
      'sessiontoken': sessionToken,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return null;
      final loc =
          (data['result'] as Map<String, dynamic>)['geometry']['location'];
      return PlaceLatLng(
        (loc['lat'] as num).toDouble(),
        (loc['lng'] as num).toDouble(),
      );
    } catch (e) {
      debugPrint('Place details error: $e');
      return null;
    }
  }

  /// Free-text place search, e.g. "popular places to visit near Hyderabad".
  ///
  /// Results carry coordinates, so callers can act on one immediately. Returns
  /// an empty list on any failure — a search that finds nothing and a search
  /// that could not run look the same to the caller by design, because neither
  /// is worth interrupting the user over.
  static Future<List<PlaceSearchResult>> textSearch(
    String query, {
    String region = 'in',
    int limit = 20,
  }) async {
    if (query.trim().isEmpty) return const [];
    final uri = Uri.parse(_textSearchBase).replace(queryParameters: {
      'query': query.trim(),
      'key': Env.googleMapsKey,
      'region': region,
      'language': 'en',
    });

    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return const [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      // ZERO_RESULTS is a valid answer, not a failure.
      if (data['status'] != 'OK') return const [];

      final results = data['results'];
      if (results is! List) return const [];

      final parsed = <PlaceSearchResult>[];
      for (final raw in results.take(limit)) {
        if (raw is! Map) continue;
        final loc = (raw['geometry'] as Map?)?['location'];
        if (loc is! Map) continue;
        final lat = loc['lat'], lng = loc['lng'];
        if (lat is! num || lng is! num) continue;

        final name = raw['name']?.toString() ?? '';
        if (name.isEmpty) continue;

        parsed.add(
          PlaceSearchResult(
            placeId: raw['place_id']?.toString() ?? '',
            name: name,
            address: raw['formatted_address']?.toString() ?? '',
            lat: lat.toDouble(),
            lng: lng.toDouble(),
            rating: (raw['rating'] as num?)?.toDouble() ?? 0,
            ratingCount: (raw['user_ratings_total'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      return parsed;
    } catch (e) {
      debugPrint('Text search error: $e');
      return const [];
    }
  }

  static Future<PlaceLatLng?> geocodeAddress(String address) async {
    final uri = Uri.parse(_geocodeBase).replace(queryParameters: {
      'address': address,
      'key': Env.googleMapsKey,
      'components': 'country:IN',
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return null;
      final results = data['results'] as List;
      if (results.isEmpty) return null;
      final loc = results.first['geometry']['location'];
      return PlaceLatLng(
        (loc['lat'] as num).toDouble(),
        (loc['lng'] as num).toDouble(),
      );
    } catch (e) {
      debugPrint('Geocode error: $e');
      return null;
    }
  }

  /// Formatted address for a point, used to label a map-picked location.
  static Future<String?> reverseGeocode(double lat, double lng) async {
    final results = await _reverseGeocodeResults(lat, lng);
    if (results == null || results.isEmpty) return null;
    return results.first['formatted_address']?.toString();
  }

  /// City names for a point, narrowest first — locality, then the districts
  /// around it. Callers match these against their own list of serviced cities,
  /// so a locality inside a bigger district still resolves.
  static Future<List<String>> cityCandidates(double lat, double lng) async {
    final results = await _reverseGeocodeResults(lat, lng);
    if (results == null) return const [];

    // Narrowest administrative level first.
    const wanted = [
      'locality',
      'postal_town',
      'administrative_area_level_3',
      'administrative_area_level_2',
    ];

    final byType = <String, String>{};
    for (final result in results) {
      final components = (result is Map ? result['address_components'] : null);
      if (components is! List) continue;
      for (final raw in components) {
        if (raw is! Map) continue;
        final name = raw['long_name']?.toString() ?? '';
        if (name.isEmpty) continue;
        final types = raw['types'];
        if (types is! List) continue;
        for (final type in wanted) {
          if (types.contains(type)) byType.putIfAbsent(type, () => name);
        }
      }
    }

    return [
      for (final type in wanted)
        if (byType[type] != null) byType[type]!,
    ];
  }

  static Future<List<dynamic>?> _reverseGeocodeResults(
    double lat,
    double lng,
  ) async {
    final uri = Uri.parse(_geocodeBase).replace(queryParameters: {
      'latlng': '$lat,$lng',
      'key': Env.googleMapsKey,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return null;
      final results = data['results'];
      return results is List ? results : null;
    } catch (e) {
      debugPrint('Reverse geocode error: $e');
      return null;
    }
  }

  static String newSessionToken() =>
      '${DateTime.now().millisecondsSinceEpoch}-${Object().hashCode}';
}
