#!/bin/sh
set -e
# installs curl/jq if missing (Alpine)
apk add --no-cache curl jq >/dev/null 2>&1 || true

echo "Requesting token from Kong (HTTPS 8443)..."
resp=$(curl -sSk -X POST https://kong:8443/oauth2/token \
  -u 'mobile-partner-client-id:mobile-partner-secret' \
  -d 'grant_type=client_credentials' \
  -H 'Content-Type: application/x-www-form-urlencoded')

echo "RAW RESPONSE: $resp"

# extract token using jq
TOKEN=$(echo "$resp" | jq -r .access_token)
if [ -z "$TOKEN" ] || [ "$TOKEN" = "null" ]; then
  echo "Failed to extract token. Response was: $resp" >&2
  exit 1
fi

echo "TOKEN: $TOKEN"

echo "Calling proxied API /api/v1/get..."
curl -sSk -H "Authorization: Bearer $TOKEN" http://kong:8000/api/v1/get -H "X-Correlation-Id: test-123" || echo "api call failed"
