/// <reference types="vite/client" />

// Build-time constants injected by vite.config.ts's `define` block.
// Sourced from package.json so version and repo URL stay in one
// place.
declare const __APP_VERSION__: string;
declare const __APP_REPO_URL__: string;
// `git describe` of the build's commit (scripts/build-stamp.js); empty when git can't answer.
declare const __APP_BUILD__: string;
