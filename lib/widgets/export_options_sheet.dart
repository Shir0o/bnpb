import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../models/contact.dart';

import '../services/export_service.dart';
import '../db/db_helper.dart';

/// Bottom sheet that lets users choose fields and format when exporting data.
class ExportOptionsSheet extends StatefulWidget {
  const ExportOptionsSheet({required this.contacts, super.key});

  final List<Contact> contacts;

  @override
  State<ExportOptionsSheet> createState() => _ExportOptionsSheetState();
}

class _ExportOptionsSheetState extends State<ExportOptionsSheet> {
  final ExportService _exportService = ExportService();
  final TextEditingController _passphraseController = TextEditingController();
  final Set<String> _selectedFields =
      ExportService.availableFields.map((field) => field.id).toSet();

  bool _isExporting = false;
  String? _error;

  @override
  void dispose() {
    _passphraseController.dispose();
    super.dispose();
  }

  void _toggleField(String id, bool value) {
    setState(() {
      if (value) {
        _selectedFields.add(id);
      } else if (_selectedFields.length > 1) {
        _selectedFields.remove(id);
      }
    });
  }

  Future<void> _shareFile(File file, String description) async {
    // ignore: deprecated_member_use
    await Share.shareXFiles([XFile(file.path)], text: description);
  }

  Future<void> _exportCsv() async {
    await _performExport(
      generator: (fields) => _exportService.exportCsv(widget.contacts, fields),
      description: 'BNPB CSV export ready to review.',
      successMessage: 'CSV export shared securely.',
    );
  }

  Future<void> _exportPdf() async {
    await _performExport(
      generator: (fields) => _exportService.exportPdf(widget.contacts, fields),
      description: 'BNPB PDF export ready to review.',
      successMessage: 'PDF export shared securely.',
    );
  }

  Future<void> _exportJson() async {
    await _performExport(
      generator: (fields) async {
        final prayerLists = await DBHelper().getPrayerLists();
        return _exportService.exportJson(
          widget.contacts,
          fields,
          prayerLists: prayerLists,
        );
      },
      description: 'BNPB JSON export ready to review.',
      successMessage: 'JSON export shared securely.',
    );
  }

  Future<void> _exportEncryptedArchive() async {
    final passphrase = _passphraseController.text.trim();
    if (passphrase.isEmpty) {
      setState(() {
        _error = 'Add a passphrase for the encrypted archive.';
      });
      return;
    }

    await _performExport(
      generator: (fields) async {
        final prayerLists = await DBHelper().getPrayerLists();
        return _exportService.exportEncryptedArchive(
          widget.contacts,
          fields,
          passphrase,
          prayerLists: prayerLists,
        );
      },
      description:
          'BNPB encrypted archive. Keep the passphrase safe to decrypt later.',
      successMessage: 'Encrypted archive created and shared.',
    );
  }

  Future<void> _performExport({
    required Future<File> Function(List<String> fields) generator,
    required String description,
    required String successMessage,
  }) async {
    if (_selectedFields.isEmpty) {
      setState(() {
        _error = 'Select at least one field to export.';
      });
      return;
    }

    setState(() {
      _isExporting = true;
      _error = null;
    });

    File? file;
    try {
      file = await generator(_selectedFields.toList());
      await _shareFile(file, description);
      if (mounted) {
        Navigator.of(context).pop(successMessage);
      }
    } catch (error) {
      setState(() {
        _isExporting = false;
        _error = 'Failed to export: ${error.runtimeType}';
      });
    } finally {
      await _deleteExportFile(file);
    }
  }

  Future<void> _deleteExportFile(File? file) async {
    if (file == null) return;
    try {
      final parent = file.parent;
      if (await parent.exists()) {
        await parent.delete(recursive: true);
      } else if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best effort: startup and purge sweeps remove any leftovers.
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        // On tall sheets the action footer stays pinned; on short viewports
        // (small phones, large text) it joins the scrollable content so the
        // field list is never crushed to zero height.
        final pinFooter = constraints.maxHeight >= 620;
        final divider = Divider(
          height: 1,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        );
        final footer = _isExporting
            ? const LinearProgressIndicator()
            : _buildActionButtons(
                context,
                constraints.maxWidth - (pinFooter ? 40 : 48),
              );

        return SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: constraints.maxHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 16, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Export contacts',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                          tooltip: 'Cancel export',
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          Text(
                            'Select fields to include. Exports stay on your '
                            'device until you share them.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          ...ExportService.availableFields.map((field) {
                            final selected = _selectedFields.contains(field.id);
                            return CheckboxListTile(
                              value: selected,
                              onChanged: (value) {
                                if (value == null) return;
                                _toggleField(field.id, value);
                              },
                              dense: true,
                              title: Text(field.label),
                              subtitle: Text(field.description),
                              controlAffinity: ListTileControlAffinity.leading,
                            );
                          }),
                          const SizedBox(height: 8),
                          Text(
                            'JSON and encrypted exports also include these '
                            'contacts\' interactions, relationships, prayer '
                            'requests, and prayer-list membership.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          TextField(
                            controller: _passphraseController,
                            enabled: !_isExporting,
                            decoration: const InputDecoration(
                              labelText: 'Encrypted archive passphrase',
                              hintText: 'Use a phrase you can remember',
                              helperText:
                                  'Required to encrypt the selected export '
                                  '(AES-256-GCM).',
                              helperMaxLines: 2,
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ],
                          if (!pinFooter) ...[
                            const SizedBox(height: 12),
                            divider,
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: footer,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (pinFooter) ...[
                    divider,
                    SafeArea(
                      top: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                        child: footer,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildActionButtons(BuildContext context, double maxWidth) {
    final stackButtons =
        maxWidth < 340 || MediaQuery.textScalerOf(context).scale(1) > 1.25;

    if (stackButtons) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildFullWidthFormatButton(
            onPressed: _exportCsv,
            icon: Icons.table_chart_outlined,
            label: 'Export CSV',
          ),
          const SizedBox(height: 8),
          _buildFullWidthFormatButton(
            onPressed: _exportPdf,
            icon: Icons.picture_as_pdf_outlined,
            label: 'Export PDF',
          ),
          const SizedBox(height: 8),
          _buildFullWidthFormatButton(
            onPressed: _exportJson,
            icon: Icons.data_object_outlined,
            label: 'Export JSON',
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _exportEncryptedArchive,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 48),
              ),
              icon: const Icon(Icons.lock_outline),
              label: const Text('Create encrypted archive'),
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: _buildFormatTile(
                onPressed: _exportCsv,
                icon: Icons.table_chart_outlined,
                label: 'Export CSV',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildFormatTile(
                onPressed: _exportPdf,
                icon: Icons.picture_as_pdf_outlined,
                label: 'Export PDF',
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _buildFormatTile(
                onPressed: _exportJson,
                icon: Icons.data_object_outlined,
                label: 'Export JSON',
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _exportEncryptedArchive,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
            ),
            icon: const Icon(Icons.lock_outline),
            label: const Text('Create encrypted archive'),
          ),
        ),
      ],
    );
  }

  Widget _buildFullWidthFormatButton({
    required VoidCallback onPressed,
    required IconData icon,
    required String label,
  }) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
        icon: Icon(icon),
        label: Text(label),
      ),
    );
  }

  Widget _buildFormatTile({
    required VoidCallback onPressed,
    required IconData icon,
    required String label,
  }) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 56),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon),
          const SizedBox(height: 4),
          Text(label, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}
