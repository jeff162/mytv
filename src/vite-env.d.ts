/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

/// <reference types="vite/client" />

// Build-time constants injected by vite.config.ts's `define` block.
// Sourced from package.json so version and repo URL stay in one
// place.
declare const __APP_VERSION__: string;
declare const __APP_REPO_URL__: string;
