/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";

const router = Router();

router.get("/api/config", (_req, res) => {
  res.json({
    localDbMode: process.env.LOCAL_DB_MODE === 'true',
    hasTmdb: !!process.env.TMDB_API_KEY,
  });
});

export default router;
