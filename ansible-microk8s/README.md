# MicroK8s Production Cluster Ansible Automation

This Ansible playbook automates the setup of a production-ready MicroK8s cluster on Ubuntu servers with comprehensive monitoring, observability, and security features.

## 🚀 Features

- **MicroK8s Cluster**: Production-ready Kubernetes cluster with Helm support
- **MetalLB**: Cluster LoadBalancer IP for ingress (no host NGINX)
- **DNS Management**: Local DNS with wildcard support
- **NGINX Ingress**: Production-grade ingress with comprehensive observability
- **SSL/TLS**: Let's Encrypt certificates with auto-renewal
- **Advanced Observability**: 
  - Prometheus metrics collection
  - Grafana dashboards and visualization
  - **Loki + Promtail** log aggregation (default; view logs in Grafana Explore)
  - Ingress controller monitoring
- **Optional log stack** (off by default): Elasticsearch + Kibana + Fluent Bit (`enable_log_aggregation: true`)
- **Comprehensive Monitoring**: 
  - Application metrics
  - Infrastructure metrics
  - Log querying via Grafana (Loki) or Kibana (optional)
  - Custom alerting rules
- **Helm-Based Deployments**: All components managed via Helm charts
- **Security**: Network policies, resource quotas, and pod security
- **Sample Application**: Helm-deployed validation web app

## 📋 Prerequisites

- Ubuntu 20.04+ servers (minimum 2GB RAM, 2 CPU cores)
- Ansible control node with SSH access to all servers
- Domain name pointing to your load balancer IP
- sudo privileges on all target servers

## 🏗️ Architecture

Traffic enters through a **single public IP** (`load_balancer_ip`). **MetalLB** (L2) assigns that IP to the **ingress-nginx** `LoadBalancer` Service on ports **80/443**. The ingress controller routes by **hostname** to application Services. **cert-manager** issues TLS certificates per Ingress host.

```mermaid
flowchart LR
  Internet[Internet] --> DNS[Public DNS\nA → load_balancer_ip]
  DNS --> MetalLB[MetalLB L2]
  MetalLB --> Ingress[ingress-nginx\n:80 / :443]
  Ingress --> Apps[Ingress rules\nhello-world, api, grafana, …]
  Apps --> Pods[Pods on any node]
```

| Layer | Component | Role |
|-------|-----------|------|
| Edge IP | MetalLB | Advertise `load_balancer_ip` on the LAN (ARP / L2) |
| Routing | ingress-nginx | HTTP/S, host-based routing, TLS termination |
| Apps | Ingress + Service + Deployment | Per-subdomain workloads |
| Local DNS | dnsmasq (on nodes) | Optional `*.domain_name` → `load_balancer_ip` for server-side tests |
| API | MicroK8s | `kubectl` → node IP:**16443** |

**Full diagrams**, multi-node behavior, request flows, and how to add services: **[ARCHITECTURE.md](ARCHITECTURE.md)**.

## 🛠️ Installation

### 1. Clone the Repository

```bash
git clone <repository-url>
cd ansible-microk8s
```

### 2. Configure Inventory

Edit `inventory/hosts` and update the following:

```ini
[microk8s_nodes]
node1 ansible_host=192.168.1.10
# Add more nodes as needed

[all:vars]
domain_name=your-domain.com
cluster_issuer_email=admin@your-domain.com
load_balancer_ip=192.168.1.100
# Optional: fixed cluster name for kubeconfig file + kubectl context
# cluster_name=taqseem-dev
```

### 3. Set cluster name (kubeconfig + kubectl context)

The playbook uses a single **`cluster_name`** for:

- Local kubeconfig file: `kubeconfigs/<cluster_name>_cluster_config`
- `kubectl` context in your laptop `~/.kube/config` (same name, sanitized)
- Log labels (Fluent Bit) and sample app metadata

**Priority:**

1. Shell environment variable `CLUSTER_NAME` (recommended when running the playbook)
2. Inventory `cluster_name=...` in `[all:vars]`
3. Default in `group_vars/all.yml`: `taqseem-dev`

```bash
export CLUSTER_NAME=taqseem-prod
ansible-playbook -i inventory/hosts site.yml
```

Derived names (example `CLUSTER_NAME=taqseem-prod`):

| Item | Value |
|------|--------|
| Context | `taqseem-prod` |
| Cluster entry | `taqseem-prod-cluster` |
| User entry | `taqseem-prod-admin` |
| Local file | `kubeconfigs/taqseem-prod_cluster_config` |

To switch active context after deploy: `kubectl config use-context taqseem-prod`  
To set context automatically on merge, set `kubeconfig_set_current_context: true` in `group_vars/all.yml`.

### 4. Update Variables

Edit `group_vars/all.yml` to customize:

- `cluster_name` / kubeconfig merge settings
- MicroK8s version and addons
- Resource limits and quotas
- Monitoring retention periods
- Security settings

### 4.1 SSH access (required before Ansible)

Ansible connects as **root** (`ansible_user=root` in `inventory/hosts`, `remote_user = root` in `ansible.cfg`).

1. Confirm manual SSH works (must match `ansible.cfg` / inventory key, default `~/.ssh/id_ed25519`):

```bash
ssh -i ~/.ssh/id_ed25519 root@YOUR_SERVER_IP
```

2. If that fails, add your public key to root on the server (provider console, or `ssh-copy-id` if password auth is enabled):

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub root@YOUR_SERVER_IP
```

3. If you use a different key (e.g. `id_rsa`), set in `inventory/hosts` under `[all:vars]`:

```ini
ansible_ssh_private_key_file=~/.ssh/id_rsa
```

`Permission denied (publickey,password)` means the server does not yet accept your SSH key for root—not an Ansible playbook issue.

### 5. Run the Playbook

Run all Ansible commands from the `ansible-microk8s` directory (where `site.yml` and `inventory/hosts` live):

```bash
cd ansible-microk8s

# Test connectivity
ansible -i inventory/hosts all -m ping

# Run the full setup
ansible-playbook -i inventory/hosts site.yml
```

#### Resuming or skipping ahead (`--start-at-task`)

Ansible only matches **task names that exist in the compiled playbook**. Tasks inside `include_tasks` are hidden unless the block uses `import_tasks`.

| Task file | Included via | `--start-at-task` on inner tasks? |
|-----------|--------------|-----------------------------------|
| `microk8s_install.yml` | `import_tasks` | Yes (e.g. kubeconfig tasks) |
| `log_aggregation.yml` | `import_tasks` | Yes (e.g. `Install Kibana`) |
| `observability.yml`, `sample_app_helm.yml`, etc. | `include_tasks` | No — use top-level `site.yml` name |

**Examples:**

```bash
# Regenerate local kubeconfig + merge into ~/.kube/config (recommended)
export CLUSTER_NAME=taqseem-dev
ansible-playbook -i inventory/hosts kubeconfig-local.yml

# Or run only kubeconfig tasks from full site.yml
ansible-playbook -i inventory/hosts site.yml --tags kubeconfig-local

# Or resume at a real task name (block names are not valid for --start-at-task)
ansible-playbook -i inventory/hosts site.yml \
  --start-at-task "Save cluster kubeconfig locally (cluster_name_cluster_config)"

# Optional Elasticsearch/Kibana stack (only when enable_log_aggregation=true)
ansible-playbook -i inventory/hosts site.yml --start-at-task "Install Kibana"
```

List all task names:

```bash
ansible-playbook -i inventory/hosts site.yml --list-tasks
```

#### Access cluster from your laptop (after deploy)

```bash
export CLUSTER_NAME=taqseem-dev   # same value used for the playbook run
export KUBECONFIG="$(pwd)/kubeconfigs/${CLUSTER_NAME}_cluster_config"
kubectl get nodes

# Or use merged context in ~/.kube/config
kubectl config use-context taqseem-dev
kubectl get pods -A
```

Port **16443** on the node IP must be reachable from your machine.

## 📊 Access Points

After installation, you can access:

- **Grafana** (metrics + logs): `https://grafana.your-domain.com` or NodePort `:30300`
  - Username: `admin` / Password: `admin123` (change immediately)
  - **Logs (default):** Grafana → **Explore** → datasource **Loki** (LogQL)

- **Sample Application**: `https://hello-world.<domain_name>` (e.g. `https://hello-world.dev.taqseem.technovagancy.com`)
  - Helm-deployed application with monitoring

- **Ingress LB**: `kubectl get svc -n ingress ingress-nginx-controller` (EXTERNAL-IP = `load_balancer_ip`)
- **LB health check**: `/usr/local/bin/lb-health-check.sh`

- **Prometheus**: `http://your-lb-ip:30090`
  - All cluster metrics and custom alerts

- **Helm Releases**: Use `microk8s helm list` to view deployed charts

## 🔧 Management Commands

### Cluster Health Check

```bash
/usr/local/bin/cluster-health-check.sh
```

### Load balancer / ingress monitoring

```bash
/usr/local/bin/lb-health-check.sh
```

### Helm Management

```bash
# List all Helm releases
microk8s helm list --all-namespaces

# Get release status
microk8s helm status <release-name> -n <namespace>

# Upgrade a release
microk8s helm upgrade <release-name> ./charts/<chart-name> -n <namespace>

# Uninstall a release
microk8s helm uninstall <release-name> -n <namespace>

# Test Helm chart
microk8s helm lint ./charts/<chart-name>
```

### Log management (default: Loki)

```bash
# Loki + Promtail (monitoring namespace)
microk8s kubectl get pods -n monitoring -l app=loki
microk8s kubectl get pods -n monitoring -l app=promtail

# View logs in Grafana → Explore → Loki, or query via LogCLI from a debug pod
```

### Optional: Elasticsearch + Kibana

Only deployed when `enable_log_aggregation: true` (see [Logging](#-logging-default-loki--optional-elasticsearch--kibana)).

```bash
microk8s kubectl get pods -n logging
curl -k https://kibana.your-domain.com
```

### Backup Cluster

```bash
/usr/local/bin/cluster-backup.sh
```

### Kubernetes Commands

**On the cluster node (SSH):**

```bash
microk8s kubectl get nodes
microk8s kubectl get pods --all-namespaces
```

**From Ansible control machine (local kubeconfig):**

```bash
kubectl config use-context <cluster_name>   # e.g. taqseem-dev
kubectl get nodes
kubectl get pods --all-namespaces
```

## 🔍 Validation

The playbook includes comprehensive validation:

1. **Cluster Status**: MicroK8s readiness check
2. **Node Health**: All nodes should be Ready
3. **Addons**: All required addons enabled
4. **Pods**: Critical pods running
5. **Certificates**: Valid SSL certificates
6. **Services**: All services accessible

Validation report is saved to `/tmp/cluster-validation-report.txt`

## 📁 Project Structure

```
ansible-microk8s/
├── ARCHITECTURE.md             # Traffic flow, MetalLB, DNS, multi-node
├── ansible.cfg                 # Ansible configuration
├── site.yml                    # Main playbook
├── kubeconfig-local.yml        # Fetch/merge kubeconfig only (existing clusters)
├── kubeconfigs/                # Local cluster configs (<cluster_name>_cluster_config)
├── inventory/
│   └── hosts                   # Server inventory
├── group_vars/
│   └── all.yml                 # Global variables (cluster_name, kubeconfig_*)
├── tasks/
│   ├── common.yml              # System setup
│   ├── microk8s_install.yml    # MicroK8s installation with Helm
│   ├── kubeconfig_local.yml    # Local kubeconfig save + merge
│   ├── microk8s_config.yml     # Cluster configuration
│   ├── dns.yml                 # Local dnsmasq
│   ├── metallb.yml             # MetalLB IP pool + L2
│   ├── ingress_observability.yml # Enhanced NGINX with observability
│   ├── log_aggregation.yml      # Optional: Elasticsearch + Kibana (if enabled)
│   ├── observability.yml       # Prometheus + Loki + Grafana
│   ├── cert_manager.yml        # SSL certificates
│   ├── sample_app_helm.yml     # Helm-deployed sample app
│   └── validation.yml          # Validation and health checks
├── charts/
│   └── sample-app/            # Helm chart for sample application
│       ├── Chart.yaml
│       ├── values.yaml
│       └── templates/
│           ├── deployment.yaml
│           ├── configmap.yaml
│           ├── service.yaml
│           └── ingress.yaml
├── templates/
│   └── dnsmasq.conf.j2         # DNS configuration
└── handlers/
    └── main.yml                # Service restart handlers
```

## 🔒 Security Features

- **Network Policies**: Default deny-all ingress in production namespace
- **Resource Quotas**: Prevent resource exhaustion
- **Pod Security Policies**: Restricted pod configurations
- **RBAC**: Role-based access control
- **TLS Encryption**: End-to-end encryption with Let's Encrypt
- **Rate Limiting**: Ingress rate limiting to prevent abuse

## 📈 Monitoring Stack

### Prometheus
- Metrics collection from all cluster components
- Custom alerting rules
- Retention: 30 days (configurable)

### Grafana
- Pre-built dashboards for Kubernetes
- Custom application metrics
- Alert integration with Prometheus

### Loki (default log stack)
- Installed by `observability.yml` in namespace `monitoring`
- **Promtail** ships container logs to Loki
- **Grafana** includes a Loki datasource — use **Explore** for LogQL queries
- No extra DNS record required beyond `grafana_host`

## 📋 Logging: default Loki + optional Elasticsearch / Kibana

| Mode | Variable | Namespace | UI |
|------|----------|-----------|-----|
| **Default** | `enable_log_aggregation: false` | `monitoring` (Loki, Promtail) | Grafana Explore → Loki |
| **Optional** | `enable_log_aggregation: true` | `logging` (ES, Kibana, Fluent Bit) | `https://kibana.<domain_name>` |

### Enable Elasticsearch + Kibana

1. Set in `inventory/hosts` or `group_vars/all.yml`:

   ```ini
   enable_log_aggregation=true
   ```

2. Add DNS (if using public hostnames):

   ```
   A    kibana.dev.taqseem.technovagancy.com  ->  <load_balancer_ip>
   ```

3. Run the full playbook (or from the log stack):

   ```bash
   ansible-playbook -i inventory/hosts site.yml
   # or
   ansible-playbook -i inventory/hosts site.yml --start-at-task "Create log aggregation namespace"
   ```

4. Verify:

   ```bash
   microk8s kubectl get pods -n logging
   curl -k https://kibana.<domain_name>
   ```

**Note:** The optional stack is resource-heavy (Elasticsearch ~2–4Gi RAM). On small VMs, keep the default Loki-only setup.

## 🔄 Maintenance

### Automated Tasks

The setup includes automated maintenance:

- **Health Checks**: Every 15 minutes
- **Backups**: Daily at 2 AM
- **Certificate Checks**: Daily at 6 AM
- **Log Rotation**: 30-day retention

### Manual Maintenance

```bash
# Update MicroK8s
microk8s refresh

# Update addons
microk8s enable <addon-name>

# Check logs
microk8s kubectl logs -f <pod-name> -n <namespace>

# Scale applications
microk8s kubectl scale deployment <app-name> --replicas=3
```

## 🚨 Troubleshooting

### Common Issues

1. **Pods not starting**
   ```bash
   microk8s kubectl describe pod <pod-name>
   microk8s kubectl get events
   ```

2. **Certificate issues**
   ```bash
   microk8s kubectl get certificates
   microk8s kubectl describe certificate <cert-name>
   ```

3. **Ingress not working**
   ```bash
   microk8s kubectl get ingress
   microk8s kubectl describe ingress <ingress-name>
   ```

4. **High resource usage**
   ```bash
   microk8s kubectl top nodes
   microk8s kubectl top pods --all-namespaces
   ```

### Logs

- Cluster logs: `/var/log/syslog`
- Ingress logs: `kubectl logs -n ingress -l app.kubernetes.io/name=ingress-nginx`
- Application logs: Use `microk8s kubectl logs`
- Validation logs: `/var/log/cluster-health.log`

## 📚 Customization

### Adding New Applications

1. Create deployment manifest in `tasks/`
2. Add monitoring and logging
3. Include in validation
4. Update documentation

### Scaling the Cluster

1. Add new nodes to `inventory/hosts`
2. Re-run the playbook
3. Verify node joining

### Custom Monitoring

1. Add ServiceMonitor resources
2. Create Grafana dashboards
3. Configure alerting rules

## 🤝 Contributing

1. Fork the repository
2. Create feature branch
3. Make changes
4. Test thoroughly
5. Submit pull request

## 📄 License

This project is licensed under the MIT License - see the LICENSE file for details.

## 🆘 Support

For issues and questions:

1. Check the troubleshooting section
2. Review validation reports
3. Check logs for errors
4. Create an issue with detailed information

---

**Note**: This setup is designed for production environments but may require additional security hardening based on your specific requirements.
