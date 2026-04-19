# Datadog IIS Monitoring with PowerShell — YAML Tags Edition

> **Upgrading from [`datadog-iis-powershell`](https://github.com/eranrh86/datadog-iis-powershell)?**
> See [MIGRATION.md](MIGRATION.md) — only 5 minutes, one function added, everything else identical.

Collect **13 IIS and ASP.NET performance metrics** from Windows Server and send them to Datadog via DogStatsD — with tags pulled automatically from `datadog.yaml`.

---

## Key difference from the original repo

| | [`datadog-iis-powershell`](https://github.com/eranrh86/datadog-iis-powershell) | **This repo** |
|---|---|---|
| Tag source | Hardcoded in `ps_metrics.ps1` | Read from `datadog.yaml` automatically |
| Change a tag | Edit script + redeploy | Edit `datadog.yaml` only |
| Single source of truth | No | **Yes** |

Tags are read from the `tags:` block of `C:\ProgramData\Datadog\datadog.yaml` on every collection cycle (every 15 seconds). No hardcoded tags anywhere in the script.

---

## Metrics collected (13 total)

| Metric | Performance Counter | What it shows |
|---|---|---|
| `aspnet.requests.current` | `ASP.NET v4.0.30319\Requests Current` | Requests being processed right now |
| `aspnet.requests.queued` | `ASP.NET v4.0.30319\Requests Queued` | Requests waiting to be processed |
| `aspnet.requests.rejected` | `ASP.NET v4.0.30319\Requests Rejected` | Requests dropped (queue full) |
| `aspnet.requests.in_queue` | `ASP.NET v4.0.30319\Requests In Native Queue` | Requests in the Windows kernel queue |
| `aspnet.request.execution_time` | `ASP.NET v4.0.30319\Request Execution Time` | Avg time to process a request (ms) |
| `aspnet.request.wait_time` | `ASP.NET v4.0.30319\Request Wait Time` | Avg wait time before processing (ms) |
| `aspnet.app.requests_executing` | `ASP.NET Applications(*)\Requests Executing` | Executing requests across all app pools |
| `iis.connections.current` | `Web Service(_Total)\Current Connections` | Active HTTP connections |
| `iis.requests.get` | `Web Service(_Total)\Total Get Requests` | Total GET requests served |
| `iis.requests.post` | `Web Service(_Total)\Total Post Requests` | Total POST requests served |
| `w3wp.cpu_pct` | `Process(w3wp*)\% Processor Time` | CPU % across all IIS worker processes |
| `w3wp.memory_bytes` | `Process(w3wp*)\Working Set` | Memory across all IIS worker processes |
| `w3wp.active_requests` | `W3SVC_W3WP(*)\Active Requests` | Active requests across all app pool workers |

---

## How it works

```
datadog.yaml
  tags:
    - env:production       <── single place to manage all tags
    - app:your-app
    - team:backend
        |
        | read every 15s by Get-DDTags function
        v
 ps_metrics.ps1  (reads Windows Performance Counters)
        |
        | UDP --> 127.0.0.1:8125
        v
 Datadog Agent  (DogStatsD)
        |
        | HTTPS
        v
 Datadog
```

---

## Quick start

### 1 — Set your tags in datadog.yaml

Open `C:\ProgramData\Datadog\datadog.yaml` and add the `tags:` block:

```yaml
api_key: <your-api-key>
hostname: <your-server-name>
infrastructure_mode: basic

tags:
  - env:production
  - app:your-app
  - tech:aspnet
  - tech:iis
  - collector:powershell
```

Restart the Agent:
```powershell
Restart-Service datadogagent
```

### 2 — Download the script

```powershell
New-Item -ItemType Directory -Path "C:\DatadogMetrics" -Force

Invoke-WebRequest `
    -Uri "https://raw.githubusercontent.com/eranrh86/datadog-iis-powershell-yaml/main/ps_metrics.ps1" `
    -OutFile "C:\DatadogMetrics\ps_metrics.ps1"
```

### 3 — Test it manually

```powershell
powershell -ExecutionPolicy Bypass -File C:\DatadogMetrics\ps_metrics.ps1
```

Expected output:
```
Datadog IIS metrics collector starting
Tags source: C:\ProgramData\Datadog\datadog.yaml
Sending to 127.0.0.1:8125 every 15s
```

### 4 — Install as a Scheduled Task

```powershell
$action   = New-ScheduledTaskAction `
                -Execute "powershell.exe" `
                -Argument "-NonInteractive -ExecutionPolicy Bypass -File C:\DatadogMetrics\ps_metrics.ps1"
$trigger  = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)

Register-ScheduledTask `
    -TaskName "Datadog-IIS-PowerShell" `
    -Action $action -Trigger $trigger -Settings $settings `
    -RunLevel Highest -User "SYSTEM" -Force

Start-ScheduledTask -TaskName "Datadog-IIS-PowerShell"
```

---

## Datadog Dashboard

Import `dashboard.json` from this repo to get all 13 metrics visualized instantly.

**Via Datadog UI:**
1. Go to Dashboards → New Dashboard → Import dashboard JSON
2. Paste the contents of `dashboard.json`
3. Set the `host` template variable to your server hostname

**Via API:**
```powershell
$body = Get-Content dashboard.json -Raw
Invoke-RestMethod `
    -Uri "https://api.datadoghq.com/api/v1/dashboard" `
    -Method Post `
    -Headers @{ "DD-API-KEY" = "<YOUR_API_KEY>"; "DD-APPLICATION-KEY" = "<YOUR_APP_KEY>" } `
    -ContentType "application/json" `
    -Body $body
```

---

## Files

| File | Purpose |
|---|---|
| `ps_metrics.ps1` | Metrics collector — tags read from `datadog.yaml` automatically |
| `dashboard.json` | Ready-made Datadog dashboard for all 13 metrics |
| `MIGRATION.md` | Step-by-step guide to upgrade from the original repo |
