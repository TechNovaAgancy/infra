# Component → Ansible variable mapping

## Inventory variables

| User choice | Inventory / group_vars |
|-------------|------------------------|
| Server IP | `ansible_host`, `load_balancer_ip` |
| Cluster name | `cluster_name` |
| Domain | `domain_name` |
| Let's Encrypt email | `cluster_issuer_email` |
| LE staging vs prod | `letsencrypt_environment` (`staging` \| `prod`) |
| Observability stack | `enable_observability` (`true` \| `false`) |
| Hello-world sample app | `enable_sample_app` (`true` \| `false`) |
| Elasticsearch + Kibana | `enable_log_aggregation` (`true` \| `false`) |
| Grafana password | `grafana_admin_password` (only if observability on) |
| Grafana hostname | `grafana_host` (default: `grafana.<domain_name>`) |

## Playbook task order

```
preflight → common → microk8s_install → microk8s_config → dns
  → metallb → ingress_observability → cert_manager
  → tls_reissue (if sample app or observability enabled)
  → log_aggregation (if enable_log_aggregation)
  → observability (if enable_observability)
  → sample_app_helm (if enable_sample_app)
  → validation
```

## DNS records (full profile)

| Hostname | Purpose |
|----------|---------|
| `hello-world.<domain_name>` | Sample app (if `enable_sample_app=true`) |
| `grafana.<domain_name>` | Grafana (if `enable_observability=true`) |
| `*.<domain_name>` | Wildcard via dnsmasq on server (local dev) |

## Kubeconfig

After deploy, local kubeconfig path:

```
ansible-microk8s/kubeconfigs/<cluster_name_safe>_cluster_config
```

`cluster_name_safe` lowercases and sanitizes `cluster_name`.
