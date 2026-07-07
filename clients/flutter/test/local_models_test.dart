import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  test('local source reads concern versions and defaults old rows to one', () {
    final oldRowSource = LocalSource.fromRow(const {
      'id': 'source-old',
      'profileId': 'profile-1',
      'name': 'Old Source',
      'type': 'streaming',
      'isActive': 1,
      'updatedAt': '2026-07-01T00:00:00.000Z',
    });

    expect(oldRowSource.detailsVersion, 1);
    expect(oldRowSource.availabilityVersion, 1);
    expect(oldRowSource.relationshipVersion, 1);

    final versionedSource = LocalSource.fromRow(const {
      'id': 'source-versioned',
      'profileId': 'profile-1',
      'name': 'Versioned Source',
      'type': 'streaming',
      'isActive': 0,
      'detailsVersion': 2,
      'availabilityVersion': 4,
      'relationshipVersion': 3,
      'updatedAt': '2026-07-01T00:00:00.000Z',
    });

    expect(versionedSource.detailsVersion, 2);
    expect(versionedSource.availabilityVersion, 4);
    expect(versionedSource.relationshipVersion, 3);
  });
}
