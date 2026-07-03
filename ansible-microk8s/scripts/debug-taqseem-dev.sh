#!/usr/bin/env bash
# Debug taqseem-dev cluster connectivity and backend health
set -eu
LOG="/Users/moustafabayommy/Desktop/work/techNova/infra/.cursor/debug-a86e1e.log"
SESSION="a86e1e"
RUN_ID="${RUN_ID:-pre-fix}"
KC="${KUBECONFIG:-$(cd "$(dirname "$0")/.." && pwd)/kubeconfigs/taqseem-dev_cluster_config}"
API_HOST="${1:-161.97.135.93}"
BACKEND_HOST="${2:-dev.taqseem.technovagancy.com}"

log() {
  local hyp="$1" loc="$2" msg="$3" data="$4"
  printf '{"sessionId":"%s","runId":"%s","hypothesisId":"%s","location":"%s","message":"%s","data":%s,"timestamp":%s}\n' \
    "$SESSION" "$RUN_ID" "$hyp" "$loc" "$msg" "$data" "$(($(date +%s)*1000))" >> "$LOG"
}

# #region agent log
SERVER=$(grep 'server:' "$KC" 2>/dev/null | head -1 | awk '{print $2}' || echo "missing")
log "H1" "debug-taqseem-dev.sh:kubeconfig" "api_server_in_kubeconfig" "{\"server\":\"$SERVER\",\"expected\":\"https://${API_HOST}:16443\"}"
# #endregion

# #region agent log
if KUBECONFIG="$KC" kubectl get nodes --request-timeout=15s >/tmp/knodes 2>/tmp/kerr; then
  NODES=$(tr '\n' ' ' </tmp/knodes | sed 's/"/\\"/g')
  log "H1" "debug-taqseem-dev.sh:kubectl" "kubectl_get_nodes" "{\"ok\":true,\"output\":\"$NODES\"}"
else
  ERR=$(tr '\n' ' ' </tmp/kerr | sed 's/"/\\"/g')
  log "H1" "debug-taqseem-dev.sh:kubectl" "kubectl_get_nodes" "{\"ok\":false,\"error\":\"$ERR\"}"
fi
# #endregion

# #region agent log
API_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --connect-timeout 15 "https://${BACKEND_HOST}/api/actuator/health" || echo "000")
log "H2" "debug-taqseem-dev.sh:backend" "api_health_http" "{\"host\":\"$BACKEND_HOST\",\"http_code\":\"$API_CODE\"}"
# #endregion

# #region agent log
ENDPOINTS=$(KUBECONFIG="$KC" kubectl get endpoints taqseem -n taqseem -o jsonpath='{.subsets[*].addresses[*].ip}' 2>/dev/null || echo "")
log "H2" "debug-taqseem-dev.sh:endpoints" "taqseem_service_endpoints" "{\"endpoints\":\"$ENDPOINTS\"}"
# #endregion

# #region agent log
POD_READY=$(KUBECONFIG="$KC" kubectl get pod -n taqseem -l app.kubernetes.io/name=taqseem -o jsonpath='{.items[0].status.containerStatuses[0].ready}' 2>/dev/null || echo "unknown")
RESTARTS=$(KUBECONFIG="$KC" kubectl get pod -n taqseem -l app.kubernetes.io/name=taqseem -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}' 2>/dev/null || echo "unknown")
log "H3" "debug-taqseem-dev.sh:pod" "taqseem_pod_status" "{\"ready\":\"$POD_READY\",\"restarts\":\"$RESTARTS\"}"
# #endregion

echo "Logged to $LOG — kubeconfig server=$SERVER, api health=$API_CODE, pod ready=$POD_READY"
