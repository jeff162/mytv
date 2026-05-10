/*
 * SPDX-License-Identifier: MIT
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import { Router } from "express";

const router = Router();

router.get("/api/config", (_req, res) => {
  res.json({
    authorizationRequired: process.env.AUTHORIZATION_REQUIRED === 'true',
    hasTmdb: !!process.env.TMDB_API_KEY,
  });
});

export default router;
