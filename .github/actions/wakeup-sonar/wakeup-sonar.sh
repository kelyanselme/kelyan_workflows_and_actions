#!/bin/bash
# Wake up a SonarQube instance behind a Sablier middleware (proxied by Cloudflare, so a request cannot hang
# while the container starts) and wait until it is ready to receive an analysis.
#
# `/` and even `/api/server/version` can answer before SonarQube is usable: Sablier serves its own waiting page,
# then SonarQube answers while it is still starting (Elasticsearch, database). We wait for
# `/api/system/status` to report `"status":"UP"`, which is what the scanner needs.

set -uo pipefail

: "${SONAR_INSTANCE_URL:?SONAR_INSTANCE_URL is required}"
TIMEOUT_SECONDS="${SONAR_WAKEUP_TIMEOUT:-300}"
INTERVAL_SECONDS="${SONAR_WAKEUP_INTERVAL:-10}"

STATUS_URL="${SONAR_INSTANCE_URL%/}/api/system/status"
echo "Waiting for SonarQube to be UP (timeout ${TIMEOUT_SECONDS}s)"

deadline=$((SECONDS + TIMEOUT_SECONDS))
attempt=0
while true; do
  attempt=$((attempt + 1))
  # each request is short: Sablier / Cloudflare answer immediately, a stuck request must not eat the whole timeout
  body=$(curl -sS --max-time 20 -w $'\n%{http_code}' "$STATUS_URL" 2>&1)
  http_code=${body##*$'\n'}
  body=${body%$'\n'*}
  status=$(printf '%s' "$body" | grep -o '"status" *: *"[A-Z_]*"' | head -n1 | grep -o '[A-Z_]*"$' | tr -d '"')

  if [ "$http_code" = "200" ] && [ "$status" = "UP" ]; then
    echo "SonarQube is UP (attempt $attempt)"
    exit 0
  fi

  echo "Attempt $attempt: HTTP ${http_code:-none}, status ${status:-unknown}"

  case "$status" in
    DB_MIGRATION_NEEDED)
      # will not become UP on its own: an admin must open /setup
      echo "::error::SonarQube reports status $status"
      exit 1
      ;;
  esac

  if [ $((SECONDS + INTERVAL_SECONDS)) -ge "$deadline" ]; then
    echo "::error::SonarQube was not UP after ${TIMEOUT_SECONDS}s"
    exit 1
  fi
  sleep "$INTERVAL_SECONDS"
done
