#!/usr/bin/env bash
# Build the React frontend and publish it to the StartTech S3 bucket behind CloudFront.
#
# Usage: scripts/deploy-frontend.sh
# Environment overrides:
#   AWS_REGION                  default eu-west-1
#   S3_BUCKET                   discovered automatically (name contains starttech-frontend-bucket)
#   CLOUDFRONT_DISTRIBUTION_ID  discovered automatically (comment starttech-distribution)
#   SKIP_BUILD=1                publish an existing frontend/dist without rebuilding
set -euo pipefail

AWS_REGION="${AWS_REGION:-eu-west-1}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FRONTEND_DIR="${ROOT_DIR}/frontend"
BUILD_DIR="${FRONTEND_DIR}/dist"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

if [ -z "${S3_BUCKET:-}" ]; then
  S3_BUCKET="$(aws s3api list-buckets \
    --query "Buckets[?contains(Name, 'starttech-frontend-bucket')].Name | [0]" --output text)"
fi
if [ -z "${CLOUDFRONT_DISTRIBUTION_ID:-}" ]; then
  CLOUDFRONT_DISTRIBUTION_ID="$(aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='starttech-distribution'].Id | [0]" --output text)"
fi
if [ -z "$S3_BUCKET" ] || [ "$S3_BUCKET" = "None" ]; then
  echo "Could not find the frontend bucket. Has the infrastructure been deployed?" >&2
  exit 1
fi
if [ -z "$CLOUDFRONT_DISTRIBUTION_ID" ] || [ "$CLOUDFRONT_DISTRIBUTION_ID" = "None" ]; then
  echo "Could not find the CloudFront distribution." >&2
  exit 1
fi

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  log "Installing dependencies"
  npm ci --prefix "$FRONTEND_DIR"
  log "Running npm audit (production dependencies, high and critical)"
  npm audit --prefix "$FRONTEND_DIR" --omit=dev --audit-level=high
  log "Building the static site"
  npm run build --prefix "$FRONTEND_DIR"
fi

[ -f "${BUILD_DIR}/index.html" ] || { echo "Build output not found in ${BUILD_DIR}" >&2; exit 1; }

log "Uploading hashed assets to s3://${S3_BUCKET} with long lived caching"
aws s3 sync "$BUILD_DIR" "s3://${S3_BUCKET}" --delete \
  --exclude "index.html" \
  --cache-control "public,max-age=31536000,immutable"

log "Uploading index.html without caching so new releases are picked up immediately"
aws s3 cp "${BUILD_DIR}/index.html" "s3://${S3_BUCKET}/index.html" \
  --cache-control "no-cache,no-store,must-revalidate" --content-type "text/html"

log "Invalidating CloudFront distribution ${CLOUDFRONT_DISTRIBUTION_ID}"
aws cloudfront create-invalidation --distribution-id "$CLOUDFRONT_DISTRIBUTION_ID" --paths "/*" \
  --query "Invalidation.Id" --output text

DOMAIN="$(aws cloudfront get-distribution --id "$CLOUDFRONT_DISTRIBUTION_ID" --query "Distribution.DomainName" --output text)"
log "Frontend published: https://${DOMAIN}"
