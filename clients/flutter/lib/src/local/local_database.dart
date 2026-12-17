// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../config/client_config.dart';
import '../shows/show_payload_helper.dart';
import 'database_location.dart';
import 'local_models.dart';

class LocalDatabase {
  LocalDatabase._();

  static final LocalDatabase instance = LocalDatabase._();

  /// The schema `_createSchema` builds, and the oldest database
  /// `onUpgrade` can upgrade. The upgrade steps were reset here when MyTV
  /// went public: every device database before then held test data.
  static const int baselineSchemaVersion = 20;

  /// Bump this with each upgrade step added to `onUpgrade`, and give
  /// `_createSchema` the same change. When the API protocol goes up
  /// (`shared/protocol.json`), the step that goes with it converts the
  /// device's rows and its queued changes to the new shapes.
  static const int schemaVersion = 20;
  static const String _fileName = 'mytv_flutter_local.db';
  Database? _db;
  Future<void>? _initializing;

  Future<void> initialize() async {
    if (_db != null) return;
    if (_initializing != null) {
      return _initializing!;
    }

    _initializing = _initialize();
    try {
      await _initializing;
    } finally {
      _initializing = null;
    }
  }

  Future<void> _initialize() async {
    if (_db != null) return;

    final path = await prepareDatabasePath(_fileName);
    _db = await openDatabase(
      path,
      version: schemaVersion,
      onCreate: (db, version) async {
        await _createSchema(db);
      },
      // A database from before the baseline holds data from before MyTV
      // went public, which nothing upgrades any more, so it starts again
      // empty, as a new install does.
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < baselineSchemaVersion) {
          await _dropAll(db);
          await _createSchema(db);
          return;
        }
        // Each version after the baseline adds one step here:
        // if (oldVersion < N) { ... }
      },
    );
  }

  Future<void> _dropAll(Database db) async {
    final objects = await db.rawQuery(
      "SELECT type, name FROM sqlite_master WHERE type IN ('table', 'view') AND name NOT LIKE 'sqlite_%'",
    );
    for (final object in objects) {
      await db.execute('DROP ${object['type']} IF EXISTS "${object['name']}"');
    }
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS shows (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        title TEXT NOT NULL,
        service TEXT,
        status TEXT NOT NULL,
        isArchived INTEGER NOT NULL DEFAULT 0,
        updatedAt INTEGER NOT NULL,
        rawJson TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_shows_profile ON shows (profileId, updatedAt DESC)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sources (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        isActive INTEGER NOT NULL,
        networkName TEXT,
        aliasForSourceId TEXT,
        providedBySourceId TEXT,
        suspendedAt INTEGER,
        detailsVersion INTEGER NOT NULL DEFAULT 1,
        availabilityVersion INTEGER NOT NULL DEFAULT 1,
        relationshipVersion INTEGER NOT NULL DEFAULT 1,
        updatedAt INTEGER NOT NULL,
        rawJson TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sources_profile ON sources (profileId, updatedAt DESC)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS recommendations (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        title TEXT NOT NULL,
        notes TEXT,
        service TEXT,
        updatedAt INTEGER NOT NULL,
        rawJson TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recs_profile ON recommendations (profileId, updatedAt DESC)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS contacts (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        name TEXT NOT NULL,
        friendProfileId TEXT,
        updatedAt INTEGER NOT NULL,
        rawJson TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_contacts_profile ON contacts (profileId, updatedAt DESC)',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        operationId TEXT NOT NULL UNIQUE,
        profileId TEXT NOT NULL,
        entityType TEXT NOT NULL,
        entityId TEXT,
        action TEXT NOT NULL,
        payloadJson TEXT,
        createdAt INTEGER NOT NULL,
        appliedAt INTEGER,
        collisionJson TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_profile_created ON sync_queue (profileId, createdAt ASC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_queue_profile_entity ON sync_queue (profileId, entityType, entityId, appliedAt)',
    );

    await _createReceivedRecommendations(db);
    await _createSentRecommendations(db);
    await _createRecommenders(db);
    await _createEpisodeMarks(db);

    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL,
        updatedAt INTEGER NOT NULL
      )
    ''');
  }

  static const _mediaTypeColumn =
      "TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie'))";

  /// Version 6: the received record (see [LocalReceivedRecommendation]).
  Future<void> _createReceivedRecommendations(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS received_recommendations (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        contactId TEXT NOT NULL,
        friendProfileId TEXT NOT NULL,
        receivedAt INTEGER NOT NULL,
        tmdbId INTEGER,
        title TEXT,
        mediaType $_mediaTypeColumn
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_received_profile ON received_recommendations (profileId, friendProfileId)',
    );
  }

  /// Version 8: the sent record (see [LocalSentRecommendation]).
  Future<void> _createSentRecommendations(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sent_recommendations (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        friendProfileId TEXT NOT NULL,
        title TEXT NOT NULL,
        sentAt INTEGER NOT NULL,
        tmdbId INTEGER,
        mediaType $_mediaTypeColumn
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sent_profile ON sent_recommendations (profileId, friendProfileId)',
    );
  }

  /// Version 10: recommender rows (see [LocalRecommender]). The triggers
  /// do on the device what the server's do (`createRecommenderTriggers` in
  /// database-migrations.ts): deleting a show or recommendation deletes its
  /// rows, deleting a friend clears the link and keeps the name, and
  /// renaming a friend, or storing them again by id, renames their rows.
  /// Every device and the server
  /// apply the same deletes and renames, so this needs no syncing. A
  /// `REPLACE` does not fire them, so storing a pulled row again keeps its
  /// recommenders.
  Future<void> _createRecommenders(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS recommenders (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        parentKind TEXT NOT NULL,
        parentId TEXT NOT NULL,
        contactId TEXT,
        name TEXT NOT NULL,
        createdAt INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recommenders_parent ON recommenders (profileId, parentKind, parentId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_recommenders_contact ON recommenders (contactId)',
    );
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS recommenders_show_deleted AFTER DELETE ON shows BEGIN
        DELETE FROM recommenders WHERE parentKind = 'show' AND parentId = OLD.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS recommenders_recommendation_deleted AFTER DELETE ON recommendations BEGIN
        DELETE FROM recommenders WHERE parentKind = 'recommendation' AND parentId = OLD.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS recommenders_contact_deleted AFTER DELETE ON contacts BEGIN
        UPDATE recommenders SET contactId = NULL, name = OLD.name WHERE contactId = OLD.id;
      END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS recommenders_contact_renamed AFTER UPDATE OF name ON contacts BEGIN
        UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
      END
    ''');
    // A friend stored again by id (`upsertContact` replaces the row) is an
    // insert, not an update, and may carry a new name.
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS recommenders_contact_stored AFTER INSERT ON contacts BEGIN
        UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
      END
    ''');
  }

  /// Version 14: episode marks (see [LocalEpisodeMark]). The trigger is the
  /// server's (`createEpisodeMarkTriggers` in database-migrations.ts).
  Future<void> _createEpisodeMarks(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS episode_marks (
        id TEXT PRIMARY KEY,
        profileId TEXT NOT NULL,
        showId TEXT NOT NULL,
        seasonNumber INTEGER NOT NULL,
        episodeNumber INTEGER NOT NULL,
        state TEXT NOT NULL CHECK (state IN ('watched', 'skipped', 'unwatched', 'cleared')),
        tmdbEpisodeId INTEGER,
        updatedAt INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_episode_marks_profile ON episode_marks (profileId, showId)',
    );
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS episode_marks_show_deleted AFTER DELETE ON shows BEGIN
        DELETE FROM episode_marks WHERE showId = OLD.id;
      END
    ''');
  }

  Future<Database> _open() async {
    await initialize();
    return _db!;
  }

  /// The transaction [transaction] is running, or the database outside one.
  Future<DatabaseExecutor> _requireDb() async =>
      Zone.current[this] as Transaction? ?? await _open();

  /// Runs [body] in one transaction, so a change and the queued operation
  /// that sends it are stored together or not at all: a device killed
  /// between them otherwise keeps a create that never syncs, or a deleted
  /// row that comes back on the next pull.
  ///
  /// - Every method of this class called while [body] runs uses the
  ///   transaction, found through a zone value, so the methods need no
  ///   transaction argument. Called directly on the database instead, they
  ///   would wait for the transaction to end, and it for them.
  /// - Nested calls join the outermost transaction, which commits once; an
  ///   exception anywhere in it rolls all of it back.
  /// - [body] does local work only. Other database work waits while it
  ///   runs, so it never waits on the network, and it starts nothing that
  ///   outlives it, which would find the transaction closed.
  Future<T> transaction<T>(Future<T> Function() body) async {
    if (Zone.current[this] != null) return body();
    final db = await _open();
    return db.transaction((txn) => runZoned(body, zoneValues: {this: txn}));
  }

  /// [transaction], for a method here that needs the executor itself.
  Future<T> _inTransaction<T>(
    Future<T> Function(DatabaseExecutor txn) action,
  ) => transaction(() async => action(await _requireDb()));

  Future<void> upsertShow(LocalShow show) async {
    final db = await _requireDb();
    await db.insert(
      'shows',
      _showRow(show),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Writes [show] over the stored row with its id and profile, and adds
  /// nothing when there is none. Returns whether a row was written. For
  /// work that read the show a while ago, such as a TMDB refresh, which
  /// must not bring back a show deleted meanwhile.
  Future<bool> updateShowIfPresent(LocalShow show) async {
    final db = await _requireDb();
    final updated = await db.update(
      'shows',
      _showRow(show),
      where: 'id = ? AND profileId = ?',
      whereArgs: [show.id, show.profileId],
    );
    return updated > 0;
  }

  Map<String, Object?> _showRow(LocalShow show) => {
    'id': show.id,
    'profileId': show.profileId,
    'title': show.title,
    'service': show.service,
    'status': show.status,
    'isArchived': show.isArchived ? 1 : 0,
    'updatedAt': show.updatedAt,
    'rawJson': _withoutMarks(show.rawJson),
  };

  Future<void> upsertSource(LocalSource source) async {
    final db = await _requireDb();
    await db.insert(
      'sources',
      _sourceRow(source),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Map<String, Object?> _sourceRow(LocalSource source) => {
    'id': source.id,
    'profileId': source.profileId,
    'name': source.name,
    'type': source.type,
    'isActive': source.isActive ? 1 : 0,
    'networkName': source.networkName,
    'aliasForSourceId': source.aliasForSourceId,
    'providedBySourceId': source.providedBySourceId,
    'suspendedAt': source.suspendedAt,
    'detailsVersion': source.detailsVersion,
    'availabilityVersion': source.availabilityVersion,
    'relationshipVersion': source.relationshipVersion,
    'updatedAt': source.updatedAt,
    'rawJson': source.rawJson,
  };

  Future<void> upsertRecommendation(LocalRecommendation recommendation) async {
    final db = await _requireDb();
    await db.insert(
      'recommendations',
      _recommendationRow(recommendation),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Map<String, Object?> _recommendationRow(LocalRecommendation recommendation) =>
      {
        'id': recommendation.id,
        'profileId': recommendation.profileId,
        'title': recommendation.title,
        'notes': recommendation.notes,
        'service': recommendation.service,
        'updatedAt': recommendation.updatedAt,
        'rawJson': recommendation.rawJson,
      };

  /// Stores TMDB details in a recommendation's data and changes nothing
  /// else, `updatedAt` included, because they are cache data rather than a
  /// user edit. Returns false when the recommendation is gone.
  Future<bool> storeRecommendationTmdbData({
    required String id,
    required Map<String, Object?> tmdbData,
  }) async {
    return _inTransaction((txn) async {
      final rows = await txn.query(
        'recommendations',
        columns: ['rawJson'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final rawJson = rows.first['rawJson'] as String?;
      final decoded = rawJson == null || rawJson.isEmpty
          ? null
          : jsonDecode(rawJson);
      final payload = <String, Object?>{
        if (decoded is Map) ...decoded.cast<String, Object?>(),
        'tmdbData': tmdbData,
      };
      await txn.update(
        'recommendations',
        {'rawJson': jsonEncode(payload)},
        where: 'id = ?',
        whereArgs: [id],
      );
      return true;
    });
  }

  Future<void> upsertContact(LocalContact contact) async {
    final db = await _requireDb();
    await db.insert(
      'contacts',
      _contactRow(contact),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Map<String, Object?> _contactRow(LocalContact contact) => {
    'id': contact.id,
    'profileId': contact.profileId,
    'name': contact.name,
    'friendProfileId': contact.friendProfileId,
    'updatedAt': contact.updatedAt,
    'rawJson': contact.rawJson,
  };

  /// Stores the copy of a profile this device just joined, with [settings]
  /// (its sync cursor and generations), in one transaction: the device
  /// holds the whole profile and knows where it stands, or nothing changed.
  Future<void> storeJoinedProfile({
    required List<LocalShow> shows,
    required List<LocalSource> sources,
    required List<LocalRecommendation> recommendations,
    required List<LocalContact> contacts,
    required List<LocalReceivedRecommendation> received,
    required List<LocalSentRecommendation> sent,
    List<LocalRecommender> recommenders = const [],
    List<LocalEpisodeMark> episodeMarks = const [],
    required Map<String, String> settings,
  }) async {
    await _inTransaction((txn) async {
      final batch = txn.batch();
      void replace(String table, Map<String, Object?> row) => batch.insert(
        table,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      for (final show in shows) {
        replace('shows', _showRow(show));
      }
      for (final source in sources) {
        replace('sources', _sourceRow(source));
      }
      for (final recommendation in recommendations) {
        replace('recommendations', _recommendationRow(recommendation));
      }
      for (final contact in contacts) {
        replace('contacts', _contactRow(contact));
      }
      for (final receipt in received) {
        batch.insert(
          'received_recommendations',
          receipt.toRow(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final row in sent) {
        batch.insert(
          'sent_recommendations',
          row.toRow(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final row in recommenders) {
        batch.insert(
          'recommenders',
          row.toRow(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      for (final mark in episodeMarks) {
        replace('episode_marks', mark.toRow());
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final setting in settings.entries) {
        replace('app_settings', {
          'key': setting.key,
          'value': setting.value,
          'updatedAt': now,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  /// Adds a receipt. One already stored (a replayed sync, or a seed after
  /// the operation arrived) is left alone: receipts never change.
  Future<void> insertReceivedRecommendation(
    LocalReceivedRecommendation received,
  ) async {
    final db = await _requireDb();
    await db.insert(
      'received_recommendations',
      received.toRow(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<LocalReceivedRecommendation>> getReceivedRecommendations({
    required String profileId,
    required String friendProfileId,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'received_recommendations',
      where: 'profileId = ? AND friendProfileId = ?',
      whereArgs: [profileId, friendProfileId],
    );
    return rows.map(LocalReceivedRecommendation.fromRow).toList();
  }

  /// Adds a sent row. One already stored (a replayed sync, or a seed after
  /// the operation arrived) is left alone: sent rows never change.
  Future<void> insertSentRecommendation(LocalSentRecommendation sent) async {
    final db = await _requireDb();
    await db.insert(
      'sent_recommendations',
      sent.toRow(),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Future<List<LocalSentRecommendation>> getSentRecommendations({
    required String profileId,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'sent_recommendations',
      where: 'profileId = ?',
      whereArgs: [profileId],
      orderBy: 'sentAt ASC',
    );
    return rows.map(LocalSentRecommendation.fromRow).toList();
  }

  /// Adds a recommender row unless one with its id is stored: rows never
  /// change, and two devices adding the same person make the same id.
  /// Returns whether it was added.
  Future<bool> insertRecommender(LocalRecommender row) async {
    return _inTransaction((txn) async {
      final existing = await txn.query(
        'recommenders',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [row.id],
        limit: 1,
      );
      if (existing.isNotEmpty) return false;
      await txn.insert('recommenders', row.toRow());
      return true;
    });
  }

  /// The profile's recommender rows, oldest first; with [parentKind] and
  /// [parentId], one parent's.
  Future<List<LocalRecommender>> getRecommenders({
    required String profileId,
    String? parentKind,
    String? parentId,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'recommenders',
      where: parentKind == null
          ? 'profileId = ?'
          : 'profileId = ? AND parentKind = ? AND parentId = ?',
      whereArgs: parentKind == null
          ? [profileId]
          : [profileId, parentKind, parentId],
      orderBy: 'createdAt ASC, id ASC',
    );
    return rows.map(LocalRecommender.fromRow).toList();
  }

  /// Stores [mark] unless a newer edit of it is stored, or with [orEqual] off
  /// one as new. [force] replaces whatever is stored, for the server's copy.
  /// Returns whether it was stored.
  Future<bool> storeEpisodeMark(
    LocalEpisodeMark mark, {
    bool orEqual = true,
    bool force = false,
  }) => _inTransaction((txn) async {
    final existing = await txn.query(
      'episode_marks',
      columns: ['updatedAt', 'tmdbEpisodeId'],
      where: 'id = ?',
      whereArgs: [mark.id],
    );
    final storedAt = _asIntValue(existing.firstOrNull?['updatedAt']);
    if (!force && storedAt != null) {
      if (storedAt > mark.updatedAt) return false;
      if (storedAt == mark.updatedAt && !orEqual) return false;
    }
    await txn.insert('episode_marks', {
      ...mark.toRow(),
      'tmdbEpisodeId':
          mark.tmdbEpisodeId ?? existing.firstOrNull?['tmdbEpisodeId'],
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  });

  /// Stores an edit made on this device in one transaction: [show] as edited
  /// (when it changed), the [marks] that change with it, and the queued
  /// [operations] that send them, so none is left without the others. A
  /// mark is left out where an edit as new is stored, which the server
  /// refuses too.
  Future<void> storeLocalEdit({
    LocalShow? show,
    List<LocalEpisodeMark> marks = const [],
    required List<LocalSyncQueueItem> operations,
  }) async {
    await transaction(() async {
      if (show != null) await upsertShow(show);
      for (final mark in marks) {
        await storeEpisodeMark(mark, orEqual: false);
      }
      for (final item in operations) {
        await enqueueOperation(item);
      }
    });
  }

  /// The profile's episode marks, or one show's.
  Future<List<LocalEpisodeMark>> getEpisodeMarks({
    required String profileId,
    String? showId,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'episode_marks',
      where: showId == null ? 'profileId = ?' : 'profileId = ? AND showId = ?',
      whereArgs: [profileId, ?showId],
      orderBy: 'showId ASC, seasonNumber ASC, episodeNumber ASC',
    );
    return [
      for (final row in rows) ?LocalEpisodeMark.read(row, profileId: profileId),
    ];
  }

  /// A show as the rules read it: its payload with its marks. They are put in
  /// here and taken out when a show is stored or sent, so the table is their
  /// only copy.
  LocalShow _withMarks(LocalShow show, List<LocalEpisodeMark> marks) {
    if (marks.isEmpty) return show;
    return LocalShow(
      id: show.id,
      profileId: show.profileId,
      title: show.title,
      status: show.status,
      updatedAt: show.updatedAt,
      service: show.service,
      isArchived: show.isArchived,
      rawJson: jsonEncode({
        ...ShowPayloadHelper.decodeObjectMap(show.rawJson),
        'marks': [for (final mark in marks) mark.toRow()],
      }),
    );
  }

  String? _withoutMarks(String? rawJson) {
    if (rawJson == null || !rawJson.contains('"marks"')) return rawJson;
    final payload = ShowPayloadHelper.decodeObjectMap(rawJson);
    if (!payload.containsKey('marks')) return rawJson;
    return jsonEncode({...payload}..remove('marks'));
  }

  Future<void> deleteEntity({required String table, required String id}) async {
    final db = await _requireDb();
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  Future<Map<String, Object?>?> getEntityRow({
    required String table,
    required String id,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  Future<void> enqueueOperation(LocalSyncQueueItem item) async {
    final db = await _requireDb();
    await db.insert(
      'sync_queue',
      _queueRow(item),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  Map<String, Object?> _queueRow(LocalSyncQueueItem item) => {
    'operationId': item.operationId,
    'profileId': item.profileId,
    'entityType': item.entityType,
    'entityId': item.entityId,
    'action': item.action,
    'payloadJson': item.payloadJson,
    'createdAt': item.createdAt,
    'appliedAt': item.appliedAt,
  };

  /// The profile's queued changes, oldest first. [entityTypes] keeps only
  /// those types; [excludeEntityTypes] leaves those out; [excludeHeld]
  /// leaves out changes held for the user to decide, which a send must.
  /// Filtering here rather than after the [limit] matters: a batch of
  /// changes that cannot be sent must not hold back the ones behind it.
  Future<List<LocalSyncQueueItem>> getQueuedOperations({
    required String profileId,
    int? limit = 200,
    Set<String>? entityTypes,
    Set<String> excludeEntityTypes = const {},
    bool excludeHeld = false,
  }) async {
    final db = await _requireDb();
    final (where, whereArgs) = _queueFilter(
      profileId,
      entityTypes,
      excludeEntityTypes,
      excludeHeld: excludeHeld,
    );
    final rows = await db.query(
      'sync_queue',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'createdAt ASC',
      limit: limit,
    );
    return rows
        .map(
          (row) => LocalSyncQueueItem(
            operationId: row['operationId'] as String,
            profileId: row['profileId'] as String,
            entityType: row['entityType'] as String,
            entityId: row['entityId'] as String?,
            action: row['action'] as String,
            payloadJson: row['payloadJson'] as String?,
            createdAt: row['createdAt'] as int,
            appliedAt: row['appliedAt'] as int?,
            collisionJson: row['collisionJson'] as String?,
          ),
        )
        .toList();
  }

  /// Holds a queued change back for its user to decide, recording the
  /// collision, or updates the recorded collision of one already held.
  Future<void> holdQueuedOperation(
    String operationId, {
    required String collisionJson,
  }) async {
    final db = await _requireDb();
    await db.update(
      'sync_queue',
      {'collisionJson': collisionJson},
      where: 'operationId = ?',
      whereArgs: [operationId],
    );
  }

  /// Lets a held change be sent again, with [payloadJson] replacing what it
  /// sends when given.
  Future<void> releaseQueuedOperation(
    String operationId, {
    String? payloadJson,
  }) async {
    final db = await _requireDb();
    await db.update(
      'sync_queue',
      {'collisionJson': null, 'payloadJson': ?payloadJson},
      where: 'operationId = ?',
      whereArgs: [operationId],
    );
  }

  /// Replaces the queued changes [operationIds] with [replacement], in one
  /// transaction, so the row is never left with neither.
  Future<void> replaceQueuedOperations(
    List<String> operationIds,
    LocalSyncQueueItem replacement,
  ) async {
    await _inTransaction((txn) async {
      if (operationIds.isNotEmpty) {
        final placeholders = List.filled(operationIds.length, '?').join(',');
        await txn.delete(
          'sync_queue',
          where: 'operationId IN ($placeholders)',
          whereArgs: operationIds,
        );
      }
      await txn.insert('sync_queue', {
        'operationId': replacement.operationId,
        'profileId': replacement.profileId,
        'entityType': replacement.entityType,
        'entityId': replacement.entityId,
        'action': replacement.action,
        'payloadJson': replacement.payloadJson,
        'createdAt': replacement.createdAt,
        'appliedAt': replacement.appliedAt,
      });
    });
  }

  /// How many rows of the profile have changes held for the user to
  /// decide. All held changes for one row are decided together, so this is
  /// the number of decisions waiting.
  Future<int> countHeldRows({required String profileId}) async {
    final db = await _requireDb();
    final rows = await db.rawQuery(
      '''
      SELECT COUNT(DISTINCT entityType || ':' || IFNULL(entityId, '')) AS count
      FROM sync_queue
      WHERE profileId = ? AND collisionJson IS NOT NULL AND appliedAt IS NULL
      ''',
      [profileId],
    );
    return (rows.first['count'] as int?) ?? 0;
  }

  /// Replaces what a queued change sends.
  Future<void> updateQueuedOperationPayload(
    String operationId,
    String payloadJson,
  ) async {
    final db = await _requireDb();
    await db.update(
      'sync_queue',
      {'payloadJson': payloadJson},
      where: 'operationId = ?',
      whereArgs: [operationId],
    );
  }

  /// How many changes the profile has queued, filtered as
  /// [getQueuedOperations] filters them.
  Future<int> countQueuedOperations({
    required String profileId,
    Set<String>? entityTypes,
    Set<String> excludeEntityTypes = const {},
  }) async {
    final db = await _requireDb();
    final (where, whereArgs) = _queueFilter(
      profileId,
      entityTypes,
      excludeEntityTypes,
    );
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM sync_queue WHERE $where',
      whereArgs,
    );
    return (rows.first['count'] as int?) ?? 0;
  }

  (String, List<Object?>) _queueFilter(
    String profileId,
    Set<String>? entityTypes,
    Set<String> excludeEntityTypes, {
    bool excludeHeld = false,
  }) {
    String placeholders(Set<String> values) =>
        List.filled(values.length, '?').join(', ');
    final clauses = ['profileId = ?'];
    final args = <Object?>[profileId];
    if (entityTypes != null) {
      if (entityTypes.isEmpty) return ('0', const []);
      clauses.add('LOWER(entityType) IN (${placeholders(entityTypes)})');
      args.addAll(entityTypes);
    }
    if (excludeEntityTypes.isNotEmpty) {
      clauses.add(
        'LOWER(entityType) NOT IN (${placeholders(excludeEntityTypes)})',
      );
      args.addAll(excludeEntityTypes);
    }
    if (excludeHeld) clauses.add('collisionJson IS NULL');
    return (clauses.join(' AND '), args);
  }

  Future<void> markOperationsApplied(
    List<String> operationIds, {
    int? appliedAt,
  }) async {
    if (operationIds.isEmpty) return;
    final db = await _requireDb();
    final marksAt = appliedAt ?? DateTime.now().millisecondsSinceEpoch;
    final placeholders = List.filled(operationIds.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE sync_queue SET appliedAt = ? WHERE operationId IN ($placeholders)',
      <Object?>[marksAt, ...operationIds],
    );
  }

  Future<void> purgeAppliedOperations({required String profileId}) async {
    final db = await _requireDb();
    await db.delete(
      'sync_queue',
      where: 'profileId = ? AND appliedAt IS NOT NULL',
      whereArgs: [profileId],
    );
  }

  Future<void> deleteQueuedOperationsForEntity({
    required String profileId,
    required String entityType,
    required String entityId,
  }) async {
    final db = await _requireDb();
    await db.delete(
      'sync_queue',
      where:
          'profileId = ? AND entityId = ? AND (entityType = ? OR entityType = ?)',
      whereArgs: [profileId, entityId, entityType, '${entityType}s'],
    );
  }

  Future<bool> hasPendingOperationForEntity({
    required String profileId,
    required String entityType,
    required String entityId,
  }) async {
    final db = await _requireDb();
    final singular = entityType.endsWith('s')
        ? entityType.substring(0, entityType.length - 1)
        : entityType;
    final plural = singular.endsWith('s') ? singular : '${singular}s';
    final count =
        Sqflite.firstIntValue(
          await db.rawQuery(
            '''
            SELECT COUNT(*)
            FROM sync_queue
            WHERE profileId = ?
              AND entityId = ?
              AND appliedAt IS NULL
              AND (entityType = ? OR entityType = ?)
            ''',
            [profileId, entityId, singular, plural],
          ),
        ) ??
        0;
    return count > 0;
  }

  Future<bool> hasPendingDeleteOperationForEntity({
    required String profileId,
    required String entityType,
    required String entityId,
  }) async {
    final db = await _requireDb();
    final singular = entityType.endsWith('s')
        ? entityType.substring(0, entityType.length - 1)
        : entityType;
    final plural = singular.endsWith('s') ? singular : '${singular}s';
    final count =
        Sqflite.firstIntValue(
          await db.rawQuery(
            '''
            SELECT COUNT(*)
            FROM sync_queue
            WHERE profileId = ?
              AND entityId = ?
              AND appliedAt IS NULL
              AND (entityType = ? OR entityType = ?)
              AND LOWER(action) IN ('delete', 'remove', 'archive-delete')
            ''',
            [profileId, entityId, singular, plural],
          ),
        ) ??
        0;
    return count > 0;
  }

  /// Deletes every row of [profileId] in [table]: `shows`, `sources`,
  /// `recommendations` or `contacts`.
  Future<int> deleteProfileRows({
    required String table,
    required String profileId,
  }) async {
    const tables = {'shows', 'sources', 'recommendations', 'contacts'};
    if (!tables.contains(table)) {
      throw ArgumentError.value(table, 'table', 'not a profile data table');
    }
    final db = await _requireDb();
    return db.delete(table, where: 'profileId = ?', whereArgs: [profileId]);
  }

  /// Deletes everything this device holds for [profileId]: its rows in
  /// every profile table, its queued changes, and the settings kept for it,
  /// whose keys end in the profile's id or have it as a segment
  /// (`sync.lastCursor.<server>.<id>`, `pageFilter.<id>`,
  /// `sync.lastRejectedOperations.<id>.count`).
  Future<void> deleteAllProfileData(String profileId) async {
    await _inTransaction((txn) async {
      for (final table in const [
        'shows',
        'sources',
        'recommendations',
        'contacts',
        'sync_queue',
        'received_recommendations',
        'sent_recommendations',
        'recommenders',
        'episode_marks',
      ]) {
        await txn.delete(table, where: 'profileId = ?', whereArgs: [profileId]);
      }
      final escaped = profileId
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      await txn.delete(
        'app_settings',
        where: r"key LIKE ? ESCAPE '\' OR key LIKE ? ESCAPE '\'",
        whereArgs: ['%.$escaped', '%.$escaped.%'],
      );
    });
  }

  Future<int> deleteEntitiesNotIn({
    required String table,
    required String profileId,
    required Set<String> retainedIds,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      table,
      columns: ['id'],
      where: 'profileId = ?',
      whereArgs: [profileId],
    );
    var deleted = 0;
    for (final row in rows) {
      final id = row['id'] as String;
      if (retainedIds.contains(id)) continue;
      if (await hasPendingOperationForEntity(
        profileId: profileId,
        entityType: table,
        entityId: id,
      )) {
        continue;
      }
      deleted += await db.delete(table, where: 'id = ?', whereArgs: [id]);
    }
    return deleted;
  }

  Future<LocalEntityCounts> getCounts({required String profileId}) async {
    final db = await _requireDb();
    final shows =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM shows WHERE profileId = ?', [
            profileId,
          ]),
        ) ??
        0;
    final sources =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM sources WHERE profileId = ?',
            [profileId],
          ),
        ) ??
        0;
    final recs =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM recommendations WHERE profileId = ?',
            [profileId],
          ),
        ) ??
        0;
    final contacts =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM contacts WHERE profileId = ?',
            [profileId],
          ),
        ) ??
        0;
    final queued =
        Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM sync_queue WHERE profileId = ? AND appliedAt IS NULL',
            [profileId],
          ),
        ) ??
        0;

    return LocalEntityCounts(
      shows: shows,
      sources: sources,
      recommendations: recs,
      contacts: contacts,
      queuedOperations: queued,
    );
  }

  Future<List<LocalShow>> getShows({required String profileId}) async {
    final db = await _requireDb();
    final rows = await db.query(
      'shows',
      where: 'profileId = ?',
      whereArgs: [profileId],
      orderBy: 'updatedAt DESC',
    );
    final marks = <String, List<LocalEpisodeMark>>{};
    for (final mark in await getEpisodeMarks(profileId: profileId)) {
      (marks[mark.showId] ??= []).add(mark);
    }
    return [
      for (final show in rows.map(LocalShow.fromRow))
        _withMarks(show, marks[show.id] ?? const []),
    ];
  }

  Future<LocalShow?> getShow({
    required String profileId,
    required String id,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'shows',
      where: 'profileId = ? AND id = ?',
      whereArgs: [profileId, id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _withMarks(
      LocalShow.fromRow(rows.single),
      await getEpisodeMarks(profileId: profileId, showId: id),
    );
  }

  Future<List<LocalSource>> getSources({required String profileId}) async {
    final db = await _requireDb();
    final rows = await db.query(
      'sources',
      where: 'profileId = ?',
      whereArgs: [profileId],
      orderBy: 'updatedAt DESC',
    );
    return rows.map(LocalSource.fromRow).toList();
  }

  Future<LocalSource?> getSource({
    required String profileId,
    required String id,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'sources',
      where: 'profileId = ? AND id = ?',
      whereArgs: [profileId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : LocalSource.fromRow(rows.single);
  }

  Future<LocalRecommendation?> getRecommendation({
    required String profileId,
    required String id,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'recommendations',
      where: 'profileId = ? AND id = ?',
      whereArgs: [profileId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : LocalRecommendation.fromRow(rows.single);
  }

  Future<List<LocalRecommendation>> getRecommendations({
    required String profileId,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'recommendations',
      where: 'profileId = ?',
      whereArgs: [profileId],
      orderBy: 'updatedAt DESC',
    );
    return rows.map(LocalRecommendation.fromRow).toList();
  }

  Future<List<LocalContact>> getContacts({required String profileId}) async {
    final db = await _requireDb();
    final rows = await db.query(
      'contacts',
      where: 'profileId = ?',
      whereArgs: [profileId],
      orderBy: 'updatedAt DESC',
    );
    return rows.map(LocalContact.fromRow).toList();
  }

  Future<LocalContact?> getContact({
    required String profileId,
    required String id,
  }) async {
    final db = await _requireDb();
    final rows = await db.query(
      'contacts',
      where: 'profileId = ? AND id = ?',
      whereArgs: [profileId, id],
      limit: 1,
    );
    return rows.isEmpty ? null : LocalContact.fromRow(rows.single);
  }

  Future<String?> getSetting(String key) async {
    final db = await _requireDb();
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  Future<void> setSetting({required String key, required String value}) async {
    final db = await _requireDb();
    await db.insert('app_settings', {
      'key': key,
      'value': value,
      'updatedAt': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSetting(String key) async {
    final db = await _requireDb();
    await db.delete('app_settings', where: 'key = ?', whereArgs: [key]);
  }

  Future<ClientAppConfig> getClientConfig() async {
    final serverBaseUrl = await getSetting('server.baseUrl') ?? '';
    final useMdnsRaw = await getSetting('discovery.useMdns');
    final useMdns = useMdnsRaw == null
        ? ClientAppConfig.defaults.useMdnsDiscovery
        : (useMdnsRaw == '1' || useMdnsRaw.toLowerCase() == 'true');

    return ClientAppConfig(
      serverBaseUrl: serverBaseUrl,
      useMdnsDiscovery: useMdns,
    );
  }

  Future<void> saveClientConfig(ClientAppConfig config) async {
    await setSetting(key: 'server.baseUrl', value: config.serverBaseUrl);
    await setSetting(
      key: 'discovery.useMdns',
      value: config.useMdnsDiscovery ? 'true' : 'false',
    );
  }

  /// Closes the database and deletes it, for Clear Device Data in the web
  /// build, where the browser would otherwise keep the emptied file in its
  /// storage. The page reloads straight after; anything that opens the
  /// database meanwhile makes a new, empty one.
  Future<void> deleteFromDevice() async {
    final db = _db;
    _db = null;
    await db?.close();
    await deleteDatabase(await prepareDatabasePath(_fileName));
  }

  Future<void> resetAllData() async {
    await _inTransaction((txn) async {
      await txn.delete('shows');
      await txn.delete('sources');
      await txn.delete('recommendations');
      await txn.delete('contacts');
      await txn.delete('received_recommendations');
      await txn.delete('sent_recommendations');
      await txn.delete('recommenders');
      await txn.delete('episode_marks');
      await txn.delete('sync_queue');
      await txn.delete('app_settings');
    });
  }
}

int? _asIntValue(Object? value) => switch (value) {
  int() => value,
  num() => value.round(),
  _ => null,
};
