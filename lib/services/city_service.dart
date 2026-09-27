import 'package:flutter/foundation.dart';

import 'api_service.dart';
import 'places_service.dart';
import 'storage_service.dart';

/// A city the platform operates in.
class ServiceCity {
  final String id;
  final String name;
  final bool isActive;

  const ServiceCity({
    required this.id,
    required this.name,
    required this.isActive,
  });

  factory ServiceCity.fromJson(Map<String, dynamic> json) {
    return ServiceCity(
      id: json['_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      isActive: json['isActive'] == true,
    );
  }

  /// "hyderabad" → "Hyderabad", for display.
  String get displayName => name.isEmpty
      ? name
      : name
          .split(RegExp(r'[\s_]+'))
          .where((w) => w.isNotEmpty)
          .map((w) => w[0].toUpperCase() + w.substring(1))
          .join(' ');
}

/// Where a point sits: the city Google named for it, and the serviced city it
/// matched (null when the platform does not operate there).
class PointCity {
  /// City name from reverse geocoding, e.g. "Hyderabad". Empty when the lookup
  /// itself failed — which is not the same as "not serviceable".
  final String geocodedName;
  final ServiceCity? city;

  const PointCity({required this.geocodedName, this.city});

  bool get resolved => geocodedName.isNotEmpty;
  bool get serviceable => city != null && city!.isActive;

  /// Best label to show a user: the matched city, else whatever Google said.
  String get label => city?.displayName ?? geocodedName;
}

/// Serviced-city lookup, cached for the session.
class CityService {
  CityService._();

  static List<ServiceCity>? _cache;
  static Future<List<ServiceCity>>? _inFlight;

  /// Names people (and Google) use that differ from the backend's spelling.
  static const _aliases = <String, String>{
    'bangalore': 'bengaluru',
    'bangalore urban': 'bengaluru',
    'bengaluru urban': 'bengaluru',
    'mysore': 'mysuru',
    'madras': 'chennai',
    'secunderabad': 'hyderabad',
    'cyberabad': 'hyderabad',
    'greater hyderabad': 'hyderabad',
    'rangareddy': 'hyderabad',
    'medchal malkajgiri': 'hyderabad',
  };

  /// Cities from /api/city/all. Cached after the first successful call;
  /// [refresh] forces a refetch.
  static Future<List<ServiceCity>> cities({bool refresh = false}) {
    if (!refresh && _cache != null) return Future.value(_cache!);
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  static Future<List<ServiceCity>> _fetch() async {
    try {
      final token = await StorageService.getToken();
      if (token == null || token.isEmpty) return _cache ?? const [];

      final res = await ApiService.getCities(token);
      if (res['success'] != true) return _cache ?? const [];

      final list = (res['data'] as List)
          .whereType<Map<String, dynamic>>()
          .map(ServiceCity.fromJson)
          .where((c) => c.name.isNotEmpty)
          .toList();

      if (list.isNotEmpty) _cache = list;
      return _cache ?? const [];
    } catch (e) {
      debugPrint('Cities fetch error: $e');
      return _cache ?? const [];
    }
  }

  static String _normalize(String raw) {
    final key = raw
        .toLowerCase()
        .replaceAll(RegExp(r'\b(district|city|division|taluk)\b'), '')
        .replaceAll(RegExp(r'[^a-z\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return _aliases[key] ?? key;
  }

  /// First serviced city matching any of [candidates], in the order given —
  /// so a locality ("Secunderabad") wins over the district it sits in.
  static Future<ServiceCity?> match(List<String> candidates) async {
    if (candidates.isEmpty) return null;
    final all = await cities();
    if (all.isEmpty) return null;

    for (final candidate in candidates) {
      final key = _normalize(candidate);
      if (key.isEmpty) continue;
      for (final city in all) {
        if (_normalize(city.name) == key) return city;
      }
    }
    return null;
  }

  /// Reverse geocodes [lat]/[lng] and matches the result against the serviced
  /// cities. A [PointCity] with an empty `geocodedName` means the lookup
  /// failed — treat that as unknown, not as unserviceable.
  static Future<PointCity> resolvePoint(double lat, double lng) async {
    final candidates = await PlacesService.cityCandidates(lat, lng);
    if (candidates.isEmpty) return const PointCity(geocodedName: '');
    final city = await match(candidates);
    return PointCity(geocodedName: candidates.first, city: city);
  }
}
