import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

import {
  DEFAULT_PROFILE_COLOR,
  initialsFromName,
  normalizeColor,
  normalizeInitials,
  PROFILE_COLORS,
} from "../../src/lib/profileAvatar";

// The rules Flutter's profile_avatar.dart is held to by the same fixture.
const fixture = JSON.parse(
  fs.readFileSync(new URL("../../test/fixtures/profile-avatar.json", import.meta.url), "utf8"),
) as {
  palette: string[];
  defaultColor: string;
  initialsFromName: Array<{ name: string; initials: string }>;
  normalizeInitials: Array<{ input: string; stored?: string | null; refused?: boolean }>;
  normalizeColor: Array<{ input: string; stored?: string; refused?: boolean }>;
};

test("the palette and default color match the shared fixture", () => {
  assert.deepEqual(
    PROFILE_COLORS.map((color) => color.hex),
    fixture.palette,
  );
  assert.equal(DEFAULT_PROFILE_COLOR, fixture.defaultColor);
});

test("initials from a name follow the shared fixture", () => {
  for (const { name, initials } of fixture.initialsFromName) {
    assert.equal(initialsFromName(name), initials, name);
  }
});

test("typed initials and colors are stored or refused as the shared fixture says", () => {
  for (const { input, stored, refused } of fixture.normalizeInitials) {
    assert.equal(normalizeInitials(input), refused ? undefined : stored, input);
  }
  for (const { input, stored, refused } of fixture.normalizeColor) {
    assert.equal(normalizeColor(input), refused ? undefined : stored, input);
  }
});
