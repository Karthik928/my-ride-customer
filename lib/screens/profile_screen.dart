// ignore_for_file: use_build_context_synchronously
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:myride/screens/legal_document_screen.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:myride/screens/saved_address_screen.dart';
import '../core/app_colors.dart';
import '../core/auth_service.dart';
import '../core/env.dart';
import '../core/screen_theme.dart';
import '../core/language_notifier.dart';
//import '../core/theme_notifier.dart';
import '../models/profile_model.dart';
import '../services/api_service.dart';
import '../services/storage_service.dart';
import '../widgets/ride_preference_tile.dart';
import 'emergency_contact_screen.dart';
import 'help_support_screen.dart';
//import 'language_selection_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final nameController = TextEditingController();
  final emailController = TextEditingController();
  final ImagePicker _imagePicker = ImagePicker();

  bool loading = true;
  bool saving = false;
  String phone = "";
  String profileImage = "";
  String? selectedImagePath;

  /// Raw backend value (MALE / FEMALE / OTHER). Empty on accounts that were
  /// created before the field existed.
  String gender = "";

  /// Raw backend value (FEMALE_ONLY / ANY), as last read back from the
  /// server. Empty on accounts that never set one.
  String ridePreference = "";

  bool get _femaleOnly =>
      RidePreference.offeredTo(gender) &&
      RidePreference.isFemaleOnly(ridePreference);

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => loading = false);
      _showMsg("Please login again");
      Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
      return;
    }

    try {
      final res = await ApiService.getProfile(token);
      if (!mounted) return;

      // An empty response means the session expired: the handler has already
      // started a logout, so leave the screen quiet rather than stacking an
      // error behind the dialog.
      if (res.isEmpty) {
        setState(() => loading = false);
        return;
      }

      if (res["success"] == true && res["data"] is Map) {
        final data = Map<String, dynamic>.from(res["data"]);
        nameController.text = data["name"]?.toString() ?? "";
        emailController.text = data["email"]?.toString() ?? "";
        setState(() {
          phone = data["phone"]?.toString() ?? "";
          profileImage = data["profileImage"]?.toString() ?? "";
          gender = data["gender"]?.toString() ?? "";
          ridePreference = data["ridePreference"]?.toString() ?? "";
          loading = false;
        });
      } else {
        setState(() => loading = false);
        _showMsg(res["message"]?.toString() ?? "Unable to fetch profile");
      }
    } catch (e) {
      // getProfile throws on timeout, a dead connection or an unreadable body.
      // Unhandled, that left this screen on its spinner for good.
      debugPrint('Profile load failed: $e');
      if (!mounted) return;
      setState(() => loading = false);
      _showMsg("Couldn't load your profile. Pull down to retry.");
    }
  }

  /// [ridePreferenceChange] is sent only when the rider changed it — see
  /// [RidePreference.change]. Null leaves the saved preference as it is.
  Future<void> _saveProfile({String? ridePreferenceChange}) async {
    final name = nameController.text.trim();
    final email = emailController.text.trim();

    if (name.isEmpty) {
      _showMsg("Enter full name");
      return;
    }
    if (email.isEmpty || !email.contains("@")) {
      _showMsg("Enter a valid email address");
      return;
    }

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      _showMsg("Please login again");
      if (!mounted) return;
      Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
      return;
    }

    setState(() => saving = true);

    try {
      final res = await ApiService.updateProfile(
        token: token,
        name: name,
        email: email,
        // Left out entirely when unset, so saving an older profile that never
        // had a gender does not push an empty value over it.
        gender: gender.isEmpty ? null : gender,
        ridePreference: ridePreferenceChange,
        imagePath: selectedImagePath,
      );

      if (!mounted) return;

      // An empty response means the session expired — the logout is already
      // under way, so say nothing over the top of it.
      if (res.isEmpty) return;

      if (res["success"] == true) {
        final data = res["data"];
        if (data is Map) {
          setState(() {
            profileImage = data["profileImage"]?.toString() ?? profileImage;
            selectedImagePath = null;
            phone = data["phone"]?.toString() ?? phone;
            gender = data["gender"]?.toString() ?? gender;
            // The server's word on what is now saved. A reply without the
            // field falls back to what was sent, so the screen never shows
            // the old choice after a successful change.
            ridePreference = data.containsKey("ridePreference")
                ? data["ridePreference"]?.toString() ?? ""
                : ridePreferenceChange ?? ridePreference;
          });
        }
        _showMsg(res["message"]?.toString() ?? "Profile updated successfully");
      } else {
        _showMsg(res["message"]?.toString() ?? "Profile update failed");
      }
    } catch (e) {
      // The photo upload goes through _multipart, so a slow or dropped
      // connection lands here. Unhandled, that left Save disabled for good.
      debugPrint('Profile save failed: $e');
      if (!mounted) return;
      _showMsg("Couldn't save your profile. Please try again.");
    } finally {
      // Always clears, including on the session-expired return above, so the
      // button is never left spinning.
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _logout() async {
    final shouldLogout = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: ctx.screenSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        elevation: ctx.isDarkMode ? 0 : 8,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: AppColors.errorSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.logout_rounded,
                  color: AppColors.error,
                  size: 32,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Logout',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: ctx.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Are you sure you want to logout from your account?',
                textAlign: TextAlign.center,
                style:
                    TextStyle(fontSize: 15, height: 1.4, color: ctx.textMuted),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: ctx.textMuted,
                          side: BorderSide(color: ctx.screenBorder, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Cancel',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.error,
                          foregroundColor: AppColors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Logout',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (shouldLogout == true) {
      // Goes through AuthService rather than clearing storage directly: that is
      // what also deletes the FCM token, so the next rider to sign in on this
      // device does not inherit this one's push subscription. AuthService then
      // clears storage and returns to the login screen itself, so there is no
      // navigation to do here.
      //
      // The default reason (manual) is correct — sessionExpired is the one that
      // puts the "session expired" dialog up first.
      await AuthService.logout();
    }
  }

  void _showMsg(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  String? get _imageUrl {
    if (profileImage.isEmpty) return null;
    if (profileImage.startsWith("http")) return profileImage;
    return "${Env.baseUrl}/${profileImage.replaceFirst(RegExp(r'^/+'), '')}";
  }

  ImageProvider? get _avatarImage {
    if (selectedImagePath != null) return FileImage(File(selectedImagePath!));
    if (_imageUrl != null) return NetworkImage(_imageUrl!);
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.screenBackground,
      appBar: AppBar(
        backgroundColor: AppColors.brandPrimary,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        elevation: 0,
        centerTitle: true,
        automaticallyImplyLeading: false,
        title: const Text(
          "Profile",
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: AppColors.white,
          ),
        ),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadProfile,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  24,
                  16,
                  32 +
                      MediaQuery.of(context).padding.bottom +
                      70, // 70 ≈ nav bar height, adjust to match
                ),
                children: [
                  _buildHero(context),
                  const SizedBox(height: 28),
                  _accountCard(context),
                ],
              ),
            ),
    );
  }

  // -- Hero ------------------------------------------------------------------

  Widget _buildHero(BuildContext context) {
    return Column(
      children: [
        _avatar(context),
        const SizedBox(height: 14),
        Text(
          nameController.text.trim().isEmpty
              ? "Complete your profile"
              : nameController.text.trim(),
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w700,
            color: context.textPrimary,
          ),
        ),
        if (phone.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            "+91 $phone",
            style: TextStyle(fontSize: 14, color: context.textMuted),
          ),
        ],
        if (emailController.text.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            emailController.text,
            style: TextStyle(fontSize: 14, color: context.textMuted),
          ),
        ],
        if (gender.isNotEmpty || _femaleOnly) ...[
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (gender.isNotEmpty)
                _heroChip(
                  context,
                  label: Gender.labelFor(gender),
                  color: AppColors.brandPrimary,
                ),
              if (_femaleOnly)
                _heroChip(
                  context,
                  label: "Women drivers only",
                  color: AppColors.purple,
                  icon: Icons.woman_rounded,
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _heroChip(
    BuildContext context, {
    required String label,
    required Color color,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: context.soft(color),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(BuildContext context) {
    final img = _avatarImage;
    return Stack(
      alignment: Alignment.bottomRight,
      children: [
        CircleAvatar(
          radius: 44,
          backgroundColor: context.soft(AppColors.brandPrimary),
          backgroundImage: img,
          child: img == null
              ? const Icon(Icons.person_rounded,
                  color: AppColors.brandPrimary, size: 46)
              : null,
        ),
        GestureDetector(
          onTap: _openProfileEditSheet,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: AppColors.brandPrimary,
              shape: BoxShape.circle,
              border: Border.all(color: AppColors.white, width: 2),
            ),
            child: const Icon(Icons.edit_rounded,
                color: AppColors.white, size: 14),
          ),
        ),
      ],
    );
  }

  void _openProfileEditSheet() {
    final tempName = TextEditingController(text: nameController.text);
    final tempEmail = TextEditingController(text: emailController.text);
    Gender? tempGender = Gender.fromValue(gender);
    bool tempFemaleOnly = RidePreference.isFemaleOnly(ridePreference);
    bool sheetSaving = false;

    InputDecoration fieldDecor(BuildContext ctx, String hint,
            {bool locked = false}) =>
        InputDecoration(
          hintText: hint,
          filled: true,
          fillColor: locked ? ctx.screenBackground : ctx.screenSurfaceAlt,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: ctx.screenBorder),
          ),
          focusedBorder: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
            borderSide: BorderSide(color: AppColors.brandPrimary, width: 1.5),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          suffixIcon: locked
              ? Icon(Icons.lock_outline_rounded, size: 16, color: ctx.textMuted)
              : null,
        );

    Widget label(BuildContext ctx, String text) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: ctx.textMuted,
            ),
          ),
        );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      // Stops the sheet at the status bar, however tall its content gets.
      useSafeArea: true,
      backgroundColor: context.screenSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        // Scrolls rather than overflowing. The keyboard lifts the whole sheet
        // (viewInsets); the navigation bar is cleared by `padding`, which
        // Flutter already zeroes while the keyboard covers it, so the two
        // never add up.
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                20, 12, 20, 20 + MediaQuery.paddingOf(ctx).bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ctx.screenBorder,
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: ctx.soft(AppColors.brandPrimary),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.person_outline_rounded,
                          color: AppColors.brandPrimary, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      "Edit Profile",
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: ctx.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Center(
                  child: GestureDetector(
                    onTap: () async {
                      final image = await _imagePicker.pickImage(
                        source: ImageSource.gallery,
                        imageQuality: 85,
                      );
                      if (image == null) return;
                      setState(() => selectedImagePath = image.path);
                      setSheetState(() {});
                    },
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        CircleAvatar(
                          radius: 36,
                          backgroundColor: ctx.soft(AppColors.brandPrimary),
                          backgroundImage: _avatarImage,
                          child: _avatarImage == null
                              ? const Icon(Icons.person_rounded,
                                  color: AppColors.brandPrimary, size: 36)
                              : null,
                        ),
                        Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: AppColors.brandPrimary,
                            shape: BoxShape.circle,
                            border:
                                Border.all(color: ctx.screenSurface, width: 2),
                          ),
                          child: const Icon(Icons.camera_alt_rounded,
                              color: AppColors.white, size: 13),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    "Tap to change photo",
                    style: TextStyle(fontSize: 12, color: ctx.textMuted),
                  ),
                ),
                const SizedBox(height: 24),
                label(ctx, "Full Name"),
                TextField(
                  controller: tempName,
                  keyboardType: TextInputType.name,
                  textCapitalization: TextCapitalization.words,
                  style: TextStyle(color: ctx.textPrimary, fontSize: 15),
                  decoration: fieldDecor(ctx, "Enter your full name"),
                ),
                const SizedBox(height: 16),
                label(ctx, "Email Address"),
                TextField(
                  controller: tempEmail,
                  keyboardType: TextInputType.emailAddress,
                  style: TextStyle(color: ctx.textPrimary, fontSize: 15),
                  decoration: fieldDecor(ctx, "Enter your email"),
                ),
                const SizedBox(height: 16),
                label(ctx, "Gender"),
                Row(
                  children: [
                    for (final option in Gender.all) ...[
                      Expanded(
                        child: _GenderChip(
                          gender: option,
                          selected: tempGender?.value == option.value,
                          onTap: () => setSheetState(() => tempGender = option),
                        ),
                      ),
                      if (option != Gender.all.last) const SizedBox(width: 10),
                    ],
                  ],
                ),
                // Female riders only: slides in under the gender row, and out
                // again if another gender is picked.
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: tempGender?.value == Gender.female.value
                      ? Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(ctx, "Ride Preference"),
                              FemaleOnlyPreferenceTile(
                                value: tempFemaleOnly,
                                onChanged: sheetSaving
                                    ? null
                                    : (v) =>
                                        setSheetState(() => tempFemaleOnly = v),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                const SizedBox(height: 16),
                label(ctx, "Phone Number"),
                TextField(
                  readOnly: true,
                  controller: TextEditingController(
                      text: phone.isNotEmpty ? "+91 $phone" : "-"),
                  style: TextStyle(color: ctx.textMuted, fontSize: 15),
                  decoration: fieldDecor(ctx, "Phone number", locked: true),
                ),
                const SizedBox(height: 32),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: sheetSaving
                        ? null
                        : () async {
                            final name = tempName.text.trim();
                            final email = tempEmail.text.trim();
                            if (name.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text("Enter full name")),
                              );
                              return;
                            }
                            if (email.isEmpty || !email.contains("@")) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content:
                                        Text("Enter a valid email address")),
                              );
                              return;
                            }
                            if (tempGender == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text("Select your gender")),
                              );
                              return;
                            }
                            setSheetState(() => sheetSaving = true);
                            nameController.text = name;
                            emailController.text = email;
                            gender = tempGender!.value;
                            // Women-only needs a female profile: switching to
                            // another gender turns a saved preference off too.
                            final preference = RidePreference.change(
                              current: ridePreference,
                              wantFemaleOnly:
                                  RidePreference.offeredTo(gender) &&
                                      tempFemaleOnly,
                            );
                            await _saveProfile(
                                ridePreferenceChange: preference);
                            setSheetState(() => sheetSaving = false);
                            if (mounted) Navigator.pop(ctx);
                          },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.brandPrimary,
                      foregroundColor: AppColors.white,
                      disabledBackgroundColor:
                          AppColors.brandPrimary.withValues(alpha: 0.5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                      elevation: 0,
                    ),
                    child: sheetSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppColors.white),
                          )
                        : const Text(
                            "Save Changes",
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // -- Unified account card: only items your app already has ----------------

  Widget _accountCard(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.screenBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          _tile(
            context: context,
            icon: Icons.bookmark_rounded,
            title: "Saved Places",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SavedAddressesScreen()),
            ),
          ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.contact_phone_outlined,
            title: "Emergency Contacts",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const EmergencyContactScreen(),
              ),
            ),
          ),
          // _divider(context),
          // _tile(
          //   context: context,
          //   icon: Icons.star_outline_rounded,
          //   title: "My Ratings",
          //   onTap: () => Navigator.pushNamed(context, '/rating'),
          // ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.language_rounded,
            title: "Language",
            trailing: context.watch<LanguageNotifier>().language.nativeName,
            onTap: () => _pickLanguage(context),
          ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.help_outline_rounded,
            title: "Help & Support",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const HelpSupportScreen()),
            ),
          ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.privacy_tip_outlined,
            title: "Privacy policy",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    const LegalDocumentScreen(type: LegalDocumentType.privacy),
              ),
            ),
          ),
          _divider(context),
          _tile(
            context: context,
            icon: Icons.description_outlined,
            title: "Terms & conditions",
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    const LegalDocumentScreen(type: LegalDocumentType.terms),
              ),
            ),
          ),
          _divider(context),
          // Material(
          //   color: Colors.transparent,
          //   child: SwitchListTile(
          //     value: context.watch<ThemeNotifier>().isDark,
          //     onChanged: context.read<ThemeNotifier>().setDarkMode,
          //     activeThumbColor: AppColors.brandPrimary,
          //     secondary: const Icon(Icons.dark_mode_outlined,
          //         color: AppColors.brandPrimary, size: 21),
          //     title: Text(
          //       "Dark mode",
          //       style: TextStyle(
          //         fontSize: 15.5,
          //         fontWeight: FontWeight.w500,
          //         color: context.textPrimary,
          //       ),
          //     ),
          //     contentPadding: const EdgeInsets.symmetric(horizontal: 18),
          //   ),
          // ),
          // _divider(context),
          _tile(
            context: context,
            icon: Icons.logout_rounded,
            title: "Log out",
            onTap: _logout,
          ),
        ],
      ),
    );
  }

  // -- Helpers -------------------------------------------------------------

  Widget _tile({
    required BuildContext context,
    required IconData icon,
    required String title,
    required VoidCallback onTap,

    /// Current value, shown before the chevron — e.g. the chosen language.
    String? trailing,
  }) {
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
          child: Row(
            children: [
              Icon(icon, color: AppColors.brandPrimary, size: 21),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w500,
                    color: context.textPrimary,
                  ),
                ),
              ),
              if (trailing != null && trailing.isNotEmpty) ...[
                Text(
                  trailing,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: context.textMuted,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Icon(
                Icons.chevron_right_rounded,
                color: context.textMuted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _divider(BuildContext context) {
    return Divider(height: 1, indent: 54, color: context.screenBorder);
  }

  Future<void> _pickLanguage(BuildContext context) async {
    final notifier = context.read<LanguageNotifier>();
    final current = notifier.language;

    final selected = await showDialog<AppLanguage>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        backgroundColor: context.screenSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Choose your language',
          style: TextStyle(
            color: context.textPrimary,
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
        ),
        children: [
          for (final language in AppLanguage.all)
            RadioGroup<String>(
              groupValue: current.code,
              onChanged: (_) => Navigator.pop(dialogContext, language),
              child: RadioListTile<String>(
                value: language.code,
                activeColor: AppColors.brandPrimary,
                title: Text(
                  language.nativeName,
                  style: TextStyle(
                    color: context.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: language.nativeName == language.englishName
                    ? null
                    : Text(
                        language.englishName,
                        style: TextStyle(
                          color: context.textMuted,
                          fontSize: 12.5,
                        ),
                      ),
              ),
            ),
        ],
      ),
    );

    if (selected == null || selected.code == current.code) return;

    await notifier.setLanguage(selected);
  }
}

/// One gender choice in the Edit Profile sheet, matching the selector on the
/// create-account screen.
class _GenderChip extends StatelessWidget {
  final Gender gender;
  final bool selected;
  final VoidCallback onTap;

  const _GenderChip({
    required this.gender,
    required this.selected,
    required this.onTap,
  });

  IconData get _icon {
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
              _icon,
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
