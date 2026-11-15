/// <reference types="vite/client" />

// Build-time constants injected by vite.config.ts's `define` block.
// Sourced from package.json so version and repo URL stay in one
// place.
declare const __APP_VERSION__: string;
declare const __APP_REPO_URL__: string;
// `git describe` of the build's commit (scripts/build-stamp.js); empty when git can't answer.
declare const __APP_BUILD__: string;
// Where the server serves the web app's third-party notices (scripts/thirdPartyNotices.js). The
// file exists only in a build, so the About link is shown only in one.
declare const __APP_NOTICES_URL__: string;
