import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bnpb/widgets/hide_on_scroll_scaffold.dart';

void main() {
  group('HideOnScrollScaffold', () {
    testWidgets('shows the AppBar initially', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HideOnScrollScaffold(
            appBar: AppBar(title: const Text('Test')),
            body: ListView.builder(
              itemCount: 50,
              itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
            ),
          ),
        ),
      );

      expect(find.text('Test'), findsOneWidget);
      expect(tester.getRect(find.byType(AppBar)).height, greaterThan(0));
    });

    testWidgets('keeps the AppBar pinned while scrolling down and up', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HideOnScrollScaffold(
            appBar: AppBar(title: const Text('Test'), toolbarHeight: 56),
            body: ListView.builder(
              itemCount: 100,
              itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
            ),
          ),
        ),
      );

      final initialRect = tester.getRect(find.byType(AppBar));
      expect(initialRect.height, greaterThan(0));

      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(find.text('Test'), findsOneWidget);
      expect(tester.getRect(find.byType(AppBar)).height, initialRect.height);

      await tester.drag(find.byType(ListView), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(find.text('Test'), findsOneWidget);
      expect(tester.getRect(find.byType(AppBar)).height, initialRect.height);
    });

    testWidgets('passes through other Scaffold properties', (tester) async {
      final fab = FloatingActionButton(
        onPressed: () {},
        child: const Icon(Icons.add),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HideOnScrollScaffold(
            appBar: AppBar(title: const Text('Test')),
            body: const SizedBox.expand(),
            floatingActionButton: fab,
            backgroundColor: Colors.red,
          ),
        ),
      );

      expect(find.byType(FloatingActionButton), findsOneWidget);
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
      expect(scaffold.backgroundColor, Colors.red);
    });

    testWidgets('passes through drawer and bottomNavigationBar properties', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HideOnScrollScaffold(
            appBar: AppBar(title: const Text('Test')),
            body: const SizedBox.expand(),
            bottomNavigationBar: const Text('Bottom Nav Bar'),
            drawer: const Drawer(child: Text('Drawer')),
          ),
        ),
      );

      expect(find.text('Bottom Nav Bar'), findsOneWidget);
      final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold));
      expect(scaffoldState.hasDrawer, isTrue);
    });

    testWidgets('works with non-scrollable body', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: HideOnScrollScaffold(
            appBar: AppBar(title: const Text('Static')),
            body: const Center(child: Text('Hello')),
          ),
        ),
      );

      expect(find.text('Static'), findsOneWidget);
      expect(tester.getRect(find.byType(AppBar)).height, greaterThan(0));
    });
  });
}
