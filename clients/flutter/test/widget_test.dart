import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/main.dart';

void main() {
  test('app widget can be constructed', () {
    expect(const MyTvApp(), isA<StatelessWidget>());
  });
}
