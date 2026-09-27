// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_colors.dart';
import '../core/input_rules.dart';
import '../core/launch_flow.dart';
import '../core/screen_theme.dart';
import '../models/profile_model.dart';
import '../services/api_service.dart';
import '../services/profile_service.dart';
import '../services/storage_service.dart';
import '../widgets/ride_preference_tile.dart';

/// Shown right after OTP verification when the backend reports the profile as
/// unfinished (`isProfileComplete == false`), and again on launch until it is
/// finished — see [LaunchFlow]. Collects the minimum profile info and completes
/// the account via the same update-profile endpoint used by the Edit Profile
/// sheet, then hands off to Home exactly like the existing-user path does.
class CreateAccountScreen extends StatefulWidget {
  final String? phone;

  const CreateAccountScreen({super.key, this.phone});

  @override
  State<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends State<CreateAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _firstNameCtrl = TextEditingController();
  final _lastNameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emergencyNameCtrl = TextEditingController();
  final _emergencyPhoneCtrl = TextEditingController();

  bool _initialized = false;
  bool _saving = false;
  bool _agreedToTerms = false;
  String _phone = '';
  Gender? _gender;
  String? _emergencyRelation;

  /// "Women drivers only". Offered once Female is picked, and cleared if the
  /// rider picks another gender, so it can never be sent for anyone else.
  bool _femaleOnly = false;

  bool get _isFemale => _gender?.value == Gender.female.value;

  /// The emergency contact block is optional as a whole: left untouched it is
  /// skipped, but the moment any part of it is filled in the name and number
  /// have to be complete, or there is nothing worth calling.
  bool get _emergencyStarted =>
      _emergencyNameCtrl.text.trim().isNotEmpty ||
      _emergencyPhoneCtrl.text.trim().isNotEmpty ||
      _emergencyRelation != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;

    _phone = widget.phone ?? '';
    if (_phone.isEmpty) {
      final args = ModalRoute.of(context)?.settings.arguments as Map?;
      _phone = args?['phone']?.toString() ?? '';
    }
    _phoneCtrl.text = _phone.isNotEmpty ? '+91 $_phone' : '';

    // Resumed from the splash after a restart, so there are no route
    // arguments — the number the login screen stored is the one to show.
    if (_phone.isEmpty) _loadStoredPhone();
  }

  Future<void> _loadStoredPhone() async {
    final phone = await StorageService.getPhone() ?? '';
    if (!mounted || phone.isEmpty) return;
    setState(() {
      _phone = phone;
      _phoneCtrl.text = '+91 $phone';
    });
  }

  @override
  void dispose() {
    _firstNameCtrl.dispose();
    _lastNameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _emergencyNameCtrl.dispose();
    _emergencyPhoneCtrl.dispose();
    super.dispose();
  }

  void _showMsg(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();

    // Every text field reports its own problem inline; what is left are the
    // two choices that have no field to hang an error on.
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final firstName = _firstNameCtrl.text.trim();
    final lastName = _lastNameCtrl.text.trim();
    final email = _emailCtrl.text.trim();

    if (_gender == null) {
      _showMsg('Select your gender');
      return;
    }
    if (!_agreedToTerms) {
      _showMsg('Please agree to the Terms & Conditions');
      return;
    }

    final token = await StorageService.getToken();
    if (!mounted) return;

    if (token == null || token.isEmpty) {
      _showMsg('Session expired. Please log in again.');
      Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
      return;
    }

    setState(() => _saving = true);

    // The button is gated on _saving alone (`onPressed: _saving ? null :
    // _submit`), so it must stay set once we have navigated — clearing it
    // during the replacement transition would re-enable the button for the
    // length of the animation and let a second tap through. `finally` runs on
    // a `return` too, hence an explicit flag rather than an early exit.
    var navigated = false;

    try {
      final res = await ApiService.updateProfile(
        token: token,
        name: '$firstName $lastName'.trim(),
        email: email,
        gender: _gender!.value,
        // Sent only when chosen: a new account's default is no preference.
        ridePreference:
            _isFemale && _femaleOnly ? RidePreference.femaleOnly : null,
      );

      if (!mounted) return;

      // An empty response means the session expired: the logout is already
      // running and will take the rider to login. Nothing to say over it — the
      // button is restored below so the screen is not left inert if the logout
      // somehow leaves them here.
      if (res.isEmpty) return;

      if (res['success'] == true) {
        // The account exists now — later launches go straight to Home.
        await StorageService.saveProfileComplete(true);
        await _saveEmergencyContact(token);
        if (!mounted) return;
        navigated = true;
        Navigator.pushReplacementNamed(context, '/home');
        return;
      }

      _showMsg(res['message']?.toString() ?? 'Could not save your profile');
    } catch (e) {
      // updateProfile goes through _multipart, so a timeout or a dropped
      // connection lands here. Unhandled, that left Create Account disabled
      // for good and the rider with no way to finish signing up.
      debugPrint('Create account failed: $e');
      if (!mounted) return;
      _showMsg("Couldn't create your account. Please try again.");
    } finally {
      if (mounted && !navigated) setState(() => _saving = false);
    }
  }

  /// Writes the optional emergency contact through the same partial update the
  /// Emergency Contact screen uses. It rides on the back of a successful
  /// account creation, so a failure here is reported but never blocks the
  /// rider from reaching Home — the contact can be added later from Profile.
  Future<void> _saveEmergencyContact(String token) async {
    final name = _emergencyNameCtrl.text.trim();
    final phone = _emergencyPhoneCtrl.text.trim();
    if (name.isEmpty || phone.isEmpty) return;

    final profile = await ProfileService.updateEmergencyContact(
      token,
      EmergencyContact(
        name: name,
        phone: phone,
        relation: _emergencyRelation ?? '',
      ),
    );

    if (profile == null) {
      _showMsg(
        "Account created, but the emergency contact didn't save. "
        'You can add it from Profile.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenSurface,
      resizeToAvoidBottomInset: true,
      // A plain title bar, the same one every other screen in the app wears.
      // There is nothing to pop back to — this route replaces the OTP screen —
      // so the bar carries no leading button.
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: AppColors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        title: const Text(
          'Create Your Account',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
            color: AppColors.white,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          24,
          20,
          24,
          MediaQuery.of(context).padding.bottom + 24,
        ),
        child: Form(
          key: _formKey,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Fill in your details to register',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: context.textMuted,
                ),
              ),
              const SizedBox(height: 20),
              _label(context, 'First Name'),
              _textField(
                context,
                controller: _firstNameCtrl,
                hint: 'Enter your First Name',
                icon: Icons.person_outline_rounded,
                textCapitalization: TextCapitalization.words,
                inputFormatters: AppInputFormatters.name(),
                validator: (v) => AppValidators.name(v, label: 'first name'),
              ),
              const SizedBox(height: 16),
              _label(context, 'Last Name'),
              _textField(
                context,
                controller: _lastNameCtrl,
                hint: 'Enter your Last Name',
                icon: Icons.person_outline_rounded,
                textCapitalization: TextCapitalization.words,
                inputFormatters: AppInputFormatters.name(),
                validator: (v) => AppValidators.name(v, label: 'last name'),
              ),
              const SizedBox(height: 16),
              _label(context, 'Email ID'),
              _textField(
                context,
                controller: _emailCtrl,
                hint: 'Enter your Email ID',
                icon: Icons.mail_outline_rounded,
                keyboardType: TextInputType.emailAddress,
                inputFormatters: AppInputFormatters.email(),
                validator: AppValidators.email,
              ),
              const SizedBox(height: 16),
              _label(context, 'Gender'),
              _genderSelector(context),
              // Slides in under the gender row once Female is picked.
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _isFemale
                    ? Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _label(context, 'Ride Preference'),
                            FemaleOnlyPreferenceTile(
                              value: _femaleOnly,
                              onChanged: _saving
                                  ? null
                                  : (v) => setState(() => _femaleOnly = v),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'You can change this anytime from Profile.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.textMuted,
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const SizedBox(height: 16),
              _label(context, 'Phone Number'),
              _textField(
                context,
                controller: _phoneCtrl,
                hint: 'Enter your mobile number',
                icon: Icons.call_outlined,
                readOnly: true,
              ),
              const SizedBox(height: 24),
              _emergencySection(context),
              const SizedBox(height: 22),
              _termsRow(context),
              const SizedBox(height: 26),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _saving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandPrimary,
                    foregroundColor: AppColors.white,
                    disabledBackgroundColor:
                        AppColors.brandPrimary.withValues(alpha: 0.6),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _saving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppColors.white,
                          ),
                        )
                      : const Text(
                          'Create Account',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: context.textPrimary,
          ),
        ),
      );

  Widget _textField(
    BuildContext context, {
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
    bool readOnly = false,
    String? prefixText,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      readOnly: readOnly,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      inputFormatters: inputFormatters,
      validator: validator,
      style: TextStyle(
        color: readOnly ? context.textMuted : context.textPrimary,
        fontSize: 14.5,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: context.textMuted, fontSize: 14.5),
        // InputDecoration's own `prefixText` only paints once the field has
        // focus, so a country code would vanish the moment the rider looked
        // away. Carrying it in the prefix icon keeps it on screen always.
        prefixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 14),
            Icon(icon, size: 19, color: context.textMuted),
            if (prefixText != null) ...[
              const SizedBox(width: 8),
              Text(
                prefixText,
                style: TextStyle(
                  color: context.textMuted,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
            ] else
              const SizedBox(width: 15),
          ],
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        suffixIcon: readOnly
            ? Icon(Icons.lock_outline_rounded,
                size: 16, color: context.textMuted)
            : null,
        filled: true,
        fillColor:
            readOnly ? context.screenBackground : context.screenSurfaceAlt,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: context.screenBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: context.screenBorder),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: AppColors.brandPrimary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: AppColors.error, width: 1.5),
        ),
      ),
    );
  }

  /// Optional block: the rider can finish the account without it, but filling
  /// it here saves a trip to the Emergency Contact screen later. Mirrors that
  /// screen's fields so the same contact is collected the same way in both.
  Widget _emergencySection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'Emergency Contact',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: context.screenSurfaceAlt,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: context.screenBorder),
              ),
              child: Text(
                'Optional',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: context.textMuted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Who our safety team should call if you raise an SOS during a ride.',
          style: TextStyle(fontSize: 12, height: 1.4, color: context.textMuted),
        ),
        const SizedBox(height: 14),
        _label(context, 'Contact Name'),
        _textField(
          context,
          controller: _emergencyNameCtrl,
          hint: 'e.g. Suresh Kumar',
          icon: Icons.contact_emergency_outlined,
          textCapitalization: TextCapitalization.words,
          inputFormatters: AppInputFormatters.name(),
          validator: (v) => AppValidators.name(
            v,
            label: 'contact name',
            required: _emergencyStarted,
          ),
        ),
        const SizedBox(height: 16),
        _label(context, 'Contact Number'),
        _textField(
          context,
          controller: _emergencyPhoneCtrl,
          hint: '10-digit mobile number',
          icon: Icons.call_outlined,
          keyboardType: TextInputType.phone,
          prefixText: '+91',
          inputFormatters: AppInputFormatters.mobile(),
          validator: (v) => AppValidators.mobile(
            v,
            label: 'contact number',
            required: _emergencyStarted,
          ),
        ),
        const SizedBox(height: 16),
        _label(context, 'Relation'),
        _relationPicker(context),
      ],
    );
  }

  Widget _relationPicker(BuildContext context) {
    return DropdownButtonFormField<String>(
      initialValue: _emergencyRelation,
      isExpanded: true,
      style: TextStyle(color: context.textPrimary, fontSize: 14.5),
      dropdownColor: context.screenSurface,
      hint: Text(
        'Select relation',
        style: TextStyle(color: context.textMuted, fontSize: 14.5),
      ),
      icon: Icon(Icons.expand_more_rounded, color: context.textMuted),
      decoration: InputDecoration(
        prefixIcon: Icon(Icons.diversity_1_outlined,
            size: 19, color: context.textMuted),
        filled: true,
        fillColor: context.screenSurfaceAlt,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: context.screenBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: context.screenBorder),
        ),
        focusedBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
          borderSide: BorderSide(color: AppColors.brandPrimary, width: 1.5),
        ),
      ),
      items: EmergencyContact.relations
          .map((r) => DropdownMenuItem(value: r, child: Text(r)))
          .toList(),
      // Rebuilds so the name and number below know the block has been started.
      onChanged: (value) => setState(() => _emergencyRelation = value),
    );
  }

  Widget _genderSelector(BuildContext context) {
    return Row(
      children: [
        for (final gender in Gender.all) ...[
          Expanded(
            child: _GenderOption(
              gender: gender,
              selected: _gender?.value == gender.value,
              onTap: () => setState(() {
                _gender = gender;
                if (!_isFemale) _femaleOnly = false;
              }),
            ),
          ),
          if (gender != Gender.all.last) const SizedBox(width: 10),
        ],
      ],
    );
  }

  Widget _termsRow(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 22,
          height: 22,
          child: Checkbox(
            value: _agreedToTerms,
            activeColor: AppColors.brandPrimary,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(4),
            ),
            onChanged: (v) => setState(() => _agreedToTerms = v ?? false),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Wrap(
            children: [
              Text(
                'I agree to the ',
                style: TextStyle(fontSize: 13, color: context.textPrimary),
              ),
              GestureDetector(
                onTap: () => _showMsg('Terms & Conditions coming soon'),
                child: const Text(
                  'Terms & Conditions',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.brandAccentDark,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One gender choice. Shared with the Edit Profile sheet so both places pick a
/// gender the same way.
class _GenderOption extends StatelessWidget {
  final Gender gender;
  final bool selected;
  final VoidCallback onTap;

  const _GenderOption({
    required this.gender,
    required this.selected,
    required this.onTap,
  });

  static IconData iconFor(Gender gender) {
    if (gender.value == Gender.male.value) return Icons.male_rounded;
    if (gender.value == Gender.female.value) return Icons.female_rounded;
    return Icons.transgender_rounded;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: 50,
        decoration: BoxDecoration(
          color: selected
              ? context.soft(AppColors.brandPrimary)
              : context.screenSurfaceAlt,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.brandPrimary : context.screenBorder,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              iconFor(gender),
              size: 17,
              color: selected ? AppColors.brandPrimary : context.textMuted,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                gender.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color:
                      selected ? AppColors.brandPrimary : context.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
