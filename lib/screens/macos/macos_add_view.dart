import 'dart:async';

import 'package:flutter/material.dart';

import '../../db/db_helper.dart';
import '../../main.dart' show CrispColorScheme;
import '../../models/contact.dart';
import '../../services/backup_service.dart';
import '../../services/contact_service.dart';
import '../../services/reminder_coordinator.dart';
import '../../widgets/crisp_toast.dart';

/// Desktop "Add contact" section: a centered form ported from the mobile
/// `AddContactPage` field logic.
class MacOSAddView extends StatefulWidget {
  const MacOSAddView({super.key, this.onSaved});

  /// Invoked after a successful save — the shell routes back to Contacts.
  final VoidCallback? onSaved;

  @override
  State<MacOSAddView> createState() => _MacOSAddViewState();
}

class _MacOSAddViewState extends State<MacOSAddView> {
  // Add contact
  final _contactFormKey = GlobalKey<FormState>();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _nickname = TextEditingController();
  final _location = TextEditingController();
  final _notes = TextEditingController();
  bool _isSavingContact = false;

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _nickname.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _saveContact() async {
    if (!_contactFormKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    final newContact = Contact(
      id: DateTime.now().toIso8601String(),
      firstName: _firstName.text.trim(),
      lastName: _lastName.text.trim().isEmpty ? null : _lastName.text.trim(),
      nickname: _nickname.text.trim().isEmpty ? null : _nickname.text.trim(),
      location: _location.text.trim().isEmpty ? null : _location.text.trim(),
      notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
    );

    setState(() => _isSavingContact = true);
    try {
      await DBHelper().insertContact(newContact);
      ContactService().notifyContactsChanged();
      if (!mounted) return;
      CrispToast.show(context, 'Contact saved: ${newContact.fullName}');
      unawaited(BackupService().exportBackup());
      await ReminderCoordinator().syncSignificantDates(newContact);
      if (!mounted) return;
      _firstName.clear();
      _lastName.clear();
      _nickname.clear();
      _location.clear();
      _notes.clear();
      widget.onSaved?.call();
    } catch (error) {
      if (!mounted) return;
      CrispToast.show(
        context,
        'Failed to save contact: ${error.runtimeType}',
      );
    } finally {
      if (mounted) setState(() => _isSavingContact = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(34),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildContactForm(colorScheme),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContactForm(ColorScheme colorScheme) {
    return Form(
      key: _contactFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'New contact',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 24,
                  color: colorScheme.onSurface,
                  letterSpacing: -0.3,
                ),
              ),
              const Spacer(),
              _saveButton(
                colorScheme,
                label: 'Save contact',
                isSaving: _isSavingContact,
                onTap: _saveContact,
              ),
            ],
          ),
          const SizedBox(height: 20),
          _sectionLabel(colorScheme, 'Identity'),
          const SizedBox(height: 10),
          _field(
            colorScheme,
            controller: _firstName,
            hint: 'First name',
            icon: Icons.person_outline,
            validator: (v) =>
                v == null || v.trim().isEmpty ? 'Enter first name' : null,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _field(
                  colorScheme,
                  controller: _lastName,
                  hint: 'Last name (optional)',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _field(
                  colorScheme,
                  controller: _nickname,
                  hint: 'Nickname (optional)',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _field(
            colorScheme,
            controller: _location,
            hint: 'Location (optional)',
            icon: Icons.place_outlined,
          ),
          const SizedBox(height: 20),
          _sectionLabel(colorScheme, 'Context'),
          const SizedBox(height: 10),
          _field(
            colorScheme,
            controller: _notes,
            hint: 'Notes (optional)',
            maxLines: 4,
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(ColorScheme colorScheme, String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        fontSize: 12,
        letterSpacing: 1.0,
        color: colorScheme.secondaryText,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Widget _field(
    ColorScheme colorScheme, {
    required TextEditingController controller,
    required String hint,
    IconData? icon,
    int maxLines = 1,
    String? Function(String?)? validator,
    bool filled = false,
  }) {
    return Semantics(
      label: hint,
      child: TextFormField(
        controller: controller,
        maxLines: maxLines,
        textCapitalization: TextCapitalization.sentences,
        validator: validator,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: colorScheme.onSurface,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(color: colorScheme.placeholder),
          prefixIcon: icon != null
              ? Padding(
                  padding: EdgeInsets.only(
                    left: 14,
                    right: 10,
                    top: maxLines > 1 ? 12 : 0,
                  ),
                  child: Icon(icon, size: 19, color: colorScheme.placeholder),
                )
              : null,
          prefixIconConstraints: icon != null
              ? const BoxConstraints(minWidth: 44, minHeight: 24)
              : null,
          filled: true,
          fillColor: filled
              ? colorScheme.surface
              : colorScheme.cardBorder.withValues(alpha: 0.3),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 15,
            vertical: 13,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide(color: colorScheme.cardBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide(color: colorScheme.cardBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide(color: colorScheme.error),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(13),
            borderSide: BorderSide(color: colorScheme.error, width: 1.5),
          ),
        ),
      ),
    );
  }

  Widget _saveButton(
    ColorScheme colorScheme, {
    required String label,
    required bool isSaving,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: MouseRegion(
        cursor: isSaving ? SystemMouseCursors.basic : SystemMouseCursors.click,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(11),
            onTap: isSaving ? null : onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: BorderRadius.circular(11),
              ),
              child: isSaving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation(Colors.white),
                      ),
                    )
                  : Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
