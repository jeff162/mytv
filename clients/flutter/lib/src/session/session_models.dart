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
    required this.householdAvailable,
  });

  static const defaults = AccountSettingsSnapshot(
    householdSources: false,
    enableAI: true,
    showRecommendations: true,
    householdAvailable: true,
  );

  final bool householdSources;
  final bool enableAI;
  final bool showRecommendations;
  final bool householdAvailable;

  factory AccountSettingsSnapshot.fromJson(Map<String, Object?> json) {
    return AccountSettingsSnapshot(
      householdSources: json['householdSources'] == true,
      enableAI: (json['enableAI'] as bool?) ?? true,
      showRecommendations: (json['showRecommendations'] as bool?) ?? true,
      householdAvailable: (json['householdAvailable'] as bool?) ?? true,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'householdSources': householdSources,
      'enableAI': enableAI,
      'showRecommendations': showRecommendations,
      'householdAvailable': householdAvailable,
    };
  }
}

class SessionBootstrapResult {
  const SessionBootstrapResult({
    required this.authorizationRequired,
    required this.accountId,
    required this.instanceId,
    required this.mdnsName,
    required this.profiles,
    required this.activeProfileId,
    this.serverName = 'MyTV',
    this.canProvideTmdbKey = false,
    this.accountSettings = AccountSettingsSnapshot.defaults,
  });

  final bool authorizationRequired;
  final String accountId;
  final String instanceId;
  final String? mdnsName;
  final List<AppProfile> profiles;
  final String? activeProfileId;
  final String serverName;
  final bool canProvideTmdbKey;
  final AccountSettingsSnapshot accountSettings;
}
