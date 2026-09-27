import 'package:intl/intl.dart';

final NumberFormat _inrWhole =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 0);
final NumberFormat _inrPaise =
    NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);

/// `₹1,223` for whole rupees, `₹1,223.50` when the amount carries paise.
///
/// Indian digit grouping, so a four-figure fare reads `₹1,430` rather than the
/// `₹1,430` an en_US locale would still get right and a five-figure one would
/// not (`₹1,00,000`, not `₹100,000`).
String money(num value) {
  final v = value.toDouble();
  return v == v.roundToDouble() ? _inrWhole.format(v) : _inrPaise.format(v);
}

/// The same amount with an explicit sign, for a fare line that subtracts.
String signedMoney(num value) =>
    value < 0 ? '−${money(value.abs())}' : money(value);
