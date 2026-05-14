#!/bin/bash

# MyTV Stop Script
#
# Reads the pidfile the server wrote on startup (next to the DB,
# derived from DB_NAME) rather than probing a hardcoded port. The
# server only writes the pidfile after `app.listen` binds, so the
# file always names a process that was successfully serving traffic.
#
# Under PM2, `pm2 stop mytv` is the right command — PM2 will just
# restart whatever this script kills.

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT" || exit 1

# Match `dotenv.config()` semantics in server.ts: existing env wins,
# .env fills in anything missing. Stash an explicit DB_NAME before
# sourcing so the .env value can't clobber it.
_DB_NAME_OVERRIDE="${DB_NAME:-}"
if [ -f .env ]; then
    # shellcheck disable=SC1091
    set -a; . ./.env; set +a
fi
DB_NAME="${_DB_NAME_OVERRIDE:-${DB_NAME:-mytv.db}}"
PIDFILE="${DB_NAME%.*}.pid"
case "$PIDFILE" in
    /*) ;;                                # absolute path, leave as-is
    *) PIDFILE="$PROJECT_ROOT/$PIDFILE" ;; # resolve relative to project root
esac

if [ ! -f "$PIDFILE" ]; then
    echo "(!) No pidfile at $PIDFILE — MyTV server doesn't appear to be running."
    exit 0
fi

PID=$(head -n1 "$PIDFILE" | tr -d '[:space:]')

if [ -z "$PID" ]; then
    echo "(!) Pidfile $PIDFILE is empty; removing it."
    rm -f "$PIDFILE"
    exit 0
fi

if ! kill -0 "$PID" 2>/dev/null; then
    echo "(!) Pidfile points at PID $PID but no such process exists; removing stale pidfile."
    rm -f "$PIDFILE"
    exit 0
fi

echo "Stopping MyTV (PID $PID)..."
kill "$PID"
echo "Stopped."
