import '../local/local_database.dart';
import '../security/secure_settings_service.dart';
import '../session/session_bootstrap.dart';
import 'home_snapshot.dart';

class HomeSnapshotService {
  HomeSnapshotService({
    required this.database,
    required this.bootstrapService,
    required this.secureSettingsService,
  });

  final LocalDatabase database;
  final SessionBootstrapService bootstrapService;
  final SecureSettingsService secureSettingsService;

  Future<HomeSnapshot> load() async {
    await database.initialize();
    final session = await bootstrapService.bootstrap();
    final effectiveProfileId =
        session.activeProfileId ?? 'flutter-demo-profile';
    final counts = await database.getCounts(profileId: effectiveProfileId);
    final shows = await database.getShows(profileId: effectiveProfileId);
    final sources = await database.getSources(profileId: effectiveProfileId);
    final recommendations = await database.getRecommendations(
      profileId: effectiveProfileId,
    );
    final contacts = await database.getContacts(profileId: effectiveProfileId);
    final config = await database.getClientConfig();
    final tmdbApiKey = await secureSettingsService.readTmdbApiKey() ?? '';
    final tmdbWatchRegion =
        await database.getSetting('tmdb.watchRegion') ?? 'US';

    return HomeSnapshot(
      counts: counts,
      shows: shows,
      sources: sources,
      recommendations: recommendations,
      contacts: contacts,
      config: config,
      tmdbApiKey: tmdbApiKey,
      tmdbWatchRegion: tmdbWatchRegion,
      session: session,
    );
  }
}
