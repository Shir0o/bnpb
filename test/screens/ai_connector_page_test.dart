import 'package:bnpb/screens/ai_connector_page.dart';
import 'package:bnpb/services/mcp/ai_connector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _token = 'test-sync-token-0123456789-0123456789';

class _FakeConnector extends AiConnector {
  AiConnectorSettings? saved;
  List<ConnectorReview> reviews = [];
  List<String> applied = [];
  List<String> discarded = [];
  bool isUnreachable = false;
  int publishes = 0;

  void _reach() {
    if (isUnreachable) throw const AiConnectorException('Not reachable.');
  }

  @override
  Future<AiConnectorSettings?> settings() async => saved;

  @override
  Future<AiConnectorPublication?> lastPublication() async => saved == null
      ? null
      : AiConnectorPublication(contacts: 3, at: DateTime(2026, 1, 2, 9));

  @override
  Future<AiConnectorPublication> turnOn(AiConnectorSettings settings) async {
    _reach();
    saved = settings;
    return publish();
  }

  @override
  Future<AiConnectorPublication> publish() async {
    publishes++;
    return AiConnectorPublication(contacts: 3, at: DateTime(2026, 1, 2, 9));
  }

  @override
  Future<List<ConnectorReview>> pendingChanges() async {
    _reach();
    return reviews;
  }

  void _drop(Iterable<ConnectorChange> changes) => reviews = [
        for (final review in reviews)
          if (!changes.contains(review.change)) review,
      ];

  @override
  Future<int> apply(Iterable<ConnectorChange> changes) async {
    applied.addAll(changes.map((change) => change.id));
    _drop(changes);
    return changes.length;
  }

  @override
  Future<void> discard(Iterable<ConnectorChange> changes) async {
    discarded.addAll(changes.map((change) => change.id));
    _drop(changes);
  }

  @override
  Future<void> turnOff({bool evenIfUnreachable = false}) async {
    if (!evenIfUnreachable) _reach();
    saved = null;
  }
}

void main() {
  late _FakeConnector connector;

  setUp(() => connector = _FakeConnector());

  void turnedOn() => connector.saved =
      AiConnectorSettings.parse('https://bnpb.example.com', _token);

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(home: AiConnectorPage(connector: connector)),
    );
    await tester.pumpAndSettle();
  }

  /// Lets a toast run out, so no timer outlives the test.
  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('turning on says what leaves the device and needs a yes',
      (tester) async {
    await open(tester);
    expect(find.text(kAiConnectorDisclosure), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      'https://bnpb.example.com/mcp',
    );
    await tester.enterText(find.byType(TextField).last, _token);
    await tester.tap(find.text('Turn on and publish'));
    await tester.pumpAndSettle();
    expect(find.text(kAiConnectorDisclosure), findsNWidgets(2));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(connector.publishes, 0);
    expect(connector.saved, isNull);

    await tester.tap(find.text('Turn on and publish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn on'));
    await settle(tester);
    expect(connector.publishes, 1);
    expect(find.textContaining('3 contacts published'), findsOneWidget);
    expect(find.textContaining('No changes are waiting'), findsOneWidget);
  });

  testWidgets('a bad address or token is explained before anything is sent',
      (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'http://example.com');
    await tester.tap(find.text('Turn on and publish'));
    await tester.pumpAndSettle();
    expect(find.textContaining('starting with https://'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('review preselects safe changes, applies and discards',
      (tester) async {
    turnedOn();
    connector.reviews = const [
      ConnectorReview(
        change: ConnectorChange(id: '1', op: 'add'),
        title: 'Add Ben',
      ),
      ConnectorReview(
        change: ConnectorChange(id: '2', op: 'delete', contactId: 'a'),
        title: 'Delete Ada',
        warning: 'Also has 2 interactions.',
      ),
      ConnectorReview(
        change: ConnectorChange(id: '3', op: 'add'),
        title: 'Add Cy',
        problem: 'Already in BNPB.',
      ),
    ];
    await open(tester);

    expect(find.text('Also has 2 interactions.'), findsOneWidget);
    expect(find.text('Apply 1 change'), findsOneWidget);

    // A change that can't be applied can't be ticked either.
    await tester.tap(find.text('Add Cy'));
    await tester.pumpAndSettle();
    expect(find.text('Apply 1 change'), findsOneWidget);

    await tester.tap(find.text('Delete Ada'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply 2 changes (1 deletion)'));
    await settle(tester);
    expect(connector.applied, ['1', '2']);
    expect(find.text('Add Ben'), findsNothing);

    await tester.tap(find.byTooltip('Discard: Add Cy'));
    await tester.pumpAndSettle();
    expect(connector.discarded, ['3']);
    expect(find.textContaining('No changes are waiting'), findsOneWidget);
  });

  testWidgets('an unreachable connector is shown, and can be turned off here',
      (tester) async {
    turnedOn();
    connector.isUnreachable = true;
    await open(tester);
    expect(find.text('Not reachable.'), findsOneWidget);
    expect(find.text('Could not check for changes.'), findsOneWidget);

    await tester.tap(find.text('Turn off and erase'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(connector.saved, isNotNull);
    expect(find.text('Turn off on this device only?'), findsOneWidget);

    await tester.tap(find.text('Turn off here'));
    await tester.pumpAndSettle();
    expect(connector.saved, isNull);
    expect(find.text('Turn on and publish'), findsOneWidget);
  });
}
