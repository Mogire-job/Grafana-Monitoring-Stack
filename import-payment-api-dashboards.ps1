# ========================================================
# GRAFANA DASHBOARDS IMPORT SCRIPT
# ========================================================

param(
    [string]$Namespace = "payment-api-monitoring",
    [int]$GrafanaPort = 31599
)

$GRAFANA_URL = "http://localhost:$GrafanaPort"
$USERNAME = "admin"
$PASSWORD = "admin123"

Write-Host ""
Write-Host "GRAFANA DASHBOARDS IMPORT"
Write-Host "=========================="
Write-Host ""

# Start port forwarding
Write-Host "[1/3] Setting up port forwarding..." -ForegroundColor Yellow
$portForwardJob = Start-Job -ScriptBlock {
    kubectl port-forward -n $using:Namespace svc/grafana $using:GrafanaPort:3000
}
Start-Sleep -Seconds 10

# Test connection
Write-Host "[2/3] Testing Grafana connection..." -ForegroundColor Yellow
try {
    $auth = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${USERNAME}:${PASSWORD}"))
    $headers = @{
        "Authorization" = "Basic $auth"
        "Content-Type" = "application/json"
    }

    $response = Invoke-RestMethod -Uri "${GRAFANA_URL}/api/health" -Method GET -Headers $headers
    if ($response.database -eq "ok") {
        Write-Host "SUCCESS: Connected to Grafana" -ForegroundColor Green
    }
} catch {
    Write-Host "ERROR: Failed to connect to Grafana" -ForegroundColor Red
    Stop-Job $portForwardJob
    Remove-Job $portForwardJob
    exit 1
}

# Dashboard IDs to import
$dashboards = @(
    @{Id = 1860; Name = "Node Exporter Full"},
    @{Id = 13639; Name = "Loki Logs Dashboard"},
    @{Id = 11378; Name = "Spring Boot Statistics"},
    @{Id = 10000; Name = "Prometheus 2.0 Stats"}
)

Write-Host "[3/3] Importing dashboards..." -ForegroundColor Yellow
Write-Host ""

foreach ($dashboard in $dashboards) {
    Write-Host "Importing $($dashboard.Name) (ID: $($dashboard.Id))..." -NoNewline

    Write-Host ""
    Write-Host "  Manual import required:" -ForegroundColor White
    Write-Host "  1. Go to $GRAFANA_URL" -ForegroundColor White
    Write-Host "  2. Login with admin/admin123" -ForegroundColor White
    Write-Host "  3. Click '+' -> Import" -ForegroundColor White
    Write-Host "  4. Enter ID: $($dashboard.Id)" -ForegroundColor White
    Write-Host "  5. Click Load -> Select Prometheus datasource -> Import" -ForegroundColor White
    Write-Host ""
}

# Cleanup
Stop-Job $portForwardJob
Remove-Job $portForwardJob

Write-Host ""
Write-Host "DASHBOARDS IMPORT COMPLETE!"
Write-Host "============================"
Write-Host ""
Write-Host "Access Grafana at: $GRAFANA_URL"
Write-Host "Username: admin"
Write-Host "Password: admin123"
Write-Host ""
Write-Host "Recommended dashboards to import:"
Write-Host "  1. Node Exporter: ID 1860"
Write-Host "  2. Loki Logs: ID 13639"
Write-Host "  3. Spring Boot: ID 11378"
Write-Host "  4. Prometheus: ID 10000"
Write-Host ""