import 'package:flutter/material.dart';

// ══════════════════════════════════════════════════════════════════════════════
//  VEHICLE ARTWORK
//
//  One place that answers "which illustration goes with this vehicle?", so the
//  fare estimate, parcel and intercity lists can't drift apart on it.
//
//  The backend names the vehicle (BIKE, AUTO PRIORITY, SEDAN, …); we ship a
//  fixed set of illustrations in assets/rides/ — bike, scooty, auto, mini,
//  suv, elite and parcel. A name we have no artwork for
//  falls back to the caller's own icon rather than rendering nothing — the
//  same happens if the asset itself fails to decode.
// ══════════════════════════════════════════════════════════════════════════════

/// "XL" as a whole word — matches `Cab XL` and a bare `XL`, but not a name
/// that merely happens to contain those letters.
final RegExp _xl = RegExp(r'\bxl\b');

/// Asset path for a vehicle, matched on its name, or null when we ship no
/// illustration for it.
String? vehicleImageAsset(String vehicleName) {
  final n = vehicleName.toLowerCase();

  if (n.contains('parcel') ||
      n.contains('courier') ||
      n.contains('delivery') ||
      n.contains('goods')) {
    return 'assets/rides/parcel.png';
  }
  if (n.contains('scoot')) {
    return 'assets/rides/scooty.png';
  }
  if (n.contains('bike') || n.contains('moto')) {
    return 'assets/rides/bike.png';
  }
  if (n.contains('auto') || n.contains('rickshaw') || n.contains('tuk')) {
    return 'assets/rides/auto.png';
  }
  if (n.contains('elite') ||
      n.contains('premier') ||
      n.contains('premium') ||
      n.contains('luxur')) {
    return 'assets/rides/elite.png';
  }
  if (n.contains('suv') ||
      n.contains('innova') ||
      n.contains('thar') ||
      n.contains('xuv') ||
      n.contains('ertiga') ||
      n.contains('van') ||
      n.contains('tavera') ||
      n.contains('traveller') ||
      _xl.hasMatch(n)) {
    return 'assets/rides/suv.png';
  }
  if (n.contains('mini') ||
      n.contains('sedan') ||
      n.contains('hatch') ||
      n.contains('cab') ||
      n.contains('car') ||
      n.contains('taxi')) {
    return 'assets/rides/mini.png';
  }
  return null;
}

/// Asset for a vehicle, matched on its name first and — for a name we have no
/// artwork for — on its [type] (`TWO_WHEELER`, `THREE_WHEELER`,
/// `FOUR_WHEELER`), with the larger car from [capacity] 6 up. Null only when
/// neither says anything we can draw.
String? vehicleImageAssetFor({
  required String name,
  String type = '',
  int capacity = 0,
}) {
  final byName = vehicleImageAsset(name);
  if (byName != null) return byName;

  switch (type.toUpperCase().replaceAll(RegExp(r'[^A-Z]'), '')) {
    case 'TWOWHEELER':
      return 'assets/rides/bike.png';
    case 'THREEWHEELER':
      return 'assets/rides/auto.png';
    case 'FOURWHEELER':
      return capacity >= 6 ? 'assets/rides/suv.png' : 'assets/rides/mini.png';
  }
  return null;
}

/// The vehicle thumbnail: the illustration when we ship one for this vehicle,
/// [fallbackIcon] otherwise.
///
/// Artwork is drawn untinted — [iconColor] only applies to the icon fallback,
/// so a selected-state colour never washes over the illustration. [size] is
/// the box the art is fitted into; [iconSize] defaults to a slightly smaller
/// glyph so the two read at about the same weight.
class VehicleArt extends StatelessWidget {
  final String vehicleName;
  final IconData fallbackIcon;
  final Color iconColor;
  final double size;
  final double? iconSize;

  /// Inset around the illustration inside [size]. The PNGs carry little
  /// padding of their own, so a few logical pixels keep them off the edge.
  final double padding;

  const VehicleArt({
    super.key,
    required this.vehicleName,
    required this.fallbackIcon,
    required this.iconColor,
    this.size = 40,
    this.iconSize,
    this.padding = 2,
  });

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      fallbackIcon,
      color: iconColor,
      size: iconSize ?? size * 0.62,
    );

    final asset = vehicleImageAsset(vehicleName);

    return SizedBox(
      width: size,
      height: size,
      child: asset == null
          ? Center(child: icon)
          : Padding(
              padding: EdgeInsets.all(padding),
              child: Image.asset(
                asset,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => Center(child: icon),
              ),
            ),
    );
  }
}
