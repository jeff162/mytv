import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/home/reload_spinner_timing.dart';

void main() {
  var now = Duration.zero;
  late ReloadSpinnerTiming timing;

  setUp(() {
    now = Duration.zero;
    timing = ReloadSpinnerTiming(elapsed: () => now)..start();
  });

  test('a quick reload never shows the spinner', () {
    now = const Duration(milliseconds: 299);
    expect(timing.spinnerDue, isFalse);
    expect(timing.remainingVisible, Duration.zero);
  });

  test('a shown spinner stays up for the minimum time', () {
    now = const Duration(milliseconds: 300);
    expect(timing.spinnerDue, isTrue);
    timing.markShown();

    // The reload finishes just after the spinner appeared.
    now = const Duration(milliseconds: 350);
    expect(timing.remainingVisible, const Duration(milliseconds: 450));

    now = const Duration(milliseconds: 900);
    expect(timing.remainingVisible, Duration.zero);
  });

  test('the first time shown counts, and a new reload starts over', () {
    now = const Duration(milliseconds: 300);
    timing.markShown();
    now = const Duration(milliseconds: 600);
    timing.markShown();
    expect(timing.remainingVisible, const Duration(milliseconds: 200));

    timing.start();
    expect(timing.spinnerDue, isFalse);
    expect(timing.remainingVisible, Duration.zero);
  });
}
