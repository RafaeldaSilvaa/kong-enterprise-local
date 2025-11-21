#!/bin/sh
# Generate self-signed SSL certificate for Kong (runs once at startup)
# Stores in a volume-mounted location so it persists across container restarts

set -e

CERT_DIR="/usr/local/kong/certs"
CERT_FILE="${CERT_DIR}/kong.crt"
KEY_FILE="${CERT_DIR}/kong.key"

mkdir -p "${CERT_DIR}"

# Only generate if cert doesn't exist
if [ ! -f "${CERT_FILE}" ] || [ ! -f "${KEY_FILE}" ]; then
  echo "[CERT] Generating self-signed SSL certificate for localhost..."
  openssl req -x509 \
    -newkey rsa:2048 \
    -keyout "${KEY_FILE}" \
    -out "${CERT_FILE}" \
    -days 36500 \
    -nodes \
    -subj "/CN=localhost/O=Kong-Local/C=BR"
  echo "[CERT] Certificate generated: ${CERT_FILE}"
  echo "[CERT] Private key generated: ${KEY_FILE}"
else
  echo "[CERT] Certificate already exists, skipping generation"
fi

# Verify certificate validity
echo "[CERT] Certificate details:"
openssl x509 -in "${CERT_FILE}" -noout -subject -dates

echo "[CERT] Setup complete!"
