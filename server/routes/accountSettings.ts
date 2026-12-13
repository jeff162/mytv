/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Account-level preferences, kept in `account_settings` (see
// `server/sourceScope.ts` for the key list). Household Sources and Search
// for Matches are each profile's (`profiles`, server/routes/profiles.ts).

import { apiRouter } from "../apiRouter";
import { db } from "../db";
import { authMiddleware, type AuthedRequest } from "../auth";
import { getAccountSetting, setAccountSetting, type AccountSettingKey } from "../sourceScope";

const router = apiRouter();

const KNOWN_KEYS: AccountSettingKey[] = ["showRecommendations"];

router.get("/api/account-settings", authMiddleware, (req: AuthedRequest, res) => {
  try {
    const accountId = req.accountId!;
    const out = {
      showRecommendations: getAccountSetting<boolean>(accountId, "showRecommendations", true),
    };
    res.json(out);
  } catch (e) {
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

router.put("/api/account-settings", authMiddleware, (req: AuthedRequest, res) => {
  const accountId = req.accountId!;
  const body = (req.body ?? {}) as Partial<Record<AccountSettingKey, boolean>>;

  try {
    db.transaction(() => {
      for (const key of KNOWN_KEYS) {
        if (!(key in body)) continue;
        setAccountSetting(accountId, key, body[key] === true);
      }
    })();

    res.json({ success: true });
  } catch (e) {
    console.error("[ERROR] PUT /api/account-settings:", e);
    res.status(500).json({ error: e instanceof Error ? e.message : String(e) });
  }
});

export default router;
