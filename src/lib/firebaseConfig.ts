/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Optional Firebase config loader.
//
// `firebase-applet-config.json` is gitignored — devs running in
// Firebase mode drop their per-project config from the Firebase
// Console at the repo root (see README). Local Mode never needs
// the file at all.
//
// We use `import.meta.glob` rather than a static `import` so the
// build succeeds whether or not the file exists. A plain
// `import _ from '../../firebase-applet-config.json'` would fail
// resolution at build time on a fresh clone; a `try { await
// import(...) }` wouldn't help either, since Vite/Rollup statically
// analyzes dynamic imports of literal paths and fails before the
// runtime catch can run. `import.meta.glob` returns an empty
// record when no files match, which is exactly the fallback we
// want.
//
// Consumers should treat an empty config as "Firebase not
// configured" and fall back to Local Mode behavior. The existing
// `if (firebaseConfig.apiKey)` checks across api.ts /
// AuthContext.tsx / firebase.ts already follow that contract.

// Standard Firebase Web SDK config shape (everything in the JSON
// blob the Firebase Console exports), plus a custom
// `firestoreDatabaseId` field used to target a named Firestore
// database via `initializeFirestore`'s third argument.
export interface FirebaseConfig {
  apiKey?: string;
  authDomain?: string;
  projectId?: string;
  storageBucket?: string;
  messagingSenderId?: string;
  appId?: string;
  measurementId?: string;
  databaseURL?: string;
  firestoreDatabaseId?: string;
}

const matches = import.meta.glob<{ default: FirebaseConfig }>(
  '../../firebase-applet-config.json',
  { eager: true },
);

const loaded = Object.values(matches)[0]?.default;

export const firebaseConfig: FirebaseConfig = loaded ?? {};
