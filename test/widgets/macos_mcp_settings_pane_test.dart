import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:bnpb/widgets/crisp_switch.dart';
import 'package:bnpb/widgets/macos_mcp_settings_pane.dart';

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: child),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      // Clipboard reads return nothing; writes are accepted.
      return null;
    });
  });

  testWidgets('renders off by default and forwards toggle changes',
      (tester) async {
    var toggled = false;
    await tester.pumpWidget(_wrap(McpSettingsPane(
      enabled: false,
      onToggle: (value) => toggled = value,
      pendingCount: 12,
      draftedCount: 3,
      serverUrl: null,
      token: null,
    )));

    expect(find.text('Local MCP server'), findsOneWidget);
    expect(find.text('Off'), findsOneWidget);
    expect(find.text('Not running'), findsOneWidget);

    await tester.tap(find.byType(CrispSwitch));
    await tester.pump();
    expect(toggled, true);
  });

  testWidgets('shows the running URL, masked token, and counts',
      (tester) async {
    const token = 'abcd1234wxyz';
    await tester.pumpWidget(_wrap(McpSettingsPane(
      enabled: true,
      onToggle: (_) {},
      pendingCount: 12,
      draftedCount: 3,
      serverUrl: 'http://127.0.0.1:54321/mcp',
      token: token,
    )));

    expect(find.text('Running'), findsOneWidget);
    expect(find.text('http://127.0.0.1:54321/mcp'), findsOneWidget);
    expect(find.text('12 pending · 3 drafted'), findsOneWidget);
    // Masked by default: only the last four characters visible.
    expect(find.textContaining('••••••••wxyz'), findsOneWidget);
    expect(find.textContaining(token), findsNothing);

    await tester.tap(find.text('Reveal'));
    await tester.pump();
    expect(find.text(token), findsOneWidget);
  });

  testWidgets('copy token and copy client config hit the clipboard',
      (tester) async {
    const token = 'abcd1234wxyz';
    var clipboard = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = ((call.arguments as Map)['text']) as String;
      }
      return null;
    });

    await tester.pumpWidget(_wrap(McpSettingsPane(
      enabled: true,
      onToggle: (_) {},
      pendingCount: 0,
      draftedCount: 0,
      serverUrl: 'http://127.0.0.1:54321/mcp',
      token: token,
    )));

    await tester.tap(find.text('Copy').first);
    await tester.pump();
    expect(clipboard, token);

    await tester.tap(find.text('Copy').last);
    await tester.pump();
    expect(
        clipboard, buildMcpClientConfig('http://127.0.0.1:54321/mcp', token));

    final parsed = jsonDecode(clipboard) as Map<String, Object?>;
    final server = ((parsed['mcpServers'] as Map)['bnpb'] as Map);
    expect(server['url'], 'http://127.0.0.1:54321/mcp');
    expect((server['headers'] as Map)['Authorization'], 'Bearer $token');
  });

  testWidgets('shows the external-client warning', (tester) async {
    await tester.pumpWidget(_wrap(McpSettingsPane(
      enabled: false,
      onToggle: (_) {},
      pendingCount: 0,
      draftedCount: 0,
      serverUrl: null,
      token: null,
    )));

    expect(find.textContaining('model provider'), findsOneWidget);
    expect(find.textContaining('cannot see or control'), findsOneWidget);
  });
}
