import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../core/screen_theme.dart';

/// The "Women drivers only" choice, offered to female riders on Create
/// Account and in Edit Profile. One widget, so both places ask the same
/// question in the same words.
///
/// The whole card toggles, not just the switch, and it says plainly what the
/// choice costs — a longer wait — so turning it on is never a surprise.
class FemaleOnlyPreferenceTile extends StatelessWidget {
  final bool value;

  /// Null disables the tile (while a save is in flight).
  final ValueChanged<bool>? onChanged;

  const FemaleOnlyPreferenceTile({
    super.key,
    required this.value,
    required this.onChanged,
  });

  static const Color _accent = AppColors.purple;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;

    void toggle() {
      if (!enabled) return;
      HapticFeedback.selectionClick();
      onChanged!(!value);
    }

    return Semantics(
      toggled: value,
      enabled: enabled,
      label: 'Women drivers only',
      hint: 'Match only with female drivers',
      excludeSemantics: true,
      onTap: enabled ? toggle : null,
      child: Material(
        color: value
            ? context.soft(_accent, lightAlpha: .07, darkAlpha: .16)
            : context.screenSurfaceAlt,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: value ? _accent.withValues(alpha: .55) : context.screenBorder,
            width: value ? 1.5 : 1,
          ),
        ),
        child: InkWell(
          onTap: enabled ? toggle : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: value
                        ? _accent
                        : context.soft(_accent, lightAlpha: .12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.woman_rounded,
                    size: 22,
                    color: value ? AppColors.white : _accent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Women drivers only',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: context.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        value
                            ? "You'll only be matched with female drivers. "
                                'Finding one may take a little longer.'
                            : 'Turn on to ride only with female drivers.',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.35,
                          fontWeight: FontWeight.w500,
                          color: context.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: value,
                  onChanged: enabled ? (_) => toggle() : null,
                  activeTrackColor: _accent,
                  activeThumbColor: AppColors.white,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
