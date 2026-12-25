/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Whether the household looks for new MyTV releases, and what was found (server/releaseCheck.ts).
// Every request answers with the whole status, so a client never has to ask twice.

import { apiRouter } from "../apiRouter";
import { checkForRelease, releaseStatus, setReleaseCheckEnabled } from "../releaseCheck";

const router = apiRouter();

router.get("/api/release-check", async (_req, res) => {
  res.set("Cache-Control", "no-store").json(await releaseStatus());
});

router.put("/api/release-check", async (req, res) => {
  const { enabled } = req.body as { enabled?: unknown };
  if (typeof enabled !== "boolean") {
    return res.status(400).json({ error: "enabled must be true or false." });
  }
  setReleaseCheckEnabled(enabled);
  res.json(await releaseStatus());
});

// Works with the automatic check off. GitHub failing is part of the answer rather than an error
// status, since the server itself did what it was asked.
router.post("/api/release-check/now", async (_req, res) => {
  const checked = await checkForRelease();
  res.json({ ...(await releaseStatus()), checkFailed: !checked });
});

export default router;
