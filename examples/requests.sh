#!/usr/bin/env bash
# examples/requests.sh - convenience script with examples to run after stack is up
set -euo pipefail

CLIENT_ID=mobile-partner-client-id
CLIENT_SECRET=mobile-partner-secret

echo "Requesting token..."
TOKEN_JSON=$(curl -s -X POST "http://localhost:8000/oauth2/token" -d "grant_type=client_credentials" -d "client_id=${CLIENT_ID}" -d "client_secret=${CLIENT_SECRET}" -H "Content-Type: application/x-www-form-urlencoded")
ACCESS_TOKEN=$(echo "$TOKEN_JSON" | jq -r .access_token)
echo "Access token: $ACCESS_TOKEN"

echo "Calling protected endpoint..."
curl -s -H "Authorization: Bearer ${ACCESS_TOKEN}" http://localhost:8000/api/v1/get -H "X-Correlation-Id: example-req-1" | jq .

echo "Triggering rate limit (12 requests)..."
for i in $(seq 1 12); do
  resp=$(curl -s -o /dev/stderr -w "HTTP_STATUS:%{http_code}\n" -H "Authorization: Bearer ${ACCESS_TOKEN}" http://localhost:8000/api/v1/get)
  echo "--- request $i ---"
done
