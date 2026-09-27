import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/app_colors.dart';
import '../core/language_notifier.dart';
import '../core/launch_flow.dart';
import '../core/screen_theme.dart';

/// First screen after the splash on a fresh install, and reachable again from
/// Profile. Picking a language stores it, which is also what stops this screen
/// showing on every later launch.
///
/// [isOnboarding] is true on the first-launch path: the screen then continues
/// into the app on Continue, and cannot be backed out of. Opened from Profile
/// it simply pops.
class LanguageSelectionScreen extends StatefulWidget {
  final bool isOnboarding;

  const LanguageSelectionScreen({super.key, this.isOnboarding = true});

  @override
  State<LanguageSelectionScreen> createState() =>
      _LanguageSelectionScreenState();
}

class _LanguageSelectionScreenState extends State<LanguageSelectionScreen> {
  late AppLanguage _selected;
  bool _initialized = false;
  bool _continuing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    _selected = context.read<LanguageNotifier>().language;
  }

  void _select(AppLanguage language) {
    if (language.code == _selected.code) return;
    HapticFeedback.selectionClick();
    setState(() => _selected = language);
  }

  Future<void> _continue() async {
    if (_continuing) return;
    setState(() => _continuing = true);
    HapticFeedback.mediumImpact();

    await context.read<LanguageNotifier>().setLanguage(_selected);
    if (!mounted) return;

    if (!widget.isOnboarding) {
      Navigator.pop(context);
      return;
    }

    // First launch — carry on into the app, taking the same decision the
    // splash would have made.
    final route = await LaunchFlow.initialRoute();
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, route, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: AppColors.transparent,
      statusBarIconBrightness: Brightness.light,
    ));

    return PopScope(
      // Onboarding has nowhere to go back to — the splash is gone.
      canPop: !widget.isOnboarding,
      child: Scaffold(
        backgroundColor: context.screenBackground,
        body: Column(
          children: [
            _buildHeader(context),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
                itemCount: AppLanguage.all.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (_, i) {
                  final language = AppLanguage.all[i];
                  return _LanguageTile(
                    language: language,
                    selected: language.code == _selected.code,
                    onTap: () => _select(language),
                  );
                },
              ),
            ),
            _buildFooter(context),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      width: double.infinity,
      color: AppColors.brandPrimary,
      padding: EdgeInsets.fromLTRB(
        20,
        MediaQuery.of(context).padding.top + 18,
        20,
        26,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.isOnboarding)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppColors.white.withAlpha(28),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.white.withAlpha(50)),
                  ),
                  child: const Icon(Icons.arrow_back_rounded,
                      color: AppColors.white, size: 20),
                ),
              ),
            ),
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.white.withAlpha(28),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.white.withAlpha(50)),
                ),
                child: const Icon(Icons.language_rounded,
                    color: AppColors.white, size: 22),
              ),
              const SizedBox(width: 14),
              const Expanded(
                child: Text(
                  'Choose your language',
                  style: TextStyle(
                    color: AppColors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // const Text(
          //   'भाषा चुनें · భాషను ఎంచుకోండి',
          //   style: TextStyle(
          //     color: AppColors.white70,
          //     fontSize: 13.5,
          //     fontWeight: FontWeight.w500,
          //     height: 1.4,
          //   ),
          // ),
          const SizedBox(height: 4),
          const Text(
            'You can change this later from your profile.',
            style: TextStyle(
              color: AppColors.white60,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: SizedBox(
          width: double.infinity,
          height: 54,
          child: ElevatedButton(
            onPressed: _continuing ? null : _continue,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.brandPrimary,
              foregroundColor: AppColors.white,
              disabledBackgroundColor:
                  AppColors.brandPrimary.withValues(alpha: 0.6),
              disabledForegroundColor: AppColors.white70,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: _continuing
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: AppColors.white,
                    ),
                  )
                : Text(
                    widget.isOnboarding ? 'Continue' : 'Save',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

class _LanguageTile extends StatelessWidget {
  final AppLanguage language;
  final bool selected;
  final VoidCallback onTap;

  const _LanguageTile({
    required this.language,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          color: selected
              ? context.soft(AppColors.brandPrimary)
              : context.screenSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.brandPrimary : context.screenBorder,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    language.nativeName,
                    style: TextStyle(
                      color: context.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  // English's own name is its English name — no point saying
                  // it twice.
                  if (language.englishName != language.nativeName) ...[
                    const SizedBox(height: 2),
                    Text(
                      language.englishName,
                      style: TextStyle(
                        color: context.textMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? AppColors.brandPrimary : context.textMuted,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
