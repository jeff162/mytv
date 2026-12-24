// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// The id the household source list is kept under, here and on the server
/// (`HOUSEHOLD_SOURCE_SCOPE_ID` in `server/sourceScope.ts`). It is synced as
/// its own log, as a profile is, but is no profile.
const householdSourceScopeId = '__household__';

class AppProfile {
  const AppProfile({
    required this.id,
    required this.name,
    this.initials,
    this.color,
    this.ownerKind = 'server',
    this.ownerDeviceId,
    this.ownerDeviceName,
    this.private = false,
    this.useHouseholdSources = false,
    this.householdJoinedAt,
    this.householdSourcesAside,
    this.searchForMatches = true,
  });

  final String id;
  final String name;

  /// The picture's fields (`profile_avatar.dart`): initials the user chose,
  /// or null to take them from the name, and six hex digits of color, or
  /// null for the default.
  final String? initials;
  final String? color;

  /// Who the profile belongs to: `server` (no device) or `device`, the
  /// device with [ownerDeviceId] and [ownerDeviceName]. Only that device
  /// can take a server profile local. A profile belongs to the device that
  /// made it until the web app gives it to another
  /// (`server/services/profileOwner.ts`).
  final String ownerKind;
  final String? ownerDeviceId;
  final String? ownerDeviceName;

  /// Kept on this device with nothing sent to a server, by the user's
  /// choice in the profile editor, or because the server lost it and this
  /// device kept it rather than publish it again on its own. A profile on
  /// this device alone that is not private is waiting to join the server,
  /// and joins on the next sync that reaches it
  /// ([SyncOrchestrator.joinWaitingProfiles]). A profile on the server is
  /// never private.
  final bool private;

  /// Whether the profile uses the household source list rather than its
  /// own, which it keeps to go back to (ADR-007). A private profile syncs
  /// that list too, and nothing else.
  final bool useHouseholdSources;

  /// When it started using the household list, for the leave dialog.
  final int? householdJoinedAt;

  /// With [useHouseholdSources], for a profile on this device alone: the id
  /// this device keeps its copy of a household list under once that list is
  /// gone, while the user has yet to say what to do with it
  /// (`setHouseholdSourcesAside`). The profile goes on using that copy, which
  /// is not synced.
  final String? householdSourcesAside;

  /// Search for Matches When Adding Shows.
  final bool searchForMatches;

  /// The id of the source list the profile uses here.
  String get sourceScopeId => useHouseholdSources
      ? householdSourcesAside ?? householdSourceScopeId
      : id;

  /// Whether the profile uses the household list as this device syncs it,
  /// rather than a copy set aside.
  bool get sharesHouseholdSources => sourceScopeId == householdSourceScopeId;

  factory AppProfile.fromJson(Map<String, Object?> json) {
    return AppProfile(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Unnamed',
      initials: json['initials'] as String?,
      color: json['color'] as String?,
      ownerKind: (json['ownerKind'] as String?) ?? 'server',
      ownerDeviceId: json['ownerDeviceId'] as String?,
      ownerDeviceName: json['ownerDeviceName'] as String?,
      private: json['private'] == true,
      // The server sends 0 and 1.
      useHouseholdSources: _flag(json['useHouseholdSources'], false),
      householdJoinedAt: (json['householdJoinedAt'] as num?)?.toInt(),
      householdSourcesAside: json['householdSourcesAside'] as String?,
      searchForMatches: _flag(json['searchForMatches'], true),
    );
  }

  static bool _flag(Object? value, bool fallback) => switch (value) {
    final bool flag => flag,
    final num number => number != 0,
    _ => fallback,
  };

  AppProfile withPrivate(bool private) => copyWith(private: private);

  AppProfile copyWith({
    String? name,
    String? initials,
    String? color,
    String? ownerDeviceName,
    bool? private,
    bool? useHouseholdSources,
    int? Function()? householdJoinedAt,
    String? Function()? householdSourcesAside,
    bool? searchForMatches,
  }) {
    return AppProfile(
      id: id,
      name: name ?? this.name,
      initials: initials ?? this.initials,
      color: color ?? this.color,
      ownerKind: ownerKind,
      ownerDeviceId: ownerDeviceId,
      ownerDeviceName: ownerDeviceName ?? this.ownerDeviceName,
      private: private ?? this.private,
      useHouseholdSources: useHouseholdSources ?? this.useHouseholdSources,
      householdJoinedAt: householdJoinedAt != null
          ? householdJoinedAt()
          : this.householdJoinedAt,
      householdSourcesAside: householdSourcesAside != null
          ? householdSourcesAside()
          : this.householdSourcesAside,
      searchForMatches: searchForMatches ?? this.searchForMatches,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'id': id,
      'name': name,
      'initials': initials,
      'color': color,
      'ownerKind': ownerKind,
      'ownerDeviceId': ownerDeviceId,
      'ownerDeviceName': ownerDeviceName,
      'private': private,
      'useHouseholdSources': useHouseholdSources,
      'householdJoinedAt': householdJoinedAt,
      'householdSourcesAside': ?householdSourcesAside,
      'searchForMatches': searchForMatches,
    };
  }
}

/// The server at this device's saved address answered with a different
/// install id from the one it last synced with: it was restored from
/// another system's backup, or the address now reaches another server.
class ServerIdentityChange {
  const ServerIdentityChange({
    required this.instanceId,
    required this.serverName,
  });

  /// The install id the address answered with.
  final String instanceId;
  final String serverName;
}

/// A profile that belonged to this device and is now unowned or belongs to
/// another device, as the server lists it, or as this device had it when
/// the new owner has since taken it local ([takenLocal]), which took it off
/// this device.
class ProfileGivenAway {
  const ProfileGivenAway(this.profile, {this.takenLocal = false});

  final AppProfile profile;
  final bool takenLocal;
}

class SessionBootstrapResult {
  const SessionBootstrapResult({
    required this.instanceId,
    required this.mdnsName,
    required this.profiles,
    required this.activeProfileId,
    this.serverProfiles = const <AppProfile>[],
    this.serverName = 'MyTV',
    this.canProvideTmdbKey = false,
    this.deviceOnlyProfileIds = const <String>{},
    this.waitingToJoinProfileIds = const <String>{},
    this.profilesRemovedFromServer = const <AppProfile>[],
    this.profilesGivenAway = const <ProfileGivenAway>[],
    this.serverIdentityChange,
  });

  final String instanceId;
  final String? mdnsName;

  /// This device's profiles: those added to it from the server, and those
  /// only on it. The chooser lists these.
  final List<AppProfile> profiles;

  /// Every profile on the server (the last one reached, when offline),
  /// whether or not this device has added it, for choosing one to add.
  final List<AppProfile> serverProfiles;
  final String? activeProfileId;
  final String serverName;
  final bool canProvideTmdbKey;

  /// Profiles that exist only on this device: not on the connected server
  /// (or the last one reached). They are not synced until added to it.
  final Set<String> deviceOnlyProfileIds;

  /// The device-only profiles that are not private, so join the server on
  /// the next sync that reaches it. The rest of [deviceOnlyProfileIds] are
  /// private.
  final Set<String> waitingToJoinProfileIds;

  /// Profiles this load found missing from the server and kept on this
  /// device instead, so the user can be told once.
  final List<AppProfile> profilesRemovedFromServer;

  /// Profiles that belonged to this device until the web app gave them to
  /// another device or left them unowned, found by this load, so the user
  /// can be told once.
  final List<ProfileGivenAway> profilesGivenAway;

  /// Set when this load stayed offline because the saved address answered
  /// as a different server, so the user can be asked whether to switch.
  final ServerIdentityChange? serverIdentityChange;
}
