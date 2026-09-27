import 'package:flutter/services.dart';

/// Keystroke-level rules, so a field never holds a character that could not be
/// part of a valid answer — the wrong letter or symbol is refused as it is
/// typed rather than flagged after the fact.
class AppInputFormatters {
  const AppInputFormatters._();

  /// A person's name: letters, single spaces between words, and the few marks
  /// real names carry (' - .). Digits and every other symbol are dropped.
  static List<TextInputFormatter> name({int maxLength = 40}) => [
        FilteringTextInputFormatter.allow(RegExp(r"[A-Za-z .'-]")),
        const _SingleSpaceFormatter(),
        LengthLimitingTextInputFormatter(maxLength),
      ];

  /// An email address: no spaces, and nothing outside the characters a local
  /// part or a domain may contain.
  static List<TextInputFormatter> email({int maxLength = 64}) => [
        FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9@._%+-]')),
        LengthLimitingTextInputFormatter(maxLength),
      ];

  /// A 10-digit Indian mobile: digits only, first digit 6-9, capped at 10 — a
  /// number that could never be dialled cannot be entered at all.
  static List<TextInputFormatter> mobile() => [
        FilteringTextInputFormatter.digitsOnly,
        const _IndianMobileFormatter(),
        LengthLimitingTextInputFormatter(10),
      ];
}

/// Submit-time rules, paired with the matching [AppInputFormatters] entry on
/// the same field: the formatter keeps junk out, this catches what is merely
/// incomplete. Every message names the field, so one validator serves screens
/// that label the same value differently.
class AppValidators {
  const AppValidators._();

  static final _namePattern = RegExp(r"^[A-Za-z][A-Za-z .'-]*$");
  static final _emailPattern =
      RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$');
  static final _mobilePattern = RegExp(r'^[6-9][0-9]{9}$');

  /// [required] false lets the field stay empty — how an optional block is
  /// skipped without the fields inside it complaining.
  static String? name(
    String? value, {
    String label = 'name',
    bool required = true,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? '${_cap(label)} is required' : null;
    if (text.length < 2) return '${_cap(label)} must be at least 2 letters';
    if (!_namePattern.hasMatch(text)) return 'Enter a valid $label';
    return null;
  }

  static String? email(
    String? value, {
    String label = 'email address',
    bool required = true,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? '${_cap(label)} is required' : null;
    if (!_emailPattern.hasMatch(text)) return 'Enter a valid $label';
    return null;
  }

  static String? mobile(
    String? value, {
    String label = 'mobile number',
    bool required = true,
  }) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return required ? '${_cap(label)} is required' : null;
    if (text.length != 10) return '${_cap(label)} must be 10 digits';
    if (!_mobilePattern.hasMatch(text)) return 'Enter a valid $label';
    return null;
  }

  static String _cap(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
}

/// Drops a leading space and collapses runs of spaces, keeping the caret where
/// the rider expects it. Without it "  Ravi   Kumar" survives the name filter.
class _SingleSpaceFormatter extends TextInputFormatter {
  const _SingleSpaceFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (!text.startsWith(' ') && !text.contains('  ')) return newValue;

    final buffer = StringBuffer();
    // -1 means "no selection reported" (some IMEs on a paste); treating it as
    // end-of-text keeps the caret from jumping to the front.
    final selection = newValue.selection.baseOffset;
    final cursor = selection < 0 ? text.length : selection;
    var droppedBeforeCursor = 0;
    String? previous;

    for (var i = 0; i < text.length; i++) {
      final char = text[i];
      if (char == ' ' && (previous == null || previous == ' ')) {
        if (i < cursor) droppedBeforeCursor++;
        continue;
      }
      buffer.write(char);
      previous = char;
    }

    final cleaned = buffer.toString();
    return TextEditingValue(
      text: cleaned,
      selection: TextSelection.collapsed(
        offset: (cursor - droppedBeforeCursor).clamp(0, cleaned.length),
      ),
    );
  }
}

/// Refuses a first digit outside 6-9. Runs after [FilteringTextInputFormatter.
/// digitsOnly], so the text it sees is digits only.
class _IndianMobileFormatter extends TextInputFormatter {
  const _IndianMobileFormatter();

  static final _validStart = RegExp(r'^[6-9]');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    return _validStart.hasMatch(newValue.text) ? newValue : oldValue;
  }
}
