/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
// --- Core System Model ---
// This Express application operates in two distinct modes:
// 1. Firebase Mode: Uses Firebase Auth (when a valid firebase config exists in the UI).
// 2. Local Mode: Uses a local SQLite database (`mytv.db`) and a custom Profile system.
//    In this mode, "authentication" is simulated by passing the active profile's UUID
//    in the `x-user-id` header for all protected API calls.
// 
// When running locally, the server also attempts to announce itself on the local network 
// using mDNS (e.g., `mytv.local`) so that users can reach the UI from TVs or phones
// without knowing the specific IP address.

import express from "express";
import { createServer as createViteServer } from "vite";
import path from "path";
import { fileURLToPath } from "url";
import Database from "better-sqlite3";
import { GoogleGenAI, Type } from "@google/genai";
import dotenv from "dotenv";
import fs from "fs";
import crypto from "crypto";
import { Bonjour } from 'bonjour-service';
import mdns from 'multicast-dns';
import os from 'os';
import { applyMigrations } from "./database-migrations";

dotenv.config();

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const dbName = process.env.DB_NAME || "mytv.db";
const db = new Database(dbName);
db.pragma('journal_mode = WAL');
db.pragma('synchronous = NORMAL');
db.pragma('temp_store = MEMORY');
db.pragma('cache_size = -10000'); // 10MB cache

// Graceful shutdown to clean up WAL and SHM files
const handleGracefulShutdown = () => {
  console.log("Shutting down cleanly, closing database...");
  db.close();
  process.exit(0);
};

process.on("SIGINT", handleGracefulShutdown);
process.on("SIGTERM", handleGracefulShutdown);
process.on("SIGHUP", handleGracefulShutdown);

// Create cache directory
const CACHE_DIR = path.join(process.cwd(), 'cache');
if (!fs.existsSync(CACHE_DIR)) {
  fs.mkdirSync(CACHE_DIR);
}

function getLocalIp() {
  const interfaces = os.networkInterfaces();
  for (const name of Object.keys(interfaces)) {
    const ifaces = interfaces[name];
    if (!ifaces) continue;
    for (const iface of ifaces) {
      if (iface.family === 'IPv4' && !iface.internal) {
        return iface.address;
      }
    }
  }
  return '127.0.0.1';
}

db.exec(`
  CREATE TABLE IF NOT EXISTS profiles (
    id TEXT PRIMARY KEY,
    accountId TEXT DEFAULT 'local',
    name TEXT NOT NULL,
    avatar TEXT,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS shows (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    title TEXT NOT NULL,
    service TEXT,
    tmdbId INTEGER,
    currentSeason INTEGER DEFAULT 1,
    currentEpisode INTEGER DEFAULT 0,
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
    comments TEXT,
    lastWatchedAt DATETIME,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS sources (
    id TEXT PRIMARY KEY,
    userId TEXT,
    name TEXT NOT NULL,
    type TEXT NOT NULL,
    isActive BOOLEAN DEFAULT 1,
    networkName TEXT,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS recommendations (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    title TEXT NOT NULL,
    recommender TEXT,
    notes TEXT,
    service TEXT,
    tmdbId INTEGER,
    posterUrl TEXT,
    createdAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS contacts (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    name TEXT NOT NULL,
    profileId TEXT,
    secret TEXT,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP
  );

  CREATE TABLE IF NOT EXISTS show_recommenders (
    showId TEXT NOT NULL,
    contactId TEXT NOT NULL,
    PRIMARY KEY (showId, contactId)
  );

  CREATE TABLE IF NOT EXISTS recommendation_recommenders (
    recommendationId TEXT NOT NULL,
    contactId TEXT NOT NULL,
    PRIMARY KEY (recommendationId, contactId)
  );

  CREATE TABLE IF NOT EXISTS network_preferences (
    userId TEXT NOT NULL,
    networkName TEXT NOT NULL,
    serviceName TEXT NOT NULL,
    updatedAt DATETIME DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (userId, networkName)
  );

  CREATE INDEX IF NOT EXISTS idx_shows_user_updated ON shows (userId, updatedAt DESC);
  CREATE INDEX IF NOT EXISTS idx_shows_user_status ON shows (userId, status);
  CREATE INDEX IF NOT EXISTS idx_shows_user_archived ON shows (userId, isArchived);
  CREATE INDEX IF NOT EXISTS idx_recommendations_user ON recommendations (userId, createdAt DESC);
  CREATE INDEX IF NOT EXISTS idx_contacts_user ON contacts (userId);
  CREATE INDEX IF NOT EXISTS idx_sources_user ON sources (userId);
`);

function cleanupCachedImage(imageUrl?: string | null) {
  if (!imageUrl || !imageUrl.includes('/api/image-proxy')) return;
  // wait short time to ensure db transactions complete
  setTimeout(() => {
    try {
      const urlParam = new URLSearchParams(imageUrl.split('?')[1]).get('url');
      if (!urlParam) return;
      const hash = crypto.createHash('md5').update(urlParam).digest('hex');
      const ext = urlParam.split('.').pop()?.split('?')[0] || 'jpg';
      const fileName = `${hash}.${ext}`;
      const filePath = path.join(CACHE_DIR, fileName);
        
      if (!fs.existsSync(filePath)) return;

      const profileCnt = db.prepare("SELECT COUNT(*) as count FROM profiles WHERE avatar = ?").get(imageUrl) as any;
      if (profileCnt && profileCnt.count > 0) return;
      const showCnt = db.prepare("SELECT COUNT(*) as count FROM shows WHERE posterUrl = ?").get(imageUrl) as any;
      if (showCnt && showCnt.count > 0) return;
      const recCnt = db.prepare("SELECT COUNT(*) as count FROM recommendations WHERE posterUrl = ?").get(imageUrl) as any;
      if (recCnt && recCnt.count > 0) return;

      fs.unlinkSync(filePath);
    } catch (e) {
      console.error("Failed to cleanup image", imageUrl, e);
    }
  }, 100);
}

function runCacheSweep() {
  try {
    if (!fs.existsSync(CACHE_DIR)) return;
    const files = fs.readdirSync(CACHE_DIR);
    if (files.length === 0) return;

    // Get all valid image filenames based on the db
    const validFileNames = new Set<string>();

    const extractFileName = (url?: string | null) => {
      if (!url || !url.includes('/api/image-proxy')) return null;
      try {
        const urlParam = new URLSearchParams(url.split('?')[1]).get('url');
        if (!urlParam) return null;
        const hash = crypto.createHash('md5').update(urlParam).digest('hex');
        const ext = urlParam.split('.').pop()?.split('?')[0] || 'jpg';
        return `${hash}.${ext}`;
      } catch {
        return null;
      }
    };

    const shows: any[] = db.prepare("SELECT posterUrl FROM shows").all();
    const recs: any[] = db.prepare("SELECT posterUrl FROM recommendations").all();
    const profiles: any[] = db.prepare("SELECT avatar FROM profiles").all();
    
    shows.forEach(s => { const f = extractFileName(s.posterUrl); if (f) validFileNames.add(f); });
    recs.forEach(r => { const f = extractFileName(r.posterUrl); if (f) validFileNames.add(f); });
    profiles.forEach(p => { const f = extractFileName(p.avatar); if (f) validFileNames.add(f); });

    let deletedCount = 0;
    for (const file of files) {
      if (file.startsWith('.')) continue;

      if (!validFileNames.has(file)) {
        try {
          fs.unlinkSync(path.join(CACHE_DIR, file));
          deletedCount++;
        } catch (e) { }
      }
    }
    
    if (deletedCount > 0) {
      console.log(`🧹 Cache sweep removed ${deletedCount} orphaned images.`);
    }
  } catch (e) {
    console.error("Cache sweep failed", e);
  }
}

// Run sweep on startup for good measure
setTimeout(runCacheSweep, 5000);

if (process.env.LOCAL_DB_MODE === 'true') {
  const profileCount = db.prepare("SELECT COUNT(*) as count FROM profiles").get() as any;
  if (profileCount.count === 0) {
    console.log("No profiles found. Starting fresh.");
  }
}

applyMigrations(db);

const ai = new GoogleGenAI({ apiKey: process.env.GEMINI_API_KEY || "dummy" });

// --- Safe Dynamic UPDATE Construction ---
// PATCH endpoints accept partial updates and previously interpolated `req.body`
// keys directly into the SQL SET clause. Although parameter values were bound,
// column names were not, leaving room for a malicious client on the trusted LAN
// to append additional SET targets via crafted keys. We now filter keys against
// a per-table allow-list before building the SET clause. Unknown keys are
// dropped (and warned about in the log) rather than rejected outright, so that
// stale fields from older clients in the offline replay queue do not fail.
const SHOW_UPDATABLE_COLUMNS = new Set<string>([
  "title",
  "service",
  "tmdbId",
  "currentSeason",
  "currentEpisode",
  "status",
  "posterUrl",
  "nextEpisodeReleaseDate",
  "lastAiredDate",
  "totalSeasons",
  "totalEpisodes",
  "tmdbData",
  "isArchived",
  "lastAcknowledgedEpisode",
  "rating",
  "comments",
  "lastWatchedAt",
]);

const SOURCE_UPDATABLE_COLUMNS = new Set<string>([
  "name",
  "type",
  "isActive",
  "networkName",
]);

function buildUpdateClause(
  allowed: Set<string>,
  updates: Record<string, any>
): { setClause: string; values: any[] } | null {
  const keys = Object.keys(updates).filter((k) => allowed.has(k));
  const dropped = Object.keys(updates).filter((k) => !allowed.has(k));
  if (dropped.length > 0) {
    console.warn(`[DB] Dropped disallowed update keys: ${dropped.join(", ")}`);
  }
  if (keys.length === 0) return null;
  const setClause = keys.map((k) => `${k} = ?`).join(", ");
  const values = keys.map((k) => updates[k]);
  return { setClause, values };
}

async function startServer() {
  console.log("🚀 startServer() called");
  const app = express();
  const PORT = Number(process.env.PORT) || 3000;
  const isLocalDb = process.env.LOCAL_DB_MODE === 'true';

  // Security Model: This middleware extracts `x-user-id` to identify the user.
  // In Firebase mode, the client validates its own token and just passes the uid.
  // In Local mode, this is just the raw profile UUID. The server implicitly trusts
  // this ID, so "login" is just the client deciding which UUID it represents.
  const authMiddleware = (req: any, res: any, next: any) => {
    let accountId = req.headers['x-account-id'];
    let profileId = req.headers['x-profile-id'];
    
    // Some routes don't strictly require profileId
    const isProfileOptional = req.path === '/api/profiles' || req.path === '/api/config';

    if (process.env.LOCAL_DB_MODE === 'true' || accountId === 'local') {
      accountId = 'local';
      if (!profileId && !isProfileOptional) {
        const profile = db.prepare("SELECT id FROM profiles LIMIT 1").get() as any;
        profileId = profile?.id || 'primary-user';
      }
      
      req.accountId = accountId;
      req.profileId = profileId;
      return next();
    }
    
    if (!accountId && isProfileOptional) {
      return next();
    }

    if (!accountId) {
      console.log(`[AUTH] Unauthorized: No accountId found`);
      return res.status(401).json({ error: "Unauthorized" });
    }
    
    // In Firebase mode, accountId is the Firebase UID.
    // Ensure profile belongs to account.
    if (profileId && !isProfileOptional) {
      const profile = db.prepare("SELECT accountId FROM profiles WHERE id = ?").get(profileId) as any;
      if (!profile && req.method !== 'POST') {
           // We might not have created the profile yet if it's the very first request?
      } else if (profile && profile.accountId !== accountId) {
         return res.status(403).json({ error: "Forbidden: profile belongs to different account" });
      }
    }

    req.accountId = accountId;
    req.profileId = profileId;
    next();
  };

  if (isLocalDb) {
    const mdnsName = process.env.MDNS_NAME || 'mytv';
    const fullHost = `${mdnsName}.local`;

    try {
      const bonjour = new Bonjour();
      bonjour.publish({ 
        name: 'MyTV Tracker', 
        type: 'http', 
        port: PORT,
        host: fullHost
      });

      const ip = getLocalIp();
      const m = mdns({
        interface: ip, // Bind specifically to the primary network interface
      });
      
      m.on('query', (query) => {
        const namesToMatch = [fullHost, `${fullHost}.`, mdnsName, `${mdnsName}.`].map(n => n.toLowerCase());
        const matchedQuestion = query.questions.find(q => namesToMatch.includes(q.name.toLowerCase()));
        
        if (matchedQuestion) {
          m.respond({
            answers: [{
              name: matchedQuestion.name, 
              type: 'A',
              ttl: 120,
              data: ip
            }]
          });
        }
      });

      console.log(`📡 Local network discovery active:`);
      console.log(`   - Hostname: http://${fullHost}:${PORT}`);
      console.log(`   - IP Address: http://${ip}:${PORT}`);
    } catch (e) {
      console.warn('Could not start mDNS discovery:', e);
    }
  }

  app.use(express.json({ limit: '50mb' }));
  
  app.use('/cache', express.static(CACHE_DIR));

  app.get("/api/sources", authMiddleware, (req: any, res) => {
    try {
      const sources = db.prepare("SELECT * FROM sources WHERE profileId = ? ORDER BY name ASC").all(req.profileId);
      res.json(sources);
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  app.post("/api/sources", authMiddleware, (req: any, res) => {
    const { name, type, isActive, networkName } = req.body;

    try {
      const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?)").get(req.profileId, name.trim());
      if (existing) {
        return res.status(400).json({ error: `Source "${name}" already exists.` });
      }

      const id = crypto.randomUUID();
      db.prepare("INSERT INTO sources (id, userId, profileId, name, type, isActive, networkName) VALUES (?, ?, ?, ?, ?, ?, ?)")
        .run(id, req.accountId, req.profileId, name, type, isActive ?? 1, networkName || null);
      res.json({ id, name, type, isActive: isActive ?? 1, networkName });
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  app.patch("/api/sources/:id", authMiddleware, (req: any, res) => {
    const { id } = req.params;
    const updates = req.body;
    const keys = Object.keys(updates);
    if (keys.length === 0) return res.json({ status: "no updates" });
    
    if (updates.name) {
      const existing = db.prepare("SELECT id FROM sources WHERE profileId = ? AND LOWER(name) = LOWER(?) AND id != ?").get(req.profileId, updates.name.trim(), id);
      if (existing) {
        return res.status(400).json({ error: `Source "${updates.name}" already exists.` });
      }
      updates.name = updates.name.trim();
    }
    
    try {
      const built = buildUpdateClause(SOURCE_UPDATABLE_COLUMNS, updates);
      if (!built) return res.json({ status: "no updates" });
      const stmt = db.prepare(`UPDATE sources SET ${built.setClause}, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?`);
      stmt.run(...built.values, id, req.profileId);
      res.json({ status: "updated" });
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  app.delete("/api/sources/:id", authMiddleware, (req: any, res) => {
    const { id } = req.params;
    try {
      let result = db.prepare("DELETE FROM sources WHERE id = ? AND profileId = ?").run(id, req.profileId);
      
      if (result.changes === 0 && process.env.LOCAL_DB_MODE === 'true') {
        result = db.prepare("DELETE FROM sources WHERE id = ?").run(id);
      }

      res.json({ status: "deleted", changes: result.changes });
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  // Image Proxy for Local Caching
  // Context: Some streaming APIs (like TMDB) have CORS restrictions or
  // we might want the app to work fully offline once data is grabbed.
  // The client uses `/api/image-proxy?url=...` instead of raw URLs to ensure
  // posters are proxied through the server and cached locally on the filesystem.
  app.get("/api/image-proxy", async (req, res) => {
    const { url } = req.query;
    if (!url || typeof url !== 'string') return res.status(400).send("URL required");

    // Avoid double-proxying or relative URLs which fetch() can't handle
    if (!url.startsWith('http')) {
      return res.redirect(url);
    }

    const hash = crypto.createHash('md5').update(url).digest('hex');
    
    // Safety check for extension to avoid path traversal or invalid filenames
    let ext = 'jpg';
    try {
      const urlObj = new URL(url);
      const pathParts = urlObj.pathname.split('.');
      if (pathParts.length > 1) {
        const lastPart = pathParts.pop()?.split('?')[0];
        if (lastPart && lastPart.length <= 5 && /^[a-zA-Z0-9]+$/.test(lastPart)) {
          ext = lastPart;
        }
      }
      
      // Special logic for common image formats without dots in path
      if (url.toLowerCase().includes('/svg')) ext = 'svg';
      if (url.toLowerCase().includes('/png')) ext = 'png';
      if (url.toLowerCase().includes('/jpg') || url.toLowerCase().includes('/jpeg')) ext = 'jpg';
    } catch (e) {
      // Fallback to jpg if URL parsing fails
    }

    const fileName = `${hash}.${ext}`;
    const filePath = path.join(CACHE_DIR, fileName);

    if (fs.existsSync(filePath)) {
      return res.sendFile(filePath);
    }

    try {
      const response = await fetch(url);
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const buffer = Buffer.from(await response.arrayBuffer());
      fs.writeFileSync(filePath, buffer);
      res.sendFile(filePath);
    } catch (e) {
      console.error(`Image proxy failed for ${url}:`, e);
      res.redirect(url); // Fallback to original URL
    }
  });

  app.get("/api/config", (req, res) => {
    res.json({
      localDbMode: process.env.LOCAL_DB_MODE === 'true',
      hasTmdb: !!process.env.TMDB_API_KEY
    });
  });

  // Profile Avatar Initials
  // Generates up to 2 uppercase initials from a given name. This is used as the 'seed'
  // for DiceBear SVG avatars when creating or updating local profiles.
  function getInitials(name: string) {
    return name
      .split(' ')
      .filter(Boolean)
      .map(word => word[0].toUpperCase())
      .join('')
      .slice(0, 2);
  }

  app.get("/api/profiles", (req: any, res) => {
    const accountId = req.headers['x-account-id'] || 'local';
    const profiles = db.prepare("SELECT * FROM profiles WHERE accountId = ? ORDER BY name ASC").all(accountId);
    res.json(profiles);
  });

  app.post("/api/profiles", (req: any, res) => {
    const accountId = req.headers['x-account-id'] || 'local';
    const { name, avatar } = req.body;
    
    const existing = db.prepare("SELECT id FROM profiles WHERE accountId = ? AND LOWER(name) = LOWER(?)").get(accountId, name.trim());
    if (existing) {
      return res.status(400).json({ error: `Profile "${name}" already exists.` });
    }

    const id = crypto.randomUUID();
    const bgColors = ["ad1457", "6a1b9a", "283593", "0277bd", "00695c", "2e7d32", "ef6c00", "37474f"];
    const randomColor = bgColors[Math.floor(Math.random() * bgColors.length)];
    const initials = getInitials(name);
    const avatarUrl = avatar || `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(initials)}&backgroundColor=${randomColor}`;
    const avatarProxy = avatarUrl.includes('/api/image-proxy') ? avatarUrl : `/api/image-proxy?url=${encodeURIComponent(avatarUrl)}`;
    db.prepare("INSERT INTO profiles (id, accountId, name, avatar) VALUES (?, ?, ?, ?)").run(id, accountId, name.trim(), avatarProxy);
    res.json({ id, name: name.trim(), avatar: avatarProxy });
  });

  app.patch("/api/profiles/:id", authMiddleware, (req: any, res) => {
    const { name, avatar, initials } = req.body;
    const { id } = req.params;
    
    // Only verify account owner:
    const profile = db.prepare("SELECT accountId, name, avatar FROM profiles WHERE id = ?").get(id) as any;
    if (!profile || profile.accountId !== req.accountId) {
      return res.status(403).json({ error: "Forbidden" });
    }
    
    const updates: any[] = [];
    const fields: string[] = [];
    
    if (name) {
      const existing = db.prepare("SELECT id FROM profiles WHERE accountId = ? AND LOWER(name) = LOWER(?) AND id != ?").get(profile.accountId, name.trim(), id);
      if (existing) {
        return res.status(400).json({ error: `Profile "${name}" already exists.` });
      }
      fields.push("name = ?");
      updates.push(name.trim());
    }
    
    let newAvatarProxy: string | null = null;
    if (avatar) {
      newAvatarProxy = avatar.includes('/api/image-proxy') ? avatar : `/api/image-proxy?url=${encodeURIComponent(avatar)}`;
      fields.push("avatar = ?");
      updates.push(newAvatarProxy);
    } else if (initials || (name && name !== profile.name)) {
      // If initials provided OR name changed without specific initials, update the avatar
      const bgColors = ["ad1457", "6a1b9a", "283593", "0277bd", "00695c", "2e7d32", "ef6c00", "37474f"];
      const color = bgColors[Math.floor(Math.random() * bgColors.length)];
      
      // Use provided initials, or calculate from new/existing name
      let finalInitials = initials;
      if (!finalInitials && name) {
        finalInitials = getInitials(name);
      }
      
      if (finalInitials) {
        const avatarUrl = `https://api.dicebear.com/7.x/initials/svg?seed=${encodeURIComponent(finalInitials)}&backgroundColor=${color}`;
        newAvatarProxy = `/api/image-proxy?url=${encodeURIComponent(avatarUrl)}`;
        fields.push("avatar = ?");
        updates.push(newAvatarProxy);
      }
    }
    
    if (fields.length === 0) return res.status(400).json({ error: "No fields to update" });
    
    const stmt = db.prepare(`UPDATE profiles SET ${fields.join(", ")} WHERE id = ?`);
    stmt.run(...updates, id);
    
    if (newAvatarProxy && profile.avatar && profile.avatar !== newAvatarProxy) {
      cleanupCachedImage(profile.avatar);
    }
    
    const updated = db.prepare("SELECT * FROM profiles WHERE id = ?").get(id);
    res.json(updated);
  });

  app.delete("/api/profiles/:id", authMiddleware, (req: any, res) => {
    const { id } = req.params;
    const profile = db.prepare("SELECT accountId, avatar FROM profiles WHERE id = ?").get(id) as any;
    if (!profile || profile.accountId !== req.accountId) {
      return res.status(403).json({ error: "Forbidden" });
    }

    const shows = db.prepare("SELECT posterUrl FROM shows WHERE profileId = ?").all(id) as any[];
    const recs = db.prepare("SELECT posterUrl FROM recommendations WHERE profileId = ?").all(id) as any[];
    const imagesToClean = [profile.avatar, ...shows.map(s => s.posterUrl), ...recs.map(r => r.posterUrl)].filter(Boolean);

    db.prepare("DELETE FROM shows WHERE profileId = ?").run(id);
    db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(id);
    db.prepare("DELETE FROM profiles WHERE id = ?").run(id);
    
    imagesToClean.forEach(cleanupCachedImage);
    
    res.json({ success: true });
  });

  app.post("/api/shows/refresh", authMiddleware, async (req: any, res) => {
    const tmdbKey = process.env.TMDB_API_KEY;
    if (!tmdbKey) return res.status(400).json({ error: "TMDB API Key not configured" });

    const shows = db.prepare("SELECT id, tmdbId, title FROM shows WHERE profileId = ? AND tmdbId IS NOT NULL").all(req.profileId) as any[];
    
    let updatedCount = 0;
    for (const show of shows) {
      try {
        const detailsRes = await fetch(`https://api.themoviedb.org/3/tv/${show.tmdbId}?api_key=${tmdbKey}&language=en-US`);
        if (!detailsRes.ok) continue;
        
        const details: any = await detailsRes.json();
        const nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
        const lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
        const rawPosterUrl = details.poster_path ? `https://image.tmdb.org/t/p/w500${details.poster_path}` : null;
        const posterUrl = rawPosterUrl ? `/api/image-proxy?url=${encodeURIComponent(rawPosterUrl)}` : null;
        const service = details.networks && details.networks.length > 0 ? details.networks[0].name : null;
        
        const detailsWithSuggestion = {
          ...details,
          service: service
        };

        const updateStmt = db.prepare(`
          UPDATE shows 
          SET 
            nextEpisodeReleaseDate = COALESCE(?, nextEpisodeReleaseDate),
            lastAiredDate = COALESCE(?, lastAiredDate),
            totalSeasons = COALESCE(?, totalSeasons),
            totalEpisodes = COALESCE(?, totalEpisodes),
            tmdbData = COALESCE(?, tmdbData),
            posterUrl = COALESCE(?, posterUrl),
            service = COALESCE(?, service),
            updatedAt = CURRENT_TIMESTAMP
          WHERE id = ?
        `);
        updateStmt.run(nextEpisodeDate, lastAiredDate, details.number_of_seasons, details.number_of_episodes, JSON.stringify(detailsWithSuggestion), posterUrl, service, show.id);
        updatedCount++;
      } catch (e) {
        console.error(`Failed to refresh show ${show.title}:`, e);
      }
    }

    res.json({ success: true, updatedCount });
  });

  app.get("/api/shows", authMiddleware, (req: any, res) => {
    const shows = db.prepare("SELECT * FROM shows WHERE profileId = ? ORDER BY updatedAt DESC").all(req.profileId);
    res.json(shows);
  });

  app.post("/api/shows", authMiddleware, (req: any, res) => {
    const { title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments } = req.body;
    const id = crypto.randomUUID();
    const posterProxy = (posterUrl && !posterUrl.includes('/api/image-proxy')) 
      ? `/api/image-proxy?url=${encodeURIComponent(posterUrl)}` 
      : (posterUrl || '');
    
    const stmt = db.prepare(`
      INSERT INTO shows (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(id, req.accountId, req.profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterProxy, nextEpisodeReleaseDate, lastAiredDate || null, totalSeasons || null, totalEpisodes || null, tmdbData ? JSON.stringify(tmdbData) : null, isArchived ? 1 : 0, lastAcknowledgedEpisode || null, rating || null, comments || null);
    res.json({ id, ...req.body, posterUrl: posterProxy });
  });

  app.patch("/api/shows/:id", authMiddleware, (req: any, res) => {
    const { id } = req.params;
    const updates = req.body;
    
    // If updating progress OR archiving, also update lastWatchedAt
    if (updates.currentEpisode !== undefined || updates.currentSeason !== undefined || updates.isArchived === 1) {
      if (!updates.lastWatchedAt) {
        updates.lastWatchedAt = new Date().toISOString();
      }
    }

    const built = buildUpdateClause(SHOW_UPDATABLE_COLUMNS, updates);
    if (!built) return res.json({ success: true, status: "no updates" });
    const stmt = db.prepare(`UPDATE shows SET ${built.setClause}, updatedAt = CURRENT_TIMESTAMP WHERE id = ? AND profileId = ?`);
    stmt.run(...built.values, id, req.profileId);
    res.json({ success: true });
  });

  app.delete("/api/shows/:id", authMiddleware, (req: any, res) => {
    const show: any = db.prepare("SELECT posterUrl FROM shows WHERE id = ?").get(req.params.id);
    db.prepare("DELETE FROM shows WHERE id = ? AND profileId = ?").run(req.params.id, req.profileId);
    
    if (show && show.posterUrl) {
      cleanupCachedImage(show.posterUrl);
    }
    
    res.json({ success: true });
  });

  app.get("/api/recommendations", authMiddleware, (req: any, res) => {
    const recs = db.prepare("SELECT * FROM recommendations WHERE profileId = ? ORDER BY createdAt DESC").all(req.profileId);
    res.json(recs);
  });

  app.post("/api/recommendations", authMiddleware, (req: any, res) => {
    const { title, recommender, notes, service, tmdbId, posterUrl } = req.body;
    const id = crypto.randomUUID();
    const stmt = db.prepare(`
      INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    `);
    stmt.run(id, req.accountId, req.profileId, title, recommender, notes, service, tmdbId || null, posterUrl || null);
    res.json({ id, ...req.body });
  });

  app.delete("/api/recommendations/:id", authMiddleware, (req: any, res) => {
    const rec: any = db.prepare("SELECT posterUrl FROM recommendations WHERE id = ?").get(req.params.id);
    db.prepare("DELETE FROM recommendations WHERE id = ? AND profileId = ?").run(req.params.id, req.profileId);
    if (rec && rec.posterUrl) {
      cleanupCachedImage(rec.posterUrl);
    }
    res.json({ success: true });
  });

  app.get("/api/contacts/suggestions", authMiddleware, (req: any, res) => {
    // Collect specific comma-separated names from recommendations' recommender column
    // that don't match any existing contact
    const recs = db.prepare("SELECT recommender FROM recommendations WHERE profileId = ? AND recommender IS NOT NULL AND recommender != ''").all(req.profileId) as any[];
    const contacts = db.prepare("SELECT name FROM contacts WHERE userId = ?").all(req.accountId) as any[];
    
    const existingNames = new Set(contacts.map(c => c.name.toLowerCase().trim()));
    const suggestions = new Set<string>();

    recs.forEach(r => {
      const names = r.recommender.split(',').map((n: string) => n.trim()).filter((n: string) => n);
      names.forEach((name: string) => {
        if (name && !existingNames.has(name.toLowerCase())) {
          suggestions.add(name);
        }
      });
    });

    res.json(Array.from(suggestions).sort());
  });

  app.get("/api/contacts", authMiddleware, (req: any, res) => {
    const contacts = db.prepare("SELECT * FROM contacts WHERE userId = ? ORDER BY name ASC").all(req.accountId);
    res.json(contacts);
  });

  app.post("/api/contacts", authMiddleware, (req: any, res) => {
    const { name, profileId, secret } = req.body; // Here `profileId` is the remote contact's profile ID
    const id = crypto.randomUUID();
    db.prepare("INSERT INTO contacts (id, userId, name, profileId, secret) VALUES (?, ?, ?, ?, ?)")
      .run(id, req.accountId, name, profileId, secret);
    res.json({ id, name, profileId, secret });
  });

  app.delete("/api/contacts/:id", authMiddleware, (req: any, res) => {
    db.prepare("DELETE FROM contacts WHERE id = ? AND userId = ?").run(req.params.id, req.accountId);
    res.json({ success: true });
  });

  // Sharing Logic
  app.post("/api/share/bundle", authMiddleware, (req: any, res) => {
    const { showIds, mySecret } = req.body;
    
    try {
      if (!mySecret) {
        return res.status(400).json({ error: "No shared secret available to generate bundle." });
      }

      const placeholders = showIds.map(() => '?').join(',');
      const shows = db.prepare(`SELECT title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE id IN (${placeholders}) AND profileId = ?`)
        .all(...showIds, req.profileId) as any[];

      const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as any;
      const senderName = req.body.senderName || (user ? user.name : "A Friend");

      const bundle = {
        senderName: senderName,
        shows: shows.map(s => ({
          title: s.title,
          service: s.service,
          tmdbId: s.tmdbId,
          posterUrl: s.posterUrl
        })),
        timestamp: Date.now()
      };

      const bundleStr = JSON.stringify(bundle);
      const key = crypto.createHash('sha256').update(mySecret).digest();
      const iv = crypto.randomBytes(12);
      const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
      
      let encrypted = cipher.update(bundleStr, 'utf8', 'base64');
      encrypted += cipher.final('base64');
      const authTag = cipher.getAuthTag().toString('base64');

      const payloadData = {
        type: 'mytv-recommendations-file',
        v: 1,
        senderId: req.profileId,
        senderName: senderName,
        iv: iv.toString('base64'),
        data: encrypted,
        tag: authTag
      };

      // Base64 encode for easy copy-paste
      const base64 = Buffer.from(JSON.stringify(payloadData)).toString('base64');
      const payload = `-----BEGIN MYTV BUNDLE-----\n${base64}\n-----END MYTV BUNDLE-----`;
      res.json({ payload });
    } catch (e) {
      res.status(500).json({ error: String(e) });
    }
  });

  app.post("/api/share/import", authMiddleware, (req: any, res) => {
    try {
      let payloadData;
      if (typeof req.body.payload === 'object') {
        payloadData = req.body.payload;
      } else if (typeof req.body.payload === 'string') {
        const { payload } = req.body;
        const match = payload.match(/[-—–]{5}BEGIN MYTV BUNDLE[-—–]{5}\s*([A-Za-z0-9+/=\s]+?)\s*[-—–]{5}END MYTV BUNDLE[-—–]{5}/);
        if (!match) {
          return res.status(400).json({ error: "Invalid share bundle format." });
        }
        
        const base64 = match[1].replace(/\s+/g, '');
        payloadData = JSON.parse(Buffer.from(base64, 'base64').toString('utf-8'));
      } else {
        return res.status(400).json({ error: "Invalid payload format." });
      }
      
      if (payloadData.v !== 1 || !payloadData.senderId || !payloadData.iv || !payloadData.data || !payloadData.tag) {
         return res.status(400).json({ error: "Invalid or unsupported share bundle format." });
      }

      const isDryRun = req.body.dryRun === true;

      // Lookup contact by senderId in the plaintext envelope
      let contact = db.prepare("SELECT * FROM contacts WHERE userId = ? AND profileId = ?")
        .get(req.accountId, payloadData.senderId) as any;

      if (!contact) {
        return res.status(401).json({ 
          error: "Friend ID not recognized", 
          unrecognizedProfileId: payloadData.senderId,
          senderName: payloadData.senderName || 'A Friend'
        });
      }

      // Gather candidate keys
      const candidateSecrets = new Set<string>();
      const mySecret = req.body.mySecret;
      if (mySecret) {
          candidateSecrets.add(mySecret);
          candidateSecrets.add(mySecret.trim());
      }
      
      const contacts = db.prepare("SELECT secret FROM contacts WHERE userId = ? AND secret IS NOT NULL AND secret != ''").all(req.accountId) as any[];
      for (const c of contacts) {
          candidateSecrets.add(c.secret);
          candidateSecrets.add(c.secret.trim());
      }
      if (contact && contact.secret) {
          candidateSecrets.add(contact.secret);
          candidateSecrets.add(contact.secret.trim());
      }

      let bundleStr: string | null = null;
      let lastErr: any = null;
      for (const secret of candidateSecrets) {
          try {
              const key = crypto.createHash('sha256').update(secret).digest();
              const decipher = crypto.createDecipheriv('aes-256-gcm', key, Buffer.from(payloadData.iv, 'base64'));
              decipher.setAuthTag(Buffer.from(payloadData.tag, 'base64'));
              let decrypted = decipher.update(payloadData.data, 'base64', 'utf8');
              decrypted += decipher.final('utf8');
              bundleStr = decrypted;
              break; // Successfully decrypted!
          } catch (err) {
              lastErr = err;
              // Continue trying next secret
          }
      }

      if (!bundleStr) {
        return res.status(401).json({ error: `Unauthorized recommendation: Unable to decrypt bundle. Secret mismatch. (${lastErr?.message || 'unknown'})` });
      }

      const bundle = JSON.parse(bundleStr);
      const { shows, senderName } = bundle;

      if (isDryRun) {
        let newCount = 0;
        let duplicateCount = 0;
        for (const show of shows) {
           const existing = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as any;
           if (existing) duplicateCount++;
           else newCount++;
        }
        return res.json({
          success: true,
          preview: true,
          showsCount: shows.length,
          newCount,
          duplicateCount,
          shows: shows.map((s: any) => ({ title: s.title, posterUrl: s.posterUrl })),
          from: contact.name
        });
      }

      let importedCount = 0;
      const insert = db.prepare(`
        INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      `);

      for (const show of shows) {
        const existing = db.prepare("SELECT id, recommender FROM recommendations WHERE profileId = ? AND ((tmdbId = ? AND tmdbId IS NOT NULL) OR LOWER(title) = LOWER(?))").get(req.profileId, show.tmdbId, show.title) as any;
        if (existing) {
          if (existing.recommender && !existing.recommender.includes(contact.name)) {
            const newRecommender = existing.recommender + ', ' + contact.name;
            db.prepare("UPDATE recommendations SET recommender = ? WHERE id = ?").run(newRecommender, existing.id);
          }
          continue;
        }

        insert.run(crypto.randomUUID(), req.accountId, req.profileId, show.title, contact.name, show.notes, show.service, show.tmdbId, show.posterUrl);
        importedCount++;
      }

      res.json({ success: true, count: importedCount, from: contact.name });
    } catch (e: any) {
      console.error("Import error:", e);
      res.status(400).json({ error: "Invalid share bundle: " + e.message });
    }
  });

  app.post("/api/recommendations/:id/accept", authMiddleware, async (req: any, res) => {
    const recId = req.params.id;
    // get rec
    const rec = db.prepare("SELECT * FROM recommendations WHERE id = ? AND profileId = ?").get(recId, req.profileId) as any;
    if (!rec) return res.status(404).json({ error: "Recommendation not found" });

    // Try to get TMDB data if tmdbId exists
    let tmdbDataStr = null;
    let nextEpisodeDate = null;
    let lastAiredDate = null;
    let totalSeasons = null;
    let totalEpisodes = null;

    if (rec.tmdbId) {
      const tmdbKey = process.env.TMDB_API_KEY;
      if (tmdbKey) {
        try {
          const resp = await fetch(`https://api.themoviedb.org/3/tv/${rec.tmdbId}?api_key=${tmdbKey}&language=en-US`);
          if (resp.ok) {
            const details: any = await resp.json();
            tmdbDataStr = JSON.stringify(details);
            nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
            lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;
            totalSeasons = details.number_of_seasons;
            totalEpisodes = details.number_of_episodes;
          }
        } catch (e) {
          console.error("Failed to fetch TMDB details for accepted show:", e);
        }
      }
    }

    // copy into shows
    const newShowId = crypto.randomUUID();
    db.prepare(`
      INSERT INTO shows (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, tmdbData, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).run(
      newShowId, req.accountId, req.profileId, rec.title, rec.service, rec.tmdbId || null, 
      1, 0, 'watching', rec.posterUrl || null, tmdbDataStr,
      nextEpisodeDate, lastAiredDate, totalSeasons, totalEpisodes
    );

    // add comment with "Recommended by X"
    if (rec.recommender) {
        const notesStr = rec.notes ? `\n\n"${rec.notes}"` : '';
        const comments = `Recommended by ${rec.recommender}${notesStr}`;
        db.prepare("UPDATE shows SET comments = ? WHERE id = ?").run(comments, newShowId);
    }

    // delete from recommendations
    db.prepare("DELETE FROM recommendations WHERE id = ?").run(recId);

    res.json({ success: true, showId: newShowId });
  });

  app.get("/api/network-preferences", authMiddleware, (req: any, res) => {
    try {
      const prefs = db.prepare("SELECT * FROM network_preferences WHERE profileId = ?").all(req.profileId);
      res.json(prefs);
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  app.post("/api/network-preferences", authMiddleware, (req: any, res) => {
    const { networkName, serviceName } = req.body;
    if (!networkName || !serviceName) return res.status(400).json({ error: "Network and service names required" });
    
    try {
      db.prepare(`
        INSERT INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt)
        VALUES (?, ?, ?, ?, CURRENT_TIMESTAMP)
        ON CONFLICT(userId, networkName) DO UPDATE SET
          serviceName = EXCLUDED.serviceName,
          updatedAt = CURRENT_TIMESTAMP
      `).run(req.accountId, req.profileId, networkName, serviceName);
      res.json({ success: true });
    } catch (e) {
      res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
    }
  });

  app.post("/api/search", authMiddleware, async (req, res) => {
    const { title } = req.body;
    const tmdbKey = process.env.TMDB_API_KEY;

    if (!tmdbKey) {
      // Fallback to Gemini if TMDB is not configured
      try {
        const response = await ai.models.generateContent({
          model: "gemini-3-flash-preview",
          contents: `Find details for the TV show "${title}". Provide its official title, primary streaming service, a reliable poster image URL (from a CDN like TMDB or similar), and the release date of the next episode if it is currently airing or has an upcoming season announced. If not known, leave that field empty.`,
          config: {
            responseMimeType: "application/json",
            responseSchema: {
              type: Type.OBJECT,
              properties: {
                title: { type: Type.STRING },
                service: { type: Type.STRING },
                posterUrl: { type: Type.STRING },
                nextEpisodeReleaseDate: { type: Type.STRING },
                description: { type: Type.STRING }
              },
              required: ["title"]
            }
          }
        });
        return res.json({...JSON.parse(response.text!), source: 'ai'});
      } catch (error) {
        console.error(error);
        return res.status(500).json({ error: "Failed to fetch show details via AI" });
      }
    }

    try {
      const searchRes = await fetch(`https://api.themoviedb.org/3/search/tv?api_key=${tmdbKey}&query=${encodeURIComponent(title)}&language=en-US`);
      const searchData: any = await searchRes.json();

      if (!searchData.results || searchData.results.length === 0) {
        return res.status(404).json({ error: "Show not found" });
      }

      const show = searchData.results[0];
      
      const detailsRes = await fetch(`https://api.themoviedb.org/3/tv/${show.id}?api_key=${tmdbKey}&language=en-US`);
      const details: any = await detailsRes.json();

      const service = details.networks && details.networks.length > 0 ? details.networks[0].name : 'Unknown';
      
      // Inject the suggested service into the details object so it persists in tmdbData
      const detailsWithSuggestion = {
        ...details,
        service: service
      };

      const nextEpisodeDate = details.next_episode_to_air ? details.next_episode_to_air.air_date : null;
      const lastAiredDate = details.last_episode_to_air ? details.last_episode_to_air.air_date : null;

      res.json({
        title: details.name,
        tmdbId: details.id,
        service: service,
        posterUrl: details.poster_path ? `https://image.tmdb.org/t/p/w500${details.poster_path}` : '',
        nextEpisodeReleaseDate: nextEpisodeDate,
        lastAiredDate: lastAiredDate,
        totalSeasons: details.number_of_seasons,
        totalEpisodes: details.number_of_episodes,
        tmdbData: detailsWithSuggestion,
        description: details.overview,
        seasons: details.seasons?.map((s: any) => ({
          seasonNumber: s.season_number,
          episodeCount: s.episode_count,
          name: s.name,
          airDate: s.air_date
        })) || [],
        source: 'tmdb'
      });
    } catch (error) {
      console.error("TMDB Error:", error);
      res.status(500).json({ error: "Failed to fetch show details via TMDB" });
    }
  });

  // Export data
  app.get("/api/export", authMiddleware, (req: any, res) => {
    try {
      const type = req.query.type; // can be 'shows' or 'all'
      const shows = db.prepare("SELECT * FROM shows WHERE profileId = ?").all(req.profileId);
      
      if (type === 'shows') {
        const payloadId = req.accountId === 'local' ? req.profileId : req.accountId;
        res.json({
          type: 'mytv-backup-shows',
          userId: payloadId,
          accountId: req.accountId,
          profileId: req.profileId,
          shows,
          sources: [],
          recommendations: [],
          contacts: [],
          networkPrefs: [],
          profile: null
        });
        return;
      }
      
      const sources = db.prepare("SELECT * FROM sources WHERE profileId = ?").all(req.profileId);
      const recommendations = db.prepare("SELECT * FROM recommendations WHERE profileId = ?").all(req.profileId);
      const contacts = db.prepare("SELECT * FROM contacts WHERE userId = ?").all(req.accountId);
      const networkPrefs = db.prepare("SELECT * FROM network_preferences WHERE profileId = ?").all(req.profileId);
      
      const isLocalDb = process.env.LOCAL_DB_MODE === 'true';
      let profile = null;
      if (isLocalDb || req.accountId === 'local') {
        profile = db.prepare("SELECT * FROM profiles WHERE id = ?").get(req.profileId) || null;
      }
      
      const payloadId = req.accountId === 'local' ? req.profileId : req.accountId;

      res.json({
        type: 'mytv-backup-all',
        userId: payloadId,
        accountId: req.accountId,
        profileId: req.profileId,
        shows,
        sources,
        recommendations,
        contacts,
        networkPrefs,
        profile
      });
    } catch (e: any) {
      console.error("[ERROR] Export Data:", e);
      res.status(500).json({ error: e.message });
    }
  });

  app.post("/api/export/recommendations", authMiddleware, (req: any, res) => {
    try {
      const { mySecret } = req.body;
      if (!mySecret) return res.status(400).json({ error: "No shared secret available." });

      const shows = db.prepare("SELECT title, service, tmdbId, posterUrl, tmdbData FROM shows WHERE profileId = ?").all(req.profileId) as any[];
      const user = db.prepare("SELECT id, name FROM profiles WHERE id = ?").get(req.profileId) as any;
      const senderName = req.body.senderName || (user ? user.name : "A Friend");

      const bundle = {
        senderName: senderName,
        shows: shows.map(s => ({
          title: s.title,
          service: s.service,
          tmdbId: s.tmdbId,
          posterUrl: s.posterUrl
        })),
        timestamp: Date.now()
      };

      const bundleStr = JSON.stringify(bundle);
      const key = crypto.createHash('sha256').update(mySecret).digest();
      const iv = crypto.randomBytes(12);
      const cipher = crypto.createCipheriv('aes-256-gcm', key, iv);
      
      let encrypted = cipher.update(bundleStr, 'utf8', 'base64');
      encrypted += cipher.final('base64');
      const authTag = cipher.getAuthTag().toString('base64');

      const payloadData = {
        type: 'mytv-recommendations-file',
        v: 1,
        senderId: req.profileId,
        senderName: senderName,
        iv: iv.toString('base64'),
        data: encrypted,
        tag: authTag
      };

      res.json(payloadData);
    } catch (e: any) {
      res.status(500).json({ error: e.message });
    }
  });

  // Import data
  app.post("/api/import", authMiddleware, (req: any, res) => {
    const { shows = [], sources = [], recommendations = [], contacts = [], networkPrefs = [], profile, strategy = 'additive', recommenderName = 'Backup Import' } = req.body;
    
    try {
      db.transaction(() => {
        const isLocalDb = process.env.LOCAL_DB_MODE === 'true';

        if (strategy === 'replace') {
          db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
          db.prepare("DELETE FROM sources WHERE profileId = ?").run(req.profileId);
          db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
          db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
        }

        if (strategy === 'recommendations') {
          const insertRec = db.prepare(`
            INSERT INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          `);

          for (const show of shows) {
            if (!show.tmdbId) continue;
            const existingShow = db.prepare("SELECT id FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as any;
            if (existingShow) continue;

            const existingRec = db.prepare("SELECT id, recommender FROM recommendations WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as any;
            if (existingRec) {
              if (existingRec.recommender && !existingRec.recommender.includes(recommenderName)) {
                const newRecommender = existingRec.recommender ? existingRec.recommender + ', ' + recommenderName : recommenderName;
                db.prepare("UPDATE recommendations SET recommender = ? WHERE id = ?").run(newRecommender, existingRec.id);
              }
              continue;
            }

            insertRec.run(
              crypto.randomUUID(), req.accountId, req.profileId, show.title, recommenderName, show.comments || '', show.service, show.tmdbId, show.posterUrl, new Date().toISOString()
            );
          }
          return; // Stop here, don't import the rest
        }

        // Migrate shows (additive or replace)
        for (const show of shows) {
          if (strategy === 'additive') {
            // Check if show exists by tmdbId
            const existing = db.prepare("SELECT id, updatedAt FROM shows WHERE profileId = ? AND tmdbId = ?").get(req.profileId, show.tmdbId) as any;
            if (existing) {
              // Ensure we use timestamps for comparison. If backup is older, skip.
              const existingTime = existing.updatedAt ? new Date(existing.updatedAt).getTime() : 0;
              const newTime = show.updatedAt ? new Date(show.updatedAt).getTime() : Date.now();
              
              if (newTime > existingTime) {
                const updateStmt = db.prepare(`
                  UPDATE shows
                  SET currentSeason = ?, currentEpisode = ?, status = ?, posterUrl = ?, rating = ?, comments = ?, lastWatchedAt = ?, updatedAt = ?,
                      totalSeasons = ?, totalEpisodes = ?, tmdbData = ?, isArchived = ?, lastAcknowledgedEpisode = ?
                  WHERE id = ?
                `);
                updateStmt.run(
                  show.currentSeason, show.currentEpisode, show.status, show.posterUrl, show.rating, show.comments, show.lastWatchedAt, show.updatedAt || new Date().toISOString(),
                  show.totalSeasons, show.totalEpisodes, show.tmdbData, show.isArchived, show.lastAcknowledgedEpisode, existing.id
                );
              }
              continue;
            }
          }

          // If replace, or additive and it's missing:
          const insertStmt = db.prepare(`
            INSERT OR REPLACE INTO shows 
            (id, userId, profileId, title, service, tmdbId, currentSeason, currentEpisode, status, posterUrl, nextEpisodeReleaseDate, lastAiredDate, totalSeasons, totalEpisodes, tmdbData, isArchived, lastAcknowledgedEpisode, rating, comments, lastWatchedAt, createdAt, updatedAt) 
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
          `);
          insertStmt.run(
            crypto.randomUUID(), req.accountId, req.profileId, show.title, show.service, show.tmdbId, show.currentSeason, show.currentEpisode, show.status, show.posterUrl, show.nextEpisodeReleaseDate, show.lastAiredDate, show.totalSeasons, show.totalEpisodes, show.tmdbData, show.isArchived, show.lastAcknowledgedEpisode, show.rating, show.comments, show.lastWatchedAt, show.createdAt, show.updatedAt || new Date().toISOString()
          );
        }

        // Migrate sources
        for (const src of sources) {
          if (strategy === 'additive') {
            const existing = db.prepare("SELECT id, updatedAt FROM sources WHERE profileId = ? AND LOWER(name) = ?").get(req.profileId, src.name.toLowerCase()) as any;
            if (existing) {
              const existingTime = existing.updatedAt ? new Date(existing.updatedAt).getTime() : 0;
              const newTime = src.updatedAt ? new Date(src.updatedAt).getTime() : Date.now();
              if (newTime > existingTime) {
                db.prepare("UPDATE sources SET type = ?, isActive = ?, networkName = ?, updatedAt = ? WHERE id = ?").run(
                  src.type, src.isActive, src.networkName, src.updatedAt || new Date().toISOString(), existing.id
                );
              }
              continue;
            }
          }

          db.prepare("INSERT OR REPLACE INTO sources (id, userId, profileId, name, type, isActive, networkName, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?)").run(
            crypto.randomUUID(), req.accountId, req.profileId, src.name, src.type, src.isActive, src.networkName, src.updatedAt || new Date().toISOString()
          );
        }

        // Migrate recommendations
        for (const rec of recommendations) {
          if (strategy === 'additive') {
            const existing = db.prepare("SELECT id FROM recommendations WHERE profileId = ? AND tmdbId = ?").get(req.profileId, rec.tmdbId) as any;
            if (existing) continue; // Basic additive for recommendations
          }
          db.prepare("INSERT OR REPLACE INTO recommendations (id, userId, profileId, title, recommender, notes, service, tmdbId, posterUrl, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)").run(
            crypto.randomUUID(), req.accountId, req.profileId, rec.title, rec.recommender, rec.notes, rec.service, rec.tmdbId, rec.posterUrl, rec.createdAt
          );
        }

        // Migrate contacts
        for (const contact of contacts) {
          if (strategy === 'additive') {
            const existing = db.prepare("SELECT id FROM contacts WHERE userId = ? AND LOWER(name) = ?").get(req.accountId, contact.name.toLowerCase()) as any;
            if (existing) continue; // Assume name is unique enough per user
          }
          db.prepare("INSERT OR REPLACE INTO contacts (id, userId, name, profileId, secret, updatedAt) VALUES (?, ?, ?, ?, ?, ?)").run(
            crypto.randomUUID(), req.accountId, contact.name, contact.profileId, contact.secret, contact.updatedAt || new Date().toISOString()
          );
        }

        // Migrate network prefs
        for (const pref of networkPrefs) {
          db.prepare("INSERT OR REPLACE INTO network_preferences (userId, profileId, networkName, serviceName, updatedAt) VALUES (?, ?, ?, ?, ?)").run(
            req.accountId, req.profileId, pref.networkName, pref.serviceName, pref.updatedAt || new Date().toISOString()
          );
        }
        
        // Update profile in local mode
        if ((isLocalDb || req.accountId === 'local') && profile && profile.id === req.profileId) {
           db.prepare("UPDATE profiles SET name = ?, avatar = ? WHERE id = ?").run(profile.name, profile.avatar, req.profileId);
        }
      })();

      res.json({ success: true, count: shows.length });
    } catch (e: any) {
      console.error("[ERROR] Import Data:", e);
      res.status(500).json({ error: e.message });
    }
  });

  // Delete all user data
  app.delete("/api/data", authMiddleware, (req: any, res) => {
    try {
      const shows = db.prepare("SELECT posterUrl FROM shows WHERE profileId = ?").all(req.profileId) as any[];
      const recs = db.prepare("SELECT posterUrl FROM recommendations WHERE profileId = ?").all(req.profileId) as any[];
      const imagesToClean = [...shows.map(s => s.posterUrl), ...recs.map(r => r.posterUrl)].filter(Boolean);

      db.transaction(() => {
        db.prepare("DELETE FROM shows WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM sources WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM recommendations WHERE profileId = ?").run(req.profileId);
        db.prepare("DELETE FROM network_preferences WHERE profileId = ?").run(req.profileId);
        // Leave contacts, as they are account-level.
      })();

      imagesToClean.forEach(cleanupCachedImage);

      res.json({ success: true });
    } catch (e: any) {
      console.error("[ERROR] Delete Data:", e);
      res.status(500).json({ error: e.message });
    }
  });

  // Search for multiple shows (suggestions)
  app.get("/api/tmdb/search", authMiddleware, async (req, res) => {
    const tmdbKey = process.env.TMDB_API_KEY;
    const query = req.query.q as string;
    if (!tmdbKey || !query) return res.status(400).json({ error: "Invalid search" });

    try {
      const resp = await fetch(`https://api.themoviedb.org/3/search/tv?api_key=${tmdbKey}&query=${encodeURIComponent(query)}&language=en-US`);
      if (!resp.ok) throw new Error("TMDB Search Failed");
      const data: any = await resp.json();
      
      const results = data.results?.slice(0, 20).map((s: any) => ({
        tmdbId: s.id,
        title: s.name,
        year: s.first_air_date ? s.first_air_date.split('-')[0] : 'N/A',
        posterUrl: s.poster_path ? `https://image.tmdb.org/t/p/w92${s.poster_path}` : null
      })) || [];

      res.json({ results });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to fetch suggestions" });
    }
  });

  // Get Season details (episodes)
  app.get("/api/tmdb/show/:id/season/:season", authMiddleware, async (req, res) => {
    const tmdbKey = process.env.TMDB_API_KEY;
    if (!tmdbKey) return res.status(400).json({ error: "TMDB not configured" });

    try {
      const url = `https://api.themoviedb.org/3/tv/${req.params.id}/season/${req.params.season}?api_key=${tmdbKey}&language=en-US`;
      const resp = await fetch(url);
      
      if (!resp.ok) {
        console.error(`TMDB Error ${resp.status} for URL: ${url}`);
        return res.status(resp.status).json({ error: "Season details not found on TMDB" });
      }

      const data: any = await resp.json();
      
      res.json({
        episodes: data.episodes?.map((e: any) => ({
          episodeNumber: e.episode_number,
          name: e.name || `Episode ${e.episode_number}`,
          airDate: e.air_date
        })) || []
      });
    } catch (error) {
      console.error("Internal TMDB Error:", error);
      res.status(500).json({ error: "Failed to fetch season details" });
    }
  });

  app.get("/api/tmdb/show/:id", authMiddleware, async (req, res) => {
    const tmdbKey = process.env.TMDB_API_KEY;
    if (!tmdbKey) return res.status(400).json({ error: "TMDB not configured" });

    try {
      const resp = await fetch(`https://api.themoviedb.org/3/tv/${req.params.id}?api_key=${tmdbKey}&language=en-US`);
      if (!resp.ok) throw new Error("TMDB Fetch Failed");
      const details: any = await resp.json();
      
      res.json({
        title: details.name,
        tmdbId: details.id,
        year: details.first_air_date ? details.first_air_date.split('-')[0] : 'Unknown',
        rating: details.vote_average ? Math.round(details.vote_average * 10) : null,
        seasonsCount: details.number_of_seasons,
        seasons: details.seasons?.map((s: any) => ({
          seasonNumber: s.season_number,
          episodeCount: s.episode_count,
          name: s.name,
          airDate: s.air_date
        })) || []
      });
    } catch (error) {
      console.error(error);
      res.status(500).json({ error: "Failed to fetch show details" });
    }
  });

  // Vite/Static Setup
  if (process.env.NODE_ENV !== "production") {
    const vite = await createViteServer({
      root: process.cwd(),
      server: { middlewareMode: true },
      appType: "spa",
      configFile: path.resolve(process.cwd(), 'vite.config.ts'),
    });
    app.use(vite.middlewares);
  } else {
    const distPath = path.join(process.cwd(), 'dist');
    app.use(express.static(distPath));
    app.get('*', (req, res) => res.sendFile(path.join(distPath, 'index.html')));
  }

  app.listen(PORT, "0.0.0.0", () => {
    console.log(`🚀 Server running on http://localhost:${PORT}`);
  });
}

startServer();
