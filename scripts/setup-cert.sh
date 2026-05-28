#!/usr/bin/env bash
set -euo pipefail

cd "$(cd "$(dirname "$0")" && pwd)/.."

CERT_DIR="./certs"
mkdir -p "$CERT_DIR"

if ! command -v mkcert >/dev/null 2>&1; then
  cat <<'EOF'
mkcert is not installed.
Install mkcert and its OS-specific dependencies, then run this script again.
Examples:
  brew install mkcert
  sudo apt install libnss3-tools
EOF
  exit 1
fi

echo "Ensuring mkcert root CA is installed..."
if ! mkcert -install >/dev/null 2>&1; then
  echo "Failed to install mkcert root CA. Run 'mkcert -install' manually and retry."
  exit 1
fi

MDNS_NAME="${MDNS_NAME:-mytv}"
LAN_IP=$(node - <<'NODE'
const os = require('os');
const ifaces = os.networkInterfaces();
for (const name of Object.keys(ifaces)) {
  for (const iface of ifaces[name] || []) {
    if (iface.family === 'IPv4' && !iface.internal) {
      console.log(iface.address);
      process.exit(0);
    }
  }
}
console.log('127.0.0.1');
NODE
)

CERT_PATH="$CERT_DIR/cert.pem"
KEY_PATH="$CERT_DIR/key.pem"

echo "Generating certificate for: localhost, 127.0.0.1, ${MDNS_NAME}.local, ${LAN_IP}"
mkcert -cert-file "$CERT_PATH" -key-file "$KEY_PATH" "localhost" "127.0.0.1" "${MDNS_NAME}.local" "$LAN_IP"

echo
cat <<EOF
Generated certificate files:
  HTTPS_CERT_PATH=$CERT_PATH
  HTTPS_KEY_PATH=$KEY_PATH

Add these lines to your .env file:
HTTPS_CERT_PATH=$CERT_PATH
HTTPS_KEY_PATH=$KEY_PATH
HTTPS_PORT=3443
EOF
