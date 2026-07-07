import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/server/server_status_banner.dart';

void main() {
  testWidgets('server status banner is hidden without configured server', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ServerStatusBanner(serverBaseUrl: '', online: false),
        ),
      ),
    );

    expect(find.textContaining('offline'), findsNothing);
    expect(find.byType(SizedBox), findsOneWidget);
  });

  testWidgets('server status banner shows offline and online states', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              ServerStatusBanner(
                serverBaseUrl: 'http://mytv.local:3000',
                online: false,
              ),
              ServerStatusBanner(
                serverBaseUrl: 'http://living-room.local:3000',
                online: true,
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('http://mytv.local:3000 (offline)'), findsOneWidget);
    expect(find.text('http://living-room.local:3000 (online)'), findsOneWidget);
    expect(
      tester
          .widget<Container>(
            find
                .ancestor(
                  of: find.text('http://mytv.local:3000 (offline)'),
                  matching: find.byType(Container),
                )
                .first,
          )
          .alignment,
      Alignment.center,
    );
  });
}
