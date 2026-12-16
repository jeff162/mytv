import assert from "node:assert/strict";
import test from "node:test";

import { prepareChangelog, releaseNotes } from "../../scripts/changelog.js";

const changelog = `# Changelog

Intro.

## Unreleased

### Fixed

- A fix waiting for a release.

## 1.1.0

### Added

- Written ahead of its release.

## 1.0.0 - 2026-01-10

First release.
`;

test("a release's notes are its section without the heading", () => {
  assert.equal(releaseNotes(changelog, "1.0.0"), "First release.");
  assert.equal(releaseNotes(changelog, "1.1.0"), "### Added\n\n- Written ahead of its release.");
});

test("notes for a version with no section, or an empty one, are refused", () => {
  assert.throws(() => releaseNotes(changelog, "0.9.0"));
  assert.throws(() => releaseNotes("## 2.0.0\n\n## 1.0.0\n\nText.\n", "2.0.0"));
});

test("releasing a version with its own section dates that section and leaves Unreleased alone", () => {
  const prepared = prepareChangelog(changelog, "1.1.0", "2026-02-01");
  assert.equal(releaseNotes(prepared, "1.1.0"), "### Added\n\n- Written ahead of its release.");
  assert.match(prepared, /^## 1\.1\.0 - 2026-02-01$/m);
  assert.equal(releaseNotes(prepared, "Unreleased"), "### Fixed\n\n- A fix waiting for a release.");
});

test("releasing a version with no section of its own turns Unreleased into it", () => {
  const prepared = prepareChangelog(changelog, "1.2.0", "2026-03-01");
  assert.equal(releaseNotes(prepared, "1.2.0"), "### Fixed\n\n- A fix waiting for a release.");
  assert.match(prepared, /^## Unreleased\n\n## 1\.2\.0 - 2026-03-01\n/m);
  assert.throws(() => releaseNotes(prepared, "Unreleased"), /empty/);
});

test("a release with no notes anywhere is refused", () => {
  const empty = "# Changelog\n\n## Unreleased\n\n## 1.0.0 - 2026-01-10\n\nFirst release.\n";
  assert.throws(() => prepareChangelog(empty, "1.1.0", "2026-02-01"));
});
