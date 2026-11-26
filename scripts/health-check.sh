#!/usr/bin/env bash
# Verify the deployed StartTech application through CloudFront.
#
# Usage: scripts/health-check.sh [https://dxxxx.cloudfront.net]
# Without an argument the CloudFront domain is discovered from the distribution comment.
# Set ONLY_API=1 to skip the frontend checks.
# Checks: API health (200), SPA root (200) and an SPA deep link (200 through the error rewrite).
set -euo pipefail

RETRIES="${RETRIES:-10}"
DELAY="${DELAY:-15}"

if [ $# -ge 1 ]; then
  BASE_URL="${1%/}"
else
  DOMAIN="$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='starttech-distribution'].DomainName | [0]" --output text)"
  BASE_URL="https://${DOMAIN}"
fi

check() {
  local name="$1" path="$2" expected="$3" attempt code
  for attempt in $(seq 1 "$RETRIES"); do
    code="$(curl -s -o /tmp/health-body -w '%{http_code}' --max-time 15 "${BASE_URL}${path}" || echo 000)"
    if [ "$code" = "$expected" ]; then
      printf 'PASS  %-22s %s -> %s\n' "$name" "$path" "$code"
      return 0
    fi
    printf 'WAIT  %-22s %s -> %s (attempt %s of %s)\n' "$name" "$path" "$code" "$attempt" "$RETRIES"
    sleep "$DELAY"
  done
  printf 'FAIL  %-22s %s\n' "$name" "$path"
  head -c 500 /tmp/health-body 2>/dev/null || true
  echo
  return 1
}

echo "Checking ${BASE_URL}"
status=0
check "API health" "/api/v1/health" 200 || status=1
[ -f /tmp/health-body ] && { echo "Health response: $(head -c 300 /tmp/health-body)"; }
if [ "${ONLY_API:-0}" != "1" ]; then
  check "Frontend root" "/" 200 || status=1
  check "SPA deep link" "/todos" 200 || status=1
fi
exit "$status"
