/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Google Gemini singleton, used by the `/api/search` fallback when
// no TMDB API key is configured. The `dummy` default lets the
// server start without `GEMINI_API_KEY` set; calls into the AI will
// fail cleanly and the route surfaces a 500 to the client.

import { GoogleGenAI } from "@google/genai";

export const ai = new GoogleGenAI({ apiKey: process.env.GEMINI_API_KEY || "dummy" });
