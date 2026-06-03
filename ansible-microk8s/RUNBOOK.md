# MicroK8s cluster — full deploy runbook

## Prerequisites

- Ubuntu server with SSH as `root` (see `inventory/hosts`)
- DNS A records → `load_balancer_ip`:
  - `hello-world.dev.taqseem.technovagancy.com` (sample app)
  - `grafana.dev.taqseem.technovagancy.com` (Grafana)
- Ansible on your laptop: `pip install ansible`

## Full inventory run (recommended)

```bash
cd ansible-microk8s
ansible-playbook -i inventory/hosts site.yml
```

Re-run is safe: Helm uses `upgrade --install`, namespaces use `--dry-run=client | apply`.

## What the playbook installs

| Phase | Components |
|-------|------------|
| Preflight | `microk8s start`, disable duplicate `observability` addon |
| Core | MicroK8s, DNS, storage, metrics-server, registry, node labels |
| Networking | MetalLB, ingress-nginx (Helm) |
| Security | cert-manager, `letsencrypt-staging` + `letsencrypt-prod` ClusterIssuers |
| Monitoring | kube-prometheus-stack (no bundled Grafana), **Loki + Promtail**, Grafana |
| App | hello-world sample app + TLS ingress |
| Validation | Cluster report, health/backup scripts |

**Logs (default):** Loki in `monitoring`; view in **Grafana → Explore → Loki**.  
**Logs (optional):** Elasticsearch + Kibana in `logging` — only if `enable_log_aggregation=true`.

## Key inventory variables (`inventory/hosts`)

```ini
domain_name=dev.taqseem.technovagancy.com
grafana_host=grafana.dev.taqseem.technovagancy.com
letsencrypt_environment=prod      # use staging only for testing (browsers warn on staging certs)
load_balancer_ip=161.97.135.93
grafana_admin_password=admin123
# enable_log_aggregation=false   # default — Loki only
```

## Logging

### Default: Loki + Grafana

- Installed by `tasks/observability.yml` (no extra flag).
- Pods: `loki-0`, `loki-promtail-*` in namespace `monitoring`.
- Open Grafana (`https://grafana_host` or `http://<load_balancer_ip>:30300`) → **Explore** → datasource **Loki**.

```bash
microk8s kubectl get pods -n monitoring | grep -E 'loki|grafana'
```

### Optional: Elasticsearch + Kibana

Requires more RAM (~4Gi+ for Elasticsearch). Enable before or during a playbook run:

1. In `inventory/hosts`:

   ```ini
   enable_log_aggregation=true
   ```

2. DNS (public access via ingress):

   ```
   A    kibana.<domain_name>  ->  <load_balancer_ip>
   ```

3. Deploy:

   ```bash
   ansible-playbook -i inventory/hosts site.yml
   ```

   Or only the Elastic stack:

   ```bash
   ansible-playbook -i inventory/hosts site.yml \
     --start-at-task "Create log aggregation namespace"
   ```

4. Verify:

   ```bash
   microk8s kubectl get pods -n logging
   curl -k https://kibana.dev.taqseem.technovagancy.com
   ```

With both stacks enabled you have Loki (Grafana) and Kibana (Elastic); they are independent.

## Verify after deploy

```bash
ssh root@161.97.135.93 '/usr/local/bin/cluster-health-check.sh'
ssh root@161.97.135.93 'microk8s kubectl get pods -n monitoring'
ssh root@161.97.135.93 'microk8s kubectl get clusterissuers'
curl -k https://hello-world.dev.taqseem.technovagancy.com/health
curl -k https://grafana.dev.taqseem.technovagancy.com
```

## Troubleshooting

| Issue | Fix |
|-------|-----|
| `connection refused` on `:16443` | On server: `microk8s start && microk8s status --wait-ready` |
| Ansible `UNREACHABLE` during long Helm tasks | Re-run playbook; SSH keepalive is configured in `ansible.cfg` |
| `prometheus-grafana` pod still present | Re-run from `Create Prometheus values` (bundled Grafana disabled) |
| `cert-manager` Helm: operation in progress | Stale Helm lock; playbook now clears it. If addon already installed, Helm install is skipped |
| MetalLB pool apply retries | API was briefly down; usually succeeds on last retry |
| Grafana Helm timeout | Loki installs first; no grafana.net dashboards at install; use NodePort :30300 if ingress TLS pending |
| `ERR_HTTP2_PROTOCOL_ERROR` on Grafana `/login` | Ingress ModSecurity disabled in playbook; re-run `ingress_observability.yml` + `observability.yml` (Grafana Helm upgrade) |
| SSL untrusted / "broken" in browser | Certs were likely **staging** (`letsencrypt-staging`). Use `letsencrypt_environment=prod` and re-run `tls_reissue.yml` tasks |
| Certificates not issued | DNS must point to LB IP; HTTP-01 must reach ingress on port 80 |
| **technovagancy.com TLS / ACME 404** | See [TLS for apex domains](#tls-for-apex-domains-technovagancycom) below |
| Loki `Forbidden: updates to statefulset spec` | Playbook reinstalls Loki release + PVCs; or on server: `helm uninstall loki -n monitoring` then re-run from `Install Loki stack` |
| Grafana PVC `can not be less than previous value` | Playbook reinstalls Grafana + PVC; persistence size is 10Gi |

## TLS for apex domains (technovagancy.com)

cert-manager uses **HTTP-01** via the `letsencrypt-prod` ClusterIssuer. The issuer must use `ingressClassName: nginx` (not deprecated `class: nginx`) so ACME solver ingresses are picked up by ingress-nginx.

### ClusterIssuer requirements (in `tasks/cert_manager.yml`)

- `ingressClassName: {{ ingress_class }}` on the HTTP-01 solver
- `nginx.ingress.kubernetes.io/ssl-redirect: "false"` on solver ingresses (via `ingressTemplate`)
- `nginx.ingress.kubernetes.io/priority: "10000"` on solver ingresses (higher than app ingress)

Re-apply issuers after changing the playbook:

```bash
ansible-playbook -i inventory/hosts site.yml --start-at-task "Create Let's Encrypt ClusterIssuer for production"
```

Or patch live:

```bash
kubectl apply -f /tmp/letsencrypt-prod-issuer.yaml   # generated on server by Ansible
```

### App ingress requirements (Technova / any app on apex)

Annotate the app Ingress:

```yaml
cert-manager.io/cluster-issuer: letsencrypt-prod
acme.cert-manager.io/http01-edit-in-place: "true"
nginx.ingress.kubernetes.io/ssl-redirect: "false"
nginx.ingress.kubernetes.io/priority: "100"
cert-manager.io/issue-temporary-certificate: "false"
```

### Reset a stuck certificate

```bash
kubectl delete certificate,certificaterequest,order,challenge --all -n technova
kubectl delete secret technova-landing-page-tls -n technova
# ingress-shim recreates the Certificate from the Ingress TLS block
kubectl get certificate -n technova -w
```

### If ACME keeps failing with `404` from Let's Encrypt (IPv6)

Let's Encrypt validates over **IPv6** when an **AAAA** record exists. If nginx logs show cert-manager self-check succeeding (HTTP 200) but LE still reports `404` from `2a02:4780:…`, the validator may not reach the cluster solver.

**Fix at DNS (Hostinger / dns-parking.com):**

1. Remove the **AAAA** record for `technovagancy.com` (keep only **A → load_balancer_ip**).
2. Wait 5–10 minutes for DNS propagation.
3. Reset the certificate (commands above).
4. After a valid cert is issued, you may re-add AAAA only if IPv6 routing to MetalLB is confirmed.

Also respect Let's Encrypt **failed validation rate limit** (5 failures / hostname / hour). Avoid repeated manual deletes during the limit window.

### Verify TLS

```bash
kubectl get certificate,order,challenge -n technova
kubectl get secret technova-landing-page-tls -n technova -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -issuer -dates
curl -vI https://technovagancy.com/
```
