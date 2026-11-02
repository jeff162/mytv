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

  /// Creates the profile on the connected server, or on this device when
  /// there is none. [session] may say a server is connected after it has
  /// gone away, so a server that cannot be reached also means this device;
  /// the caller says so, and the user can add the profile to the server
  /// later. A server that answers with a refusal is an error, not a
  /// fallback.
  Future<({AppProfile profile, bool serverUnreachable})> createProfile(
    SessionBootstrapResult session, {
    required String name,
  }) async {
    final bootstrapService = bootstrapServiceProvider();
    AppProfile newProfile;
    var serverUnreachable = false;
    if (session.instanceId.isEmpty) {
      newProfile = await bootstrapService.createLocalProfile(name: name);
    } else {
      try {
        newProfile = await bootstrapService.createServerProfile(name: name);
      } on Object catch (error) {
        if (!TaskErrorPolicy.isLikelyOfflineError(error)) rethrow;
        newProfile = await bootstrapService.createLocalProfile(name: name);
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

  Future<void> renameLocalProfile(
    AppProfile profile, {
    required String name,
  }) async {
    await bootstrapServiceProvider().renameLocalProfile(
      profileId: profile.id,
      name: name,
    );
  }

  Future<void> addProfileToServer(AppProfile profile) async {
    await bootstrapServiceProvider().addProfileToServer(profile);
  }

  Future<bool> deleteLocalProfile(AppProfile profile) async {
    return bootstrapServiceProvider().deleteLocalProfile(profile.id);
  }
}
