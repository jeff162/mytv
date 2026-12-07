/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import App from "./App.tsx";
import { upgradeSavedAnswers, upgradeStoredTimestamps } from "./lib/storageUpgrade";
import "./index.css";

upgradeStoredTimestamps();
upgradeSavedAnswers();

// The web app has no service worker, so it behaves the same over HTTP and HTTPS: browsers run one
// only over HTTPS and on localhost, where it let the app open without the server. Its localStorage
// copies and queue work on both and are kept. A browser that installed the worker earlier builds
// registered is rid of it and its caches here, and the page loads once more if the worker served
// it, so it is the current build from the server. A browser whose old worker still serves the old
// page is rid of it by the self-removing /sw.js the server answers its update check with
// (server/main.ts).
async function removeServiceWorker() {
  if (!("serviceWorker" in navigator)) return;
  try {
    const registrations = await navigator.serviceWorker.getRegistrations();
    await Promise.all(registrations.map((registration) => registration.unregister()));
    if ("caches" in window) {
      const names = await caches.keys();
      await Promise.all(names.map((name) => caches.delete(name)));
    }
    if (registrations.length && navigator.serviceWorker.controller) window.location.reload();
  } catch (error) {
    console.warn("Could not remove the service worker", error);
  }
}
void removeServiceWorker();

createRoot(document.getElementById("root")!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
