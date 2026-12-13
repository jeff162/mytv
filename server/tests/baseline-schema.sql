-- The schema at BASELINE_SCHEMA_VERSION (database-migrations.ts), as a database
-- that version left it, for the tests that run the migrations from there.
-- Replace it when the baseline moves.

CREATE TABLE profiles (
      id TEXT PRIMARY KEY,
      accountId TEXT DEFAULT 'local',
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      originKind TEXT NOT NULL DEFAULT 'server',
      originDeviceId TEXT,
      originDeviceName TEXT,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)));

CREATE TABLE shows (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      title TEXT NOT NULL,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      currentSeason INTEGER DEFAULT 1,
      currentEpisode INTEGER DEFAULT 0,
      progressVersion INTEGER NOT NULL DEFAULT 1,
      status TEXT DEFAULT 'watching',
      posterUrl TEXT,
      nextEpisodeReleaseDate TEXT,
      lastAiredDate TEXT,
      totalSeasons INTEGER,
      totalEpisodes INTEGER,
      tmdbData TEXT,
      isArchived BOOLEAN DEFAULT 0,
      lastAcknowledgedEpisode TEXT,
      rating INTEGER,
      suggestToOthers INTEGER NOT NULL DEFAULT 0,
      comments TEXT,
      lastWatchedAt INTEGER,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      availableSince INTEGER,
      watchingSpecials INTEGER NOT NULL DEFAULT 0
    );

CREATE TABLE sources (
      id TEXT PRIMARY KEY,
      userId TEXT,
      profileId TEXT,
      name TEXT NOT NULL,
      type TEXT NOT NULL,
      isActive BOOLEAN DEFAULT 1,
      networkName TEXT,
      aliasForSourceId TEXT,
      providedBySourceId TEXT,
      suspendedAt INTEGER,
      detailsVersion INTEGER NOT NULL DEFAULT 1,
      availabilityVersion INTEGER NOT NULL DEFAULT 1,
      relationshipVersion INTEGER NOT NULL DEFAULT 1,
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      title TEXT NOT NULL,
      notes TEXT,
      service TEXT,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      posterUrl TEXT,
      tmdbData TEXT,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE contacts (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT,
      name TEXT NOT NULL,
      friendProfileId TEXT,
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE recommenders (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      parentKind TEXT NOT NULL,
      parentId TEXT NOT NULL,
      contactId TEXT,
      name TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE episode_marks (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      showId TEXT NOT NULL,
      seasonNumber INTEGER NOT NULL,
      episodeNumber INTEGER NOT NULL,
      state TEXT NOT NULL CHECK (state IN ('watched', 'skipped', 'unwatched', 'cleared')),
      tmdbEpisodeId INTEGER,
      updatedAt INTEGER NOT NULL
    );

CREATE TABLE received_recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      contactId TEXT NOT NULL,
      receivedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      friendProfileId TEXT,
      title TEXT
    );

CREATE TABLE sent_recommendations (
      id TEXT PRIMARY KEY,
      userId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      friendProfileId TEXT NOT NULL,
      mediaType TEXT NOT NULL DEFAULT 'tv' CHECK (mediaType IN ('tv', 'movie')),
      tmdbId INTEGER,
      title TEXT NOT NULL,
      sentAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE pending_recommendations (
      id TEXT PRIMARY KEY,
      senderProfileId TEXT NOT NULL,
      recipientProfileId TEXT NOT NULL,
      shows TEXT NOT NULL,
      sentAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE private_profiles (
      id TEXT PRIMARY KEY,
      accountId TEXT NOT NULL DEFAULT 'local',
      name TEXT NOT NULL,
      initials TEXT,
      color TEXT,
      originDeviceName TEXT,
      registeredAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE account_settings (
      accountId TEXT NOT NULL,
      key TEXT NOT NULL,
      value TEXT,
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      PRIMARY KEY (accountId, key)
    );

CREATE TABLE instance (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      instanceId TEXT NOT NULL,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      caddyRootSha256 TEXT
    );

CREATE TABLE sync_operations (
      sequence INTEGER PRIMARY KEY AUTOINCREMENT,
      operationId TEXT NOT NULL UNIQUE,
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      deviceId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT,
      action TEXT NOT NULL,
      payload TEXT,
      createdAt INTEGER NOT NULL,
      receivedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      appliedAt INTEGER,
      requestMethod TEXT,
      requestUrl TEXT
    );

CREATE TABLE sync_devices (
      deviceId TEXT NOT NULL,
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      name TEXT,
      lastPulledSequence INTEGER DEFAULT 0,
      createdAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      lastSeenAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      PRIMARY KEY (deviceId, accountId, profileId)
    );

CREATE TABLE sync_tombstones (
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      deletedAt INTEGER NOT NULL,
      operationId TEXT,
      PRIMARY KEY (accountId, profileId, entityType, entityId)
    );

CREATE TABLE sync_generations (
      accountId TEXT NOT NULL,
      scopeId TEXT NOT NULL,
      generation INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      PRIMARY KEY (accountId, scopeId)
    );

CREATE TABLE sync_log_floors (
      accountId TEXT NOT NULL,
      profileId TEXT NOT NULL,
      purgedThroughSequence INTEGER NOT NULL,
      updatedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER)),
      PRIMARY KEY (accountId, profileId)
    );

CREATE TABLE server_starts (
      number INTEGER PRIMARY KEY,
      id TEXT NOT NULL,
      startedAt INTEGER NOT NULL DEFAULT (CAST(ROUND(unixepoch('subsec') * 1000) AS INTEGER))
    );

CREATE TABLE sync_field_edits (
      profileId TEXT NOT NULL,
      entityType TEXT NOT NULL,
      entityId TEXT NOT NULL,
      field TEXT NOT NULL,
      editedAt INTEGER NOT NULL,
      PRIMARY KEY (profileId, entityType, entityId, field)
    );

CREATE INDEX idx_shows_user_updated ON shows (userId, updatedAt DESC);

CREATE INDEX idx_shows_user_status ON shows (userId, status);

CREATE INDEX idx_shows_user_archived ON shows (userId, isArchived);

CREATE INDEX idx_recommendations_user ON recommendations (userId, createdAt DESC);

CREATE INDEX idx_received_recommendations_user ON received_recommendations (userId);

CREATE INDEX idx_received_recommendations_profile ON received_recommendations (profileId, friendProfileId);

CREATE INDEX idx_sent_recommendations_profile ON sent_recommendations (profileId, friendProfileId);

CREATE INDEX idx_pending_recommendations_recipient ON pending_recommendations (recipientProfileId);

CREATE INDEX idx_contacts_profile ON contacts (profileId);

CREATE INDEX idx_sources_user ON sources (userId);

CREATE INDEX idx_sync_operations_profile_sequence ON sync_operations (accountId, profileId, sequence);

CREATE INDEX idx_sync_operations_device_sequence ON sync_operations (deviceId, sequence);

CREATE INDEX idx_sync_devices_profile ON sync_devices (accountId, profileId, lastSeenAt DESC);

CREATE INDEX idx_sync_tombstones_profile ON sync_tombstones (accountId, profileId, deletedAt DESC);

CREATE INDEX idx_recommenders_parent ON recommenders (profileId, parentKind, parentId);

CREATE INDEX idx_recommenders_contact ON recommenders (contactId);

CREATE INDEX idx_episode_marks_profile ON episode_marks (profileId, showId);

CREATE TRIGGER recommenders_show_deleted AFTER DELETE ON shows BEGIN
      DELETE FROM recommenders WHERE parentKind = 'show' AND parentId = OLD.id;
    END;

CREATE TRIGGER recommenders_recommendation_deleted AFTER DELETE ON recommendations BEGIN
      DELETE FROM recommenders WHERE parentKind = 'recommendation' AND parentId = OLD.id;
    END;

CREATE TRIGGER recommenders_contact_deleted AFTER DELETE ON contacts BEGIN
      UPDATE recommenders SET contactId = NULL, name = OLD.name WHERE contactId = OLD.id;
    END;

CREATE TRIGGER recommenders_contact_renamed AFTER UPDATE OF name ON contacts BEGIN
      UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
    END;

CREATE TRIGGER recommenders_contact_stored AFTER INSERT ON contacts BEGIN
      UPDATE recommenders SET name = NEW.name WHERE contactId = NEW.id;
    END;

CREATE TRIGGER episode_marks_show_deleted AFTER DELETE ON shows BEGIN
      DELETE FROM episode_marks WHERE showId = OLD.id;
    END;
