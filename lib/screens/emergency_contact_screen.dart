// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_colors.dart';
import '../core/input_rules.dart';
import '../core/screen_theme.dart';
import '../models/emergency_contact_model.dart';
import '../services/profile_service.dart';
import '../services/storage_service.dart';

/// The rider's single emergency contact — who the safety team calls, and who
/// the SOS sheet offers to dial straight from a trip.
///
/// The contact lives on the customer profile, so this screen reads it from
/// GET /customers/me and writes it back with a partial update.
///
/// It has four states, and the difference between the last two matters: a
/// contact on file is *shown*, not dropped into an edit form; nothing on file
/// invites one; and a failed fetch says so rather than claiming there is none,
/// which would invite the rider to overwrite a contact that does exist.
///
/// Returns the contact as it stands on the server when the rider leaves, so the
/// caller (the SOS sheet) can refresh without a second round trip — and null
/// when the fetch never succeeded, since the server state is then unknown.
class EmergencyContactScreen extends StatefulWidget {
  const EmergencyContactScreen({super.key});

  @override
  State<EmergencyContactScreen> createState() => _EmergencyContactScreenState();
}

class _EmergencyContactScreenState extends State<EmergencyContactScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _phoneController = TextEditingController();

  String? _relation;

  bool _loading = true;
  bool _saving = false;

  /// True once a fetch has actually returned — what tells "no contact" apart
  /// from "we could not ask".
  bool _loaded = false;
  bool _loadFailed = false;

  /// Whether the form differs from what the server holds. Drives the Save
  /// button and the discard prompt.
  bool _dirty = false;

  /// What the server holds. Empty until the rider saves one.
  EmergencyContact _saved = const EmergencyContact();

  /// The form is only shown when the rider asks for it — adding a contact, or
  /// editing the one they have.
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _nameController.addListener(_syncDirty);
    _phoneController.addListener(_syncDirty);
    _loadContact();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  // -- Data ----------------------------------------------------------------

  Future<void> _loadContact({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => _loading = false);
      _showError("Please login again");
      Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
      return;
    }

    final profile = await ProfileService.getProfile(token);
    if (!mounted) return;

    if (profile == null) {
      setState(() {
        _loading = false;
        // Only a first fetch failing leaves nothing to show. A failed refresh
        // keeps whatever is already on screen.
        _loadFailed = !_loaded;
      });
      if (_loaded) _showError("Couldn't refresh your emergency contact");
      return;
    }

    setState(() {
      _saved = profile.emergencyContact;
      _loaded = true;
      _loading = false;
      _loadFailed = false;
      // A refresh must not stomp on edits already in flight.
      if (!_editing || !_dirty) {
        _applyToForm(_saved);
        _dirty = false;
      }
    });
  }

  void _applyToForm(EmergencyContact contact) {
    _nameController.text = contact.name;
    _phoneController.text = contact.phone;
    _relation = _relationFor(contact.relation);
  }

  /// The picker value for a stored relation — an unknown one lands on "Other",
  /// the same way it always has.
  String? _relationFor(String stored) =>
      EmergencyContact.relations.contains(stored)
          ? stored
          : (stored.isEmpty ? null : 'Other');

  bool get _hasChanges =>
      _nameController.text.trim() != _saved.name ||
      _phoneController.text.trim() != _saved.phone ||
      _relation != _relationFor(_saved.relation);

  void _syncDirty() {
    final next = _hasChanges;
    if (next != _dirty) setState(() => _dirty = next);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    FocusScope.of(context).unfocus();

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      _showError("Please login again");
      Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
      return;
    }

    setState(() => _saving = true);

    final profile = await ProfileService.updateEmergencyContact(
      token,
      EmergencyContact(
        name: _nameController.text.trim(),
        phone: _phoneController.text.trim(),
        relation: _relation ?? '',
      ),
    );

    if (!mounted) return;
    setState(() => _saving = false);

    if (profile == null) {
      _showError("Couldn't save your emergency contact. Please try again.");
      return;
    }

    // No confirmation snackbar: the form closing onto the saved contact is the
    // confirmation, and it stays on screen.
    _adopt(profile.emergencyContact);
  }

  /// Clears the contact by saving empty strings — the backend treats "" as
  /// "unset", so there is no separate delete endpoint to call.
  Future<void> _remove() async {
    final confirmed = await _confirm(
      title: 'Remove contact?',
      message: 'Our safety team will no longer have anyone to reach if you '
          'raise an SOS.',
      confirmLabel: 'Remove',
    );
    if (confirmed != true || !mounted) return;

    final token = await StorageService.getToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      _showError("Please login again");
      return;
    }

    setState(() => _saving = true);

    final profile = await ProfileService.updateEmergencyContact(
      token,
      const EmergencyContact(),
    );

    if (!mounted) return;
    setState(() => _saving = false);

    if (profile == null) {
      _showError("Couldn't remove your emergency contact. Please try again.");
      return;
    }

    _adopt(profile.emergencyContact);
  }

  /// Takes what the server just returned as the new truth and closes the form.
  void _adopt(EmergencyContact contact) {
    setState(() {
      _saved = contact;
      _applyToForm(_saved);
      _dirty = false;
      _editing = false;
    });
  }

  // -- Navigation ----------------------------------------------------------

  /// Back is intercepted so the screen can hand the caller the saved contact,
  /// and so edits in flight are not thrown away silently.
  Future<void> _handlePop(bool didPop, Object? result) async {
    if (didPop || !mounted) return;

    if (_editing && _dirty && !await _confirmDiscard()) return;
    if (!mounted) return;

    // Null when the fetch never succeeded: the caller should keep whatever it
    // already had rather than take an empty contact as the truth.
    Navigator.pop(context, _loaded ? _saved : null);
  }

  void _startEditing() {
    setState(() {
      _applyToForm(_saved);
      _dirty = false;
      _editing = true;
    });
  }

  Future<void> _cancelEditing() async {
    if (_dirty && !await _confirmDiscard()) return;
    if (!mounted) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _applyToForm(_saved);
      _dirty = false;
      _editing = false;
    });
  }

  Future<bool> _confirmDiscard() async {
    final discard = await _confirm(
      title: 'Discard changes?',
      message: "What you have typed hasn't been saved yet.",
      confirmLabel: 'Discard',
    );
    return discard == true;
  }

  Future<void> _call() async {
    final digits = _saved.phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return;

    final uri = Uri(scheme: 'tel', path: '+91$digits');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (mounted) {
      _showError('No dialer available on this device');
    }
  }

  // -- Feedback ------------------------------------------------------------

  /// Errors only. Anything that went right is visible on the screen itself.
  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.error,
      ),
    );
  }

  Future<bool?> _confirm({
    required String title,
    required String message,
    required String confirmLabel,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.screenSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: ctx.textPrimary,
          ),
        ),
        content: Text(
          message,
          style: TextStyle(fontSize: 14, height: 1.4, color: ctx.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: ctx.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              confirmLabel,
              style: const TextStyle(
                color: AppColors.error,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // -- UI ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handlePop,
      child: Scaffold(
        backgroundColor: context.screenBackground,
        appBar: AppBar(
          backgroundColor: AppColors.brandPrimary,
          elevation: 0,
          centerTitle: true,
          iconTheme: const IconThemeData(color: AppColors.white),
          systemOverlayStyle: SystemUiOverlayStyle.light,
          title: const Text(
            "Emergency Contact",
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              color: AppColors.white,
            ),
          ),
        ),
        body: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.brandPrimary),
      );
    }

    if (_loadFailed) return _errorState(context);

    return RefreshIndicator(
      color: AppColors.brandPrimary,
      onRefresh: () => _loadContact(silent: true),
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          MediaQuery.of(context).padding.bottom + 28,
        ),
        children: [
          _infoCard(context),
          const SizedBox(height: 18),
          if (_editing)
            _form(context)
          else if (_saved.isNotEmpty)
            _contactCard(context)
          else
            _emptyState(context),
        ],
      ),
    );
  }

  Widget _infoCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.soft(AppColors.brandPrimary),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.brandPrimary.withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: AppColors.brandPrimary,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.shield_outlined,
              color: AppColors.white,
              size: 21,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Who should we call?",
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: context.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  "If you raise an SOS during a ride, our safety team reaches "
                  "this person. You can also call them in one tap from the "
                  "emergency sheet.",
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: context.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A fetch that never landed. Deliberately distinct from the empty state:
  /// the rider is offered a retry, not an invitation to overwrite.
  Widget _errorState(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
      children: [
        Icon(Icons.cloud_off_rounded, size: 56, color: context.textMuted),
        const SizedBox(height: 18),
        Text(
          "Couldn't load your contact",
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w800,
            color: context.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Check your connection and try again. Nothing has been changed.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: context.textMuted,
          ),
        ),
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            height: 48,
            child: ElevatedButton.icon(
              onPressed: _loadContact,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                foregroundColor: AppColors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 26),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 20),
              label: const Text(
                'Try again',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _emptyState(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: context.soft(AppColors.redBright),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.contact_phone_outlined,
              color: AppColors.redBright,
              size: 30,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            "No emergency contact yet",
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
              color: context.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "Add someone we can reach on your behalf — it takes a few seconds "
            "and makes every ride safer.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              height: 1.45,
              color: context.textMuted,
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: ElevatedButton.icon(
              onPressed: _startEditing,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.brandPrimary,
                foregroundColor: AppColors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: const Icon(Icons.add_rounded, size: 20),
              label: const Text(
                "Add emergency contact",
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What the rider came to check: who is on file, and a way to reach them.
  Widget _contactCard(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      decoration: BoxDecoration(
        color: context.screenSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.screenBorder),
        boxShadow: context.screenShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.soft(AppColors.brandPrimary),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  _initials(_saved.name),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.brandPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _saved.name.isEmpty ? 'Unnamed contact' : _saved.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: context.textPrimary,
                      ),
                    ),
                    if (_saved.relation.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: context.screenSurfaceAlt,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: context.screenBorder),
                        ),
                        child: Text(
                          _saved.relation,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: context.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(Icons.call_outlined, size: 18, color: context.textMuted),
              const SizedBox(width: 10),
              Text(
                _prettyPhone(_saved.phone),
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: context.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton.icon(
                    onPressed: _saved.phone.isEmpty ? null : _call,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.brandPrimary,
                      foregroundColor: AppColors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.call_rounded, size: 18),
                    label: const Text(
                      'Call',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _startEditing,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.brandPrimary,
                      side: BorderSide(color: context.screenBorder),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text(
                      'Edit',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Center(
            child: TextButton.icon(
              onPressed: _saving ? null : _remove,
              style: TextButton.styleFrom(foregroundColor: AppColors.error),
              icon: _saving
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.error,
                      ),
                    )
                  : const Icon(Icons.delete_outline_rounded, size: 18),
              label: const Text(
                "Remove contact",
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _form(BuildContext context) {
    final isNew = _saved.isEmpty;

    return Form(
      key: _formKey,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 22),
        decoration: BoxDecoration(
          color: context.screenSurface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: context.screenBorder),
          boxShadow: context.screenShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isNew ? 'New contact' : 'Edit contact',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: context.textPrimary,
              ),
            ),
            const SizedBox(height: 18),
            _label(context, "Full name"),
            TextFormField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              inputFormatters: AppInputFormatters.name(),
              style: TextStyle(color: context.textPrimary, fontSize: 15),
              decoration: _fieldDecor(context, "e.g. Suresh Kumar").copyWith(
                prefixIcon: Icon(
                  Icons.person_outline_rounded,
                  size: 19,
                  color: context.textMuted,
                ),
              ),
              validator: (value) =>
                  AppValidators.name(value, label: 'full name'),
            ),
            const SizedBox(height: 16),
            _label(context, "Phone number"),
            TextFormField(
              controller: _phoneController,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              // The formatter caps the length; `maxLength` would only add a
              // counter under the field.
              inputFormatters: AppInputFormatters.mobile(),
              style: TextStyle(color: context.textPrimary, fontSize: 15),
              decoration:
                  _fieldDecor(context, "10-digit mobile number").copyWith(
                // `prefixText` only paints while the field has focus, which
                // left the country code disappearing the moment the rider
                // tapped away. A prefix icon is always on screen.
                prefixIcon: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                  child: Text(
                    '+91',
                    style: TextStyle(
                      color: context.textMuted,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                prefixIconConstraints:
                    const BoxConstraints(minWidth: 0, minHeight: 0),
              ),
              // The backend does not validate this, so it has to hold here.
              validator: (value) =>
                  AppValidators.mobile(value, label: 'phone number'),
            ),
            const SizedBox(height: 16),
            _label(context, "Relation"),
            _relationPicker(context),
            const SizedBox(height: 24),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 52,
                    child: OutlinedButton(
                      onPressed: _saving ? null : _cancelEditing,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: context.textPrimary,
                        side: BorderSide(color: context.screenBorder),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      // Nothing to save until something actually changed.
                      onPressed: (_saving || !_dirty) ? null : _save,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brandPrimary,
                        foregroundColor: AppColors.white,
                        disabledBackgroundColor:
                            AppColors.brandPrimary.withValues(alpha: 0.4),
                        disabledForegroundColor: AppColors.white70,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.white,
                              ),
                            )
                          : Text(
                              isNew ? "Save contact" : "Save changes",
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Six options, so they all fit on screen — one tap each, instead of opening
  /// a dropdown and then picking. Wrapped in a [FormField] to keep the "pick
  /// one" rule and its error message inside the form.
  Widget _relationPicker(BuildContext context) {
    return FormField<String>(
      initialValue: _relation,
      validator: (value) =>
          (value == null || value.isEmpty) ? "Pick a relation" : null,
      builder: (field) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final relation in EmergencyContact.relations)
                  _RelationChip(
                    label: relation,
                    selected: _relation == relation,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _relation = relation);
                      field.didChange(relation);
                      _syncDirty();
                    },
                  ),
              ],
            ),
            if (field.hasError) ...[
              const SizedBox(height: 8),
              Text(
                field.errorText!,
                style: const TextStyle(fontSize: 12, color: AppColors.error),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _label(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: context.textMuted,
          ),
        ),
      );

  InputDecoration _fieldDecor(BuildContext context, String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: context.textMuted, fontSize: 15),
      filled: true,
      fillColor: context.screenSurfaceAlt,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    );
  }

  /// "+91 98765 43210" — grouped the way an Indian mobile is read aloud.
  /// Anything that is not ten digits is left exactly as stored.
  String _prettyPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length != 10) return phone.isEmpty ? 'No number saved' : phone;
    return '+91 ${digits.substring(0, 5)} ${digits.substring(5)}';
  }

  String _initials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }
}

class _RelationChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _RelationChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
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
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppColors.brandPrimary : context.textPrimary,
          ),
        ),
      ),
    );
  }
}
