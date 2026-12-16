/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// CHANGELOG.md is where a release's notes are written; the GitHub release shows the same text.
//
// - Each release is a `## <version> - <date>` section, newest first. Changes made before their
//   release is decided go under `## Unreleased` at the top.
// - `npm run release` (scripts/release.js) calls prepareChangelog: a section already written for the
//   version is used as it is, otherwise the Unreleased section becomes it. Either way the release
//   date is filled in, so the notes can be written ahead of time or as the work lands.
// - The release workflow prints the tag's section with `node scripts/changelog.js notes <tag>` and
//   posts it as the release text, so the notes are written once and the two cannot disagree.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
export const changelogPath = path.join(repoRoot, "CHANGELOG.md");

const UNRELEASED = "Unreleased";

/** The `## ` sections of the changelog: where each starts, its version (or Unreleased), its text. */
function sections(text) {
  const lines = text.split("\n");
  const found = [];
  lines.forEach((line, index) => {
    const match = /^## (.+?)\s*$/.exec(line);
    if (match) found.push({ title: match[1], start: index });
  });
  return found.map((section, i) => {
    const end = i + 1 < found.length ? found[i + 1].start : lines.length;
    const body = lines
      .slice(section.start + 1, end)
      .join("\n")
      .trim();
    return { start: section.start, name: section.title.split(/\s+-\s+/)[0], body };
  });
}

function findSection(text, name) {
  return sections(text).find((section) => section.name === name);
}

/** A release's notes: its section's text without the heading. */
export function releaseNotes(text, version) {
  const section = findSection(text, version);
  if (!section) throw new Error(`CHANGELOG.md has no section for ${version}.`);
  if (!section.body) throw new Error(`CHANGELOG.md's section for ${version} is empty.`);
  return section.body;
}

/**
 * The changelog with `version` released on `date`: its own section if one is written, otherwise
 * the Unreleased section, renamed, with an empty Unreleased section left above it.
 */
export function prepareChangelog(text, version, date) {
  const lines = text.split("\n");
  const heading = `## ${version} - ${date}`;
  const own = findSection(text, version);
  if (own) {
    if (!own.body) throw new Error(`CHANGELOG.md's section for ${version} is empty.`);
    lines[own.start] = heading;
    return lines.join("\n");
  }
  const unreleased = findSection(text, UNRELEASED);
  if (!unreleased?.body) {
    throw new Error(
      `CHANGELOG.md has no notes for ${version}: write them under "## ${UNRELEASED}" or "## ${version}".`,
    );
  }
  lines.splice(unreleased.start, 1, `## ${UNRELEASED}`, "", heading);
  return lines.join("\n");
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [command, tag] = process.argv.slice(2);
  try {
    if (command !== "notes" || !tag) {
      throw new Error("Usage: node scripts/changelog.js notes <tag>");
    }
    const text = fs.readFileSync(changelogPath, "utf8");
    console.log(releaseNotes(text, tag.replace(/^v/, "")));
  } catch (err) {
    console.error(`❌ ${err.message}`);
    process.exit(1);
  }
}
