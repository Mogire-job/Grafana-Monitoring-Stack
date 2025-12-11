# ========================================================
# COMPLETE MONITORING STACK - Prometheus, Loki, Grafana
# Namespace: payments-api-service-monitoring
# ========================================================

$ns = "payments-api-service-monitoring"

Write-Host "========================================================" -ForegroundColor Cyan
Write-Host "  DEPLOYING COMPLETE MONITORING STACK" -ForegroundColor Cyan
Write-Host "  (Prometheus, Loki, Grafana)" -ForegroundColor Cyan
Write-Host "  Namespace: $ns" -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host ""

# Clean up if exists
Write-Host "[1/8] Cleaning up existing namespace..." -ForegroundColor Yellow
kubectl delete namespace $ns --ignore-not-found=true
Start-Sleep -Seconds 2

# Create namespace
Write-Host "[2/8] Creating namespace..." -ForegroundColor Yellow
kubectl create namespace $ns

# ========================================================
# 1. DEPLOY PROMETHEUS
# ========================================================
Write-Host "[3/8] Deploying Prometheus..." -ForegroundColor Green

# Prometheus Deployment
@"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: prometheus
  namespace: $ns
spec:
  replicas: 1
  selector:
    matchLabels:
      app: prometheus
  template:
    metadata:
      labels:
        app: prometheus
    spec:
      containers:
      - name: prometheus
        image: prom/prometheus:latest
        ports:
        - containerPort: 9090
        volumeMounts:
        - name: config
          mountPath: /etc/prometheus
        - name: data
          mountPath: /prometheus
        args:
        - --config.file=/etc/prometheus/prometheus.yml
        - --storage.tsdb.path=/prometheus
        - --storage.tsdb.retention.time=15d
      volumes:
      - name: config
        configMap:
          name: prometheus-config
      - name: data
        emptyDir: {}
"@ | kubectl apply -f -

# Prometheus ConfigMap
@"
apiVersion: v1
kind: ConfigMap
metadata:
  name: prometheus-config
  namespace: $ns
data:
  prometheus.yml: |
    global:
      scrape_interval: 15s
      evaluation_interval: 15s

    scrape_configs:
      - job_name: 'prometheus'
        static_configs:
          - targets: ['localhost:9090']

      - job_name: 'payment-api'
        metrics_path: '/actuator/prometheus'
        static_configs:
          - targets: ['payment-api-service:8080']
            labels:
              service: 'payment-api'
              type: 'payment-api'

      - job_name: 'loki'
        static_configs:
          - targets: ['loki:3100']

      - job_name: 'node-exporter'
        static_configs:
          - targets: ['node-exporter:9100']
"@ | kubectl apply -f -

# Prometheus Service
@"
apiVersion: v1
kind: Service
metadata:
  name: prometheus
  namespace: $ns
spec:
  type: NodePort
  ports:
  - port: 9090
    targetPort: 9090
    nodePort: 30900
  selector:
    app: prometheus
"@ | kubectl apply -f -

# ========================================================
# 2. DEPLOY LOKI
# ========================================================
Write-Host "[4/8] Deploying Loki..." -ForegroundColor Green

# Loki ConfigMap
@"
apiVersion: v1
kind: ConfigMap
metadata:
  name: loki-config
  namespace: $ns
data:
  loki.yml: |
    auth_enabled: false

    server:
      http_listen_port: 3100

    common:
      path_prefix: /tmp/loki
      storage:
        filesystem:
          chunks_directory: /tmp/loki/chunks
          rules_directory: /tmp/loki/rules
      replication_factor: 1
      ring:
        kvstore:
          store: inmemory

    query_range:
      results_cache:
        cache:
          embedded_cache:
            enabled: true
            max_size_mb: 100

    schema_config:
      configs:
        - from: 2020-10-24
          store: tsdb
          object_store: filesystem
          schema: v13
          index:
            prefix: index_
            period: 24h

    ruler:
      alertmanager_url: http://localhost:9093

    analytics:
      reporting_enabled: false
"@ | kubectl apply -f -

# Loki Deployment
@"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: loki
  namespace: $ns
spec:
  replicas: 1
  selector:
    matchLabels:
      app: loki
  template:
    metadata:
      labels:
        app: loki
    spec:
      containers:
      - name: loki
        image: grafana/loki:latest
        ports:
        - containerPort: 3100
        args:
        - -config.file=/etc/loki/loki.yml
        volumeMounts:
        - name: config
          mountPath: /etc/loki
        - name: data
          mountPath: /tmp/loki
      volumes:
      - name: config
        configMap:
          name: loki-config
      - name: data
        emptyDir: {}
"@ | kubectl apply -f -

# Loki Service
@"
apiVersion: v1
kind: Service
metadata:
  name: loki
  namespace: $ns
spec:
  ports:
  - port: 3100
    targetPort: 3100
  selector:
    app: loki
"@ | kubectl apply -f -

# ========================================================
# 3. DEPLOY PROMTAIL (Log Collector for Loki)
# ========================================================
Write-Host "[5/8] Deploying Promtail..." -ForegroundColor Green

# Promtail ConfigMap
@"
apiVersion: v1
kind: ConfigMap
metadata:
  name: promtail-config
  namespace: $ns
data:
  promtail.yml: |
    server:
      http_listen_port: 9080
      grpc_listen_port: 0

    positions:
      filename: /tmp/positions.yaml

    clients:
      - url: http://loki:3100/loki/api/v1/push

    scrape_configs:
      - job_name: kubernetes-pods
        kubernetes_sd_configs:
          - role: pod
        pipeline_stages:
          - cri: {}
        relabel_configs:
          - source_labels: [__meta_kubernetes_pod_controller_name]
            regex: ([0-9a-z-.]+?)(-[0-9a-f]{8,10})?
            action: replace
            target_label: __tmp_controller_name
          - source_labels: [__meta_kubernetes_pod_label_app]
            target_label: app
          - source_labels: [__meta_kubernetes_pod_name]
            target_label: pod
          - source_labels: [__meta_kubernetes_pod_container_name]
            target_label: container
          - source_labels: [__meta_kubernetes_namespace]
            target_label: namespace
          - source_labels: [__tmp_controller_name]
            target_label: controller
          - source_labels: [__meta_kubernetes_pod_node_name]
            target_label: node
"@ | kubectl apply -f -

# Promtail DaemonSet (runs on every node)
@"
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: promtail
  namespace: $ns
spec:
  selector:
    matchLabels:
      app: promtail
  template:
    metadata:
      labels:
        app: promtail
    spec:
      serviceAccountName: default
      containers:
      - name: promtail
        image: grafana/promtail:latest
        args:
        - -config.file=/etc/promtail/promtail.yml
        volumeMounts:
        - name: config
          mountPath: /etc/promtail
        - name: varlog
          mountPath: /var/log
          readOnly: true
        - name: varlibdockercontainers
          mountPath: /var/lib/docker/containers
          readOnly: true
        - name: positions
          mountPath: /tmp
      volumes:
      - name: config
        configMap:
          name: promtail-config
      - name: varlog
        hostPath:
          path: /var/log
      - name: varlibdockercontainers
        hostPath:
          path: /var/lib/docker/containers
      - name: positions
        hostPath:
          path: /tmp
          type: DirectoryOrCreate
"@ | kubectl apply -f -

# ========================================================
# 4. DEPLOY GRAFANA
# ========================================================
Write-Host "[6/8] Deploying Grafana..." -ForegroundColor Green

# Grafana Deployment
@"
apiVersion: apps/v1
kind: Deployment
metadata:
  name: grafana
  namespace: $ns
spec:
  replicas: 1
  selector:
    matchLabels:
      app: grafana
  template:
    metadata:
      labels:
        app: grafana
    spec:
      containers:
      - name: grafana
        image: grafana/grafana:latest
        ports:
        - containerPort: 3000
        env:
        - name: GF_SECURITY_ADMIN_USER
          value: admin
        - name: GF_SECURITY_ADMIN_PASSWORD
          value: admin123
        - name: GF_INSTALL_PLUGINS
          value: grafana-loki-datasource
        volumeMounts:
        - name: config
          mountPath: /etc/grafana/provisioning/datasources
      volumes:
      - name: config
        configMap:
          name: grafana-datasources
"@ | kubectl apply -f -

# Grafana DataSources ConfigMap (includes both Prometheus and Loki)
@"
apiVersion: v1
kind: ConfigMap
metadata:
  name: grafana-datasources
  namespace: $ns
data:
  datasources.yaml: |
    apiVersion: 1
    datasources:
      - name: Prometheus
        type: prometheus
        access: proxy
        url: http://prometheus:9090
        isDefault: true
      - name: Loki
        type: loki
        access: proxy
        url: http://loki:3100
"@ | kubectl apply -f -

# Grafana Service
@"
apiVersion: v1
kind: Service
metadata:
  name: grafana
  namespace: $ns
spec:
  type: NodePort
  ports:
  - port: 3000
    targetPort: 3000
    nodePort: 31599
  selector:
    app: grafana
"@ | kubectl apply -f -

# ========================================================
# 5. DEPLOY NODE-EXPORTER (optional)
# ========================================================
Write-Host "[7/8] Deploying Node Exporter..." -ForegroundColor Green

@"
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: node-exporter
  namespace: $ns
spec:
  selector:
    matchLabels:
      app: node-exporter
  template:
    metadata:
      labels:
        app: node-exporter
    spec:
      containers:
      - name: node-exporter
        image: prom/node-exporter:latest
        ports:
        - containerPort: 9100
        args:
        - --path.procfs=/host/proc
        - --path.sysfs=/host/sys
        volumeMounts:
        - name: proc
          mountPath: /host/proc
          readOnly: true
        - name: sys
          mountPath: /host/sys
          readOnly: true
      volumes:
      - name: proc
        hostPath:
          path: /proc
      - name: sys
        hostPath:
          path: /sys
      hostNetwork: true
      hostPID: true
      tolerations:
      - effect: NoSchedule
        operator: Exists
---
apiVersion: v1
kind: Service
metadata:
  name: node-exporter
  namespace: $ns
spec:
  ports:
  - port: 9100
    targetPort: 9100
  selector:
    app: node-exporter
  type: ClusterIP
"@ | kubectl apply -f -

# ========================================================
# 6. WAIT AND DISPLAY STATUS
# ========================================================
Write-Host "[8/8] Waiting for all pods to start..." -ForegroundColor Yellow
Start-Sleep -Seconds 45

# Check status
Write-Host "`n========================================================" -ForegroundColor Cyan
Write-Host "  DEPLOYMENT STATUS" -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan
kubectl get pods -n $ns

Write-Host "`n========================================================" -ForegroundColor Cyan
Write-Host "  SERVICES" -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan
kubectl get svc -n $ns

Write-Host "`n========================================================" -ForegroundColor Green
Write-Host "  ACCESS INFORMATION" -ForegroundColor Green
Write-Host "========================================================" -ForegroundColor Green
Write-Host "Grafana:    http://localhost:31599" -ForegroundColor White
Write-Host "  Username: admin" -ForegroundColor Gray
Write-Host "  Password: admin123" -ForegroundColor Gray
Write-Host ""
Write-Host "Prometheus: http://localhost:30900" -ForegroundColor White
Write-Host ""
Write-Host "Loki API:   http://localhost:3100 (ClusterIP only)" -ForegroundColor White
Write-Host "Promtail:   http://localhost:9080 (ClusterIP only)" -ForegroundColor White
Write-Host ""
Write-Host "Namespace:  $ns" -ForegroundColor White
Write-Host "========================================================" -ForegroundColor Green
Write-Host "✅ Complete monitoring stack deployed!" -ForegroundColor Green
Write-Host "   (Prometheus + Loki + Grafana + Promtail)" -ForegroundColor Green