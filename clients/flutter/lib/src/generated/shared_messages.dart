// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin
// Generated from shared/messages.json by `npm run gen:shared-messages`.
// Do not edit by hand.

/// Messages worded the same by the server, the web app and Flutter.
abstract final class SharedMessages {
  static const shareInvalid = "Invalid format. Paste a valid MyTV bundle.";
  static const shareNewer =
      "This bundle is from a newer version of MyTV. Update MyTV to import it.";
  static const shareOlder =
      "This bundle is from an older version of MyTV that this version can't read. Ask the sender to update MyTV and send it again.";
  static const shareDamaged =
      "The bundle is corrupted and cannot be imported. Ask the sender to send it again.";
  static const shareOwn =
      "You generated this bundle, there is nothing to import.";
  static const shareUnknownMediaType =
      "The bundle contains an unknown Media Type. It may be from a more recent version. Update MyTV and try again.";
  static const shareUnknownSenderTemplate =
      "This recommendation is from {name}, who isn't in your Friend Network yet. Add them? After adding them, click Import again.";
  static String shareUnknownSender(Object name) =>
      shareUnknownSenderTemplate.replaceAll('{name}', '$name');
  static const friendSelf = "You cannot add yourself to your friend network.";
  static const friendExistsTemplate =
      "{name} is already in your Friend Network!";
  static String friendExists(Object name) =>
      friendExistsTemplate.replaceAll('{name}', '$name');
  static const backupOlder =
      "This backup is from an older version of MyTV and can't be restored.";
  static const backupNewer =
      "This backup was made by a newer version of MyTV. Update MyTV to restore it.";
  static const backupFormatUnknown = "This backup's format isn't recognized.";
  static const backupHashMissing =
      "Backup is missing its integrity hash — the file may have been modified.";
  static const backupHashMismatch =
      "Backup integrity check failed — the file may be corrupt or modified.";
  static const backupUnreadableTitle =
      "This backup holds a title MyTV can't read.";
  static const backupRatingInvalidTemplate =
      "This backup can't be restored: rating must be a whole number from 0 to {maxRating}.";
  static String backupRatingInvalid(Object maxRating) =>
      backupRatingInvalidTemplate.replaceAll('{maxRating}', '$maxRating');
  static const backupStatusInvalidTemplate =
      "This backup can't be restored: a show's status must be one of {statuses}.";
  static String backupStatusInvalid(Object statuses) =>
      backupStatusInvalidTemplate.replaceAll('{statuses}', '$statuses');
  static const deviceSetupTitle = "Set Up Another Device";
  static const deviceSetupScan =
      "Scan this code and follow the link to install the app.";
  static const deviceSetupWarning =
      "The browser will warn about this server. Continue past the warning to the page: MyTV has instructions on how to install the certificate.";
  static const deviceSetupAddress = "Server's address:";
  static const certificateChangedTitle = "Certificate changed";
  static const certificateChangedBody =
      "The server has a new certificate. Phones and other devices will not connect until they install the new certificate: use the QR code from Set Up Another Device to get them to connect so the new certificate can be loaded. In the unlikely case this is unexpected, investigate the cause before installing a new certificate.";
  static const certificateChangedAcknowledge = "Dismiss";
  static const protocolClientOlder =
      "This copy of MyTV is older than the server. Reload or update it to continue.";
  static const protocolServerOlder =
      "The MyTV server is older than this copy of MyTV. Update the server to continue.";
  static const needsServerTemplate =
      "You need to be connected to MyTV to {action}.";
  static String needsServer(Object action) =>
      needsServerTemplate.replaceAll('{action}', '$action');

  /// Every message as written in shared/messages.json, for the test that
  /// checks this file against it.
  static const templates = <String, String>{
    'shareInvalid': shareInvalid,
    'shareNewer': shareNewer,
    'shareOlder': shareOlder,
    'shareDamaged': shareDamaged,
    'shareOwn': shareOwn,
    'shareUnknownMediaType': shareUnknownMediaType,
    'shareUnknownSender': shareUnknownSenderTemplate,
    'friendSelf': friendSelf,
    'friendExists': friendExistsTemplate,
    'backupOlder': backupOlder,
    'backupNewer': backupNewer,
    'backupFormatUnknown': backupFormatUnknown,
    'backupHashMissing': backupHashMissing,
    'backupHashMismatch': backupHashMismatch,
    'backupUnreadableTitle': backupUnreadableTitle,
    'backupRatingInvalid': backupRatingInvalidTemplate,
    'backupStatusInvalid': backupStatusInvalidTemplate,
    'deviceSetupTitle': deviceSetupTitle,
    'deviceSetupScan': deviceSetupScan,
    'deviceSetupWarning': deviceSetupWarning,
    'deviceSetupAddress': deviceSetupAddress,
    'certificateChangedTitle': certificateChangedTitle,
    'certificateChangedBody': certificateChangedBody,
    'certificateChangedAcknowledge': certificateChangedAcknowledge,
    'protocolClientOlder': protocolClientOlder,
    'protocolServerOlder': protocolServerOlder,
    'needsServer': needsServerTemplate,
  };
}
