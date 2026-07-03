---
name: microk8s-ansible
description: Deploy or extend MicroK8s clusters using the ansible-microk8s playbook in this repo. Use when the user mentions MicroK8s, Ansible cluster setup, ingress, cert-manager, MetalLB, or provisioning a new Ubuntu server.
---

# MicroK8s Ansible Deploy

Deploy MicroK8s on Ubuntu servers via [ansible-microk8s](../../ansible-microk8s/).

## Workflow

### 1. Gather inputs

Use `AskQuestion` when available. Otherwise ask conversationally.

**Required:**
- Server IP (`ansible_host` and usually `load_balancer_ip` for single-node)
- SSH user (default: `root`) and key path (default: `~/.ssh/id_ed25519`)

**Component selection** (multi-select):

| Option | Always / flag |
|--------|-------------|
| Core MicroK8s (dns, storage, metrics-server, registry) | Always |
| MetalLB load balancer | Always in full playbook |
| NGINX Ingress | Always in full playbook |
| cert-manager + Let's Encrypt | Always in full playbook |
| Local dnsmasq wildcard DNS | `tasks/dns.yml` (always runs) |
| Observability (Prometheus, Loki, Grafana) | `enable_observability=true` |
| Sample hello-world app | `enable_sample_app=true` |
| Elasticsearch + Kibana | `enable_log_aggregation=true` |

**If cert-manager or sample app selected**, also ask:
- `domain_name` (DNS A record → server IP)
- `cluster_name` (kubeconfig filename + kubectl context)
- `cluster_issuer_email`
- `letsencrypt_environment` (`prod` or `staging`)

### 2. Update inventory

Edit [ansible-microk8s/inventory/hosts](../../ansible-microk8s/inventory/hosts):

```ini
[microk8s_nodes]
node1 ansible_host=<SERVER_IP>

[all:vars]
load_balancer_ip=<SERVER_IP>
cluster_name=<CLUSTER_NAME>
domain_name=<DOMAIN>
enable_observability=false
enable_sample_app=false
letsencrypt_environment=prod
```

For a second node on an existing cluster, add `node2 ansible_host=...` and run with `--limit node2`.

### 3. Run playbook

```bash
cd ansible-microk8s
ansible -i inventory/hosts all -m ping
ansible-playbook -i inventory/hosts site.yml
```

Optional — fetch kubeconfig to laptop:

```bash
ansible-playbook -i inventory/hosts kubeconfig-local.yml
# → kubeconfigs/<cluster_name>_cluster_config
```

### 4. Verify

```bash
ssh root@<SERVER_IP> /usr/local/bin/cluster-health-check.sh
ssh root@<SERVER_IP> microk8s kubectl get pods -A
```

## Minimal vs full profile

| Profile | Flags |
|---------|-------|
| Minimal (ingress + cert-manager + MetalLB) | `enable_observability=false`, `enable_sample_app=false` |
| Full (monitoring + sample app) | both `true` |

See [components.md](components.md) for variable mapping.

## Partial re-runs

```bash
ansible-playbook -i inventory/hosts site.yml --tags ingress
ansible-playbook -i inventory/hosts site.yml --tags cert_manager
```

## Prerequisites checklist

- [ ] Ubuntu server reachable via SSH
- [ ] DNS A record for `domain_name` → `load_balancer_ip` (before prod TLS)
- [ ] Ansible installed locally (`pip install ansible`)
