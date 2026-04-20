# =============================================================================
# Datadog IIS/ASP.NET Metrics Collector - PowerShell
# =============================================================================
# Tags are read dynamically from the Datadog Agent datadog.yaml file.
# No need to set $tags here - they are pulled from the agent config.
# =============================================================================

# ── CONFIGURE THESE ──────────────────────────────────────────────────────────
$interval  = 15           # seconds between collections
$statsd    = "127.0.0.1"  # DogStatsD host
$port      = 8125         # DogStatsD port
$ddYaml    = "C:\ProgramData\Datadog\datadog.yaml"
# ─────────────────────────────────────────────────────────────────────────────

# Register Windows Event Log source
try {
    if (-not [System.Diagnostics.EventLog]::SourceExists("DD-PSMetrics")) {
        New-EventLog -LogName Application -Source "DD-PSMetrics"
    }
} catch {}


function Get-DDTags {
    <#
    .SYNOPSIS
        Parse tags from datadog.yaml and return them as a comma-separated
        DogStatsD tag string, e.g. "env:demo,app:cyberark,eran:theone"
    #>
    try {
        $yaml = Get-Content $ddYaml -Raw -ErrorAction Stop

        # Extract the tags block (list of "- key:value" lines under "tags:")
        $tagLines = @()
        $inTags   = $false
        foreach ($line in ($yaml -split "`n")) {
            if ($line -match '^tags\s*:') {
                $inTags = $true
                continue
            }
            if ($inTags) {
                if ($line -match '^\s+-\s+(.+)') {
                    $tagLines += $Matches[1].Trim()
                } elseif ($line -match '^\S') {
                    break   # new top-level key - tags block is over
                }
            }
        }

        if ($tagLines.Count -gt 0) {
            return ($tagLines -join ',')
        }
    } catch {
        Write-EventLog -LogName Application -Source "DD-PSMetrics" -EventId 1002 `
            -EntryType Warning -Message "Get-DDTags error: $_" -ErrorAction SilentlyContinue
    }

    # Fallback if yaml unreadable
    return "env:demo,collector:powershell"
}


function Send-Gauge {
    param([string]$metric, [double]$value, [string]$tags)
    try {
        $udp     = New-Object System.Net.Sockets.UdpClient
        $udp.Connect($statsd, $port)
        $payload = "${metric}:${value}|g|#${tags}"
        $bytes   = [System.Text.Encoding]::UTF8.GetBytes($payload)
        $udp.Send($bytes, $bytes.Length) | Out-Null
        $udp.Close()
    } catch {
        Write-EventLog -LogName Application -Source "DD-PSMetrics" -EventId 1001 `
            -EntryType Warning -Message "Send-Gauge error [${metric}]: $_" `
            -ErrorAction SilentlyContinue
    }
}


function Read-Counter {
    param([string]$category, [string]$counter, [string]$instance = $null)
    try {
        if ($instance) {
            $pc = New-Object System.Diagnostics.PerformanceCounter($category, $counter, $instance, $true)
        } else {
            $pc = New-Object System.Diagnostics.PerformanceCounter($category, $counter, "", $true)
        }
        $pc.NextValue() | Out-Null
        Start-Sleep -Milliseconds 100
        $val = $pc.NextValue()
        $pc.Close(); $pc.Dispose()
        return $val
    } catch { return $null }
}


function Read-Counter-SumAllInstances {
    param([string]$category, [string]$counter)
    try {
        $cat       = New-Object System.Diagnostics.PerformanceCounterCategory($category)
        $instances = $cat.GetInstanceNames() | Where-Object { $_ -notmatch '^_+Total_*$' -and $_ -ne '' }
        if (-not $instances) { return $null }
        $total = 0.0; $found = 0
        foreach ($inst in $instances) {
            try {
                $pc = New-Object System.Diagnostics.PerformanceCounter($category, $counter, $inst, $true)
                $pc.NextValue() | Out-Null
                Start-Sleep -Milliseconds 50
                $total += $pc.NextValue()
                $pc.Close(); $pc.Dispose()
                $found++
            } catch {}
        }
        if ($found -gt 0) { return $total } else { return $null }
    } catch { return $null }
}


Write-Host "Datadog IIS metrics collector starting"
Write-Host "Tags source: $ddYaml"
Write-Host "Sending to ${statsd}:${port} every ${interval}s"

while ($true) {

    # Read tags fresh every loop from datadog.yaml
    $tags = Get-DDTags

    # ── ASP.NET v4 counters ───────────────────────────────────────────────────
    $aspnet = @{
        "aspnet.requests.current"       = @("ASP.NET v4.0.30319", "Requests Current")
        "aspnet.requests.queued"        = @("ASP.NET v4.0.30319", "Requests Queued")
        "aspnet.requests.rejected"      = @("ASP.NET v4.0.30319", "Requests Rejected")
        "aspnet.request.execution_time" = @("ASP.NET v4.0.30319", "Request Execution Time")
        "aspnet.request.wait_time"      = @("ASP.NET v4.0.30319", "Request Wait Time")
        "aspnet.requests.in_queue"      = @("ASP.NET v4.0.30319", "Requests In Native Queue")
    }
    foreach ($m in $aspnet.GetEnumerator()) {
        $val = Read-Counter -category $m.Value[0] -counter $m.Value[1]
        if ($val -ne $null) { Send-Gauge -metric $m.Key -value $val -tags $tags }
    }

    # ── ASP.NET Applications - Requests Executing (__Total__ instance) ────────
    $appReqExec = Read-Counter -category "ASP.NET Applications" -counter "Requests Executing" -instance "__Total__"
    if ($appReqExec -ne $null) {
        Send-Gauge -metric "aspnet.app.requests_executing" -value $appReqExec -tags $tags
    }

    # ── IIS Web Service (_Total = all sites) ─────────────────────────────────
    $iis = @{
        "iis.connections.current" = @("Web Service", "Current Connections")
        "iis.requests.get"        = @("Web Service", "Total Get Requests")
        "iis.requests.post"       = @("Web Service", "Total Post Requests")
    }
    foreach ($m in $iis.GetEnumerator()) {
        $val = Read-Counter -category $m.Value[0] -counter $m.Value[1] -instance "_Total"
        if ($val -ne $null) { Send-Gauge -metric $m.Key -value $val -tags $tags }
    }

    # ── w3wp IIS worker process (sum all app pools) ───────────────────────────
    $cpu_total = 0.0; $mem_total = 0.0; $found = 0
    for ($i = 0; $i -le 7; $i++) {
        $inst = if ($i -eq 0) { "w3wp" } else { "w3wp#$i" }
        $cpu  = Read-Counter -category "Process" -counter "% Processor Time" -instance $inst
        $mem  = Read-Counter -category "Process" -counter "Working Set"       -instance $inst
        if ($cpu -ne $null) { $cpu_total += $cpu; $mem_total += $mem; $found++ }
    }
    if ($found -gt 0) {
        Send-Gauge -metric "w3wp.cpu_pct"      -value $cpu_total -tags $tags
        Send-Gauge -metric "w3wp.memory_bytes" -value $mem_total -tags $tags
    }

    # ── W3SVC_W3WP - Active Requests (sum all app pools, 0 when idle) ─────────
    $w3Active = Read-Counter-SumAllInstances -category "W3SVC_W3WP" -counter "Active Requests"
    $w3ActiveVal = if ($w3Active -ne $null) { $w3Active } else { 0 }
    Send-Gauge -metric "w3wp.active_requests" -value ([double]$w3ActiveVal) -tags $tags

    Start-Sleep -Seconds $interval
}
