#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-laravel-prod}"
SERVICE="${SERVICE:-laravel-app}"
IMAGE="${IMAGE:-laravel-k8s:dev}"
LOAD_DURATION="${LOAD_DURATION:-45}"
LOAD_PARALLEL="${LOAD_PARALLEL:-8}"
SCALE_TIMEOUT="${SCALE_TIMEOUT:-120}"

cd "$(dirname "$0")/.."

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
step() { printf '\n\033[1;34m▶ %s\033[0m\n' "$*"; }
ok()   { printf '  \033[1;32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[1;33m⚠\033[0m %s\n' "$*"; }
fail() { printf '  \033[1;31m✗\033[0m %s\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null || fail "kubectl not found"

pod=$(kubectl -n "$NAMESPACE" get pod -l app=laravel-app \
  -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
[ -n "$pod" ] || fail "no laravel-app pod in ns/$NAMESPACE — run scripts/deploy.sh first"

# Send a FastCGI request through the Service from inside an existing pod.
# Usage: fcgi_get URI [QUERY_STRING]
fcgi_get() {
  local uri="$1" qs="${2:-}"
  kubectl -n "$NAMESPACE" exec "$pod" -- sh -c "
    SCRIPT_FILENAME=/var/www/html/public/index.php \
    SCRIPT_NAME=/index.php \
    REQUEST_METHOD=GET \
    REQUEST_URI='$uri${qs:+?$qs}' \
    QUERY_STRING='$qs' \
    cgi-fcgi -bind -connect $SERVICE:9000
  " 2>/dev/null
}

# Extract the JSON body from CGI output (everything after the first blank line).
body_of() { awk 'b{print; next} /^\r?$/{b=1}'; }

assert_contains() {
  local needle="$1" haystack="$2" label="$3"
  if printf '%s' "$haystack" | grep -q -- "$needle"; then
    ok "$label"
  else
    fail "$label — expected to contain '$needle', got: $haystack"
  fi
}

# ------------------------------------------------------------------------------
step "Endpoint tests (via Service from inside cluster)"

b=$(fcgi_get /health | body_of | tail -n1)
echo "  GET /health    → $b"
assert_contains '"status":"ok"' "$b" "/health returns ok"

b=$(fcgi_get /ready | body_of | tail -n1)
echo "  GET /ready     → $b"
assert_contains '"status":"ready"' "$b" "/ready returns ready"
assert_contains '"database":"ok"' "$b" "/ready DB check passes"

b=$(fcgi_get /info | body_of | tail -n1)
echo "  GET /info      → $b"
assert_contains '"pod":' "$b"       "/info has pod hostname"
assert_contains '"timestamp":' "$b" "/info has timestamp"
assert_contains '"memory":'    "$b" "/info has memory"

b=$(fcgi_get "/load-test" "duration=2&iteration=500000" | body_of | tail -n1)
echo "  GET /load-test → $b"
assert_contains '"iterations_done":' "$b" "/load-test reports iterations_done"
assert_contains '"duration_seconds":' "$b" "/load-test reports duration"

# ------------------------------------------------------------------------------
step "HPA load test"

initial=$(kubectl -n "$NAMESPACE" get hpa laravel-app-hpa \
  -o jsonpath='{.status.currentReplicas}')
[ -n "$initial" ] || initial=$(kubectl -n "$NAMESPACE" get deploy/laravel-app \
  -o jsonpath='{.spec.replicas}')

bold "  Initial replicas: $initial"
kubectl -n "$NAMESPACE" get hpa laravel-app-hpa | sed 's/^/  /'

kubectl -n "$NAMESPACE" delete pod loadgen --ignore-not-found=true \
  --grace-period=0 --force >/dev/null 2>&1 || true

cleanup() {
  kubectl -n "$NAMESPACE" delete pod loadgen --ignore-not-found=true \
    --grace-period=0 --force >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo
ok "launching loadgen pod: $LOAD_PARALLEL workers × ${LOAD_DURATION}s"
kubectl -n "$NAMESPACE" run loadgen --restart=Never \
  --image="$IMAGE" --image-pull-policy=IfNotPresent \
  --labels=app=loadgen --command -- sh -c "
    for i in \$(seq 1 $LOAD_PARALLEL); do
      ( SCRIPT_FILENAME=/var/www/html/public/index.php \
        SCRIPT_NAME=/index.php \
        REQUEST_METHOD=GET \
        REQUEST_URI='/load-test?duration=$LOAD_DURATION&iteration=100000000' \
        QUERY_STRING='duration=$LOAD_DURATION&iteration=100000000' \
        cgi-fcgi -bind -connect $SERVICE:9000 >/dev/null 2>&1 ) &
    done
    wait
  " >/dev/null

echo
bold "  Watching HPA every 5s (timeout ${SCALE_TIMEOUT}s)..."
deadline=$(( SECONDS + SCALE_TIMEOUT ))
peak=$initial
scaled=0
while [ $SECONDS -lt $deadline ]; do
  cpu=$(kubectl -n "$NAMESPACE" get hpa laravel-app-hpa \
    -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}' 2>/dev/null || echo '')
  replicas=$(kubectl -n "$NAMESPACE" get hpa laravel-app-hpa \
    -o jsonpath='{.status.currentReplicas}' 2>/dev/null || echo '')
  printf "  t=+%02ds  cpu=%s%%  replicas=%s\n" $SECONDS "${cpu:-?}" "${replicas:-?}"
  if [ -n "$replicas" ] && [ "$replicas" -gt "$peak" ]; then peak=$replicas; fi
  if [ -n "$replicas" ] && [ "$replicas" -gt "$initial" ]; then
    scaled=1; break
  fi
  sleep 5
done

echo
if [ "$scaled" = 1 ]; then
  ok "HPA scaled $initial → $peak under load"
else
  warn "HPA did not scale within ${SCALE_TIMEOUT}s (peak observed: $peak)"
  warn "  check: kubectl -n $NAMESPACE describe hpa laravel-app-hpa"
fi

echo
bold "  Final state:"
kubectl -n "$NAMESPACE" get hpa laravel-app-hpa | sed 's/^/  /'
kubectl -n "$NAMESPACE" get pods -l app=laravel-app | sed 's/^/  /'

echo
ok "Tests complete."
