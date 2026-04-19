# Migration Guide — from `datadog-iis-powershell` to `datadog-iis-powershell-yaml`

## What changed and why

The original repo (`datadog-iis-powershell`) requires you to **hardcode your tags** inside the PowerShell script itself:

```powershell
# OLD — tags live inside ps_metrics.ps1
$tags = "env:production,app:your-app,tech:aspnet,tech:iis,collector:powershell"
```

This means every time you want to change a tag (rename an environment, add a team tag, etc.) you have to:
1. Edit the script file
2. Redeploy it to every server
3. Restart the scheduled task

**This repo fixes that.** Tags are now read automatically from the Datadog Agent's own config file (`datadog.yaml`) every 15 seconds — the same file the Agent itself uses.

```powershell
# NEW — tags come from C:\ProgramData\Datadog\datadog.yaml automatically
$tags = Get-DDTags   # reads the tags: block from datadog.yaml at runtime
```

---

## Side-by-side comparison

| | `datadog-iis-powershell` (original) | `datadog-iis-powershell-yaml` (this repo) |
|---|---|---|
| **Tag source** | Hardcoded string in `ps_metrics.ps1` | `tags:` block in `datadog.yaml` |
| **Change a tag** | Edit script + redeploy | Edit `datadog.yaml` only |
| **Single source of truth** | No — agent and script have separate tags | Yes — one file controls all tags |
| **Script lines** | ~140 | ~165 (+25 for `Get-DDTags` function) |
| **Metrics collected** | 13 | 13 (identical) |
| **DogStatsD transport** | UDP 8125 | UDP 8125 (identical) |
| **Scheduled Task setup** | Identical | Identical |
| **infrastructure_mode: basic** | Supported | Supported |

---

## The only change in the script

One new function `Get-DDTags` was added. Everything else — metric names, performance counters, DogStatsD logic — is **identical**.

### What was removed

```powershell
# REMOVED from top of script:
$tags = "env:production,app:your-app,tech:aspnet,tech:iis,collector:powershell"
```

### What was added

```powershell
# ADDED — reads C:\ProgramData\Datadog\datadog.yaml at runtime
function Get-DDTags {
    $yaml   = Get-Content "C:\ProgramData\Datadog\datadog.yaml" -Raw
    $inTags = $false
    $tagLines = @()
    foreach ($line in ($yaml -split "`n")) {
        if ($line -match '^tags\s*:')          { $inTags = $true; continue }
        if ($inTags -and $line -match '^\s+-\s+(.+)') { $tagLines += $Matches[1].Trim() }
        elseif ($inTags -and $line -match '^\S')       { break }
    }
    return ($tagLines.Count -gt 0) ? ($tagLines -join ',') : "env:demo,collector:powershell"
}
```

### How it's called inside the loop

```powershell
while ($true) {
    $tags = Get-DDTags   # <-- replaces the old hardcoded $tags variable
    # ... all metric sends use $tags as before
}
```

---

## Migration steps (5 minutes)

### Step 1 — Stop the existing scheduled task

```powershell
Stop-ScheduledTask -TaskName "Datadog-IIS-PowerShell"
```

### Step 2 — Replace the script

```powershell
Invoke-WebRequest `
    -Uri "https://raw.githubusercontent.com/eranrh86/datadog-iis-powershell-yaml/main/ps_metrics.ps1" `
    -OutFile "C:\DatadogMetrics\ps_metrics.ps1"
```

### Step 3 — Move your tags to datadog.yaml

Open `C:\ProgramData\Datadog\datadog.yaml` and add (or update) the `tags:` block:

```yaml
api_key: <your-api-key>
hostname: <your-hostname>

tags:
  - env:production
  - app:your-app
  - tech:aspnet
  - tech:iis
  - collector:powershell
  - team:backend          # add any new tags here — no script change needed
```

### Step 4 — Restart the Datadog Agent and scheduled task

```powershell
Restart-Service datadogagent
Start-ScheduledTask -TaskName "Datadog-IIS-PowerShell"
```

### Step 5 — Verify tags are being read

```powershell
# Run the script once manually — it will print the tags it found
powershell -ExecutionPolicy Bypass -File C:\DatadogMetrics\ps_metrics.ps1
```

You should see:
```
Datadog IIS metrics collector starting
Tags source: C:\ProgramData\Datadog\datadog.yaml
Sending to 127.0.0.1:8125 every 15s
```

---

## Adding or changing tags going forward

**Old workflow (datadog-iis-powershell):**
1. RDP into server
2. Edit `ps_metrics.ps1`
3. Stop + restart scheduled task
4. Repeat for every server

**New workflow (this repo):**
1. Edit `datadog.yaml` (or use Datadog's Remote Configuration to push changes)
2. Restart the Datadog Agent
3. Done — script picks up new tags within 15 seconds automatically
