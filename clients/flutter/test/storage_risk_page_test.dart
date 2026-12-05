import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/settings/storage_risk_page.dart';

// A browser keeps an installed app's storage far more readily than a tab's,
// so only a tab is pointed at installing.
void main() {
  Future<void> pumpPage(WidgetTester tester, {required bool installed}) {
    return tester.pumpWidget(
      MaterialApp(
        home: StorageRiskPage(
          profileName: 'Jamie',
          reason: UnsyncedReason.noServer,
          installedApp: installed,
        ),
      ),
    );
  }

  testWidgets('a browser tab is pointed at installing', (tester) async {
    await pumpPage(tester, installed: false);
    expect(find.textContaining('Home Screen'), findsOneWidget);
    expect(find.textContaining('no setting'), findsNothing);
  });

  testWidgets('an installed app is told nothing changes it', (tester) async {
    await pumpPage(tester, installed: true);
    expect(find.textContaining('no setting'), findsOneWidget);
    expect(find.textContaining('Home Screen'), findsNothing);
  });
}
