import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart' show CrispColorScheme;
import 'crisp_switch.dart';

/// Warning shown with the local MCP server settings. The app controls the
/// transport only: whatever an external MCP client does with returned data
/// (including sending it to its own model provider) is outside BNPB's control.
const kMcpExternalClientWarning =
    'An external MCP client you connect receives the queue data you request '
    'and may send it to its own model provider (for example a cloud AI '
    'service). BNPB cannot see or control what that client does with returned '
    'data. The server runs only on this Mac, only while this switch is on and '
    'the app is unlocked. Connected external MCP clients can read the Tempo '
    'review queue, stage draft resolutions, dismiss or restore queue '
    'candidates, and add, update, and delete contacts; applying drafts happens '
    'in BNPB itself.';

/// Builds the JSON snippet a user pastes into their local MCP client config.
String buildMcpClientConfig(String url, String token) =>
    const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'bnpb': {
          'url': url,
          'headers': {'Authorization': 'Bearer $token'},
        },
      },
    });

/// macOS Settings surface for the local MCP server: enable toggle,
/// server URL, masked/reveal token, copyable client config, and queue counts.
///
/// Reuses the Crisp design language of [MacOSSettingsView] (cards, rows,
/// [CrispSwitch]). Extracted as its own widget so it can be tested in
/// isolation from the full settings view.
class McpSettingsPane extends StatefulWidget {
  const McpSettingsPane({
    super.key,
    required this.enabled,
    required this.onToggle,
    required this.pendingCount,
    required this.draftedCount,
    required this.serverUrl,
    required this.token,
  });

  /// Whether the local MCP server setting is on (off by default).
  final bool enabled;

  final ValueChanged<bool> onToggle;

  /// Current pending review-queue candidate count.
  final int pendingCount;

  /// Current drafted review-queue candidate count.
  final int draftedCount;

  /// `http://127.0.0.1:<port>/mcp` while the server runs, else null.
  final String? serverUrl;

  /// The per-install bearer token, or null while unavailable.
  final String? token;

  @override
  State<McpSettingsPane> createState() => _McpSettingsPaneState();
}

class _McpSettingsPaneState extends State<McpSettingsPane> {
  bool _revealed = false;
  String? _copiedLabel;

  String? get clientConfig {
    final url = widget.serverUrl;
    final token = widget.token;
    if (url == null || token == null) return null;
    return buildMcpClientConfig(url, token);
  }

  String get _maskedToken {
    final token = widget.token ?? '';
    if (token.length <= 4) return '••••••••';
    return '••••••••${token.substring(token.length - 4)}';
  }

  Future<void> _copy(String label, String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    setState(() => _copiedLabel = label);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final status = widget.enabled
        ? (widget.serverUrl != null ? 'Running' : 'Starting…')
        : 'Off';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Local MCP server',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 20,
            color: colorScheme.onSurface,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Let a local MCP client on this Mac read the Tempo review queue, '
          'stage draft resolutions, dismiss or restore candidates, and add, '
          'rename, locate or delete contacts. Applying drafts still happens '
          'in BNPB.',
          style: TextStyle(fontSize: 12.5, color: colorScheme.secondaryText),
        ),
        const SizedBox(height: 16),
        _card(
          context,
          children: [
            _row(
              context,
              icon: Icons.lan_outlined,
              title: 'Enable local MCP server',
              subtitle: status,
              trailing: CrispSwitch(
                value: widget.enabled,
                onChanged: widget.onToggle,
                semanticLabel: 'Enable local MCP server',
              ),
            ),
            _divider(context),
            _row(
              context,
              icon: Icons.link,
              title: 'Server URL',
              subtitle: widget.serverUrl ?? 'Not running',
            ),
            _divider(context),
            _row(
              context,
              icon: Icons.key_outlined,
              title: 'Bearer token',
              subtitle: widget.token == null
                  ? 'Not available'
                  : (_revealed ? widget.token : _maskedToken),
              trailing: widget.token == null
                  ? null
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _textButton(
                          context,
                          _revealed ? 'Hide' : 'Reveal',
                          () => setState(() => _revealed = !_revealed),
                        ),
                        _textButton(
                          context,
                          'Copy',
                          () => _copy('token', widget.token!),
                        ),
                      ],
                    ),
            ),
            if (_copiedLabel == 'token') _copiedNote(context),
            _divider(context),
            _row(
              context,
              icon: Icons.inventory_2_outlined,
              title: 'Queue',
              subtitle:
                  '${widget.pendingCount} pending · ${widget.draftedCount} drafted',
            ),
          ],
        ),
        const SizedBox(height: 16),
        _card(
          context,
          children: [
            _row(
              context,
              icon: Icons.copy_all_outlined,
              title: 'Client configuration',
              subtitle: clientConfig == null
                  ? 'Start the server to copy a client config.'
                  : 'Paste into your local MCP client settings.',
              trailing: clientConfig == null
                  ? null
                  : _textButton(
                      context,
                      'Copy',
                      () => _copy('config', clientConfig!),
                    ),
            ),
            if (_copiedLabel == 'config') _copiedNote(context),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colorScheme.greenTint,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 18, color: colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  kMcpExternalClientWarning,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colorScheme.onSurface,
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

Widget _card(BuildContext context, {required List<Widget> children}) {
  final colorScheme = Theme.of(context).colorScheme;
  return Container(
    decoration: BoxDecoration(
      border: Border.all(color: colorScheme.cardBorder),
      borderRadius: BorderRadius.circular(14),
    ),
    clipBehavior: Clip.antiAlias,
    child: Column(children: children),
  );
}

Widget _divider(BuildContext context) =>
    Divider(height: 1, color: Theme.of(context).colorScheme.hairline);

Widget _row(
  BuildContext context, {
  required IconData icon,
  required String title,
  String? subtitle,
  Widget? trailing,
}) {
  final colorScheme = Theme.of(context).colorScheme;
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    child: Row(
      children: [
        Icon(icon, size: 20, color: colorScheme.iconColor),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14.5,
                  color: colorScheme.onSurface,
                ),
              ),
              if (subtitle != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    subtitle,
                    style: TextStyle(fontSize: 12, color: colorScheme.outline),
                  ),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing],
      ],
    ),
  );
}

Widget _textButton(
  BuildContext context,
  String label,
  VoidCallback onTap,
) {
  return Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(9),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    ),
  );
}

Widget _copiedNote(BuildContext context) => Padding(
      padding: const EdgeInsets.only(left: 50, bottom: 10),
      child: Text(
        'Copied to clipboard.',
        style: TextStyle(
          fontSize: 11.5,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
