# Electron review notes

1. The network-advertising lifecycle is startup-only and unmanaged, which will
make the upcoming travel/home/ask work harder than it needs to be.
`startMdnsAdvertising()` in server/mdns.ts creates the `multicast-dns`
responder and optional Bonjour publisher, but nothing returns a handle that
Electron can stop, restart, or dispose. Right now that mostly means “can’t
reconfigure cleanly without process restart,” but it also means the desktop
runtime has no explicit ownership over a feature it presents as part of its
hosting behavior.

2. The server bind policy is global and unconditional, which means
Electron-specific hosting modes are not really first-class yet. In server.ts
the app always listens on `0.0.0.0`. That is fine for today’s desktop
behavior, but it means any future “travel mode” or “localhost-only” mode can’t
be implemented cleanly without either threading bind mode into the shared
server bootstrap or splitting the Electron host policy from the generic Node
server startup path. Since binding to localhost when in public network mode is
a planned future enhancement, this needs some refactoring.
