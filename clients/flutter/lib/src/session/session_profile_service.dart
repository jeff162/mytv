// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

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

  Future<AppProfile> createProfile(
    SessionBootstrapResult session, {
    required String name,
  }) async {
    final bootstrapService = bootstrapServiceProvider();
    final newProfile = session.instanceId.isEmpty
        ? await bootstrapService.createLocalProfile(name: name)
        : await bootstrapService.createServerProfile(name: name);
    await bootstrapService.setActiveProfileId(newProfile.id);
    return newProfile;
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

  Future<bool> deleteLocalProfile(AppProfile profile) async {
    return bootstrapServiceProvider().deleteLocalProfile(profile.id);
  }
}
