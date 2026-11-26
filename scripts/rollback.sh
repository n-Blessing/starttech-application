#!/usr/bin/env bash
# Roll back the StartTech backend or frontend.
#
# Usage:
#   scripts/rollback.sh backend [REVISION]   undo deployment/backend-api (previous revision by default)
#   scripts/rollback.sh frontend GIT_REF     rebuild and republish the frontend from GIT_REF
#   scripts/rollback.sh history              show the backend rollout history
set -euo pipefail

TARGET="${1:-backend}"
AWS_REGION="${AWS_REGION:-eu-west-1}"
CLUSTER_NAME="${CLUSTER_NAME:-starttech-cluster}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

connect_cluster() {
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$AWS_REGION" >/dev/null
}

case "$TARGET" in
  backend)
    connect_cluster
    REVISION="${2:-}"
    kubectl rollout history deployment/backend-api
    if [ -n "$REVISION" ]; then
      log "Rolling back deployment/backend-api to revision ${REVISION}"
      kubectl rollout undo deployment/backend-api --to-revision="$REVISION"
    else
      log "Rolling back deployment/backend-api to the previous revision"
      kubectl rollout undo deployment/backend-api
    fi
    kubectl rollout status deployment/backend-api --timeout=300s
    kubectl get deployment backend-api -o jsonpath='{.spec.template.spec.containers[0].image}{"\n"}'
    ;;
  frontend)
    REF="${2:?Provide the git ref to restore, for example: scripts/rollback.sh frontend HEAD~1}"
    WORKTREE="$(mktemp -d)"
    log "Checking out ${REF} into a temporary worktree"
    git -C "$ROOT_DIR" worktree add --detach "$WORKTREE" "$REF"
    trap 'git -C "$ROOT_DIR" worktree remove --force "$WORKTREE"' EXIT
    "${WORKTREE}/scripts/deploy-frontend.sh"
    ;;
  history)
    connect_cluster
    kubectl rollout history deployment/backend-api
    ;;
  *)
    echo "Unknown target: ${TARGET}. Use backend, frontend or history." >&2
    exit 1
    ;;
esac
