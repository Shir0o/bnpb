import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../main.dart' show CrispColorScheme;
import '../services/mcp/ai_connector.dart';
import '../widgets/crisp_toast.dart';

/// What turning the connector on sends, and what it never does. Shown on the
/// page and again in the confirmation.
const kAiConnectorDisclosure =
    'The names, nicknames, places and stages of all your contacts will leave '
    'this device. They are kept encrypted in your own Cloudflare account and '
    'go to the AI app you connect, which may send them to its own model '
    'provider. BNPB cannot control what that app does with them.\n\n'
    'Notes, interactions, prayers, relationships, email and phone are never '
    'sent.';

/// Settings screen for the optional AI connector: turn it on or off, publish
/// again, and review what an AI app asked to change.
class AiConnectorPage extends StatefulWidget {
  const AiConnectorPage({super.key, this.connector});

  /// Overridable for tests.
  final AiConnector? connector;

  @override
  State<AiConnectorPage> createState() => _AiConnectorPageState();
}

class _AiConnectorPageState extends State<AiConnectorPage> {
  late final AiConnector _connector = widget.connector ?? AiConnector();
  final _url = TextEditingController();
  final _token = TextEditingController();

  bool _isOn = false;
  bool _isBusy = true;
  String? _error;
  AiConnectorPublication? _publication;

  /// Null until the queue has been read.
  List<ConnectorReview>? _reviews;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _run(() async {
      _isOn = await _connector.settings() != null;
      if (_isOn) await _loadQueue();
    });
  }

  @override
  void dispose() {
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  /// Runs [action] with the page busy, and shows what went wrong if it fails.
  Future<bool> _run(Future<void> Function() action) async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    String? error;
    try {
      await action();
    } on AiConnectorException catch (failure) {
      error = failure.message;
    } catch (_) {
      error = 'Something went wrong on this device. Try again.';
    }
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _error = error;
    });
    return error == null;
  }

  Future<void> _loadQueue() async {
    _publication = await _connector.lastPublication();
    final reviews = await _connector.pendingChanges();
    _reviews = reviews;
    _selected
      ..clear()
      ..addAll([
        for (final review in reviews)
          // Deleting someone with a history is never preselected.
          if (review.canApply && review.warning == null) review.change.id,
      ]);
  }

  List<ConnectorChange> get _selectedChanges => [
        for (final review in _reviews ?? const <ConnectorReview>[])
          if (_selected.contains(review.change.id)) review.change,
      ];

  void _select(String id, bool isSelected) => setState(() {
        if (isSelected) {
          _selected.add(id);
        } else {
          _selected.remove(id);
        }
      });

  Future<void> _turnOn() async {
    final AiConnectorSettings settings;
    try {
      settings = AiConnectorSettings.parse(_url.text, _token.text);
    } on AiConnectorException catch (failure) {
      setState(() => _error = failure.message);
      return;
    }
    final confirmed = await _confirm(
      title: 'Send contacts to your connector?',
      message: kAiConnectorDisclosure,
      action: 'Turn on',
    );
    if (!confirmed) return;
    final worked = await _run(() async {
      await _connector.turnOn(settings);
      _isOn = true;
      _url.clear();
      _token.clear();
      await _loadQueue();
    });
    if (worked && mounted) CrispToast.show(context, 'AI connector is on.');
  }

  Future<void> _publishAgain() async {
    final worked = await _run(() async {
      _publication = await _connector.publish();
    });
    if (worked && mounted) CrispToast.show(context, 'Contacts published.');
  }

  Future<void> _apply() async {
    final changes = _selectedChanges;
    var applied = 0;
    final worked = await _run(() async {
      try {
        applied = await _connector.apply(changes);
      } finally {
        await _loadQueue();
      }
    });
    if (worked && mounted) {
      CrispToast.show(context, 'Applied ${_changes(applied)}.');
    }
  }

  Future<void> _discard(ConnectorReview review) => _run(() async {
        await _connector.discard([review.change]);
        await _loadQueue();
      });

  Future<void> _turnOff() async {
    final confirmed = await _confirm(
      title: 'Turn off the AI connector?',
      message: 'This erases the published contacts and any waiting changes, '
          'and disconnects your AI apps. Your contacts in BNPB stay.',
      action: 'Turn off',
      isDanger: true,
    );
    if (!confirmed) return;
    if (await _run(_connector.turnOff)) return _showOff();
    if (!mounted) return;

    final anyway = await _confirm(
      title: 'Turn off on this device only?',
      message: 'The connector could not be reached, so the published contacts '
          'may still be there. To remove them, delete the connector in your '
          'Cloudflare account.',
      action: 'Turn off here',
      isDanger: true,
    );
    if (!anyway) return;
    if (await _run(() => _connector.turnOff(evenIfUnreachable: true))) {
      _showOff();
    }
  }

  void _showOff() {
    if (!mounted) return;
    setState(() {
      _isOn = false;
      _publication = null;
      _reviews = null;
      _selected.clear();
    });
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String action,
    bool isDanger = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final colorScheme = Theme.of(context).colorScheme;
        return AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: isDanger
                  ? FilledButton.styleFrom(
                      backgroundColor: colorScheme.error,
                      foregroundColor: colorScheme.onError,
                    )
                  : null,
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        );
      },
    );
    return confirmed == true;
  }

  static String _changes(int count) =>
      count == 1 ? '1 change' : '$count changes';

  @override
  Widget build(BuildContext context) {
    final selected = _selectedChanges;
    return Scaffold(
      appBar: AppBar(title: const Text('AI connector')),
      body: Column(
        children: [
          SizedBox(
            height: 2,
            child: _isBusy ? const LinearProgressIndicator() : null,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
              children: [
                if (_error != null) ...[
                  _Note(text: _error!, isError: true),
                  const SizedBox(height: 16),
                ],
                if (_isOn) ..._buildOn(context) else ..._buildOff(context),
              ],
            ),
          ),
          if (_isOn && selected.isNotEmpty)
            SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(22, 8, 22, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _isBusy ? null : _apply,
                  child: Text(_applyLabel(selected)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _applyLabel(List<ConnectorChange> selected) {
    final deletions = selected.where((change) => change.isDelete).length;
    final label = 'Apply ${_changes(selected.length)}';
    if (deletions == 0) return label;
    return '$label ($deletions deletion${deletions == 1 ? '' : 's'})';
  }

  List<Widget> _buildOff(BuildContext context) => [
        const Text(
          'Let Claude or another AI app look up your contacts and suggest '
          'changes. Nothing changes in BNPB until you review it here.',
        ),
        const SizedBox(height: 16),
        const _Note(text: kAiConnectorDisclosure),
        const SizedBox(height: 20),
        TextField(
          controller: _url,
          enabled: !_isBusy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
            labelText: 'Connector address',
            hintText: 'https://bnpb-mcp.example.workers.dev',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _token,
          enabled: !_isBusy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            labelText: 'Sync token',
            helperText: 'The BNPB_SYNC_TOKEN you set in Cloudflare, '
                'not the access password.',
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _isBusy ? null : _turnOn,
          child: const Text('Turn on and publish'),
        ),
      ];

  List<Widget> _buildOn(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final publication = _publication;
    final reviews = _reviews;
    return [
      _Card(
        children: [
          ListTile(
            leading:
                Icon(Icons.cloud_done_outlined, color: colorScheme.primary),
            title: const Text('On'),
            subtitle: Text(
              publication == null
                  ? 'Publish again to refresh what AI apps see.'
                  : '${publication.contacts} contacts published '
                      '${DateFormat.MMMd().add_jm().format(publication.at.toLocal())}',
            ),
            trailing: TextButton(
              onPressed: _isBusy ? null : _publishAgain,
              child: const Text('Publish again'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
      Row(
        children: [
          Expanded(
            child: Text(
              'Waiting for your review',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Check again',
            icon: const Icon(Icons.refresh),
            onPressed: _isBusy ? null : () => _run(_loadQueue),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (reviews == null)
        Text(
          _isBusy ? 'Checking for changes…' : 'Could not check for changes.',
          style: TextStyle(color: colorScheme.secondaryText),
        )
      else if (reviews.isEmpty)
        Text(
          'No changes are waiting. When an AI app asks for one, it shows here.',
          style: TextStyle(color: colorScheme.secondaryText),
        )
      else
        _Card(
          children: [
            for (final (index, review) in reviews.indexed) ...[
              if (index > 0) Divider(height: 1, color: colorScheme.hairline),
              _ReviewTile(
                review: review,
                isSelected: _selected.contains(review.change.id),
                onSelected: _isBusy || !review.canApply
                    ? null
                    : (value) => _select(review.change.id, value),
                onDiscard: _isBusy ? null : () => _discard(review),
              ),
            ],
          ],
        ),
      const SizedBox(height: 32),
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: colorScheme.error,
          side: BorderSide(color: colorScheme.dangerBorder),
        ),
        onPressed: _isBusy ? null : _turnOff,
        child: const Text('Turn off and erase'),
      ),
    ];
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.review,
    required this.isSelected,
    required this.onSelected,
    required this.onDiscard,
  });

  final ConnectorReview review;
  final bool isSelected;
  final ValueChanged<bool>? onSelected;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final alert = review.problem ?? review.warning;
    return CheckboxListTile(
      controlAffinity: ListTileControlAffinity.leading,
      value: isSelected,
      onChanged: onSelected == null ? null : (value) => onSelected!(value!),
      title: Text(review.title),
      subtitle: review.details.isEmpty && alert == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final detail in review.details) Text(detail),
                if (alert != null)
                  Text(alert, style: TextStyle(color: colorScheme.error)),
              ],
            ),
      secondary: IconButton(
        tooltip: 'Discard: ${review.title}',
        icon: const Icon(Icons.close),
        onPressed: onDiscard,
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colorScheme.cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.text, this.isError = false});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isError ? colorScheme.dangerTint : colorScheme.greenTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(text, style: TextStyle(color: colorScheme.onSurface)),
    );
  }
}
