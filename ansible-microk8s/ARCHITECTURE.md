# MicroK8s cluster architecture

This document describes how traffic, DNS, and load balancing work in the Ansible MicroK8s playbook after adopting **MetalLB** (host NGINX has been removed).

## Design goals

- **Bare-metal / VPS friendly**: no cloud `LoadBalancer` integration required.
- **Standard ports**: browsers and Let's Encrypt use **80** and **443** on `load_balancer_ip`.
- **Kubernetes-native edge**: MetalLB assigns the public IP to the **ingress-nginx** `Service`.
- **Hostname routing in-cluster**: each app (`hello-world`, `api`, …) is an **Ingress** resource; the edge does not need per-app configuration.

## High-level diagram

```mermaid
flowchart TB
  subgraph Internet
    User[Users / Let's Encrypt]
  end

  subgraph DNS_Public["Public DNS (registrar)"]
    ARecord["A / wildcard\n*.dev.taqseem → load_balancer_ip"]
  end

  subgraph VPS["Ubuntu nodes — MicroK8s"]
    subgraph MetalLB_Layer["MetalLB (metallb-system)"]
      Pool[IPAddressPool\nload_balancer_ip/32]
      L2[L2Advertisement\nARP on LAN]
      Speaker[Speaker DaemonSet\nper node]
    end

    subgraph Ingress_Layer["ingress namespace"]
      Svc["Service ingress-nginx-controller\n type: LoadBalancer\n ports 80, 443"]
      IC[ingress-nginx controller pods]
    end

    subgraph Apps["Application namespaces"]
      IngCR[Ingress: hello-world.*]
      Dep[Deployment + Service]
    end

    subgraph LocalDNS["Host dnsmasq (optional)"]
      Dnsmasq["*.domain_name → load_balancer_ip"]
    end
  end

  User --> ARecord
  ARecord -->|TCP 443| L2
  L2 --> Speaker
  Speaker --> Svc
  Svc --> IC
  IC --> IngCR
  IngCR --> Dep
  Dnsmasq -.->|on-server resolution| Svc
```

## Layer responsibilities

| Layer | Component | Responsibility |
|-------|-----------|----------------|
| **DNS (public)** | Registrar / Cloudflare / Route53 | Resolve `hello-world.dev.taqseem.example.com` → `load_balancer_ip` |
| **DNS (local)** | `dnsmasq` on nodes (`tasks/dns.yml`) | Wildcard `*.{{ domain_name }}` → `load_balancer_ip` for testing on the server |
| **Load balancer** | **MetalLB** L2 | Advertise `load_balancer_ip`; attach it to `Service` with `type: LoadBalancer` |
| **Ingress controller** | **ingress-nginx** (Helm) | TLS, HTTP routing, rate limits, metrics |
| **Certificates** | **cert-manager** + Let's Encrypt | TLS secrets per Ingress host |
| **Applications** | Helm / Deployments | Workloads and `ClusterIP` Services |
| **API access** | MicroK8s API | **16443** on node IP (kubeconfig); not fronted by MetalLB |

## Playbook deployment order

From `site.yml`:

```text
common → microk8s_install → microk8s_config
  → dns (dnsmasq)
  → metallb (install + IP pool)
  → ingress_observability (LoadBalancer Service)
  → cert_manager → log_aggregation (only if enable_log_aggregation=true)
  → observability (Prometheus, Loki, Grafana)
  → sample_app_helm → validation
```

MetalLB **must** be applied before ingress so the controller `Service` can receive an external IP.

## HTTPS request flow (example)

**URL:** `https://hello-world.dev.taqseem.technovagancy.com/`

```text
1. Client resolves DNS → 161.97.135.93 (load_balancer_ip)

2. TCP connects to 161.97.135.93:443

3. MetalLB L2 speaker on the leader node receives traffic
   (ARP: "who has 161.97.135.93?" → speaker replies)

4. Traffic hits ingress-nginx Service (LoadBalancer) → controller pod

5. Controller reads Host header → matches Ingress rule
   host: hello-world.dev.taqseem.technovagancy.com

6. Forwards to Service hello-world:80 → one of the app pods

7. Response returns on the same path
```

MetalLB does **not** route by hostname. Only **ingress-nginx** does step 5–6.

## Adding a new service (e.g. `api`)

No changes to MetalLB or dnsmasq are required.

1. Deploy **Deployment** + **Service** for the API.
2. Create an **Ingress** (or Helm values) with:
   - `host: api.{{ domain_name }}`
   - `ingressClassName: nginx`
   - `cert-manager.io/cluster-issuer` annotation
3. Add a public **A** record (or rely on wildcard `*.dev.taqseem`) → `load_balancer_ip`.

```text
hello-world.dev.taqseem...  ─┐
api.dev.taqseem...          ─┼─→ same load_balancer_ip → same ingress Service
grafana.dev.taqseem...      ─┘       different Ingress rules inside the cluster
```

## Multi-node clusters

Inventory supports up to three nodes in `[microk8s_nodes]`:

```ini
node1 ansible_host=161.97.135.93
node2 ansible_host=...
node3 ansible_host=...
```

| Topic | Behavior |
|-------|----------|
| **MetalLB pool** | Default `metallb_address_pool: "{{ load_balancer_ip }}/32"` — one public IP, L2 leader on one node at a time |
| **Ingress replicas** | `ingress_controller_replicas: 2` — pods can run on multiple nodes |
| **Service `externalTrafficPolicy: Local`** | Preserves client IP; traffic should hit a node running an ingress pod |
| **App pods** | May run on any node; Service endpoints cross node boundaries via CNI |
| **Failover** | If the leader node dies, MetalLB can move the IP to another node (L2 / ARP) |

For several public IPs, extend `metallb_address_pool` in `group_vars/all.yml`, e.g. `10.0.0.50/32,10.0.0.51/32`.

## Single-node vs three-node (same IP)

```text
Single node (current default):
  DNS → load_balancer_ip → MetalLB → ingress on node1 → apps on node1

Three nodes, app only on node2:
  DNS → load_balancer_ip → MetalLB leader (any node) → ingress pod → Service → pods on node2
  (may include cross-node hop depending on leader and pod placement)
```

## Ports and firewall

Opened in `tasks/microk8s_config.yml`:

| Port | Purpose |
|------|---------|
| **80, 443** | HTTP/HTTPS via MetalLB → ingress |
| **16443** | MicroK8s Kubernetes API (`kubectl`) |
| **10250** | kubelet |
| **30000–32767** | NodePort range (other services, Prometheus NodePort, etc.) |

Host NGINX previously used **8080** for status and **6443** as an API proxy; those are **removed**. Use `kubectl` against **16443**.

## Configuration reference

| Variable | Location | Meaning |
|----------|----------|---------|
| `load_balancer_ip` | `inventory/hosts` | Public IP for DNS and MetalLB pool |
| `domain_name` | `inventory/hosts` | Base domain for Ingress hosts |
| `metallb_address_pool` | `group_vars/all.yml` | CIDR(s) MetalLB may assign |
| `ingress_load_balancer_ip` | `group_vars/all.yml` | Requested IP on ingress `Service` |
| `ingress_controller_replicas` | `group_vars/all.yml` | ingress-nginx replica count |

## Verification commands

```bash
# MetalLB
microk8s kubectl get pods -n metallb-system
microk8s kubectl get ipaddresspool,l2advertisement -n metallb-system

# Ingress external IP
microk8s kubectl get svc -n ingress ingress-nginx-controller

# End-to-end
curl -vk https://hello-world.dev.taqseem.technovagancy.com/health
/usr/local/bin/lb-health-check.sh
```

## What changed from the previous design

| Before (host NGINX) | Now (MetalLB) |
|---------------------|---------------|
| Ubuntu NGINX stream LB on **80/443** → NodePort **30080/30443** | **LoadBalancer** Service on **80/443** |
| Static node list in `nginx.conf.j2` | MetalLB + Kubernetes Endpoints |
| Optional **6443** API proxy on host | API on **16443** only |
| `tasks/dns_lb.yml` + `nginx.conf.j2` | `tasks/dns.yml` + `tasks/metallb.yml` |

## Related documentation

- [README.md](README.md) — install and operations
- [DEPLOYMENT_GUIDE.md](DEPLOYMENT_GUIDE.md) — step-by-step deploy and DNS examples
