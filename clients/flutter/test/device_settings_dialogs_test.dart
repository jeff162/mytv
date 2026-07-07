import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/settings/device_settings_dialogs.dart';

void main() {
  testWidgets('clear TMDB key dialog returns confirmation', (tester) async {
    bool? confirmed;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmClearTmdbApiKeyDialog(
                    context: context,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Remove TMDB API Key'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
  });

  testWidgets('reset device data dialog returns confirmation', (tester) async {
    bool? confirmed;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmResetDeviceDataDialog(
                    context: context,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Reset Device Data'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Reset Device'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
  });
}
