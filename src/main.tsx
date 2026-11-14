/// <reference types="vite-plugin-pwa/client" />
/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { registerSW } from "virtual:pwa-register";
import App from "./App.tsx";
import { upgradeSavedAnswers, upgradeStoredTimestamps } from "./lib/storageUpgrade";
import "./index.css";

upgradeStoredTimestamps();
upgradeSavedAnswers();

// Register the PWA Service Worker
const updateSW = registerSW({
  onNeedRefresh() {
    // We could show a prompt, but for now just update automatically when user refreshes
  },
  onOfflineReady() {
    console.log("App is ready to work offline");
  },
});

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
