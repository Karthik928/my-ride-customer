// ignore_for_file: use_build_context_synchronously
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/app_colors.dart';
import '../core/env.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  DESIGN TOKENS  —  sourced from AppColors so this screen matches the rest
//  of the app (previously used a bespoke slate palette with a mismatched
//  bright-blue accent instead of the app's navy brand color).
// ══════════════════════════════════════════════════════════════════════════════

abstract final class _T {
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
  static Color get divider =>
      _dark ? AppColors.darkBorder : AppColors.lightBorder;
  static Color get textPri =>
      _dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  static Color get textSec =>
      _dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  static Color get textHint =>
      _dark ? AppColors.darkTextMuted : AppColors.lightTextMuted;

  static const Color green = AppColors.green;
  static const Color blue = AppColors.brandPrimary; // accent = brand navy
  // A translucent wash of `blue`, not a solid color — safe as a background
  // behind navy icons/text.
  static Color get blueSoft => blue.withAlpha(_dark ? 46 : 24);
  static const Color purple = AppColors.purple;
  static const Color purpleSoft = AppColors.purpleSoft;
  static const Color amber = AppColors.amber;
  static const Color amberSoft = AppColors.amberSoft;
  static const Color red = AppColors.error;
  static const Color redSoft = AppColors.errorSoft;

  static const double r8 = 8;
  static const double r12 = 12;
  static const double r14 = 14;
  static const double r16 = 16;

  static List<BoxShadow> get shadowSm => [
        BoxShadow(
          color: AppColors.black.withAlpha(14),
          blurRadius: 10,
          offset: const Offset(0, 2),
        ),
      ];
  static List<BoxShadow> get shadowMd => [
        BoxShadow(
          color: AppColors.black.withAlpha(18),
          blurRadius: 20,
          offset: const Offset(0, 4),
        ),
      ];
}

// ══════════════════════════════════════════════════════════════════════════════
//  MODEL
// ══════════════════════════════════════════════════════════════════════════════

class SavedAddress {
  final String id; // server _id
  final String label; // display name e.g. "Home", "Office"
  final String address; // full address string
  final double? lat;
  final double? lng;
  final String serverLabel; // 'HOME' | 'WORK' | 'OTHER'

  const SavedAddress({
    required this.id,
    required this.label,
    required this.address,
    this.lat,
    this.lng,
    this.serverLabel = 'OTHER',
  });

  factory SavedAddress.fromServerJson(Map<String, dynamic> j) => SavedAddress(
        id: j['_id']?.toString() ?? '',
        label: j['name']?.toString() ?? '',
        address: j['address']?.toString() ?? '',
        lat: (j['latitude'] as num?)?.toDouble(),
        lng: (j['longitude'] as num?)?.toDouble(),
        serverLabel: j['label']?.toString() ?? 'OTHER',
      );

  // Keep toJson/fromJson for any legacy call sites
  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'address': address,
        'lat': lat,
        'lng': lng,
        'serverLabel': serverLabel,
      };

  factory SavedAddress.fromJson(Map<String, dynamic> j) => SavedAddress(
        id: j['id']?.toString() ?? '',
        label: j['label']?.toString() ?? '',
        address: j['address']?.toString() ?? '',
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
        serverLabel: j['serverLabel']?.toString() ?? 'OTHER',
      );
}

// ══════════════════════════════════════════════════════════════════════════════
//  PLACES API  (autocomplete + details — unchanged pattern)
// ══════════════════════════════════════════════════════════════════════════════

class _PlaceResult {
  final String placeId;
  final String mainText;
  final String secondaryText;
  const _PlaceResult({
    required this.placeId,
    required this.mainText,
    required this.secondaryText,
  });
  String get fullText =>
      secondaryText.isNotEmpty ? '$mainText, $secondaryText' : mainText;
}

class _PlaceLatLng {
  final double lat;
  final double lng;
  const _PlaceLatLng(this.lat, this.lng);
}

class _PlacesService {
  static const _autocompleteBase =
      'https://maps.googleapis.com/maps/api/place/autocomplete/json';
  static const _detailsBase =
      'https://maps.googleapis.com/maps/api/place/details/json';

  static Future<List<_PlaceResult>> autocomplete(String input,
      {String? sessionToken}) async {
    if (input.trim().length < 3) return [];
    final uri = Uri.parse(_autocompleteBase).replace(queryParameters: {
      'input': input.trim(),
      'key': Env.googleMapsKey,
      'components': 'country:in',
      'language': 'en',
      if (sessionToken != null) 'sessiontoken': sessionToken,
    });
    try {
      final resp = await http.get(uri).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return [];
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['status'] != 'OK') return [];
      return (data['predictions'] as List).take(8).map((p) {
        final s = p['structured_formatting'] as Map<String, dynamic>? ?? {};
        return _PlaceResult(
          placeId: p['place_id']?.toString() ?? '',
          mainText: s['main_text']?.toString() ?? '',
          secondaryText: s['secondary_text']?.toString() ?? '',
        );
      }).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<_PlaceLatLng?> getLatLng(String placeId,
      {required String sessionToken}) async {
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
      return _PlaceLatLng(
        (loc['lat'] as num).toDouble(),
        (loc['lng'] as num).toDouble(),
      );
    } catch (_) {
      return null;
    }
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SAVED ADDRESSES SCREEN
// ══════════════════════════════════════════════════════════════════════════════

class SavedAddressesScreen extends StatefulWidget {
  const SavedAddressesScreen({super.key});

  @override
  State<SavedAddressesScreen> createState() => _SavedAddressesScreenState();
}

class _SavedAddressesScreenState extends State<SavedAddressesScreen>
    with TickerProviderStateMixin {
  List<SavedAddress> _addresses = [];
  bool _loading = true;
  String? _token;

  late AnimationController _entranceCtrl;
  late Animation<double> _entranceFade;
  late Animation<Offset> _entranceSlide;

  @override
  void initState() {
    super.initState();
    _entranceCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 380));
    _entranceFade =
        CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOut);
    _entranceSlide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(
        CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOutCubic));
    _load();
  }

  @override
  void dispose() {
    _entranceCtrl.dispose();
    super.dispose();
  }

  // ── Data ────────────────────────────────────────────────────────────────────

  /// Via StorageService, not SharedPreferences directly: the token moved to
  /// secure storage, so reading the old plaintext key here would find nothing.
  Future<String?> _getToken() async {
    _token ??= await StorageService.getToken();
    return _token;
  }

  /// [showSpinner] is false for pull-to-refresh, which draws its own indicator
  /// — otherwise the list would be swapped out for the full-screen spinner
  /// mid-gesture.
  Future<void> _load({bool showSpinner = true}) async {
    if (showSpinner) setState(() => _loading = true);
    final token = await _getToken();
    if (!mounted) return;
    if (token == null || token.isEmpty) {
      setState(() => _loading = false);
      _entranceCtrl.forward(from: 0);
      return;
    }

    try {
      final res = await ApiService.getSavedAddresses(token);
      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) {
        setState(() => _loading = false);
        return;
      }

      if (res['success'] == true) {
        // whereType before the cast: one malformed entry would otherwise take
        // the whole list down, and the rest of it is still perfectly usable.
        final raw = res['data'];
        final list = raw is List
            ? raw
                .whereType<Map<String, dynamic>>()
                .map(SavedAddress.fromServerJson)
                .toList()
            : <SavedAddress>[];
        setState(() {
          _addresses = list;
          _loading = false;
        });
      } else {
        setState(() => _loading = false);
        _showSnack(res['message']?.toString() ?? 'Failed to load addresses',
            isError: true);
      }
    } catch (e) {
      // getSavedAddresses throws on timeout, a dead connection or an unreadable
      // body. Unhandled, that left this screen on its spinner for good — and
      // skipped the entrance animation below, so the content stayed at opacity
      // zero even once the spinner was gone.
      debugPrint('Saved addresses load failed: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      _showSnack("Couldn't load your saved places. Pull down to retry.",
          isError: true);
    } finally {
      // Drives the content's opacity — it has to run on every path or the
      // screen renders blank.
      if (mounted) _entranceCtrl.forward(from: 0);
    }
  }

  // ── Slot helpers ─────────────────────────────────────────────────────────────

  SavedAddress? _getSlot(String serverLabel) {
    try {
      return _addresses.firstWhere(
          (a) => a.serverLabel.toUpperCase() == serverLabel.toUpperCase());
    } catch (_) {
      return null;
    }
  }

  // ── Sheet launcher ───────────────────────────────────────────────────────────

  void _openFixedSheet({
    required String serverLabel, // 'HOME' | 'WORK'
    required String displayLabel,
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
  }) {
    final existing = _getSlot(serverLabel);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.55,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, sc) => _AddressEditSheet(
          serverLabel: serverLabel,
          displayLabel: displayLabel,
          icon: icon,
          iconColor: iconColor,
          iconBg: iconBg,
          existing: existing,
          allowCustomLabel: false,
          onSave: (payload) => _handleSave(existing, payload),
          // Gated on the id, not just on existence: an address parsed from a
          // payload without an "_id" has an empty one, and Remove would then
          // target the collection endpoint rather than a record.
          onDelete: existing != null && existing.id.isNotEmpty
              ? () => _handleDelete(existing)
              : null,
        ),
      ),
    );
  }

  void _openCustomSheet({SavedAddress? existing}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.55,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, sc) => _AddressEditSheet(
          serverLabel: 'OTHER',
          displayLabel: existing?.label ?? '',
          icon: Icons.bookmark_outline_rounded,
          iconColor: _T.purple,
          iconBg: _T.purpleSoft,
          existing: existing,
          allowCustomLabel: true,
          onSave: (payload) => _handleSave(existing, payload),
          // Gated on the id, not just on existence: an address parsed from a
          // payload without an "_id" has an empty one, and Remove would then
          // target the collection endpoint rather than a record.
          onDelete: existing != null && existing.id.isNotEmpty
              ? () => _handleDelete(existing)
              : null,
        ),
      ),
    );
  }

  // ── CRUD handlers ─────────────────────────────────────────────────────────────

  /// Writes the address, then reports what actually happened.
  ///
  /// The sheet closes first — kept from the original, and deliberate: the sheet
  /// occupies 75-95% of the screen, and a floating snackbar anchors to the
  /// bottom, so an error raised while it was still open would be almost entirely
  /// hidden behind it. Closing first is also what the pre-existing
  /// `success == false` branches already did.
  ///
  /// What was missing was any handling of a *thrown* failure. The awaits below
  /// had no try/catch, so on a timeout or a dropped connection the exception
  /// escaped as an unhandled async error: no success snackbar, no error
  /// snackbar, and no reload. With the sheet already gone the rider had every
  /// reason to believe the write had landed. It had not.
  Future<void> _handleSave(
      SavedAddress? existing, _AddressPayload payload) async {
    Navigator.pop(context);

    final isUpdate = existing != null && existing.id.isNotEmpty;

    try {
      final token = await _getToken();
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        // Previously a silent `return` — the rider saw the sheet close and
        // nothing else.
        _showSnack('Please log in again to save addresses.', isError: true);
        return;
      }

      final res = isUpdate
          ? await ApiService.updateSavedAddress(
              token: token,
              addressId: existing.id,
              label: payload.serverLabel,
              name: payload.name,
              address: payload.address,
              latitude: payload.lat,
              longitude: payload.lng,
            )
          : await ApiService.addSavedAddress(
              token: token,
              label: payload.serverLabel,
              name: payload.name,
              address: payload.address,
              latitude: payload.lat ?? 0.0,
              longitude: payload.lng ?? 0.0,
              isDefault: payload.serverLabel == 'HOME',
            );

      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) return;

      if (res['success'] == true) {
        _showSnack(isUpdate ? 'Address updated' : 'Address saved');
        _load();
      } else {
        _showSnack(
          res['message']?.toString() ??
              (isUpdate ? 'Update failed' : 'Could not save address'),
          isError: true,
        );
      }
    } catch (e) {
      debugPrint('Saved address write failed: $e');
      if (!mounted) return;
      _showSnack(
        isUpdate
            ? "Couldn't update that address. Please try again."
            : "Couldn't save that address. Please try again.",
        isError: true,
      );
    }
  }

  /// Removes the address, then reports what actually happened. Same close-first
  /// reasoning and the same previously-missing try/catch as [_handleSave].
  Future<void> _handleDelete(SavedAddress address) async {
    Navigator.pop(context);

    // Without an id there is no record to address, and the delete endpoint is
    // built as `/api/customers/address/` + id — so an empty one would send a
    // DELETE to the *collection*. Reachable: SavedAddress.fromServerJson
    // defaults `id` to '' whenever the payload carries no `_id`, and the Remove
    // button is offered for any existing address. Guarded here as well as being
    // hidden in the sheet, so a future caller cannot reintroduce it.
    if (address.id.isEmpty) {
      debugPrint('Saved address delete skipped: record has no id.');
      _showSnack(
        "Couldn't remove that address — please reload and try again.",
        isError: true,
      );
      return;
    }

    try {
      final token = await _getToken();
      if (!mounted) return;
      if (token == null || token.isEmpty) {
        _showSnack('Please log in again to remove addresses.', isError: true);
        return;
      }

      final res = await ApiService.deleteSavedAddress(
        token: token,
        addressId: address.id,
      );

      if (!mounted) return;
      if (res.isEmpty) return;

      if (res['success'] == true) {
        _showSnack('Address removed');
        _load();
      } else {
        _showSnack(res['message']?.toString() ?? 'Delete failed',
            isError: true);
      }
    } catch (e) {
      debugPrint('Saved address delete failed: $e');
      if (!mounted) return;
      _showSnack(
        "Couldn't remove that address. Please try again.",
        isError: true,
      );
    }
  }

  // ── Snack ─────────────────────────────────────────────────────────────────────

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Row(
          children: [
            Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              color: isError ? _T.red : _T.green,
              size: 16,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(msg,
                  style: TextStyle(
                      color: _T.textPri,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500)),
            ),
          ],
        ),
        backgroundColor: _T.surface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(_T.r14),
          side: BorderSide(color: isError ? _T.red.withAlpha(60) : _T.border),
        ),
        duration: const Duration(seconds: 3),
        elevation: 6,
      ));
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _T.configure(context);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: AppColors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    return Scaffold(
      backgroundColor: _T.bg,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(),
          if (_loading)
            const Expanded(
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
          else
            Expanded(
              child: SafeArea(
                top: false,
                child: SlideTransition(
                  position: _entranceSlide,
                  child: FadeTransition(
                    opacity: _entranceFade,
                    child: _buildBody(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      color: AppColors.brandPrimary,
      padding: EdgeInsets.fromLTRB(
        8,
        MediaQuery.of(context).padding.top + 6,
        8,
        14,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: _HeaderIconBtn(
              icon: Icons.arrow_back_rounded,
              onTap: () => Navigator.pop(context),
            ),
          ),
          const Text(
            'Saved Places',
            style: TextStyle(
              color: AppColors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    final custom = _addresses
        .where((a) =>
            a.serverLabel.toUpperCase() != 'HOME' &&
            a.serverLabel.toUpperCase() != 'WORK')
        .toList();

    // Pull-to-refresh is the retry affordance here, matching history_screen.
    // A failed load leaves the slots empty with only a snackbar to say so, and
    // there was previously no way to try again short of leaving the screen.
    return RefreshIndicator(
      onRefresh: () => _load(showSpinner: false),
      color: _T.blue,
      child: _buildList(custom),
    );
  }

  Widget _buildList(List<SavedAddress> custom) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      // AlwaysScrollable so the pull gesture works even when the content is
      // short enough not to scroll.
      physics: const AlwaysScrollableScrollPhysics(
        parent: BouncingScrollPhysics(),
      ),
      children: [
        // ── Fixed slots ──────────────────────────────────────────────────────
        _SectionLabel(text: 'FREQUENT PLACES'),
        const SizedBox(height: 10),
        _fixedSlotCard(
          serverLabel: 'HOME',
          displayLabel: 'Home',
          subtitle: 'Your home address',
          icon: Icons.home_rounded,
          iconColor: _T.blue,
          iconBg: _T.blueSoft,
        ),
        const SizedBox(height: 10),
        _fixedSlotCard(
          serverLabel: 'WORK',
          displayLabel: 'Work',
          subtitle: 'Your workplace',
          icon: Icons.work_rounded,
          iconColor: _T.amber,
          iconBg: _T.amberSoft,
        ),

        const SizedBox(height: 24),

        // ── Custom slots ──────────────────────────────────────────────────────
        Row(
          children: [
            _SectionLabel(text: 'OTHER PLACES'),
            const Spacer(),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                _openCustomSheet();
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: _T.purpleSoft,
                  borderRadius: BorderRadius.circular(_T.r8),
                  border: Border.all(color: _T.purple.withAlpha(50)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add_rounded, size: 14, color: _T.purple),
                    const SizedBox(width: 4),
                    Text('Add place',
                        style: TextStyle(
                            color: _T.purple,
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        if (custom.isEmpty)
          _EmptyCustom(onTap: _openCustomSheet)
        else
          Container(
            decoration: BoxDecoration(
              color: _T.surface,
              borderRadius: BorderRadius.circular(_T.r16),
              border: Border.all(color: _T.border),
              boxShadow: _T.shadowSm,
            ),
            child: Column(
              children: custom.asMap().entries.map((e) {
                final idx = e.key;
                final a = e.value;
                final isFirst = idx == 0;
                final isLast = idx == custom.length - 1;
                return Column(
                  children: [
                    _CustomAddressTile(
                      address: a,
                      isFirst: isFirst,
                      isLast: isLast,
                      onTap: () => _openCustomSheet(existing: a),
                    ),
                    if (!isLast)
                      Container(
                          height: 1,
                          margin: const EdgeInsets.only(left: 68),
                          color: _T.divider),
                  ],
                );
              }).toList(),
            ),
          ),

        const SizedBox(height: 24),
        _UsageTip(),
      ],
    );
  }

  Widget _fixedSlotCard({
    required String serverLabel,
    required String displayLabel,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
  }) {
    final saved = _getSlot(serverLabel);
    final hasSaved = saved != null;

    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        _openFixedSheet(
          serverLabel: serverLabel,
          displayLabel: displayLabel,
          icon: icon,
          iconColor: iconColor,
          iconBg: iconBg,
        );
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: _T.surface,
          borderRadius: BorderRadius.circular(_T.r16),
          border: Border.all(
            color: hasSaved ? iconColor.withAlpha(60) : _T.border,
            width: hasSaved ? 1.5 : 1.0,
          ),
          boxShadow: _T.shadowSm,
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: hasSaved ? iconBg : _T.surfaceElev,
                borderRadius: BorderRadius.circular(_T.r12),
              ),
              child: Icon(icon,
                  color: hasSaved ? iconColor : _T.textHint, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(displayLabel,
                      style: TextStyle(
                          color: _T.textPri,
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(
                    hasSaved ? saved.address : subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: hasSaved ? _T.textSec : _T.textHint,
                      fontSize: 12.5,
                      fontWeight: hasSaved ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: hasSaved ? iconBg : _T.surfaceElev,
                borderRadius: BorderRadius.circular(_T.r8),
                border: Border.all(
                    color: hasSaved ? iconColor.withAlpha(50) : _T.border),
              ),
              child: Text(
                hasSaved ? 'Edit' : 'Add',
                style: TextStyle(
                    color: hasSaved ? iconColor : _T.textHint,
                    fontSize: 12,
                    fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  PAYLOAD  passed from sheet → screen
// ══════════════════════════════════════════════════════════════════════════════

class _AddressPayload {
  final String serverLabel; // 'HOME' | 'WORK' | 'OTHER'
  final String name; // display name
  final String address; // full address string
  final double? lat;
  final double? lng;
  const _AddressPayload({
    required this.serverLabel,
    required this.name,
    required this.address,
    this.lat,
    this.lng,
  });
}

// ══════════════════════════════════════════════════════════════════════════════
//  EDIT SHEET
// ══════════════════════════════════════════════════════════════════════════════

class _AddressEditSheet extends StatefulWidget {
  final String serverLabel;
  final String displayLabel;
  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final SavedAddress? existing;
  final bool allowCustomLabel;
  final ValueChanged<_AddressPayload> onSave;
  final VoidCallback? onDelete;

  const _AddressEditSheet({
    required this.serverLabel,
    required this.displayLabel,
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.existing,
    required this.allowCustomLabel,
    required this.onSave,
    this.onDelete,
  });

  @override
  State<_AddressEditSheet> createState() => _AddressEditSheetState();
}

class _AddressEditSheetState extends State<_AddressEditSheet> {
  late final TextEditingController _labelCtrl;
  late final TextEditingController _searchCtrl;
  final FocusNode _searchFocus = FocusNode();
  final FocusNode _labelFocus = FocusNode();

  List<_PlaceResult> _predictions = [];
  bool _searching = false;
  bool _saving = false;
  String? _sessionToken;
  _PlaceResult? _selectedResult;
  //_PlaceLatLng? _resolvedLatLng;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(
        text: widget.existing?.label ?? widget.displayLabel);
    _searchCtrl = TextEditingController(text: widget.existing?.address ?? '');
    _searchFocus.addListener(_onFocusChanged);
    _labelFocus.addListener(() => setState(() {}));
    _searchCtrl.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _labelCtrl.dispose();
    _searchCtrl.dispose();
    _searchFocus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _labelFocus.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (_searchFocus.hasFocus) {
      final t = _searchCtrl.text.trim();
      if (t.length >= 3) _runSearch(t);
    }
  }

  void _onTextChanged() {
    setState(() {
      _selectedResult = null;
      //_resolvedLatLng = null;
    });
    _debounce?.cancel();
    final t = _searchCtrl.text.trim();
    if (t.length < 3) {
      if (_predictions.isNotEmpty) {
        setState(() {
          _predictions = [];
          _searching = false;
        });
      }
      return;
    }
    setState(() => _searching = true);
    _sessionToken ??= '${DateTime.now().millisecondsSinceEpoch}';
    _debounce = Timer(const Duration(milliseconds: 320), () => _runSearch(t));
  }

  Future<void> _runSearch(String query) async {
    if (!mounted) return;
    final results =
        await _PlacesService.autocomplete(query, sessionToken: _sessionToken);
    if (!mounted) return;
    setState(() {
      _predictions = results;
      _searching = false;
    });
  }

  void _onPredictionTap(_PlaceResult p) {
    HapticFeedback.selectionClick();
    _searchCtrl.text = p.fullText;
    _selectedResult = p;
    _searchFocus.unfocus();
    setState(() => _predictions = []);
  }

  Future<void> _save() async {
    final name =
        widget.allowCustomLabel ? _labelCtrl.text.trim() : widget.displayLabel;
    final address = _searchCtrl.text.trim();

    if (widget.allowCustomLabel && name.isEmpty) {
      _showSnack('Please enter a name for this place');
      return;
    }
    if (address.isEmpty) {
      _showSnack('Please enter an address');
      return;
    }

    setState(() => _saving = true);

    double? lat = widget.existing?.lat;
    double? lng = widget.existing?.lng;

    // Resolve coords from Places API if user picked a prediction
    if (_selectedResult != null && _selectedResult!.placeId.isNotEmpty) {
      final token = _sessionToken ?? '${DateTime.now().millisecondsSinceEpoch}';
      _sessionToken = null;
      final ll = await _PlacesService.getLatLng(_selectedResult!.placeId,
          sessionToken: token);
      if (ll != null) {
        lat = ll.lat;
        lng = ll.lng;
      }
    }

    if (!mounted) return;
    setState(() => _saving = false);

    widget.onSave(_AddressPayload(
      serverLabel: widget.serverLabel,
      name: name,
      address: address,
      lat: lat,
      lng: lng,
    ));
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(_T.r12)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    _T.configure(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasContent = _searchCtrl.text.trim().isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.slateDark900 : AppColors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
              color: AppColors.black.withAlpha(30),
              blurRadius: 40,
              offset: const Offset(0, -8)),
        ],
      ),
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Handle ──
            Center(
              child: Container(
                width: 48,
                height: 5,
                decoration: BoxDecoration(
                  color: isDark ? AppColors.slateDark700 : AppColors.grey,
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // ── Header row ──
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: widget.iconBg,
                    borderRadius: BorderRadius.circular(_T.r12),
                  ),
                  child: Icon(widget.icon, color: widget.iconColor, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: widget.allowCustomLabel
                      ? AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            color: _T.surface,
                            borderRadius: BorderRadius.circular(_T.r16),
                            border: Border.all(
                              color: _labelFocus.hasFocus
                                  ? widget.iconColor
                                  : _T.border,
                              width: _labelFocus.hasFocus ? 2.0 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(width: 14),
                              Expanded(
                                child: TextField(
                                  controller: _labelCtrl,
                                  focusNode: _labelFocus,
                                  style: TextStyle(
                                    color: _T.textPri,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: 'Place name…',
                                    hintStyle: TextStyle(
                                        color: _T.textHint,
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w400),
                                    isCollapsed: true,
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: true,
                                    fillColor: AppColors.transparent,
                                    contentPadding: const EdgeInsets.symmetric(
                                        vertical: 16),
                                  ),
                                  cursorColor: widget.iconColor,
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                          ),
                        )
                      : Text(
                          widget.displayLabel,
                          style: TextStyle(
                              color: _T.textPri,
                              fontSize: 17,
                              fontWeight: FontWeight.w700),
                        ),
                ),
                if (widget.onDelete != null) ...[
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      widget.onDelete!();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: _T.redSoft,
                        borderRadius: BorderRadius.circular(_T.r8),
                      ),
                      child: const Text('Remove',
                          style: TextStyle(
                              color: _T.red,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // ── Address label ──
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Address',
                  style: TextStyle(
                      color: _T.textSec,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3)),
            ),

            // ── Search field ──
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              decoration: BoxDecoration(
                color: _T.surface,
                borderRadius: BorderRadius.circular(_T.r16),
                border: Border.all(
                  color: _searchFocus.hasFocus ? widget.iconColor : _T.border,
                  width: _searchFocus.hasFocus ? 2.0 : 1.0,
                ),
                boxShadow: _searchFocus.hasFocus
                    ? [
                        BoxShadow(
                            color: widget.iconColor.withAlpha(30),
                            blurRadius: 12,
                            offset: const Offset(0, 3))
                      ]
                    : [],
              ),
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(Icons.search_rounded,
                      size: 20,
                      color: _searchFocus.hasFocus
                          ? widget.iconColor
                          : _T.textHint),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      maxLines: 1,
                      style: TextStyle(
                          color: _T.textPri,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w500),
                      decoration: InputDecoration(
                        hintText: 'Search for an address…',
                        hintStyle: TextStyle(
                            color: _T.textHint,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w400),
                        isCollapsed: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: true,
                        fillColor: AppColors.transparent,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 16),
                      ),
                      cursorColor: widget.iconColor,
                    ),
                  ),
                  if (_searching)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: widget.iconColor.withAlpha(180)),
                      ),
                    )
                  else if (_searchCtrl.text.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        _searchCtrl.clear();
                        _selectedResult = null;
                        setState(() => _predictions = []);
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                              color: _T.textHint.withAlpha(40),
                              shape: BoxShape.circle),
                          child: Icon(Icons.close_rounded,
                              size: 14, color: _T.textSec),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),

            // ── Predictions ──
            if (_predictions.isNotEmpty) ...[
              const SizedBox(height: 6),
              Container(
                constraints: BoxConstraints(
                    maxHeight: (MediaQuery.of(context).size.height * 0.28)
                        .clamp(160, 220)),
                decoration: BoxDecoration(
                  color: _T.surface,
                  borderRadius: BorderRadius.circular(_T.r14),
                  border: Border.all(color: _T.border),
                  boxShadow: _T.shadowMd,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(_T.r14),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    itemCount: _predictions.length,
                    itemBuilder: (_, i) {
                      final p = _predictions[i];
                      final isLast = i == _predictions.length - 1;
                      return Column(
                        children: [
                          InkWell(
                            onTap: () => _onPredictionTap(p),
                            splashColor: widget.iconColor.withAlpha(14),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 12),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                        color: widget.iconBg,
                                        borderRadius:
                                            BorderRadius.circular(_T.r8)),
                                    child: Icon(Icons.location_on_rounded,
                                        color: widget.iconColor, size: 17),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(p.mainText,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                color: _T.textPri,
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600)),
                                        if (p.secondaryText.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(p.secondaryText,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                  color: _T.textSec,
                                                  fontSize: 12)),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (!isLast)
                            Container(
                                height: 1,
                                margin: const EdgeInsets.only(left: 62),
                                color: _T.divider),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),

            // ── Save button ──
            SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: (_saving || !hasContent) ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: widget.iconColor,
                  foregroundColor: AppColors.white,
                  disabledBackgroundColor: widget.iconColor.withAlpha(80),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_T.r14)),
                  elevation: 0,
                ),
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.white))
                    : Text(
                        widget.existing != null
                            ? 'Update Address'
                            : 'Save Address',
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ══════════════════════════════════════════════════════════════════════════════
//  SUB-WIDGETS  (unchanged visually)
// ══════════════════════════════════════════════════════════════════════════════

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});
  @override
  Widget build(BuildContext context) => Text(text,
      style: TextStyle(
          color: _T.textHint,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2));
}

class _HeaderIconBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _HeaderIconBtn({required this.icon, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: AppColors.white.withAlpha(28),
            borderRadius: BorderRadius.circular(_T.r12),
            border: Border.all(color: AppColors.white.withAlpha(50)),
          ),
          child: Icon(icon, color: AppColors.white, size: 18),
        ),
      );
}

class _CustomAddressTile extends StatelessWidget {
  final SavedAddress address;
  final bool isFirst, isLast;
  final VoidCallback onTap;
  const _CustomAddressTile({
    required this.address,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.transparent,
      borderRadius: BorderRadius.vertical(
        top: isFirst ? const Radius.circular(_T.r16) : Radius.zero,
        bottom: isLast ? const Radius.circular(_T.r16) : Radius.zero,
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.vertical(
          top: isFirst ? const Radius.circular(_T.r16) : Radius.zero,
          bottom: isLast ? const Radius.circular(_T.r16) : Radius.zero,
        ),
        splashColor: _T.purple.withAlpha(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                    color: _T.purpleSoft,
                    borderRadius: BorderRadius.circular(_T.r12)),
                child: const Icon(Icons.bookmark_rounded,
                    color: _T.purple, size: 18),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(address.label,
                        style: TextStyle(
                            color: _T.textPri,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Text(address.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _T.textSec, fontSize: 12.5)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.edit_outlined, size: 15, color: _T.textHint),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyCustom extends StatelessWidget {
  final VoidCallback onTap;
  const _EmptyCustom({required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 28),
          decoration: BoxDecoration(
            color: _T.surface,
            borderRadius: BorderRadius.circular(_T.r16),
            border: Border.all(
                color: _T.purple.withAlpha(40),
                width: 1.5,
                style: BorderStyle.solid),
          ),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration:
                    BoxDecoration(color: _T.purpleSoft, shape: BoxShape.circle),
                child: const Icon(Icons.add_location_alt_outlined,
                    color: _T.purple, size: 24),
              ),
              const SizedBox(height: 12),
              Text('Add a custom place',
                  style: TextStyle(
                      color: _T.textPri,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Airport, gym, restaurants and more',
                  style: TextStyle(color: _T.textSec, fontSize: 12.5)),
            ],
          ),
        ),
      );
}

class _UsageTip extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _T.blueSoft,
          borderRadius: BorderRadius.circular(_T.r12),
          border: Border.all(color: _T.blue.withAlpha(40)),
        ),
        child: Row(
          children: [
            Icon(Icons.lightbulb_outline_rounded, size: 16, color: _T.blue),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Tap Home or Work on the search screen to instantly fill your saved address.',
                style: TextStyle(
                    color: _T.blue,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    height: 1.4),
              ),
            ),
          ],
        ),
      );
}
