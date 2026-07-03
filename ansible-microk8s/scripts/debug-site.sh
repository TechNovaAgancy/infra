#!/usr/bin/env bash
# Debug technovagancy.com reachability — writes NDJSON to debug log
set -eu
DOMAIN="${1:-technovagancy.com}"
EXPECTED_IP="${2:-47.84.229.191}"
LOG="/Users/moustafabayommy/Desktop/work/techNova/infra/.cursor/debug-a86e1e.log"
SESSION="a86e1e"
RUN_ID="${RUN_ID:-pre-fix}"

log() {
  local hyp="$1" loc="$2" msg="$3" data="$4"
  printf '{"sessionId":"%s","runId":"%s","hypothesisId":"%s","location":"%s","message":"%s","data":%s,"timestamp":%s}\n' \
    "$SESSION" "$RUN_ID" "$hyp" "$loc" "$msg" "$data" "$(($(date +%s)*1000))" >> "$LOG"
}

A_RECORDS=$(dig +short "$DOMAIN" A | tr '\n' ',' | sed 's/,$//')
AAAA_RECORDS=$(dig +short "$DOMAIN" AAAA | tr '\n' ',' | sed 's/,$//')
log "H1" "debug-site.sh:dns" "public_dns" "{\"a\":\"$A_RECORDS\",\"aaaa\":\"$AAAA_RECORDS\",\"expected\":\"$EXPECTED_IP\"}"

HOST_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --connect-timeout 15 "https://${DOMAIN}/" || echo "000")
HOST_IP=$(curl -sk -o /dev/null -w "%{remote_ip}" --connect-timeout 15 "https://${DOMAIN}/" 2>/dev/null || echo "unknown")
log "H1" "debug-site.sh:curl_host" "https_via_public_dns" "{\"http_code\":\"$HOST_CODE\",\"remote_ip\":\"$HOST_IP\"}"

RESOLVE_CODE=$(curl -sk -o /dev/null -w "%{http_code}" --connect-timeout 15 --resolve "${DOMAIN}:443:${EXPECTED_IP}" "https://${DOMAIN}/" || echo "000")
log "H2" "debug-site.sh:curl_resolve" "https_forced_to_cluster_ip" "{\"http_code\":\"$RESOLVE_CODE\",\"forced_ip\":\"$EXPECTED_IP\"}"

# #region agent log
HTTP_CHALLENGE_CODE=$(curl -s -o /dev/null -w "%{http_code}" --connect-timeout 10 "http://${DOMAIN}/.well-known/acme-challenge/test" || echo "000")
HTTP_REDIRECT=$(curl -s -o /dev/null -w "%{http_code}" -L --connect-timeout 10 "http://${DOMAIN}/.well-known/acme-challenge/test" || echo "000")
log "H2" "debug-site.sh:acme" "http_acme_challenge_path" "{\"http_code\":\"$HTTP_CHALLENGE_CODE\",\"follow_redirect\":\"$HTTP_REDIRECT\"}"
# #endregion

# #region agent log
AAAA=$(dig +short "$DOMAIN" AAAA | head -1)
IPV6_CODE="skip"
if [ -n "$AAAA" ]; then
  IPV6_CODE=$(curl -g -s -o /dev/null -w "%{http_code}" --connect-timeout 10 -H "Host: ${DOMAIN}" "http://[${AAAA}]/.well-known/acme-challenge/test" 2>/dev/null || echo "000")
fi
log "H1" "debug-site.sh:ipv6_acme" "ipv6_acme_challenge" "{\"aaaa\":\"$AAAA\",\"http_code\":\"$IPV6_CODE\"}"
# #endregion

if command -v kubectl >/dev/null 2>&1 && [ -n "${KUBECONFIG:-}" ]; then
  # #region agent log
  CERT_READY=$(kubectl get certificate -n technova -o jsonpath='{.items[0].status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo "unknown")
  CERT_REASON=$(kubectl get certificate -n technova -o jsonpath='{.items[0].status.conditions[?(@.type=="Issuing")].message}' 2>/dev/null | head -c 200 | sed 's/"/\\"/g')
  CHALLENGE_STATE=$(kubectl get challenges -n technova -o jsonpath='{.items[0].status.state}' 2>/dev/null || echo "none")
  CHALLENGE_REASON=$(kubectl get challenges -n technova -o jsonpath='{.items[0].status.reason}' 2>/dev/null | head -c 200 | sed 's/"/\\"/g')
  log "H4" "debug-site.sh:cert" "cert_manager_status" "{\"ready\":\"$CERT_READY\",\"issuing_msg\":\"$CERT_REASON\",\"challenge_state\":\"$CHALLENGE_STATE\",\"challenge_reason\":\"$CHALLENGE_REASON\"}"
  # #endregion
  # #region agent log
  TLS_ISSUER=$(curl -svk --connect-timeout 10 "https://${DOMAIN}/" 2>&1 | grep "subject:" | head -1 | sed 's/"/\\"/g' || echo "unknown")
  log "H3" "debug-site.sh:tls" "served_certificate" "{\"subject\":\"$TLS_ISSUER\"}"
  # #endregion
fi

echo "Logged to $LOG — hostname https://$DOMAIN => $HOST_CODE (resolved $HOST_IP), forced $EXPECTED_IP => $RESOLVE_CODE"
