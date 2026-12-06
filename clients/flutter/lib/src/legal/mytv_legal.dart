// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../generated/app_metadata.dart';

const myTvLicenseName = 'PolyForm Noncommercial 1.0.0';
const myTvLicenseUrl =
    'https://polyformproject.org/licenses/noncommercial/1.0.0';
const myTvRequiredNotice = 'Required Notice: Copyright 2026 Jeffrey Orlin';
const myTvDisplayVersion = 'v$myTvProductVersion';

/// `git describe` of the commit this build came from, passed in with
/// `--dart-define=MYTV_BUILD` by `npm run build:flutter` (see
/// scripts/build-stamp.js). Empty for a plain `flutter build` or `flutter run`.
const myTvBuildStamp = String.fromEnvironment('MYTV_BUILD');

const myTvApplicationLegalese =
    '$myTvRequiredNotice\n$myTvLicenseName\n$myTvLicenseUrl';

void registerMyTvLicense() {
  LicenseRegistry.addLicense(() async* {
    final licenseText = await rootBundle.loadString('assets/legal/LICENSE');
    yield LicenseEntryWithLineBreaks(<String>['MyTV'], licenseText);
  });
  // Roboto is an asset of the app (pubspec.yaml), not a package, so its
  // license is not among the ones Flutter lists on its own.
  LicenseRegistry.addLicense(() async* {
    final licenseText = await rootBundle.loadString(
      'assets/fonts/Roboto_LICENSE.txt',
    );
    yield LicenseEntryWithLineBreaks(<String>['Roboto'], licenseText);
  });
}
