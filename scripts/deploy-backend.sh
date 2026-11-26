#!/usr/bin/env bash
# Build, push and roll out the Go API to Amazon EKS.
#
# Usage:
#   scripts/deploy-backend.sh [deploy|sync-origin]
#
#   deploy       (default) build and push the image (unless SKIP_BUILD=1), update
#                k8s/deployment.yaml with the new tag, refresh the runtime ConfigMap and
#                Secret, apply k8s/ and wait for the rollout. Rolls back on failure.
#   sync-origin  point the CloudFront ALB-Backend origin at the ingress ALB.
#
# Environment:
#   AWS_REGION       default eu-west-1
#   CLUSTER_NAME     default starttech-cluster
#   IMAGE_TAG        default the current git SHA
#   MONGO_URI        MongoDB Atlas connection string (required on first deploy)
#   JWT_SECRET_KEY   JWT signing key (generated on first deploy when absent)
#   SKIP_BUILD=1     use an image that was already pushed with IMAGE_TAG
set -euo pipefail

ACTION="${1:-deploy}"
AWS_REGION="${AWS_REGION:-eu-west-1}"
CLUSTER_NAME="${CLUSTER_NAME:-starttech-cluster}"
REPOSITORY="starttech-backend-api"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MANIFEST="${ROOT_DIR}/k8s/deployment.yaml"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
REGISTRY="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
IMAGE_TAG="${IMAGE_TAG:-$(git -C "$ROOT_DIR" rev-parse --short=12 HEAD)}"
IMAGE="${REGISTRY}/${REPOSITORY}:${IMAGE_TAG}"

distribution_id() {
  aws cloudfront list-distributions \
    --query "DistributionList.Items[?Comment=='starttech-distribution'].Id | [0]" --output text
}

build_and_push() {
  log "Building ${IMAGE}"
  docker build -t "$IMAGE" "${ROOT_DIR}/backend"
  log "Logging in to ECR"
  aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY"
  log "Pushing ${IMAGE}"
  docker push "$IMAGE"
}

update_manifest() {
  log "Setting image in k8s/deployment.yaml to ${IMAGE}"
  sed -i.bak -E "s#^([[:space:]]*image:[[:space:]]*).*${REPOSITORY}:.*#\1${IMAGE}#" "$MANIFEST"
  rm -f "${MANIFEST}.bak"
  grep -q "image: ${IMAGE}" "$MANIFEST" || { echo "Failed to update the image in ${MANIFEST}" >&2; exit 1; }
}

connect_cluster() {
  log "Connecting to EKS cluster ${CLUSTER_NAME}"
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION"
}

apply_runtime_config() {
  local redis_host dist domain
  redis_host="$(aws elasticache describe-cache-clusters --cache-cluster-id starttech-redis \
    --show-cache-node-info --region "$AWS_REGION" \
    --query "CacheClusters[0].CacheNodes[0].Endpoint.Address" --output text)"
  dist="$(distribution_id)"
  domain="$(aws cloudfront get-distribution --id "$dist" --query "Distribution.DomainName" --output text)"

  log "Applying ConfigMap backend-config (REDIS_HOST=${redis_host})"
  kubectl create configmap backend-config \
    --from-literal=REDIS_HOST="$redis_host" \
    --from-literal=REDIS_PORT="6379" \
    --from-literal=ALLOWED_ORIGINS="https://${domain}" \
    --from-literal=COOKIE_DOMAINS="${domain}" \
    --dry-run=client -o yaml | kubectl apply -f -

  if [ -n "${MONGO_URI:-}" ]; then
    local jwt="${JWT_SECRET_KEY:-}"
    if [ -z "$jwt" ]; then
      jwt="$(kubectl get secret backend-secrets -o jsonpath='{.data.JWT_SECRET_KEY}' 2>/dev/null | base64 -d || true)"
      [ -n "$jwt" ] || jwt="$(openssl rand -hex 32)"
    fi
    log "Applying Secret backend-secrets"
    kubectl create secret generic backend-secrets \
      --from-literal=MONGO_URI="$MONGO_URI" \
      --from-literal=JWT_SECRET_KEY="$jwt" \
      --dry-run=client -o yaml | kubectl apply -f -
  elif ! kubectl get secret backend-secrets >/dev/null 2>&1; then
    echo "MONGO_URI is not set and the backend-secrets Secret does not exist yet." >&2
    exit 1
  else
    log "MONGO_URI not provided, keeping the existing backend-secrets Secret"
  fi
}

rollout() {
  log "Applying Kubernetes manifests"
  kubectl apply -f "${ROOT_DIR}/k8s/"
  log "Waiting for rollout of deployment/backend-api"
  if ! kubectl rollout status deployment/backend-api --timeout=300s; then
    log "Rollout failed, rolling back to the previous revision"
    kubectl rollout undo deployment/backend-api
    kubectl rollout status deployment/backend-api --timeout=300s || true
    exit 1
  fi
}

sync_origin() {
  local alb="" dist tmp etag current
  log "Waiting for the ingress ALB hostname"
  for _ in $(seq 1 40); do
    alb="$(kubectl get ingress backend-api -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
    [ -n "$alb" ] && break
    sleep 15
  done
  [ -n "$alb" ] || { echo "The ingress has no ALB hostname yet." >&2; exit 1; }

  dist="$(distribution_id)"
  tmp="$(mktemp -d)"
  aws cloudfront get-distribution-config --id "$dist" > "${tmp}/current.json"
  etag="$(jq -r '.ETag' "${tmp}/current.json")"
  current="$(jq -r '.DistributionConfig.Origins.Items[] | select(.Id=="ALB-Backend") | .DomainName' "${tmp}/current.json")"

  if [ "$current" = "$alb" ]; then
    log "CloudFront ALB-Backend origin already points at ${alb}"
  else
    log "Updating CloudFront ALB-Backend origin from ${current} to ${alb}"
    jq --arg alb "$alb" '.DistributionConfig
      | .Origins.Items |= map(if .Id == "ALB-Backend" then .DomainName = $alb else . end)' \
      "${tmp}/current.json" > "${tmp}/updated.json"
    aws cloudfront update-distribution --id "$dist" --if-match "$etag" \
      --distribution-config "file://${tmp}/updated.json" --query "Distribution.Status" --output text
    log "Waiting for the distribution to deploy (this can take a few minutes)"
    aws cloudfront wait distribution-deployed --id "$dist"
  fi
  rm -rf "$tmp"
}

case "$ACTION" in
  deploy)
    [ "${SKIP_BUILD:-0}" = "1" ] || build_and_push
    update_manifest
    connect_cluster
    apply_runtime_config
    rollout
    sync_origin
    log "Backend deployed: ${IMAGE}"
    ;;
  sync-origin)
    connect_cluster
    sync_origin
    ;;
  *)
    echo "Unknown action: ${ACTION}. Use deploy or sync-origin." >&2
    exit 1
    ;;
esac
