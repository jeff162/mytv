import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/main.dart';

void main() {
  testWidgets('renders startup shell', (WidgetTester tester) async {
    await tester.pumpWidget(const MyTvApp());

    expect(find.text('Watch Now'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}
