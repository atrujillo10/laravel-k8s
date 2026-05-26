#!/usr/bin/env bash
set -euo pipefail

# Configurable via env vars
IMAGE="${IMAGE:-laravel-k8s:dev}"
RELEASE="${RELEASE:-laravel}"
CHART="${CHART:-./chart/laravel-app}"
NAMESPACE="${NAMESPACE:-laravel-prod}"
ROLLOUT_TIMEOUT="${ROLLOUT_TIMEOUT:-180s}"

cd "$(dirname "$0")/.."

bold()  { printf '\033[1m%s\033[0m\n' "$*"; }
step()  { printf '\n\033[1;34m▶ %s\033[0m\n' "$*"; }
ok()    { printf '\033[1;32m✓ %s\033[0m\n' "$*"; }
fail()  { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

require() {
  command -v "$1" >/dev/null 2>&1 || fail "missing required command: $1"
}

require docker
require kubectl
require helm

# ------------------------------------------------------------------------------
step "Build image: $IMAGE"
DOCKER_BUILDKIT=1 docker build -t "$IMAGE" .

# ------------------------------------------------------------------------------
step "Load image into local Kubernetes"
ctx=$(kubectl config current-context)
case "$ctx" in
  minikube)
    minikube image load "$IMAGE"
    ;;
  kind-*)
    require kind
    kind load docker-image "$IMAGE" --name "${ctx#kind-}"
    ;;
  docker-desktop|orbstack|rancher-desktop)
    echo "Context '$ctx' shares Docker's image store — nothing to load."
    ;;
  *)
    echo "Unknown context '$ctx'. Skipping image load — make sure the cluster can pull $IMAGE." >&2
    ;;
esac

# ------------------------------------------------------------------------------
step "Deploy: helm upgrade --install $RELEASE → ns/$NAMESPACE"
helm upgrade --install "$RELEASE" "$CHART" \
  --namespace "$NAMESPACE" \
  --create-namespace

# ------------------------------------------------------------------------------
step "Wait for rollout (timeout $ROLLOUT_TIMEOUT)"
kubectl -n "$NAMESPACE" rollout status deployment/laravel-app --timeout="$ROLLOUT_TIMEOUT"

# ------------------------------------------------------------------------------
step "Verify"

bold "Resources:"
kubectl -n "$NAMESPACE" get pods,svc,hpa -l app.kubernetes.io/name=laravel-app

echo
bold "Pod readiness:"
not_ready=$(kubectl -n "$NAMESPACE" get pods -l app=laravel-app \
  -o jsonpath='{range .items[?(@.status.containerStatuses[0].ready==false)]}{.metadata.name}{"\n"}{end}' || true)
[ -z "$not_ready" ] || fail "pods not ready: $not_ready"
ok "all pods ready"

echo
bold "Smoke test: GET /health through FPM"
pod=$(kubectl -n "$NAMESPACE" get pod -l app=laravel-app -o jsonpath='{.items[0].metadata.name}')
[ -n "$pod" ] || fail "no laravel-app pod found"

body=$(kubectl -n "$NAMESPACE" exec "$pod" -- sh -c '
  SCRIPT_FILENAME=/var/www/html/public/index.php \
  SCRIPT_NAME=/index.php \
  REQUEST_METHOD=GET \
  REQUEST_URI=/health \
  cgi-fcgi -bind -connect 127.0.0.1:9000
' | tail -n 1)

echo "  pod=$pod  response=$body"
echo "$body" | grep -q '"status":"ok"' \
  && ok "/health returned ok" \
  || fail "/health did not return ok"

echo
ok "Deployment complete."
