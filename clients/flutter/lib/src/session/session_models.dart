// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    this.avatar,
    this.originKind = 'server',
    this.originDeviceId,
    this.originDeviceName,
  });

  final String id;
  final String name;
  final String? avatar;
  final String originKind;
  final String? originDeviceId;
  final String? originDeviceName;

  factory AppProfile.fromJson(Map<String, Object?> json) {
    return AppProfile(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Unnamed',
      avatar: json['avatar'] as String?,
      originKind: (json['originKind'] as String?) ?? 'server',
      originDeviceId: json['originDeviceId'] as String?,
      originDeviceName: json['originDeviceName'] as String?,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'avatar': avatar,
      'originKind': originKind,
      'originDeviceId': originDeviceId,
      'originDeviceName': originDeviceName,
    };
  }
}

class AccountSettingsSnapshot {
  const AccountSettingsSnapshot({
    required this.householdSources,
    required this.enableAI,
    required this.showRecommendations,
  });

  static const defaults = AccountSettingsSnapshot(
    householdSources: false,
    enableAI: true,
    showRecommendations: true,
  );

  final bool householdSources;
  final bool enableAI;
  final bool showRecommendations;

  factory AccountSettingsSnapshot.fromJson(Map<String, Object?> json) {
    return AccountSettingsSnapshot(
      householdSources: json['householdSources'] == true,
      enableAI: (json['enableAI'] as bool?) ?? true,
      showRecommendations: (json['showRecommendations'] as bool?) ?? true,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'householdSources': householdSources,
      'enableAI': enableAI,
      'showRecommendations': showRecommendations,
    };
  }
}

class SessionBootstrapResult {
  const SessionBootstrapResult({
    required this.accountId,
    required this.instanceId,
    required this.mdnsName,
    required this.profiles,
    required this.activeProfileId,
    this.serverName = 'MyTV',
    this.canProvideTmdbKey = false,
    this.accountSettings = AccountSettingsSnapshot.defaults,
    this.deviceOnlyProfileIds = const <String>{},
    this.profilesRemovedFromServer = const <AppProfile>[],
  });

  final String accountId;
  final String instanceId;
  final String? mdnsName;
  final List<AppProfile> profiles;
  final String? activeProfileId;
  final String serverName;
  final bool canProvideTmdbKey;
  final AccountSettingsSnapshot accountSettings;

  /// Profiles that exist only on this device: not on the connected server
  /// (or the last one reached). They are not synced until added to it.
  final Set<String> deviceOnlyProfileIds;

  /// Profiles this load found missing from the server and kept on this
  /// device instead, so the user can be told once.
  final List<AppProfile> profilesRemovedFromServer;
}
