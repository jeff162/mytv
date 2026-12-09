// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../scheduler/task_error_policy.dart';
import 'session_bootstrap.dart';
import 'session_models.dart';

class SessionProfileService {
  SessionProfileService({required this.bootstrapServiceProvider});

  final SessionBootstrapService Function() bootstrapServiceProvider;

  AppProfile? activeProfileFor(
    SessionBootstrapResult session,
    String? activeProfileId,
  ) {
    if (activeProfileId == null) {
      return null;
    }

    for (final profile in session.profiles) {
      if (profile.id == activeProfileId) {
        return profile;
      }
    }

    return null;
  }

  Future<void> setActiveProfileId(String profileId) async {
    await bootstrapServiceProvider().setActiveProfileId(profileId);
  }

  /// Creates a profile on the connected server, or on this device when
  /// [private] or when there is no connection. [session] may say a server
  /// is connected after it has gone away, so a server that cannot be
  /// reached ([serverUnreachable]) also means this device. A profile made
  /// on this device without [private] waits to join the server and joins
  /// on the next sync that reaches it. A server that answers with a
  /// refusal is an error, not a fallback.
  Future<({AppProfile profile, bool serverUnreachable})> createProfile(
    SessionBootstrapResult session, {
    required String name,
    String? initials,
    String? color,
    bool private = false,
  }) async {
    final bootstrapService = bootstrapServiceProvider();
    Future<AppProfile> createLocal() => bootstrapService.createLocalProfile(
      name: name,
      initials: initials,
      color: color,
      private: private,
    );
    AppProfile newProfile;
    var serverUnreachable = false;
    if (private || session.instanceId.isEmpty) {
      newProfile = await createLocal();
    } else {
      try {
        newProfile = await bootstrapService.createServerProfile(
          name: name,
          initials: initials,
          color: color,
        );
      } on Object catch (error) {
        if (!TaskErrorPolicy.isLikelyOfflineError(error)) rethrow;
        newProfile = await createLocal();
        serverUnreachable = true;
      }
    }
    await bootstrapService.setActiveProfileId(newProfile.id);
    return (profile: newProfile, serverUnreachable: serverUnreachable);
  }

  Future<AppProfile> createLocalProfile({required String name}) async {
    final bootstrapService = bootstrapServiceProvider();
    final newProfile = await bootstrapService.createLocalProfile(name: name);
    await bootstrapService.setActiveProfileId(newProfile.id);
    return newProfile;
  }

  Future<AppProfile?> updateLocalProfile(
    AppProfile profile, {
    required String name,
    required String? initials,
    required String color,
    required bool private,
  }) {
    return bootstrapServiceProvider().updateLocalProfile(
      profileId: profile.id,
      name: name,
      initials: initials,
      color: color,
      private: private,
    );
  }

  /// Saves a server profile's name and picture here and queues them for
  /// its next sync; see [SessionBootstrapService.saveServerProfileEdit].
  Future<AppProfile> saveServerProfileEdit(
    AppProfile profile, {
    required String name,
    required String? initials,
    required String color,
  }) {
    return bootstrapServiceProvider().saveServerProfileEdit(
      profile: profile,
      name: name,
      initials: initials,
      color: color,
    );
  }

  /// See [SessionBootstrapService.removeProfileFromDevice].
  Future<void> removeProfileFromDevice(AppProfile profile) {
    return bootstrapServiceProvider().removeProfileFromDevice(profile.id);
  }
}
