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

const myTvApplicationLegalese =
    '$myTvRequiredNotice\n$myTvLicenseName\n$myTvLicenseUrl';

void registerMyTvLicense() {
  LicenseRegistry.addLicense(() async* {
    final licenseText = await rootBundle.loadString('assets/legal/LICENSE');
    yield LicenseEntryWithLineBreaks(<String>['MyTV'], licenseText);
  });
}
