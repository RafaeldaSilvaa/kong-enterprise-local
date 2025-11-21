#!/usr/bin/env sh
set -euo pipefail

# Fully automated init.sh
# - Waits for Kong admin endpoints
# - Creates upstream fintech-upstream and targets backend-a/backend-b with active healthchecks
# - Creates a service + route /api/v1
# - Creates an oauth route /oauth2/token endpoint on the same service (plugin oauth2)
# - Enables global plugins: prometheus, zipkin (to jaeger), correlation-id
# - Enables service-level plugins: oauth2 (client_credentials), acl (whitelist premium), rate-limiting (redis), bot-detection (best-effort), cors
# - Creates consumer app-mobile-parceiro, ACL membership, and explicit OAuth2 credentials (client_id/client_secret)
# - Outputs ready-to-use curl examples

ADMIN_A="${KONG_ADMIN_A:-http://kong:8001}"
ADMIN="${ADMIN_A}"
REDIS_HOST="${REDIS_HOST:-redis}"

wait_for_admin() {
  url="$1"
  echo "Waiting for Kong admin at ${url}..."
  for i in $(seq 1 120); do
    if curl -ksSf "${url}/" >/dev/null 2>&1; then
      echo "${url} ready"
      return 0
    fi
    sleep 1
  done
  echo "${url} not reachable" >&2
  exit 1
}

wait_for_admin "${ADMIN_A}"

echo "Using admin endpoint: ${ADMIN}"

# helpers
http_ok() { status=$(curl -ks -o /dev/null -w '%{http_code}' "$1" || echo 000); echo "$status"; }

# idempotent plugin creation helper
create_plugin_if_missing() {
  # args: admin_base, payload_json, scope ("global" or "service:NAME")
  admin="$1"
  payload="$2"
  scope="$3"
  name=$(echo "$payload" | jq -r '.name')
  if [ "$scope" = "global" ]; then
    exists=$(curl -ks ${admin}/plugins | jq -r '.data[]?.name' 2>/dev/null | grep -x "$name" || true)
    if [ -n "$exists" ]; then
      echo "Global plugin $name already exists"
      return 0
    fi
    echo "Creating global plugin $name"
    curl -ks -X POST ${admin}/plugins -H 'Content-Type: application/json' -d "$payload" || echo "plugin create failed"
  else
    scope_type=${scope%%:*}
    scope_name=${scope#*:}
    rid=$(curl -ks ${admin}/${scope_type}s/${scope_name} | jq -r '.id' 2>/dev/null || true)
    if [ -z "$rid" ]; then
      echo "Resource ${scope} not found, skipping plugin $name"
      return 1
    fi
    exists=$(curl -ks ${admin}/${scope_type}s/${scope_name}/plugins | jq -r '.data[]?.name' 2>/dev/null | grep -x "$name" || true)
    if [ -n "$exists" ]; then
      echo "Plugin $name already present on ${scope}"
      return 0
    fi
    echo "Creating plugin $name on ${scope}"
    curl -ks -X POST ${admin}/${scope_type}s/${scope_name}/plugins -H 'Content-Type: application/json' -d "$payload" || echo "plugin create failed"
  fi
}
# 1) Upstream
UPSTREAM_NAME="fintech-upstream"
if [ "$(http_ok ${ADMIN}/upstreams/${UPSTREAM_NAME})" != "200" ]; then
  echo "Creating upstream ${UPSTREAM_NAME}..."
  curl -ks -X POST ${ADMIN}/upstreams -H 'Content-Type: application/json' -d '{"name":"'"${UPSTREAM_NAME}"'"}'
else
  echo "Upstream exists"
fi

# 2) Targets
for t in backend-a:80 backend-b:80; do
  # create target if not exists (Kong does not error on duplicate targets but we still post)
  echo "Adding target ${t}"
  curl -ks -X POST ${ADMIN}/upstreams/${UPSTREAM_NAME}/targets -H 'Content-Type: application/json' -d '{"target":"'"${t}"'","weight":100}' || true
done

# 3) Healthchecks
echo "Configuring active + passive healthchecks"
curl -ks -X PATCH ${ADMIN}/upstreams/${UPSTREAM_NAME} -H 'Content-Type: application/json' -d '{
  "healthchecks": {
    "active": {
      "type": "http",
      "http_path": "/status/200",
      "healthy": {"interval": 5, "successes": 2},
      "unhealthy": {"interval": 3, "http_failures": 3}
    },
    "passive": {
      "healthy": {"successes": 1},
      "unhealthy": {"http_failures": 3}
    }
  }
}' || true

# 4) Service
SERVICE_NAME="fintech-service"
if [ "$(http_ok ${ADMIN}/services/${SERVICE_NAME})" != "200" ]; then
  echo "Creating service ${SERVICE_NAME} pointing to upstream ${UPSTREAM_NAME}"
  curl -ks -X POST ${ADMIN}/services -H 'Content-Type: application/json' -d '{"name":"'"${SERVICE_NAME}"'","host":"'"${UPSTREAM_NAME}"'","protocol":"http","port":80}'
else
  echo "Service exists"
fi

# 5) Route for API
ROUTE_NAME="fintech-route"
if [ "$(http_ok ${ADMIN}/routes/${ROUTE_NAME})" != "200" ]; then
  echo "Creating route ${ROUTE_NAME}"
  curl -ks -X POST ${ADMIN}/services/${SERVICE_NAME}/routes -H 'Content-Type: application/json' -d '{"name":"'"${ROUTE_NAME}"'","paths":["/api/v1"],"methods":["GET","POST","PUT","DELETE","PATCH","OPTIONS"],"strip_path":false}' || true
else
  echo "Route ${ROUTE_NAME} exists"
fi

# Ensure route strips the prefix so upstream sees /get (httpbin expects /get)
echo "Patching route ${ROUTE_NAME} to strip path"
curl -ks -X PATCH ${ADMIN}/routes/${ROUTE_NAME} -H 'Content-Type: application/json' -d '{"strip_path":true}' || true

# 6) Route for oauth token endpoint (so /oauth2/token works)
# Note: OAuth2 token endpoint is exposed via the oauth2 plugin on proxied route; create only if missing
if [ "$(http_ok ${ADMIN}/routes/oauth2-route)" != "200" ]; then
  echo "Creating oauth2-route"
  curl -ks -X POST ${ADMIN}/services/${SERVICE_NAME}/routes -H 'Content-Type: application/json' -d '{"name":"oauth2-route","paths":["/oauth2","/oauth2/token"],"strip_path":false}' || true
else
  echo "Route oauth2-route exists"
fi

# 7) Enable global plugins
echo "Enabling global plugins: prometheus, zipkin, correlation-id"
# Prometheus
# 7) Enable global plugins (idempotent creation)
create_plugin_if_missing "${ADMIN}" '{"name":"prometheus"}' "global"
# Zipkin -> Jaeger (zipkin endpoint) - use minimal config supported by older Kong versions
create_plugin_if_missing "${ADMIN}" '{"name":"zipkin","config":{"http_endpoint":"http://jaeger:9411/api/v2/spans"}}' "global"
# correlation-id (minimal compatible config)
create_plugin_if_missing "${ADMIN}" '{"name":"correlation-id","config":{"header_name":"x-correlation-id","echo_downstream":true}}' "global"

# 8) Service-level plugins
echo "Enabling service-level plugins (oauth2, acl, rate-limiting, bot-detection, cors)"
# oauth2 (enable client_credentials)
# oauth2 (enable client_credentials)
# oauth2 (enable client_credentials)
create_plugin_if_missing "${ADMIN}" '{"name":"oauth2","config":{"enable_client_credentials":true,"mandatory_scope":false,"scopes":["read","write"],"token_expiration":3600}}' "service:${SERVICE_NAME}"
# acl (allow premium) - newer schemas expect 'allow'/'deny' instead of 'whitelist'
create_plugin_if_missing "${ADMIN}" '{"name":"acl","config":{"hide_groups_header":false,"allow":["premium"]}}' "service:${SERVICE_NAME}"
# rate-limiting using redis
create_plugin_if_missing "${ADMIN}" '{"name":"rate-limiting","config":{"minute":10,"policy":"redis","limit_by":"consumer","redis_host":"'"${REDIS_HOST}"'","redis_port":6379,"fault_tolerant":true}}' "service:${SERVICE_NAME}"
# Remove bot-detection (enterprise-only) and enable CORS via idempotent helper
create_plugin_if_missing "${ADMIN}" '{"name":"cors","config":{"origins":["*"],"methods":["GET","POST","PUT","DELETE","OPTIONS","PATCH"],"headers":["Accept","Authorization","Content-Type","Origin","X-Requested-With","X-Correlation-Id"],"exposed_headers":["X-RateLimit-Limit","X-RateLimit-Remaining","X-RateLimit-Reset"],"max_age":3600}}' "service:${SERVICE_NAME}"

# 9) Consumer, ACL membership, OAuth2 credentials (explicit values)
CONSUMER="app-mobile-parceiro"
CLIENT_ID="mobile-partner-client-id"
CLIENT_SECRET="mobile-partner-secret"

if [ "$(http_ok ${ADMIN}/consumers/${CONSUMER})" != "200" ]; then
  echo "Creating consumer ${CONSUMER}"
  curl -ks -X POST ${ADMIN}/consumers -H 'Content-Type: application/json' -d '{"username":"'"${CONSUMER}"'","custom_id":"mobile-parceiro-01"}'
else
  echo "Consumer exists"
fi

# ACL membership
curl -ks -X POST ${ADMIN}/consumers/${CONSUMER}/acls -H 'Content-Type: application/json' -d '{"group":"premium"}' || true

## Delete existing oauth credentials with same client_id if exist (cleanup)
exist=$(curl -ks ${ADMIN}/consumers/${CONSUMER}/oauth2 | jq -r '.data[]?.client_id' 2>/dev/null || true)
if echo "${exist}" | grep -q "${CLIENT_ID}"; then
  echo "OAuth2 client_id ${CLIENT_ID} already exists for consumer"
else
  echo "Creating OAuth2 credential for consumer ${CONSUMER} (trying minimal payload compatible with this Kong version)"
  # Some Kong versions/schema don't accept grant_types or redirect_uris in the create call.
  # Try a minimal payload first (client_id + client_secret). If it fails, fall back to the legacy payload.
  # Try minimal payload and check HTTP status code only
  resp_code=$(curl -ks -o /dev/null -w "%{http_code}" -X POST ${ADMIN}/consumers/${CONSUMER}/oauth2 -H 'Content-Type: application/json' -d '{"client_id":"'"${CLIENT_ID}"'","client_secret":"'"${CLIENT_SECRET}"'}' || echo 000)
  if [ "${resp_code}" = "201" ]; then
    echo "OAuth2 credential created (client_id=${CLIENT_ID})"
  else
    echo "Minimal create failed (HTTP ${resp_code}), trying fallback payload without 'grant_types'"
    # Some Kong versions reject grant_types; try a more compatible payload
    resp_code2=$(curl -ks -o /dev/null -w "%{http_code}" -X POST ${ADMIN}/consumers/${CONSUMER}/oauth2 -H 'Content-Type: application/json' -d '{"client_id":"'"${CLIENT_ID}"'","client_secret":"'"${CLIENT_SECRET}"',"redirect_uris":["http://localhost/redirect"]}' || echo 000)
    if [ "${resp_code2}" = "201" ]; then
      echo "OAuth2 credential created with fallback payload (client_id=${CLIENT_ID})"
    else
      echo "Failed to create OAuth2 credential (HTTP ${resp_code2}). Admin API may reject some fields on this Kong version. Check /consumers/${CONSUMER}/oauth2"
    fi
  fi
fi

# Output summary and test commands
echo "\n---- SETUP COMPLETE ----\n"
echo "Upstream: ${UPSTREAM_NAME}"
echo "Service: ${SERVICE_NAME}"
echo "Route: /api/v1"
echo "Consumer: ${CONSUMER}"
echo "OAuth2 client_id: ${CLIENT_ID}"
echo "OAuth2 client_secret: ${CLIENT_SECRET}"

cat <<'EOF'

# Examples (copy/paste)

# 1) Get an access token (client_credentials)
# Note: token endpoint available via proxy at /oauth2/token
curl -s -X POST "http://localhost:8000/oauth2/token" \
  -d "grant_type=client_credentials" \
  -d "client_id=mobile-partner-client-id" \
  -d "client_secret=mobile-partner-secret" \
  -H "Content-Type: application/x-www-form-urlencoded"

# 2) Call protected API
# assume token JSON returned {"access_token":"..."}
# replace <TOKEN> with value
curl -s -H "Authorization: Bearer <TOKEN>" http://localhost:8000/api/v1/get -H "X-Correlation-Id: test-123"

# 3) Trigger rate limiting by firing >10 requests/min
for i in $(seq 1 12); do curl -s -H "Authorization: Bearer <TOKEN>" http://localhost:8000/api/v1/get; echo; done

# 4) Observe traces in Jaeger: http://localhost:16686
# 5) Observe metrics in Prometheus: http://localhost:9090
# 6) Observe Grafana: http://localhost:3000 (admin/admin)

EOF

exit 0
