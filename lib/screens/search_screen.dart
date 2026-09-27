// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;
import 'package:myride/core/app_colors.dart';
import 'package:myride/screens/location_picker_screen.dart';
import 'package:myride/screens/saved_address_screen.dart';
import 'package:myride/services/api_service.dart';
import 'package:myride/services/places_service.dart';
import 'package:myride/services/storage_service.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
  // ── Neutrals ──────────────────────────────────────────────────────────────
  static bool _dark = false;

  static void configure(BuildContext context) {
    _dark = Theme.of(context).brightness == Brightness.dark;
  }

  static Color get bg =>
      _dark ? AppColors.darkScaffoldBg : AppColors.lightScaffoldBg;
  static Color get surface =>
      _dark ? AppColors.darkSurface : AppColors.lightSurface;
  static Color get surfaceElev =>
      _dark ? AppColors.darkSurfaceAlt : AppColors.lightSurfaceAlt;
  static Color get border =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get borderFocus =>
      _dark ? AppColors.darkBorderFocus : AppColors.lightBorderFocus;
  static Color get divider =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;
  static Color get shimmerBase =>
      _dark ? AppColors.darkShimmerBase : AppColors.lightShimmerBase;
  static Color get shimmerHigh =>
      _dark ? AppColors.darkShimmerHigh : AppColors.lightShimmerHigh;

  /// Field fill — a touch away from the card so inputs read as inputs.
  static Color get fieldFill =>
      _dark ? AppColors.darkSurfaceAlt : AppColors.lightScaffoldBg;

  // ── Brand / Semantic — sourced from AppColors, the single global palette ──
  static const Color green = AppColors.green;
  static const Color greenSoft = AppColors.greenSoft;
  static const Color orange =
      AppColors.error; // drop-off marker (red, per Figma)
  static const Color orangeSoft = AppColors.errorSoft;
  static const Color blue = AppColors.brandPrimary; // accent = brand navy
  static Color blueSoft = AppColors.brandPrimaryLight;
  static const Color purple = AppColors.purple;
  static const Color purpleSoft = AppColors.purpleSoft;
  static const Color amber = AppColors.amber;
  static const Color amberSoft = AppColors.amberSoft;
  static const Color red = AppColors.error;

  // ── Radii ─────────────────────────────────────────────────────────────────
  static const double r8 = 8;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;
  static const double r20 = 20;

  // ── Shadows ───────────────────────────────────────────────────────────────
  static List<BoxShadow> get shadowXs => [
        BoxShadow(
          color: AppColors.black.withAlpha(10),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];

  static List<BoxShadow> get shadowMd => [
        BoxShadow(
          color: AppColors.black.withAlpha(18),
          blurRadius: 20,
          offset: const Offset(0, 4),
        ),
      ];

  static TextStyle get bodySm => TextStyle(
        color: textSec,
        fontSize: 12.5,
        fontWeight: FontWeight.w400,
        height: 1.3,
      );
}

/// Field metrics — shared by the inputs and the route rail drawn beside them,
/// so the dots always land on the centre line of their field.
const double _kFieldHeight = 50;
const double _kFieldGap = 10;

// ══════════════════════════════════════════════════════════════════════════════
//  MODELS
// ══════════════════════════════════════════════════════════════════════════════

/// One row in the recommendation list. It unifies the two sources the list can
/// draw from: autocomplete predictions (place id only) and nearby-search
/// results (coordinates already in hand, so a tap needs no details call).
class _Suggestion {
  final String placeId;
  final String main;
  final String secondary;
  final double? lat;
  final double? lng;
  final int? distanceMeters;
  final IconData icon;

  const _Suggestion({
    required this.placeId,
    required this.main,
    required this.secondary,
    this.lat,
    this.lng,
    this.distanceMeters,
    this.icon = Icons.location_on_rounded,
  });

  bool get hasCoords => lat != null && lng != null;

  String get fullText => secondary.isNotEmpty ? '$main, $secondary' : main;

  factory _Suggestion.fromPrediction(PlaceResult p) => _Suggestion(
        placeId: p.placeId,
        main: p.mainText,
        secondary: p.secondaryText,
        distanceMeters: p.distanceMeters,
      );

  factory _Suggestion.fromNearby(
    PlaceSearchResult p, {
    required IconData icon,
    required double originLat,
    required double originLng,
  }) =>
      _Suggestion(
        placeId: p.placeId,
        main: p.name,
        secondary: p.address,
        lat: p.lat,
        lng: p.lng,
        distanceMeters: Geolocator.distanceBetween(
          originLat,
          originLng,
          p.lat,
          p.lng,
        ).round(),
        icon: icon,
      );
}

/// A row under "Recent places". Only the place itself is shown — never whether
/// it was used as a pickup or a drop.
class _RecentPlace {
  final String name;
  final String detail;
  final double? lat;
  final double? lng;

  const _RecentPlace({
    required this.name,
    required this.detail,
    this.lat,
    this.lng,
  });

  /// Splits an address into a headline and the rest of the address.
  ///
  /// The headline keeps two segments — one is often just a door or plot number
  /// ("8-2-120"), which tells the rider nothing on its own — and three when the
  /// first segment is only digits and punctuation.
  factory _RecentPlace.fromAddress(
    String address, {
    double? lat,
    double? lng,
  }) {
    final parts = address
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();

    if (parts.isEmpty) {
      return _RecentPlace(name: address.trim(), detail: '', lat: lat, lng: lng);
    }

    final headline = _isNumberish(parts.first) ? 3 : 2;
    return _RecentPlace(
      name: parts.take(headline).join(', '),
      detail: parts.skip(headline).join(', '),
      lat: lat,
      lng: lng,
    );
  }

  /// True for segments like "8-2-120", "#4/A" or "Plot 12" — a number, not a
  /// place the rider would recognise.
  static bool _isNumberish(String s) =>
      RegExp(r'^[#\d][\d\s\-/,.#a-zA-Z]{0,12}$').hasMatch(s) &&
      RegExp(r'\d').hasMatch(s) &&
      s.replaceAll(RegExp(r'[^a-zA-Z]'), '').length <= 4;

  String get fullText => detail.isEmpty ? name : '$name, $detail';
}

/// One "explore nearby" category.
class _NearbyCategory {
  final String label;
  final String keyword;
  final IconData icon;
  const _NearbyCategory(this.label, this.keyword, this.icon);
}

const _kNearbyCategories = <_NearbyCategory>[
  _NearbyCategory('Hospital', 'hospital', Icons.local_hospital_rounded),
  _NearbyCategory('Railway', 'railway station', Icons.train_rounded),
  _NearbyCategory('Bus stand', 'bus station', Icons.directions_bus_rounded),
  _NearbyCategory('Airport', 'airport', Icons.flight_takeoff_rounded),
  _NearbyCategory('Mall', 'shopping mall', Icons.local_mall_rounded),
  _NearbyCategory('Restaurant', 'restaurant', Icons.restaurant_rounded),
  _NearbyCategory('ATM', 'atm', Icons.atm_rounded),
  _NearbyCategory('Petrol', 'petrol pump', Icons.local_gas_station_rounded),
  _NearbyCategory('College', 'college', Icons.school_rounded),
];

// ══════════════════════════════════════════════════════════════════════════════
//  SEARCH SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with TickerProviderStateMixin {
  /// Below this, pickup and drop are the same place for booking purposes.
  /// Roughly the length of a large building, so a pin dropped on one corner
  /// and another on the opposite corner still counts as the same place.
  static const double _minTripMetres = 50;

  // ── Controllers / Focus ───────────────────────────────────────────────────
  final _pickupCtrl = TextEditingController();
  final _pickup2Ctrl = TextEditingController();
  final _dropCtrl = TextEditingController();
  final _pickupFocus = FocusNode();
  final _pickup2Focus = FocusNode();
  final _dropFocus = FocusNode();

  // ── Screen state ──────────────────────────────────────────────────────────
  /// 'pickup', 'pickup2' or 'drop'.
  String _activeField = 'drop';
  List<_Suggestion> _suggestions = [];
  bool _searching = false;
  bool _locating = false;
  bool _confirming = false;
  bool _initialized = false;

  /// Whether the rider added a second pickup. A ride takes at most two, so
  /// the + button turns into a remove button while this is on.
  bool _hasPickup2 = false;

  /// Label of the "explore nearby" category currently driving the list.
  String? _activeCategory;

  /// The query whose search came back empty. Set only after a search actually
  /// completed, so a field that merely holds text never fakes a "no results"
  /// screen (which is what happened when the list was cleared for other
  /// reasons, e.g. right after GPS filled the pickup).
  String? _noResultsFor;
  bool _noResultsIsCategory = false;

  // ── Places state ──────────────────────────────────────────────────────────
  String? _sessionToken;
  PlaceResult? _pickupResult;
  PlaceResult? _pickup2Result;
  PlaceResult? _dropResult;
  String? _pendingPickupToken;
  String? _pendingPickup2Token;
  String? _pendingDropToken;

  // Coordinates already known for the text currently in each field (passed in
  // from Home, read from GPS, picked on the map, or stored on a saved address).
  // Used verbatim on confirm so the fare-estimate screen lands on the same
  // point the user saw here — cleared whenever the text changes.
  PlaceLatLng? _pickupLL;
  PlaceLatLng? _pickup2LL;
  PlaceLatLng? _dropLL;

  /// Best guess at where the rider is, used to bias and sort results.
  PlaceLatLng? _deviceLL;

  /// The exact pickup text this screen last wrote from GPS. A later fix or a
  /// slow reverse-geocode only overwrites the field while it still matches —
  /// anything the rider typed themselves is left alone.
  String? _gpsOwnedText;

  PlaceLatLng? get _origin => _pickupLL ?? _deviceLL;

  /// The fields on screen, in the order the ride visits them.
  List<String> get _fields => ['pickup', if (_hasPickup2) 'pickup2', 'drop'];

  /// Both pickups share the pickup accent, labels and map-picker mode.
  bool get _fillingPickup => _activeField != 'drop';

  TextEditingController _ctrlFor(String field) => switch (field) {
        'pickup' => _pickupCtrl,
        'pickup2' => _pickup2Ctrl,
        _ => _dropCtrl,
      };

  FocusNode _focusFor(String field) => switch (field) {
        'pickup' => _pickupFocus,
        'pickup2' => _pickup2Focus,
        _ => _dropFocus,
      };

  PlaceLatLng? _llFor(String field) => switch (field) {
        'pickup' => _pickupLL,
        'pickup2' => _pickup2LL,
        _ => _dropLL,
      };

  /// The first field on screen that is still empty, or null once all are
  /// filled.
  String? get _firstEmptyField {
    for (final f in _fields) {
      if (_ctrlFor(f).text.trim().isEmpty) return f;
    }
    return null;
  }

  // Vehicle hint from the home service tiles, forwarded to the fare estimate.
  String? _preferredVehicleName;
  String? _preferredVehicleType;

  // ── Lists ─────────────────────────────────────────────────────────────────
  List<_RecentPlace> _recents = [];
  List<SavedAddress> _savedAddresses = [];

  // ── Async guards ──────────────────────────────────────────────────────────
  Timer? _searchDebounce;
  Timer? _focusDebounce;

  /// Bumped on every new query so a slow response cannot overwrite a newer one.
  int _searchEpoch = 0;
  int _reverseGeoEpoch = 0;

  // ── Animations ────────────────────────────────────────────────────────────
  late AnimationController _listCtrl;
  late Animation<double> _listFade;
  late Animation<Offset> _listSlide;

  late AnimationController _shimmerCtrl;

  late AnimationController _pulseCtrl;
  late Animation<double> _pulseAnim;

  late AnimationController _headerCtrl;
  late Animation<double> _headerFade;
  late Animation<Offset> _headerSlide;

  // ─────────────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();

    // List fade + slide-up
    _listCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 240));
    _listFade = CurvedAnimation(parent: _listCtrl, curve: Curves.easeOut);
    _listSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _listCtrl, curve: Curves.easeOutCubic));

    // Shimmer sweep
    _shimmerCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1400))
      ..repeat();

    // GPS pulse
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _pulseAnim = CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut);

    // Header entrance
    _headerCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 420));
    _headerFade = CurvedAnimation(parent: _headerCtrl, curve: Curves.easeOut);
    _headerSlide = Tween<Offset>(
      begin: const Offset(0, -0.08),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _headerCtrl, curve: Curves.easeOutCubic));
    _headerCtrl.forward();

    _pickupFocus.addListener(_onFocusChanged);
    _pickup2Focus.addListener(_onFocusChanged);
    _dropFocus.addListener(_onFocusChanged);
    _pickupCtrl.addListener(_onPickupTextChanged);
    _pickup2Ctrl.addListener(_onPickup2TextChanged);
    _dropCtrl.addListener(_onDropTextChanged);

    _primeDeviceLocation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    final args =
        ModalRoute.of(context)?.settings.arguments as Map<String, dynamic>?;

    if (args != null) {
      if (args['currentLocation'] != null && _pickupCtrl.text.isEmpty) {
        _pickupCtrl.text = args['currentLocation'].toString();
        // Setting .text fires the listener, which nulls _pickupLL — so adopt
        // the incoming coords afterwards.
        _pickupLL = _latLngFromArgs(args['currentLat'], args['currentLng']);
      }

      final prefillDrop = args['prefillDrop']?.toString().trim() ?? '';
      if (prefillDrop.isNotEmpty && _dropCtrl.text.isEmpty) {
        _dropCtrl.text = prefillDrop;
        _dropLL = _latLngFromArgs(args['dropLat'], args['dropLng']);
      }

      // Which vehicle the rider tapped on home — carried through to the fare
      // estimate, which opens on it.
      _preferredVehicleName = args['preferredVehicleName']?.toString();
      _preferredVehicleType = args['preferredVehicleType']?.toString();
    }

    // The rider almost always needs the destination, so start there.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _dropCtrl.text.isEmpty) _dropFocus.requestFocus();
    });

    _loadSavedAddresses();
    _fetchRecentSearches();
  }

  /// Builds a [PlaceLatLng] from route arguments, or null when either value is
  /// missing / not a number.
  PlaceLatLng? _latLngFromArgs(dynamic lat, dynamic lng) {
    final la = lat is num ? lat.toDouble() : double.tryParse('$lat');
    final ln = lng is num ? lng.toDouble() : double.tryParse('$lng');
    if (la == null || ln == null) return null;
    return PlaceLatLng(la, ln);
  }

  // ── Server data ───────────────────────────────────────────────────────────

  Future<void> _fetchRecentSearches() async {
    try {
      // Via StorageService: the token moved to secure storage, so the old
      // plaintext SharedPreferences key is no longer where it lives.
      final token = (await StorageService.getToken()) ?? '';
      if (token.isEmpty) return;
      final response = await ApiService.getRecentSearches(token);
      if (!mounted) return;
      if (response['success'] != true) return;

      final raw = response['data'];
      if (raw is! List) return;

      final seen = <String>{};
      final list = <_RecentPlace>[];
      for (final e in raw) {
        if (e is! Map) continue;
        final address = e['address']?.toString().trim() ?? '';
        if (address.isEmpty) continue;
        // The same place can be stored once as a pickup and once as a drop.
        if (!seen.add(address.toLowerCase())) continue;
        list.add(
          _RecentPlace.fromAddress(
            address,
            lat: (e['latitude'] as num?)?.toDouble() ??
                (e['lat'] as num?)?.toDouble(),
            lng: (e['longitude'] as num?)?.toDouble() ??
                (e['lng'] as num?)?.toDouble(),
          ),
        );
        if (list.length == 5) break; // at most five recents
      }
      setState(() => _recents = list);
    } catch (e) {
      debugPrint('Recent searches error: $e');
    }
  }

  Future<void> _loadSavedAddresses() async {
    try {
      // Via StorageService: the token moved to secure storage, so the old
      // plaintext SharedPreferences key is no longer where it lives.
      final token = (await StorageService.getToken()) ?? '';
      if (token.isEmpty) return;
      final response = await ApiService.getSavedAddresses(token);
      if (!mounted) return;
      if (response['success'] != true) return;

      final raw = response['data'];
      if (raw is! List) return;

      final list = <SavedAddress>[];
      for (final e in raw) {
        if (e is! Map) continue;
        list.add(SavedAddress(
          id: e['_id']?.toString() ?? '',
          label: e['name']?.toString() ?? '',
          address: e['address']?.toString() ?? '',
          lat: (e['latitude'] as num?)?.toDouble(),
          lng: (e['longitude'] as num?)?.toDouble(),
          serverLabel: e['label']?.toString() ?? '',
        ));
      }
      setState(() => _savedAddresses = list);
    } catch (e) {
      debugPrint('Saved addresses error: $e');
    }
  }

  /// Recents worth offering for the field being filled.
  ///
  /// Whatever the *other* fields already hold is dropped, along with anything
  /// within 250m of it — picking one would put two stops of the ride on the
  /// same place, which is never what the rider wants.
  List<_RecentPlace> get _visibleRecents {
    final others = [
      for (final f in _fields)
        if (f != _activeField)
          (ll: _llFor(f), text: _ctrlFor(f).text.trim().toLowerCase()),
    ].where((o) => o.ll != null || o.text.isNotEmpty).toList();

    if (others.isEmpty) return _recents;

    return _recents.where((r) {
      for (final other in others) {
        final otherLL = other.ll;
        if (otherLL != null && r.lat != null && r.lng != null) {
          final metres = Geolocator.distanceBetween(
            otherLL.lat,
            otherLL.lng,
            r.lat!,
            r.lng!,
          );
          if (metres < 250) return false;
        }
        if (other.text.isNotEmpty) {
          // No coords on either side — fall back to comparing the text.
          final text = r.fullText.toLowerCase();
          if (text == other.text ||
              text.startsWith(other.text) ||
              other.text.startsWith(text)) {
            return false;
          }
        }
      }
      return true;
    }).toList();
  }

  /// Returns the saved address for a slot ('home' or 'work'), or null.
  ///
  /// Matches the server's own label first, then falls back to the name the
  /// rider gave it — older entries were saved as OTHER but named "Home".
  SavedAddress? _savedFor(String slot) {
    final labelKey = slot.toUpperCase(); // 'HOME' or 'WORK'
    for (final a in _savedAddresses) {
      if (a.serverLabel.toUpperCase() == labelKey) return a;
    }
    for (final a in _savedAddresses) {
      if (a.label.trim().toUpperCase() == labelKey) return a;
    }
    return null;
  }

  void _openSavedAddresses() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SavedAddressesScreen()),
    ).then((_) {
      if (mounted) _loadSavedAddresses();
    });
  }

  /// Fills the active field from a saved address, reusing its stored coords.
  void _fillFromSavedAddress(SavedAddress address) {
    HapticFeedback.selectionClick();
    _applySelection(
      text: address.address,
      ll: (address.lat != null && address.lng != null)
          ? PlaceLatLng(address.lat!, address.lng!)
          : null,
    );
  }

  // ── Focus ─────────────────────────────────────────────────────────────────

  void _onFocusChanged() {
    // Deliberately on its own timer: sharing one with the search debounce made
    // a focus change swallow a pending query (and vice versa).
    _focusDebounce?.cancel();
    _focusDebounce = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      for (final f in _fields) {
        if (!_focusFor(f).hasFocus) continue;
        if (_activeField != f) {
          setState(() => _activeField = f);
          _refreshForActiveField();
        }
        return;
      }
    });
  }

  void _refreshForActiveField() {
    final t = _ctrlFor(_activeField).text.trim();
    if (t.length >= 3) {
      _runSearch(t);
    } else {
      _clearSuggestions();
    }
  }

  // ── Text listeners ────────────────────────────────────────────────────────
  // These only invalidate cached coordinates. The trailing icons listen to the
  // controllers directly, so no full-screen rebuild is needed per keystroke.

  void _onPickupTextChanged() {
    _pickupResult = null;
    _pickupLL = null;
  }

  void _onPickup2TextChanged() {
    _pickup2Result = null;
    _pickup2LL = null;
  }

  void _onDropTextChanged() {
    _dropResult = null;
    _dropLL = null;
  }

  // ── Text changed (TextField.onChanged) ────────────────────────────────────

  void _onTextChanged(String value) {
    _searchDebounce?.cancel();
    final query = value.trim();

    if (query.length < 3) {
      _searchEpoch++; // drop anything in flight
      _clearSuggestions();
      setState(() {
        _activeCategory = null;
        _noResultsFor = null;
      });
      return;
    }

    setState(() {
      _searching = true;
      _activeCategory = null;
      _noResultsFor = null;
    });
    _sessionToken ??= PlacesService.newSessionToken();
    _searchDebounce = Timer(const Duration(milliseconds: 280), () {
      _runSearch(query);
    });
  }

  // ── Search ────────────────────────────────────────────────────────────────

  Future<void> _runSearch(String query) async {
    if (!mounted) return;
    final epoch = ++_searchEpoch;
    setState(() => _searching = true);

    final origin = _origin;
    final results = await PlacesService.autocomplete(
      query,
      sessionToken: _sessionToken,
      country: 'in',
      originLat: origin?.lat,
      originLng: origin?.lng,
    );

    if (!mounted || epoch != _searchEpoch) return;
    setState(() {
      _suggestions = results.map(_Suggestion.fromPrediction).toList();
      _searching = false;
      _noResultsFor = results.isEmpty ? query : null;
      _noResultsIsCategory = false;
    });
    if (_suggestions.isNotEmpty) {
      _listCtrl.forward(from: 0);
    } else {
      _listCtrl.reverse();
    }
  }

  /// Explore-nearby: results come back **nearest first** and are re-sorted here
  /// on the measured distance so the order is guaranteed regardless of what
  /// Google returns.
  Future<void> _runNearby(_NearbyCategory cat) async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    final epoch = ++_searchEpoch;
    setState(() {
      _searching = true;
      _activeCategory = cat.label;
      _noResultsFor = null;
    });

    var origin = _origin;
    origin ??= await _quickDeviceOrigin();
    if (!mounted || epoch != _searchEpoch) return;

    if (origin == null) {
      setState(() {
        _searching = false;
        _activeCategory = null;
      });
      _showSnack('Turn on location to explore places near you', isError: true);
      return;
    }

    final o = origin;
    final places = await PlacesService.nearbyByKeyword(
      cat.keyword,
      lat: o.lat,
      lng: o.lng,
    );
    if (!mounted || epoch != _searchEpoch) return;

    final list = places
        .map((p) => _Suggestion.fromNearby(
              p,
              icon: cat.icon,
              originLat: o.lat,
              originLng: o.lng,
            ))
        .toList()
      ..sort((a, b) =>
          (a.distanceMeters ?? 1 << 30).compareTo(b.distanceMeters ?? 1 << 30));

    setState(() {
      _suggestions = list;
      _searching = false;
      _noResultsFor = list.isEmpty ? cat.label : null;
      _noResultsIsCategory = list.isEmpty;
    });
    if (list.isNotEmpty) {
      _listCtrl.forward(from: 0);
    } else {
      _listCtrl.reverse();
    }
  }

  void _clearSuggestions() {
    if (_suggestions.isEmpty && !_searching && _noResultsFor == null) return;
    setState(() {
      _suggestions = [];
      _searching = false;
      _noResultsFor = null;
    });
    _listCtrl.reverse();
  }

  void _clearCategory() {
    _searchEpoch++;
    setState(() {
      _activeCategory = null;
      _suggestions = [];
      _searching = false;
      _noResultsFor = null;
    });
    _listCtrl.reverse();
  }

  // ── Selection ─────────────────────────────────────────────────────────────

  void _onSuggestionTap(_Suggestion s) {
    HapticFeedback.selectionClick();
    if (s.hasCoords) {
      // Nearby results already carry coordinates — no details round trip.
      _applySelection(text: s.fullText, ll: PlaceLatLng(s.lat!, s.lng!));
      return;
    }
    final token = _sessionToken ?? PlacesService.newSessionToken();
    _sessionToken = null;
    _applySelection(
      text: s.fullText,
      result: PlaceResult(
        placeId: s.placeId,
        mainText: s.main,
        secondaryText: s.secondary,
      ),
      token: token,
    );
  }

  void _onRecentTap(_RecentPlace r) {
    HapticFeedback.selectionClick();
    _applySelection(
      text: r.fullText,
      ll: (r.lat != null && r.lng != null) ? PlaceLatLng(r.lat!, r.lng!) : null,
    );
  }

  /// Single funnel for "the rider chose a place" — from a suggestion, a recent,
  /// a saved address, GPS or the map picker. Writes the active field, then
  /// either moves focus on to the next empty field or confirms the route.
  void _applySelection({
    required String text,
    PlaceLatLng? ll,
    PlaceResult? result,
    String? token,
  }) {
    final field = _activeField;

    switch (field) {
      case 'pickup':
        _pickupCtrl.text = text; // fires the listener, which clears the cache…
        _pickupResult = result; // …so the real values are assigned after it.
        _pendingPickupToken = token;
        _pickupLL = ll;
      case 'pickup2':
        _pickup2Ctrl.text = text;
        _pickup2Result = result;
        _pendingPickup2Token = token;
        _pickup2LL = ll;
      default:
        _dropCtrl.text = text;
        _dropResult = result;
        _pendingDropToken = token;
        _dropLL = ll;
    }
    _focusFor(field).unfocus();

    _searchEpoch++;
    _searchDebounce?.cancel();
    setState(() {
      _suggestions = [];
      _searching = false;
      _activeCategory = null;
      _noResultsFor = null;
    });
    _listCtrl.reverse();

    // Move on to whichever field is still empty — or, with none, confirm.
    final next = _firstEmptyField;
    if (next == null) {
      _confirm();
      return;
    }

    setState(() => _activeField = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusFor(next).requestFocus();
    });
  }

  // ── Clear field ───────────────────────────────────────────────────────────

  void _clearField(String field) {
    HapticFeedback.selectionClick();
    switch (field) {
      case 'pickup':
        _pickupCtrl.clear();
        _pickupResult = null;
        _pendingPickupToken = null;
        _pickupLL = null;
      case 'pickup2':
        _pickup2Ctrl.clear();
        _pickup2Result = null;
        _pendingPickup2Token = null;
        _pickup2LL = null;
      default:
        _dropCtrl.clear();
        _dropResult = null;
        _pendingDropToken = null;
        _dropLL = null;
    }
    setState(() => _activeField = field);
    _focusFor(field).requestFocus();
    _searchEpoch++;
    _clearSuggestions();
  }

  // ── Second pickup ─────────────────────────────────────────────────────────

  /// Opens a second pickup field between the first pickup and the drop, and
  /// puts the cursor in it.
  void _addPickup2() {
    if (_hasPickup2) return;
    HapticFeedback.lightImpact();
    _searchEpoch++;
    _searchDebounce?.cancel();
    setState(() {
      _hasPickup2 = true;
      _activeField = 'pickup2';
      _activeCategory = null;
    });
    _clearSuggestions();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pickup2Focus.requestFocus();
    });
  }

  /// Removes the second pickup and everything known about it.
  ///
  /// Focus moves to the first field still empty. With none, the keyboard just
  /// closes — the rider asked to remove a stop, not to see fares, so this
  /// never confirms the route on its own.
  void _removePickup2() {
    if (!_hasPickup2) return;
    HapticFeedback.lightImpact();
    _pickup2Focus.unfocus();
    _pickup2Ctrl.clear();
    _pickup2Result = null;
    _pendingPickup2Token = null;
    _pickup2LL = null;
    _searchEpoch++;
    _searchDebounce?.cancel();

    _hasPickup2 = false; // before _firstEmptyField, which reads it
    final next = _firstEmptyField;
    setState(() {
      _activeField = next ?? 'drop';
      _activeCategory = null;
    });
    _clearSuggestions();
    if (next != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusFor(next).requestFocus();
      });
    }
  }

  // ── GPS Location ──────────────────────────────────────────────────────────

  /// Cheap, silent warm-up: the last known fix is available immediately and is
  /// good enough to bias search results while a real fix is not needed yet.
  Future<void> _primeDeviceLocation() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final last = await Geolocator.getLastKnownPosition();
      if (!mounted || last == null) return;
      setState(() => _deviceLL = PlaceLatLng(last.latitude, last.longitude));
    } catch (e) {
      debugPrint('Prime location error: $e');
    }
  }

  /// A usable origin as fast as possible: cached fix, else last known, else a
  /// medium-accuracy fix capped at 5s.
  Future<PlaceLatLng?> _quickDeviceOrigin() async {
    if (_deviceLL != null) return _deviceLL;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }

      Position? pos = await Geolocator.getLastKnownPosition();
      pos ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 5),
        ),
      );
      final ll = PlaceLatLng(pos.latitude, pos.longitude);
      if (mounted) setState(() => _deviceLL = ll);
      return ll;
    } catch (e) {
      debugPrint('Quick origin error: $e');
      return null;
    }
  }

  /// Fills pickup from GPS.
  ///
  /// The rider waits for the first usable fix and nothing more: a recent
  /// cached fix ends the spinner immediately and a better one is fetched in
  /// the background; only when there is no cache at all do we wait, and then
  /// for at most 4s. The address label always resolves off the critical path.
  Future<void> _loadLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    HapticFeedback.lightImpact();

    var settled = false; // the spinner was already stopped on the fast path
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showSnack('Turn on location services to continue', isError: true);
        return;
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied) {
        _showSnack('Location permission denied', isError: true);
        return;
      }
      if (perm == LocationPermission.deniedForever) {
        _showSnack('Location is blocked. Enable it in Settings.',
            isError: true);
        return;
      }

      // 1 — instant: whatever the OS already has.
      Position? cached;
      try {
        cached = await Geolocator.getLastKnownPosition();
      } catch (e) {
        debugPrint('Last known position error: $e');
      }
      if (!mounted) return;

      if (cached != null) {
        _applyGpsPosition(cached);
        // Good enough to act on — stop waiting and sharpen it in the
        // background, so the button never spins on a fix we already have.
        settled = true;
        setState(() => _locating = false);
        unawaited(_refreshFixInBackground());
        return;
      }

      // 2 — nothing cached, so we do have to wait — but briefly.
      Position? fresh;
      try {
        fresh = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 4),
          ),
        );
      } on TimeoutException {
        debugPrint('getCurrentPosition timed out');
      } catch (e) {
        debugPrint('getCurrentPosition error: $e');
      }

      if (!mounted) return;
      if (fresh != null) {
        _applyGpsPosition(fresh);
      } else {
        _showSnack('Could not get your location', isError: true);
      }
    } catch (e) {
      debugPrint('GPS error: $e');
      if (mounted) _showSnack('Could not get your location', isError: true);
    } finally {
      if (mounted && !settled) setState(() => _locating = false);
    }
  }

  /// Sharpens a cached fix after the fact. It never steals focus or clears the
  /// list — see [_applyGpsPosition]'s `takeOver`.
  Future<void> _refreshFixInBackground() async {
    try {
      final fresh = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
      if (!mounted) return;
      _applyGpsPosition(fresh, takeOver: false);
    } on TimeoutException {
      debugPrint('Background fix timed out — cached fix stands');
    } catch (e) {
      debugPrint('Background fix error: $e');
    }
  }

  /// Puts a fix into the pickup field straight away, then upgrades the label
  /// once reverse geocoding returns. The coordinates are what actually matter,
  /// so the ride is bookable before the address text arrives.
  ///
  /// [takeOver] is false for the follow-up accurate fix: by then the rider may
  /// already be typing a destination, so that pass quietly corrects the coords
  /// and the label instead of resetting focus and wiping their results.
  void _applyGpsPosition(Position pos, {bool takeOver = true}) {
    final ll = PlaceLatLng(pos.latitude, pos.longitude);
    _deviceLL = ll;

    // Do we still own the pickup field, or has the rider changed it since?
    final owned = _gpsOwnedText != null && _pickupCtrl.text == _gpsOwnedText;
    if (!takeOver && !owned) return;

    if (takeOver) {
      _searchEpoch++; // anything in flight is about another field/query
      _searchDebounce?.cancel();

      _gpsOwnedText = 'Current location';
      _pickupCtrl.text = _gpsOwnedText!;
      // With the pickup settled, the next empty field — the second pickup if
      // there is one, then the destination — is what's left to fill in.
      final next = _firstEmptyField;
      setState(() {
        _pickupResult = null;
        _pickupLL = ll; // after .text, whose listener clears it
        _pendingPickupToken = null;
        _suggestions = [];
        _searching = false;
        _noResultsFor = null;
        _activeCategory = null;
        _activeField = next ?? 'pickup';
      });
      _listCtrl.reverse();

      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _focusFor(next).requestFocus();
        });
      }
    } else {
      // Quiet correction — keep the label on screen until a better one lands.
      _pickupLL = ll;
    }

    final epoch = ++_reverseGeoEpoch;
    _reverseLabel(pos.latitude, pos.longitude).then((label) {
      if (!mounted || epoch != _reverseGeoEpoch) return;
      if (label == null || label.isEmpty) return;
      // Only replace text we put there ourselves — never the rider's own.
      if (_pickupCtrl.text != _gpsOwnedText) return;
      setState(() {
        _gpsOwnedText = label;
        _pickupCtrl.text = label;
        _pickupLL = ll;
      });
    });
  }

  /// A short, human address for a point. Tries the on-device geocoder first
  /// (fast, usually cached) and falls back to Google.
  Future<String?> _reverseLabel(double lat, double lng) async {
    try {
      final marks = await placemarkFromCoordinates(lat, lng)
          .timeout(const Duration(seconds: 4));
      if (marks.isNotEmpty) {
        final pl = marks.first;
        final parts = [pl.name, pl.subLocality, pl.locality]
            .where((s) => s != null && s.trim().isNotEmpty)
            .cast<String>()
            .toList();
        if (parts.isNotEmpty) return parts.take(2).join(', ');
      }
    } catch (e) {
      debugPrint('Placemark error: $e');
    }
    try {
      return await PlacesService.reverseGeocode(lat, lng);
    } catch (e) {
      debugPrint('Reverse geocode error: $e');
      return null;
    }
  }

  // ── Pick on map ───────────────────────────────────────────────────────────

  Future<void> _pickOnMap(String field) async {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();

    final seed = _llFor(field) ?? _origin;
    final typed = _ctrlFor(field).text.trim();

    final picked = await Navigator.push<PickedPlace>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          isPickup: field != 'drop',
          initialTarget: seed == null ? null : LatLng(seed.lat, seed.lng),
          initialQuery: typed.length >= 3 ? typed : null,
        ),
      ),
    );

    if (!mounted || picked == null) return;
    setState(() => _activeField = field);
    _applySelection(
      text: picked.address,
      ll: PlaceLatLng(picked.lat, picked.lng),
    );
  }

  // ── Resolve lat/lng ───────────────────────────────────────────────────────

  Future<PlaceLatLng?> _resolveLatLng({
    required String text,
    required PlaceResult? result,
    required String? sessionToken,
    PlaceLatLng? known,
  }) async {
    // Coords we already hold for this exact text (GPS, map pick, saved address,
    // nearby result) — authoritative, no round trip needed.
    if (known != null) return known;
    if (result != null && result.placeId.isNotEmpty) {
      return PlacesService.getLatLng(
        result.placeId,
        sessionToken: sessionToken ?? PlacesService.newSessionToken(),
      );
    }
    return PlacesService.geocodeAddress(text);
  }

  // ── Confirm ───────────────────────────────────────────────────────────────

  static double _metresApart(PlaceLatLng a, PlaceLatLng b) =>
      Geolocator.distanceBetween(a.lat, a.lng, b.lat, b.lng);

  Future<void> _confirm() async {
    if (_confirming) return;

    final pickupText = _pickupCtrl.text.trim();
    final pickup2Text = _pickup2Ctrl.text.trim();
    final dropText = _dropCtrl.text.trim();
    // Held for the whole confirm: the rider can still tap − while the
    // lookups below are in flight.
    final withPickup2 = _hasPickup2;

    if (dropText.isEmpty) {
      _showSnack('Please enter a destination');
      setState(() => _activeField = 'drop');
      _dropFocus.requestFocus();
      return;
    }
    if (pickupText.isEmpty) {
      _showSnack('Please enter a pickup location');
      setState(() => _activeField = 'pickup');
      _pickupFocus.requestFocus();
      return;
    }
    if (withPickup2 && pickup2Text.isEmpty) {
      _showSnack('Enter the second pickup, or remove it');
      setState(() => _activeField = 'pickup2');
      _pickup2Focus.requestFocus();
      return;
    }

    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    setState(() => _confirming = true);

    try {
      final results = await Future.wait([
        _resolveLatLng(
          text: pickupText,
          result: _pickupResult,
          sessionToken: _pendingPickupToken,
          known: _pickupLL,
        ),
        _resolveLatLng(
          text: dropText,
          result: _dropResult,
          sessionToken: _pendingDropToken,
          known: _dropLL,
        ),
        if (withPickup2)
          _resolveLatLng(
            text: pickup2Text,
            result: _pickup2Result,
            sessionToken: _pendingPickup2Token,
            known: _pickup2LL,
          ),
      ]);

      if (!mounted) return;

      final pickupLL = results[0];
      final dropLL = results[1];
      final pickup2LL = withPickup2 ? results[2] : null;

      if (pickupLL == null) {
        _showSnack('Could not locate pickup. Try picking it on the map.',
            isError: true);
        return;
      }
      if (withPickup2 && pickup2LL == null) {
        _showSnack(
            'Could not locate the second pickup. Try picking it on the map.',
            isError: true);
        return;
      }
      if (dropLL == null) {
        _showSnack('Could not locate destination. Try picking it on the map.',
            isError: true);
        return;
      }

      // Two different-looking addresses can still resolve to essentially the
      // same point (a building and its entrance, say). Booking that produces a
      // zero-distance ride that no driver can sensibly serve — and a second
      // pickup on top of the first, or of the drop, is a stop with no purpose.
      if (_metresApart(pickupLL, dropLL) < _minTripMetres) {
        _showSnack(
          'Pickup and destination are the same place. '
          'Choose a different destination.',
          isError: true,
        );
        return;
      }
      if (pickup2LL != null) {
        if (_metresApart(pickupLL, pickup2LL) < _minTripMetres) {
          _showSnack(
            'Both pickups are the same place. '
            'Choose a different second pickup, or remove it.',
            isError: true,
          );
          return;
        }
        if (_metresApart(pickup2LL, dropLL) < _minTripMetres) {
          _showSnack(
            'Second pickup and destination are the same place. '
            'Choose a different second pickup, or remove it.',
            isError: true,
          );
          return;
        }
      }

      // Cache what we resolved so a bounce back into this screen is instant.
      _pickupLL = pickupLL;
      _dropLL = dropLL;
      if (pickup2LL != null) _pickup2LL = pickup2LL;

      Navigator.pushNamed(context, '/fare-estimate', arguments: {
        'pickup': pickupText,
        'drop': dropText,
        'pickupLat': pickupLL.lat,
        'pickupLng': pickupLL.lng,
        'dropLat': dropLL.lat,
        'dropLng': dropLL.lng,
        // Collected after the first pickup, before the drop.
        if (pickup2LL != null) ...{
          'pickup2': pickup2Text,
          'pickup2Lat': pickup2LL.lat,
          'pickup2Lng': pickup2LL.lng,
        },
        if (_preferredVehicleName != null)
          'preferredVehicleName': _preferredVehicleName,
        if (_preferredVehicleType != null)
          'preferredVehicleType': _preferredVehicleType,
      });
    } catch (e) {
      debugPrint('Confirm error: $e');
      if (mounted) {
        _showSnack('Something went wrong. Please try again.', isError: true);
      }
    } finally {
      if (mounted) setState(() => _confirming = false);
    }
  }

  // ── Snack ─────────────────────────────────────────────────────────────────

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                isError
                    ? Icons.error_outline_rounded
                    : Icons.info_outline_rounded,
                color: isError ? _T.red : _T.blue,
                size: 17,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  msg,
                  style: TextStyle(
                    color: _T.textPri,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: _T.surface,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_T.r14),
            side: BorderSide(
              color: isError ? _T.red.withAlpha(60) : _T.border,
            ),
          ),
          duration: const Duration(seconds: 3),
          elevation: 6,
        ),
      );
  }

  // ── Dispose ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _focusDebounce?.cancel();
    _listCtrl.dispose();
    _shimmerCtrl.dispose();
    _pulseCtrl.dispose();
    _headerCtrl.dispose();
    _pickupCtrl
      ..removeListener(_onPickupTextChanged)
      ..dispose();
    _pickup2Ctrl
      ..removeListener(_onPickup2TextChanged)
      ..dispose();
    _dropCtrl
      ..removeListener(_onDropTextChanged)
      ..dispose();
    _pickupFocus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _pickup2Focus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _dropFocus
      ..removeListener(_onFocusChanged)
      ..dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BUILD ROOT
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    _T.configure(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: AppColors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        child: Scaffold(
          backgroundColor: _T.bg,
          resizeToAvoidBottomInset: true,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header (navy app bar, matches Home / Profile)
              SlideTransition(
                position: _headerSlide,
                child: FadeTransition(
                  opacity: _headerFade,
                  child: _buildHeader(context),
                ),
              ),
              // ── Everything below the header
              Expanded(
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Transform.translate(
                        offset: const Offset(0, -18),
                        child: _buildInputCard(),
                      ),
                      // ── Saved places (all of them, horizontally scrollable)
                      _buildSavedChips(),
                      const SizedBox(height: 10),
                      // ── Always-available shortcuts
                      _buildActionRow(),
                      const SizedBox(height: 6),
                      // ── Dynamic body
                      Expanded(child: _buildBody()),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  HEADER  — centred title, glass back button, GPS action
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: AppColors.brandPrimary,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(_T.r20)),
      ),
      padding: EdgeInsets.fromLTRB(
        14,
        MediaQuery.of(context).padding.top + 10,
        14,
        30,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Semantics(
            label: 'Go back',
            button: true,
            child: _HeaderIconBtn(
              icon: Icons.arrow_back_ios_new_rounded,
              iconSize: 15,
              onTap: () => Navigator.maybePop(context),
            ),
          ),
          // Title — centred between the two 42px actions.
          const Expanded(
            child: Text(
              'Plan your ride',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.5,
                height: 1.2,
              ),
            ),
          ),
          Semantics(
            label: _locating ? 'Getting location' : 'Use my location',
            button: true,
            child: _GpsButton(
              locating: _locating,
              pulseAnim: _pulseAnim,
              onTap: _loadLocation,
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  INPUT CARD  — pickup(s) and drop, add / remove a pickup beside them
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildInputCard() {
    final fields = _fields;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.circular(_T.r20),
          border: Border.all(color: _T.border),
          boxShadow: _T.shadowMd,
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Route rail — dots sit on the centre line of each 50px field.
              SizedBox(
                width: 12,
                height: _kFieldHeight * fields.length +
                    _kFieldGap * (fields.length - 1),
                child: Stack(
                  children: [
                    Positioned(
                      left: 0,
                      right: 0,
                      top: _kFieldHeight / 2 + 6,
                      bottom: _kFieldHeight / 2 + 6,
                      child: CustomPaint(
                        painter: _DashedLinePainter(_T.borderFocus),
                      ),
                    ),
                    for (var i = 0; i < fields.length; i++)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: (_kFieldHeight + _kFieldGap) * i +
                            _kFieldHeight / 2 -
                            5.5,
                        child: fields[i] == 'drop'
                            ? _RouteDot(color: _T.orange, isCircle: false)
                            : _RouteDot(color: _T.green, isCircle: true),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // The fields, in the order the ride visits them
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < fields.length; i++) ...[
                      if (i > 0) const SizedBox(height: _kFieldGap),
                      _buildField(fields[i]),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Add / remove a pickup — beside the fields, vertically centred.
              // With a second pickup the centre is its row, so − sits right
              // beside the field it removes.
              Semantics(
                label:
                    _hasPickup2 ? 'Remove second pickup' : 'Add another pickup',
                button: true,
                child: _StopButton(
                  icon: _hasPickup2 ? Icons.remove_rounded : Icons.add_rounded,
                  onTap: _hasPickup2 ? _removePickup2 : _addPickup2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// One field of the input card. The key keeps each TextField's state with
  /// its own field when the second pickup is added or removed between the
  /// other two.
  Widget _buildField(String field) {
    return _InputField(
      key: ValueKey(field),
      field: field,
      accent: field == 'drop' ? _T.orange : _T.green,
      ctrl: _ctrlFor(field),
      focus: _focusFor(field),
      hint: switch (field) {
        'pickup' => _locating ? 'Detecting location…' : 'Pickup location',
        'pickup2' => 'Second pickup',
        _ => 'Where to?',
      },
      isLoading: field == 'pickup' && _locating,
      isActive: _activeField == field,
      onChanged: _onTextChanged,
      onTap: () {
        if (_activeField != field) setState(() => _activeField = field);
      },
      onClear: () => _clearField(field),
      onMap: () => _pickOnMap(field),
      onSubmitted: (v) => _runSearch(v.trim()),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  SAVED PLACES  — every saved address, scrollable, capped at 10
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildSavedChips() {
    final chips = <_ChipData>[];
    final home = _savedFor('home');
    final work = _savedFor('work');

    // Home / Work lead, whether saved yet or not.
    for (final slot in const ['home', 'work']) {
      final isHome = slot == 'home';
      final saved = isHome ? home : work;
      chips.add(_ChipData(
        icon: isHome ? Icons.home_rounded : Icons.work_rounded,
        label: isHome ? 'Home' : 'Work',
        color: isHome ? _T.blue : _T.purple,
        bg: isHome ? _T.blueSoft.withAlpha(28) : _T.purpleSoft,
        muted: saved == null,
        onTap: () {
          if (saved != null) {
            _fillFromSavedAddress(saved);
          } else {
            _openSavedAddresses();
          }
        },
      ));
    }

    // Then every other saved address, up to a total of 10 chips. Whatever the
    // Home / Work chips already point at is excluded so nothing shows twice.
    final others = _savedAddresses.where((a) {
      final l = a.serverLabel.toUpperCase();
      if (l == 'HOME' || l == 'WORK') return false;
      // Identity, not id: the server can hand back blank ids.
      return !identical(a, home) && !identical(a, work);
    }).toList();

    for (final addr in others) {
      if (chips.length >= 10) break;
      chips.add(_ChipData(
        icon: Icons.bookmark_rounded,
        label: addr.label.isNotEmpty ? addr.label : 'Saved place',
        color: _T.amber,
        bg: _T.amberSoft,
        onTap: () => _fillFromSavedAddress(addr),
      ));
    }

    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        physics: const BouncingScrollPhysics(),
        itemCount: chips.length + 1, // + manage
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          if (i == chips.length) {
            return _QuickChip(
              data: _ChipData(
                icon: Icons.add_rounded,
                label: 'Add place',
                color: _T.textSec,
                bg: _T.surfaceElev,
                muted: true,
                onTap: _openSavedAddresses,
              ),
            );
          }
          return _QuickChip(data: chips[i]);
        },
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  ACTION ROW  — choose on map (GPS lives in the top bar)
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildActionRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: _ActionButton(
        icon: Icons.map_rounded,
        label: switch (_activeField) {
          'pickup' => 'Set pickup on map',
          'pickup2' => 'Set second pickup on map',
          _ => 'Set drop on map',
        },
        color: _fillingPickup ? _T.green : _T.orange,
        onTap: () => _pickOnMap(_activeField),
      ),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  //  BODY  — shimmer | suggestions | no results | idle
  // ══════════════════════════════════════════════════════════════════════════

  Widget _buildBody() {
    if (_searching) return _buildShimmer();
    if (_suggestions.isNotEmpty) return _buildSuggestions();
    if (_noResultsFor != null) return _buildNoResults(_noResultsFor!);
    return _buildIdle();
  }

  double _listBottomPadding(BuildContext context) {
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    if (keyboardHeight > 0) return 16;
    return MediaQuery.of(context).padding.bottom + 16;
  }

  // ── Suggestions ───────────────────────────────────────────────────────────

  Widget _buildSuggestions() {
    final isPickup = _fillingPickup;
    final accent = isPickup ? _T.green : _T.orange;
    final softBg = isPickup ? _T.greenSoft : _T.orangeSoft;
    final query = _ctrlFor(_activeField).text.trim().toLowerCase();

    return FadeTransition(
      opacity: _listFade,
      child: SlideTransition(
        position: _listSlide,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SuggestionHeader(
              title: _activeCategory != null
                  ? '${_activeCategory!.toUpperCase()} · NEAREST FIRST'
                  : (isPickup ? 'PICKUP SUGGESTIONS' : 'DESTINATIONS'),
              onClear: _activeCategory != null ? _clearCategory : null,
            ),
            Expanded(
              child: ListView.separated(
                padding:
                    EdgeInsets.fromLTRB(16, 2, 16, _listBottomPadding(context)),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                physics: const BouncingScrollPhysics(),
                itemCount: _suggestions.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) => _SuggestionTile(
                  data: _suggestions[i],
                  accent: accent,
                  softBg: softBg,
                  query: query,
                  onTap: () => _onSuggestionTap(_suggestions[i]),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── No results ────────────────────────────────────────────────────────────

  Widget _buildNoResults(String query) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(24, 26, 24, _listBottomPadding(context)),
      physics: const BouncingScrollPhysics(),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: _T.surfaceElev,
              shape: BoxShape.circle,
              border: Border.all(color: _T.border),
            ),
            child: Icon(Icons.search_off_rounded, color: _T.textHint, size: 30),
          ),
          const SizedBox(height: 18),
          Text(
            _noResultsIsCategory ? 'Nothing nearby' : 'No results found',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: _T.textPri,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _noResultsIsCategory
                ? 'We couldn\'t find a ${query.toLowerCase()} around you. '
                    'Try another category — or drop a pin on the map.'
                : 'We couldn\'t find "$query". Try a nearby landmark, '
                    'a different spelling — or drop a pin on the map.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _T.textSec, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 18),
          _ActionButton(
            icon: Icons.map_rounded,
            label: 'Choose on map',
            color: _fillingPickup ? _T.green : _T.orange,
            onTap: () => _pickOnMap(_activeField),
          ),
          if (_noResultsIsCategory) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: _clearCategory,
              child: Text(
                'Back to categories',
                style: TextStyle(
                  color: _T.textSec,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Shimmer ───────────────────────────────────────────────────────────────

  Widget _buildShimmer() {
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 10, 16, _listBottomPadding(context)),
      physics: const BouncingScrollPhysics(),
      itemCount: 6,
      itemBuilder: (_, i) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _ShimmerRow(controller: _shimmerCtrl, delay: i * 0.08),
      ),
    );
  }

  // ── Idle: recents + explore nearby ────────────────────────────────────────

  Widget _buildIdle() {
    final recents = _visibleRecents;

    return ListView(
      padding: EdgeInsets.fromLTRB(16, 6, 16, _listBottomPadding(context)),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      physics: const BouncingScrollPhysics(),
      children: [
        if (recents.isNotEmpty) ...[
          const _SectionLabel('RECENT PLACES'),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: _T.surface,
              borderRadius: BorderRadius.circular(_T.r16),
              border: Border.all(color: _T.border),
              boxShadow: _T.shadowXs,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < recents.length; i++) ...[
                  _RecentTile(
                    place: recents[i],
                    isFirst: i == 0,
                    isLast: i == recents.length - 1,
                    onTap: () => _onRecentTap(recents[i]),
                  ),
                  if (i != recents.length - 1)
                    Container(
                      height: 1,
                      margin: const EdgeInsets.only(left: 62),
                      color: _T.divider,
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
        const _SectionLabel('EXPLORE NEARBY'),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final cat in _kNearbyCategories)
              _CategoryPill(
                icon: cat.icon,
                label: cat.label,
                selected: _activeCategory == cat.label,
                onTap: () => _runNearby(cat),
              ),
          ],
        ),
        if (recents.isEmpty) ...[
          const SizedBox(height: 26),
          _buildEmptyHint(),
        ],
      ],
    );
  }

  Widget _buildEmptyHint() {
    return Column(
      children: [
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            color: _T.surfaceElev,
            shape: BoxShape.circle,
            border: Border.all(color: _T.border),
          ),
          child: Icon(Icons.explore_rounded, color: _T.textHint, size: 32),
        ),
        const SizedBox(height: 16),
        Text(
          'Where would you like to go?',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _T.textPri,
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Search for a place, tap a category above,\nor drop a pin on the map.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _T.textSec, fontSize: 13, height: 1.55),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  EXTRACTED SUB-WIDGETS
// ══════════════════════════════════════════════════════════════════════════════

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: _T.textHint,
        fontSize: 9.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.5,
      ),
    );
  }
}

// ── Header icon button ────────────────────────────────────────────────────────

class _HeaderIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double iconSize;

  const _HeaderIconBtn({
    required this.icon,
    required this.onTap,
    this.iconSize = 18,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.white.withAlpha(26),
      shape: CircleBorder(
        side: BorderSide(color: AppColors.white.withAlpha(46)),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, color: AppColors.white, size: iconSize),
        ),
      ),
    );
  }
}

// ── GPS button with pulse ─────────────────────────────────────────────────────

class _GpsButton extends StatelessWidget {
  final bool locating;
  final Animation<double> pulseAnim;
  final VoidCallback onTap;

  const _GpsButton({
    required this.locating,
    required this.pulseAnim,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pulseAnim,
      builder: (_, __) {
        return Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: locating
                ? [
                    BoxShadow(
                      color: AppColors.brandAccentGlow
                          .withAlpha((30 + pulseAnim.value * 40).round()),
                      blurRadius: 10 + pulseAnim.value * 6,
                      spreadRadius: 1,
                    ),
                  ]
                : const [],
          ),
          child: Material(
            color: AppColors.white.withAlpha(26),
            shape: CircleBorder(
              side: BorderSide(color: AppColors.white.withAlpha(46)),
            ),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: locating ? null : onTap,
              child: SizedBox(
                width: 42,
                height: 42,
                child: locating
                    ? const Center(
                        child: SizedBox(
                          width: 17,
                          height: 17,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: AppColors.brandAccentGlow,
                          ),
                        ),
                      )
                    : const Icon(
                        Icons.my_location_rounded,
                        color: AppColors.white,
                        size: 18,
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Route rail ────────────────────────────────────────────────────────────────

class _RouteDot extends StatelessWidget {
  final Color color;
  final bool isCircle;
  const _RouteDot({required this.color, required this.isCircle});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 11,
        height: 11,
        decoration: BoxDecoration(
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle ? null : BorderRadius.circular(3),
          color: color,
          boxShadow: [
            BoxShadow(
              color: color.withAlpha(60),
              blurRadius: 8,
              spreadRadius: 1,
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedLinePainter extends CustomPainter {
  final Color color;
  _DashedLinePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    const dashH = 4.0;
    const gap = 3.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final x = size.width / 2;
    double y = 0;
    while (y < size.height) {
      canvas.drawLine(Offset(x, y), Offset(x, y + dashH), paint);
      y += dashH + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.color != color;
}

// ── Add / remove pickup button ────────────────────────────────────────────────

class _StopButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _StopButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _T.surfaceElev,
      shape: CircleBorder(side: BorderSide(color: _T.border)),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: Icon(
              icon,
              key: ValueKey(icon),
              color: _T.textSec,
              size: 19,
            ),
          ),
        ),
      ),
    );
  }
}

// ── Input field ───────────────────────────────────────────────────────────────

class _InputField extends StatelessWidget {
  final String field;
  final Color accent;
  final TextEditingController ctrl;
  final FocusNode focus;
  final String hint;
  final bool isLoading;
  final bool isActive;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onTap;
  final VoidCallback onClear;
  final VoidCallback onMap;

  const _InputField({
    super.key,
    required this.field,
    required this.accent,
    required this.ctrl,
    required this.focus,
    required this.hint,
    required this.isActive,
    required this.onChanged,
    required this.onSubmitted,
    required this.onTap,
    required this.onClear,
    required this.onMap,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      height: _kFieldHeight,
      decoration: BoxDecoration(
        color: isActive ? _T.surface : _T.fieldFill,
        borderRadius: BorderRadius.circular(_T.r14),
        border: Border.all(
          color: isActive ? accent.withAlpha(140) : _T.border,
          width: isActive ? 1.5 : 1,
        ),
        boxShadow: isActive
            ? [
                BoxShadow(
                  color: accent.withAlpha(28),
                  blurRadius: 12,
                  spreadRadius: -2,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: ctrl,
              focusNode: focus,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              style: TextStyle(
                color: _T.textPri,
                fontSize: 15,
                fontWeight: FontWeight.w500,
                height: 1.2,
                letterSpacing: -0.15,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(
                  color: isLoading ? _T.amber.withAlpha(180) : _T.textHint,
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  height: 1.2,
                ),
              ),
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              onTap: onTap,
              cursorColor: accent,
              cursorWidth: 1.6,
              cursorHeight: 18,
              cursorRadius: const Radius.circular(2),
            ),
          ),
          // Trailing listens to the controller directly — typing no longer
          // rebuilds the whole screen just to swap this icon.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: ctrl,
            builder: (_, value, __) {
              if (isLoading && field == 'pickup') {
                return Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: _T.amber.withAlpha(180),
                    ),
                  ),
                );
              }
              if (value.text.isNotEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Semantics(
                    label: 'Clear',
                    button: true,
                    child: InkResponse(
                      onTap: onClear,
                      radius: 20,
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: _T.surfaceElev,
                          shape: BoxShape.circle,
                          border: Border.all(color: _T.border),
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          color: _T.textSec,
                          size: 14,
                        ),
                      ),
                    ),
                  ),
                );
              }
              // Empty field → offer the map picker right where the eye is.
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  label: 'Choose on map',
                  button: true,
                  child: InkResponse(
                    onTap: onMap,
                    radius: 20,
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: accent.withAlpha(22),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.map_rounded,
                        color: accent,
                        size: 14,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

// ── Action button ─────────────────────────────────────────────────────────────

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _T.surface,
      borderRadius: BorderRadius.circular(_T.r12),
      child: InkWell(
        borderRadius: BorderRadius.circular(_T.r12),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_T.r12),
            border: Border.all(color: color.withAlpha(60)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _T.textPri,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Quick chip ────────────────────────────────────────────────────────────────

class _ChipData {
  final IconData icon;
  final String label;
  final Color color;
  final Color bg;
  final bool muted;
  final VoidCallback onTap;

  const _ChipData({
    required this.icon,
    required this.label,
    required this.color,
    required this.bg,
    required this.onTap,
    this.muted = false,
  });
}

class _QuickChip extends StatelessWidget {
  final _ChipData data;
  const _QuickChip({required this.data});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: data.muted ? _T.surfaceElev : data.bg,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          HapticFeedback.lightImpact();
          data.onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: data.muted ? _T.border : data.color.withAlpha(60),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                data.icon,
                size: 14,
                color: data.muted ? _T.textHint : data.color,
              ),
              const SizedBox(width: 6),
              Text(
                data.label,
                style: TextStyle(
                  color: data.muted ? _T.textSec : data.color,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Category pill ─────────────────────────────────────────────────────────────

class _CategoryPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryPill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppColors.white : _T.textSec;
    return Material(
      color: selected ? AppColors.brandPrimary : _T.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? AppColors.brandPrimary : _T.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Suggestion header ─────────────────────────────────────────────────────────

class _SuggestionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onClear;

  const _SuggestionHeader({required this.title, this.onClear});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Row(
        children: [
          Expanded(child: _SectionLabel(title)),
          if (onClear != null)
            InkWell(
              onTap: onClear,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.close_rounded, size: 13, color: _T.textSec),
                    const SizedBox(width: 4),
                    Text(
                      'Clear',
                      style: TextStyle(
                        color: _T.textSec,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Suggestion tile ───────────────────────────────────────────────────────────

class _SuggestionTile extends StatelessWidget {
  final _Suggestion data;
  final Color accent;
  final Color softBg;
  final String query;
  final VoidCallback onTap;

  const _SuggestionTile({
    required this.data,
    required this.accent,
    required this.softBg,
    required this.query,
    required this.onTap,
  });

  static String _formatDistance(int meters) {
    if (meters < 950) return '$meters m';
    final km = meters / 1000;
    return '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
  }

  @override
  Widget build(BuildContext context) {
    final distance = data.distanceMeters;

    return Material(
      color: _T.surface,
      borderRadius: BorderRadius.circular(_T.r14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(_T.r14),
        splashColor: accent.withAlpha(16),
        highlightColor: accent.withAlpha(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_T.r14),
            border: Border.all(color: _T.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: softBg,
                  borderRadius: BorderRadius.circular(_T.r12),
                ),
                child: Icon(data.icon, color: accent, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _HighlightedText(
                      text: data.main,
                      query: query,
                      base: TextStyle(
                        color: _T.textPri,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                      highlight: TextStyle(
                        color: accent,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (data.secondary.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        data.secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _T.bodySm,
                      ),
                    ],
                  ],
                ),
              ),
              if (distance != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _T.surfaceElev,
                    borderRadius: BorderRadius.circular(_T.r8),
                    border: Border.all(color: _T.border),
                  ),
                  child: Text(
                    _formatDistance(distance),
                    style: TextStyle(
                      color: _T.textSec,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Bolds the part of [text] the rider has already typed.
class _HighlightedText extends StatelessWidget {
  final String text;
  final String query;
  final TextStyle base;
  final TextStyle highlight;

  const _HighlightedText({
    required this.text,
    required this.query,
    required this.base,
    required this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    final q = query.trim();
    final idx = q.isEmpty ? -1 : text.toLowerCase().indexOf(q.toLowerCase());

    if (idx < 0) {
      return Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: base,
      );
    }

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: base,
        children: [
          if (idx > 0) TextSpan(text: text.substring(0, idx)),
          TextSpan(text: text.substring(idx, idx + q.length), style: highlight),
          if (idx + q.length < text.length)
            TextSpan(text: text.substring(idx + q.length)),
        ],
      ),
    );
  }
}

// ── Recent tile ───────────────────────────────────────────────────────────────

class _RecentTile extends StatelessWidget {
  final _RecentPlace place;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  const _RecentTile({
    required this.place,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(_T.r16) : Radius.zero,
      bottom: isLast ? const Radius.circular(_T.r16) : Radius.zero,
    );

    return Material(
      color: AppColors.transparent,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        splashColor: _T.blue.withAlpha(12),
        highlightColor: _T.blue.withAlpha(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: _T.surfaceElev,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.history_rounded,
                  color: _T.textSec,
                  size: 17,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _T.textPri,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.1,
                      ),
                    ),
                    if (place.detail.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        place.detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _T.bodySm,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.north_west_rounded,
                color: _T.textHint,
                size: 15,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Shimmer row ───────────────────────────────────────────────────────────────

class _ShimmerRow extends StatelessWidget {
  final AnimationController controller;
  final double delay;

  const _ShimmerRow({required this.controller, required this.delay});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (_, __) {
        final t = (controller.value + delay) % 1.0;
        final shimmerColor = Color.lerp(
          _T.shimmerBase,
          _T.shimmerHigh,
          math.sin(t * math.pi).clamp(0.0, 1.0),
        )!;
        return Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: shimmerColor,
                borderRadius: BorderRadius.circular(_T.r12),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 13,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: shimmerColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Container(
                    height: 11,
                    width: 150,
                    decoration: BoxDecoration(
                      color: shimmerColor.withAlpha(160),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
