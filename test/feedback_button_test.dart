import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openmeister40/ui/amp_help.dart';

void main() {
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  const link = 'https://github.com/OpenHKAmps/OpenMeister40/issues/new/choose';

  Future<void> showHelp(WidgetTester tester, {bool compact = false}) async {
    await tester.binding.setSurfaceSize(
      compact ? const Size(320, 568) : const Size(1024, 703),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AmpHelp(
            compact: compact,
            onDismiss: () => fail('Feedback dismissed help'),
            onGuide: () => fail('Feedback opened the guide'),
          ),
        ),
      ),
    );
  }

  testWidgets('Feedback launches only the project issue chooser on request', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    await showHelp(tester);
    expect(calls, isEmpty);
    await tester.tap(
      find.byTooltip('Open a new OpenMeister40 issue on GitHub'),
    );
    await tester.pumpAndSettle();
    expect(calls.single.method, 'launch');
    final arguments = calls.single.arguments as Map;
    expect(arguments['url'], link);
    expect(arguments['useWebView'], isFalse);
    expect(arguments['useSafariVC'], isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Feedback'), findsOneWidget);
  });

  for (final throws in [false, true]) {
    testWidgets('A failed launch shows a selectable link (throws $throws)', (
      tester,
    ) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (throws) throw PlatformException(code: 'no-browser');
        return false;
      });
      await showHelp(tester, compact: true);
      await tester.tap(find.text('Feedback'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        endsWith(link),
      );
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Feedback'), findsOneWidget);
    });
  }
}
