# MicroK8s Production Cluster Deployment Guide

## 🎯 Overview

This guide provides step-by-step instructions for deploying a production-ready MicroK8s cluster using the provided Ansible automation.

## 🏗️ Architecture

```mermaid
flowchart TB
  subgraph External
    Users[Users]
    LE[Let's Encrypt]
  end
  subgraph DNS
    PubDNS[Public DNS\n*.domain → load_balancer_ip]
  end
  subgraph Cluster["MicroK8s cluster"]
    ML[MetalLB\nIPAddressPool + L2]
    ING[ingress-nginx Service\nLoadBalancer 80/443]
    CM[cert-manager]
    APP[Apps via Ingress CRs]
  end
  Users --> PubDNS
  LE --> PubDNS
  PubDNS --> ML
  ML --> ING
  ING --> APP
  CM -.->|TLS secrets| ING
```

| Step | What happens |
|------|----------------|
| 1 | Registrar DNS points hostnames at `load_balancer_ip` from `inventory/hosts`. |
| 2 | MetalLB advertises that IP and binds it to `ingress-nginx-controller` (see `tasks/metallb.yml`). |
| 3 | ingress-nginx terminates TLS and routes by `Host` (e.g. `hello-world.{{ domain_name }}`). |
| 4 | cert-manager completes HTTP-01 challenges on port **80** through the same path. |

There is **no host NGINX** in front of the cluster. See **[ARCHITECTURE.md](ARCHITECTURE.md)** for detailed flows, multi-node notes, and adding new services.

## 📋 Pre-Deployment Checklist

### Infrastructure Requirements

- **Servers**: Ubuntu 20.04+ (minimum 2 nodes recommended)
- **Resources**: 2GB RAM, 2 CPU cores per node minimum
- **Storage**: 20GB disk space per node
- **Network**: All nodes must communicate on ports 80, 443, 16443, 10250, 30000-32767
- **Domain**: Registered domain name with DNS control
- **Load Balancer IP**: Public IP routed to the cluster (`load_balancer_ip` in inventory); MetalLB L2 advertises it for ingress

### Software Requirements

- **Ansible Control Node**: Ubuntu 18.04+ with Ansible 2.9+
- **SSH Access**: Key-based SSH to all nodes
- **Sudo Access**: Passwordless sudo for Ansible user
- **Python**: Python 3.6+ on control node

## 🚀 Deployment Steps

### Step 1: Environment Preparation

1. **Update System Packages**
   ```bash
   sudo apt update && sudo apt upgrade -y
   sudo apt install -y python3-pip sshpass
   pip3 install ansible
   ```

2. **Configure SSH Access**
   ```bash
   # Generate SSH key if not exists
   ssh-keygen -t rsa -b 4096 -C "ansible@control-node"
   
   # Copy key to all nodes
   ssh-copy-id ubuntu@node1-ip
   ssh-copy-id ubuntu@node2-ip
   ```

3. **Test Connectivity**
   ```bash
   ansible -i inventory/hosts all -m ping
   ```

### Step 2: Configuration

1. **Edit Inventory**
   ```bash
   nano inventory/hosts
   ```
   Update:
   - Node IPs and hostnames
   - Domain name
   - Load balancer IP
   - Email for certificates
   - Optional: `cluster_name=taqseem-dev` (kubectl context + local kubeconfig filename)

2. **Set cluster name**

   Used for local kubeconfig file, merged `kubectl` context, and log labels.

   ```bash
   # Preferred: export before running the playbook
   export CLUSTER_NAME=taqseem-dev
   ```

   Or set in `inventory/hosts` under `[all:vars]`:

   ```ini
   cluster_name=taqseem-dev
   ```

   If neither is set, default is `taqseem-dev` (`group_vars/all.yml`).

3. **Customize Variables**
   ```bash
   nano group_vars/all.yml
   ```
   Review:
   - `cluster_name`, `kubeconfig_merge_into_local`, `kubeconfig_set_current_context`
   - Resource limits
   - Retention periods
   - Security settings

### Step 3: Install Dependencies

```bash
ansible-galaxy install -r requirements.yml
```

### Step 4: Execute Deployment

Run from the `ansible-microk8s` directory. Set `CLUSTER_NAME` so the playbook writes a predictable local kubeconfig and context name:

```bash
cd ansible-microk8s
export CLUSTER_NAME=taqseem-dev

# Dry run to check syntax
ansible-playbook -i inventory/hosts site.yml --check

# Full deployment
ansible-playbook -i inventory/hosts site.yml
```

**Regenerate kubeconfig only** (existing cluster):

```bash
export CLUSTER_NAME=taqseem-dev
ansible-playbook -i inventory/hosts kubeconfig-local.yml
```

Alternative: `ansible-playbook -i inventory/hosts site.yml --tags kubeconfig-local`

This creates `kubeconfigs/<CLUSTER_NAME>_cluster_config` and merges context `<CLUSTER_NAME>` into `~/.kube/config` (when `kubeconfig_merge_into_local` is true).

Note: `--start-at-task "Save cluster kubeconfig locally (cluster_name_cluster_config)"` works on `kubeconfig-local.yml` and `site.yml` because that task name is a real task (not a block wrapper).

### Step 5: Use kubectl from your laptop

```bash
# Option A: standalone file
export KUBECONFIG="$PWD/kubeconfigs/taqseem-dev_cluster_config"
kubectl get nodes

# Option B: merged context in ~/.kube/config
kubectl config use-context taqseem-dev
kubectl get pods -A
```

Ensure the node API port **16443** is open to your IP.

## 🔍 Post-Deployment Validation

### Automated Validation

The playbook automatically runs validation tasks. Check the report:

```bash
cat /tmp/cluster-validation-report.txt
```

### Manual Validation

1. **Cluster Status**
   ```bash
   # On the node
   microk8s status
   microk8s kubectl get nodes

   # From laptop (after kubeconfig task ran)
   kubectl config use-context taqseem-dev
   kubectl get nodes
   ```

2. **Pod Status**
   ```bash
   microk8s kubectl get pods --all-namespaces
   ```

3. **Service Access**
   ```bash
   # Test sample app
   curl -k https://hello-world.your-domain.com
   
   # Test Grafana
   curl -k https://grafana.your-domain.com
   ```

4. **Certificate Status**
   ```bash
   microk8s kubectl get certificates --all-namespaces
   ```

## 🔧 Configuration Details

### DNS Configuration

After deployment, configure your domain DNS:

```
A    dev.taqseem.technovagancy.com              -> 161.97.135.93
A    *.dev.taqseem.technovagancy.com            -> 161.97.135.93
A    hello-world.dev.taqseem.technovagancy.com  -> 161.97.135.93
A    grafana.dev.taqseem.technovagancy.com      -> 161.97.135.93
# Optional — only if enable_log_aggregation=true:
# A    kibana.dev.taqseem.technovagancy.com       -> 161.97.135.93
```

Set `domain_name=dev.taqseem.technovagancy.com` in `inventory/hosts` so Ingress TLS hosts match the URLs above.

### SSL Certificates

The setup creates:
- **Staging Certificate**: For testing (letsencrypt-staging)
- **Production Certificate**: For live traffic (letsencrypt-prod)

Switch to production by setting `letsencrypt_environment=prod` in inventory (issuer name: `letsencrypt-prod`). Use `staging` while testing DNS/ingress.

### Access Credentials

Default credentials (change immediately):
- **Grafana**: admin/admin123
- **Ingress LoadBalancer**: `microk8s kubectl get svc -n ingress ingress-nginx-controller` (EXTERNAL-IP from MetalLB)

## 📊 Monitoring Setup

### Grafana Dashboards

Access Grafana at `https://grafana.your-domain.com`:

1. Login with admin/admin123
2. Change password immediately
3. Import pre-built dashboards:
   - Kubernetes Cluster Overview
   - Node Exporter
   - NGINX Ingress Controller

### Prometheus Metrics

Access Prometheus at `http://LOAD_BALANCER_IP:30090`:
- Browse metrics
- Check alerting rules
- Query system performance

### Alerting

Default alerts configured:
- Pod crash looping
- High CPU/Memory usage
- Certificate expiration
- Node readiness

### Logging (default: Loki)

By default the playbook installs **Loki** and **Promtail** in the `monitoring` namespace and wires **Loki** into Grafana. You do **not** need Kibana for log visualization unless you enable the optional Elastic stack.

1. Open Grafana: `https://grafana.<domain_name>` (or `http://<load_balancer_ip>:30300`).
2. Go to **Explore** → select datasource **Loki**.
3. Example LogQL: `{namespace="default"}` or `{app="hello-world"}`.

```bash
microk8s kubectl get pods -n monitoring | grep loki
```

### Optional: Elasticsearch + Kibana

Enable the legacy/heavy log stack when you need Elastic-specific features (Kibana Discover, index patterns, etc.).

| Step | Action |
|------|--------|
| 1 | Set `enable_log_aggregation=true` in `inventory/hosts` or `group_vars/all.yml` |
| 2 | Ensure the node has enough RAM (Elasticsearch requests ~2Gi+) |
| 3 | Add DNS: `kibana.<domain_name>` → `load_balancer_ip` |
| 4 | Run `ansible-playbook -i inventory/hosts site.yml` (or `--start-at-task "Create log aggregation namespace"`) |
| 5 | Open `https://kibana.<domain_name>` (TLS via cert-manager) |

```bash
microk8s kubectl get pods -n logging
microk8s helm list -n logging
```

Leave `enable_log_aggregation=false` (default) for single-node or small VMs; use Grafana + Loki only.

## 🛠️ Maintenance Operations

### Scaling Applications

```bash
# Scale sample application
microk8s kubectl scale deployment hello-world --replicas=5

# Scale ingress controller
microk8s kubectl scale deployment ingress-nginx-controller -n ingress --replicas=3
```

### Adding Nodes

1. Update `inventory/hosts` with new node
2. Re-run playbook:
   ```bash
   ansible-playbook -i inventory/hosts site.yml --limit new-node-hostname
   ```

### Backup and Restore

**Manual Backup**:
```bash
/usr/local/bin/cluster-backup.sh
```

**Restore**:
```bash
# Extract backup
tar -xzf backup-file.tar.gz

# Restore resources
microk8s kubectl apply -f backup-file/all-resources.yaml
```

## 🔒 Security Hardening

### Network Policies

Review and customize network policies in `production` namespace:

```bash
microk8s kubectl get networkpolicies -n production
```

### RBAC

Audit role-based access control:

```bash
microk8s kubectl get clusterroles
microk8s kubectl get clusterrolebindings
```

### Pod Security

Review pod security standards:

```bash
microk8s kubectl get pods --all-namespaces -o jsonpath='{.items[*].spec.securityContext}'
```

## 🚨 Troubleshooting Guide

### Common Issues

#### 1. Pods Not Starting
```bash
# Check pod details
microk8s kubectl describe pod <pod-name> -n <namespace>

# Check events
microk8s kubectl get events --sort-by=.metadata.creationTimestamp

# Check resources
microk8s kubectl top nodes
microk8s kubectl top pods --all-namespaces
```

#### 2. Certificate Issues
```bash
# Check certificate status
microk8s kubectl get certificates -n <namespace>
microk8s kubectl describe certificate <cert-name> -n <namespace>

# Check cert-manager logs
microk8s kubectl logs -n cert-manager deployment/cert-manager
```

#### 3. Ingress Problems
```bash
# Check ingress status
microk8s kubectl get ingress -A
microk8s kubectl describe ingress <ingress-name> -n <namespace>

# Check ingress controller logs
microk8s kubectl logs -n ingress deployment/ingress-nginx-controller
```

#### 4. DNS Resolution
```bash
# Test DNS from pod
microk8s kubectl run dns-test --image=busybox --rm -it -- nslookup kubernetes.default

# Check CoreDNS
microk8s kubectl get pods -n kube-system -l k8s-app=kube-dns
```

### Log Locations

- **System logs**: `/var/log/syslog`
- **Ingress controller logs**: `microk8s kubectl logs -n ingress -l app.kubernetes.io/name=ingress-nginx`
- **Cluster health**: `/var/log/cluster-health.log`
- **Certificate checks**: `/var/log/certificate-check.log`

## 📈 Performance Tuning

### Resource Optimization

1. **Monitor Resource Usage**
   ```bash
   microk8s kubectl top nodes
   microk8s kubectl top pods --all-namespaces
   ```

2. **Adjust Resource Limits**
   Edit deployment manifests and update resource requests/limits.

3. **Optimize Storage**
   ```bash
   # Check storage usage
   microk8s kubectl get pv
   microk8s kubectl get pvc --all-namespaces
   ```

### High Availability

For production HA:
- Minimum 3 nodes joined to one MicroK8s cluster
- **MetalLB** with an IP pool routed to the cluster (`metallb_address_pool` in `group_vars/all.yml`)
- Multiple **ingress-nginx** replicas (`ingress_controller_replicas`)
- Distributed storage (not `hostpath` alone for stateful apps)

See [ARCHITECTURE.md](ARCHITECTURE.md) for how MetalLB L2 and ingress interact across nodes.

## 🔄 Updates and Upgrades

### MicroK8s Updates

```bash
# Check for updates
microk8s list

# Update to latest
microk8s refresh

# Update specific version
microk8s refresh --channel=1.29/stable
```

### Application Updates

```bash
# Update deployment image
microk8s kubectl set image deployment/hello-world hello-world=nginx:latest

# Rolling restart
microk8s kubectl rollout restart deployment/hello-world
```

## 📞 Support

For deployment issues:

1. Check validation reports
2. Review logs
3. Test connectivity
4. Verify configuration
5. Create issue with details

---

**Remember**: This is a production deployment. Always test in a staging environment first and maintain regular backups.
