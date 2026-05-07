# Electron review notes

1. Normal Electron shutdown bypasses the database’s “clean close” path, so the
desktop app is not honoring the cleanup contract described in the server
layer. In electron/main.ts the app just calls `app.quit()`, but the actual
SQLite close lives behind `SIGINT`/`SIGTERM`/`SIGHUP` handlers in
server/db.ts. That means the common “close window to stop server” path does
not explicitly close `better-sqlite3`, which is exactly the kind of thing that
can leave WAL/SHM state less tidy than intended.

2. The network-advertising lifecycle is startup-only and unmanaged, which will
make the upcoming travel/home/ask work harder than it needs to be.
`startMdnsAdvertising()` in server/mdns.ts creates the `multicast-dns`
responder and optional Bonjour publisher, but nothing returns a handle that
Electron can stop, restart, or dispose. Right now that mostly means “can’t
reconfigure cleanly without process restart,” but it also means the desktop
runtime has no explicit ownership over a feature it presents as part of its
hosting behavior.

3. The Electron control window is still running with a very permissive
renderer model: `nodeIntegration: true` and `contextIsolation: false` in
electron/main.ts. It’s an internal window, so this is not an immediate exploit
by itself, but it is the biggest hardening gap in the Electron support. The
current design depends on “all rendered content is always trusted forever,”
which tends to get brittle over time as more status text, config-driven
strings, or UI features accumulate.

4. The server bind policy is global and unconditional, which means
Electron-specific hosting modes are not really first-class yet. In server.ts
the app always listens on `0.0.0.0`. That is fine for today’s desktop
behavior, but it means any future “travel mode” or “localhost-only” mode can’t
be implemented cleanly without either threading bind mode into the shared
server bootstrap or splitting the Electron host policy from the generic Node
server startup path. Since binding to localhost when in public network mode is
a planned future enhancement, this needs some refactoring.

5. The resulting executables should be named so they do not contain spaces which require quoting. Hyphens can be used or just run words together.

6. Often npm run build && npm starts runs in to the issue where we need to run "npm run rebuild:node" because sqlite3 was built for the electron version. The electron version contains rebuild:node in the various pack:run, should we do something similar with rebuild:node in dev and build? Is there some way to detect if it needs rebuilding?

7. The user docs for the portable image electron build need to be updated to add the "--no-sandbox" option to the run command.

8. The user docs for the Linux electron builds (portable and installable .deb) should mention that they need to be run with an available X display for the electron window.

9. For the open data directory button this can just become show data directory that shows the location and it could be a link that brings up the file browser. Many times people just want to know where it is.
