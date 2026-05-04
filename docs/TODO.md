# MyTV To-Do List

This document tracks pending tasks, known issues, and future enhancements for the MyTV project. Future agents should review this file when starting new major tasks and add to it when deferring non-critical work.

## Pending Tasks

- [ ] **App Icons (Electron / PWA)**: Create and configure proper app icons for the Electron desktop builds and the PWA manifest. Currently, the default Electron icon is used during the packaging process. We need to create an `icon.png`, `icon.icns`, and `icon.ico` in a `build/` directory for `electron-builder` to automatically pick up.
