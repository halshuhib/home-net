@echo off
chcp 65001 >nul
title Home Net Assistant - شبكتي المنزلية
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -LiteralPath '%~f0' -Raw -Encoding UTF8; iex ($c -split '#PSSTART',2)[1]"
pause
exit /b
#PSSTART
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Write-Host ""
Write-Host "  Home Net Assistant - مساعد شبكتي المنزلية" -ForegroundColor Cyan
Write-Host "  Reading your real network: SSID + connected devices..."
Write-Host ""

# --- Wi-Fi info (real SSID from Windows) ---
$ssid = ""; $signal = ""; $radio = ""; $rx = ""; $tx = ""
$wlan = netsh wlan show interfaces 2>$null
foreach ($line in $wlan) {
  if ($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID') { $ssid = $Matches[1].Trim() }
  if ($line -match '^\s*Signal\s*:\s*(.+)$') { $signal = $Matches[1].Trim() }
  if ($line -match '^\s*Radio type\s*:\s*(.+)$') { $radio = $Matches[1].Trim() }
  if ($line -match 'Receive rate.*:\s*(.+)$') { $rx = $Matches[1].Trim() }
  if ($line -match 'Transmit rate.*:\s*(.+)$') { $tx = $Matches[1].Trim() }
}
if (-not $ssid) { $ssid = "(wired / no Wi-Fi)" }

# --- IP configuration ---
$cfg = Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
$myIp = ""; $gateway = ""; $dns = ""
if ($cfg) {
  $myIp = ($cfg.IPv4Address | Select-Object -First 1).IPAddress
  $gateway = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop
  $dns = ($cfg.DNSServer.ServerAddresses -join ", ")
}
Write-Host "  Network (SSID) : $ssid" -ForegroundColor Green
if ($signal) { Write-Host "  Signal         : $signal  $radio  RX $rx / TX $tx Mbps" }
Write-Host "  Your IP        : $myIp"
Write-Host "  Gateway        : $gateway"
Write-Host ""
Write-Host "  Scanning connected devices (about 10 seconds)..."

# --- Ping sweep of the /24 subnet, then read ARP table ---
$devices = @()
if ($myIp -match '^(\d+\.\d+\.\d+)\.') {
  $base = $Matches[1]
  $pings = @()
  foreach ($i in 1..254) {
    $p = New-Object System.Net.NetworkInformation.Ping
    $pings += $p.SendPingAsync("$base.$i", 700)
  }
  [System.Threading.Tasks.Task]::WaitAll($pings, 6000) | Out-Null
  $arp = arp -a
  $seen = @{}
  foreach ($line in $arp) {
    if ($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]{17})\s+(\w+)') {
      $ip = $Matches[1]; $mac = $Matches[2].ToUpper()
      if ($ip -notlike "$base.*" -or $ip -like "*.255" -or $mac -eq "FF-FF-FF-FF-FF-FF") { continue }
      if ($seen.ContainsKey($mac)) { continue }
      $seen[$mac] = $true
      $name = ""
      try {
        $task = [System.Net.Dns]::GetHostEntryAsync($ip)
        if ($task.Wait(600)) { $name = $task.Result.HostName }
      } catch {}
      $role = ""
      if ($ip -eq $gateway) { $role = "gateway" }
      elseif ($ip -eq $myIp) { $role = "this-pc" }
      $devices += [PSCustomObject]@{ ip = $ip; mac = $mac; name = $name; role = $role }
    }
  }
}
$devices = @($devices | Sort-Object { [version]$_.ip })
Write-Host ""
Write-Host "  Connected devices found: $($devices.Count)" -ForegroundColor Green
foreach ($d in $devices) {
  $label = if ($d.name) { $d.name } else { "(no name)" }
  $tag = if ($d.role -eq "gateway") { "  <- gateway / phone hotspot" } elseif ($d.role -eq "this-pc") { "  <- this computer" } else { "" }
  Write-Host ("   {0,-16} {1}  {2}{3}" -f $d.ip, $d.mac, $label, $tag)
}

# --- Local Arabic HTML report ---
$now = Get-Date -Format "yyyy-MM-dd HH:mm"
$rows = ($devices | ForEach-Object {
  $n = if ($_.name) { $_.name } else { "جهاز بلا اسم" }
  $r = if ($_.role -eq "gateway") { "البوابة / نقطة الاتصال" } elseif ($_.role -eq "this-pc") { "هذا الكمبيوتر" } else { "متصل معك" }
  "<tr><td>$n</td><td dir=ltr>$($_.ip)</td><td dir=ltr>$($_.mac)</td><td>$r</td></tr>"
}) -join "`n"
$html = @"
<!DOCTYPE html><html lang=ar dir=rtl><meta charset=utf-8>
<title>شبكتي الحقيقية — مساعد شبكتي المنزلية</title>
<style>body{font-family:Segoe UI,Tahoma,sans-serif;background:#f4f8f7;color:#17323a;max-width:760px;margin:30px auto;padding:0 16px}
.card{background:#fff;border-radius:18px;padding:22px;box-shadow:0 10px 30px rgba(10,40,50,.08);margin:14px 0}
table{width:100%;border-collapse:collapse}td,th{padding:10px;border-bottom:1px solid #e3eeec;text-align:right}
.big{font-size:1.6rem;font-weight:800;color:#0e7c86}.muted{color:#5b767d}</style>
<div class=card><div class=big>🌿 شبكتك الحقيقية الآن</div>
<p>أنت متصل بشبكة: <strong>$ssid</strong> $(if($signal){"· الإشارة $signal"})<br>
عنوان جهازك: <span dir=ltr>$myIp</span> · البوابة: <span dir=ltr>$gateway</span><br>
<span class=muted>فحص محلي على جهازك بتاريخ $now — لم يُجمع أي محتوى تصفح.</span></p></div>
<div class=card><h3>الأجهزة المتصلة معك ($($devices.Count))</h3>
<table><tr><th>الجهاز</th><th>العنوان</th><th>MAC</th><th>الدور</th></tr>$rows</table>
<p class=muted>جهاز لا تعرفه؟ غيّر كلمة مرور نقطة اتصالك أو شبكتك، ثم أعد الفحص.</p></div>
<div class=card><h3>تريدها دائماً في لوحتك؟</h3>
<p>اشترك في «شبكتي المنزلية» ثم شغّل هذا المساعد وأدخل بريدك وكلمة مرورك عند سؤاله،
فتظهر شبكتك وأجهزتك الحقيقية في لوحتك مع تنبيه عند ظهور جهاز غريب.</p></div></html>
"@
$report = Join-Path $env:TEMP "home-net-report.html"
$html | Out-File -FilePath $report -Encoding UTF8
Start-Process $report

# --- Optional: send to your platform account ---
Write-Host ""
$send = Read-Host "  Send this scan to your Home Net account? (y/n)"
if ($send -ne "y") { Write-Host "  Done. Nothing was sent."; return }
$email = Read-Host "  Account email"
$secure = Read-Host "  Account password (not stored)" -AsSecureString
$password = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure))
$apiKey = "AIzaSyA5T7lorcy83xGdaLtYhKQN4qA4SoYLZB4"
$project = "home-net-a9797"
try {
  $authBody = @{ email = $email; password = $password; returnSecureToken = $true } | ConvertTo-Json
  $auth = Invoke-RestMethod -Method Post -Uri "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$apiKey" -Body $authBody -ContentType "application/json"
  $uid = $auth.localId; $idToken = $auth.idToken
  $headers = @{ Authorization = "Bearer $idToken" }
  $base = "https://firestore.googleapis.com/v1/projects/$project/databases/(default)/documents"
  $homes = Invoke-RestMethod -Method Get -Uri "$base/tenants/$uid/homes" -Headers $headers
  $homeDoc = $homes.documents | Select-Object -First 1
  if (-not $homeDoc) { Write-Host "  No home found in your account yet." -ForegroundColor Yellow; return }
  $homeId = ($homeDoc.name -split "/")[-1]
  function FsVal($v) {
    if ($v -is [bool]) { return @{ booleanValue = $v } }
    if ($v -is [hashtable]) { $f = @{}; foreach ($k in $v.Keys) { $f[$k] = FsVal $v[$k] }; return @{ mapValue = @{ fields = $f } } }
    if ($v -is [array]) { return @{ arrayValue = @{ values = @($v | ForEach-Object { FsVal $_ }) } } }
    return @{ stringValue = [string]$v }
  }
  $nowIso = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
  $devList = @($devices | ForEach-Object { @{ ip = $_.ip; mac = $_.mac; name = $_.name; role = $_.role } })
  $homeFields = @{
    gatewayStatus = "online"; gatewayLastSeen = $nowIso
    discoveredNetwork = @{ ssid = $ssid; signal = $signal; radio = $radio; gatewayIp = $gateway; myIp = $myIp; scannedAt = $nowIso; devices = $devList }
  }
  $mask = ($homeFields.Keys | ForEach-Object { "updateMask.fieldPaths=$_" }) -join "&"
  $body = @{ fields = @{} }; foreach ($k in $homeFields.Keys) { $body.fields[$k] = FsVal $homeFields[$k] }
  Invoke-RestMethod -Method Patch -Uri "$base/tenants/$uid/homes/$homeId`?$mask" -Headers $headers -Body ($body | ConvertTo-Json -Depth 8) -ContentType "application/json" | Out-Null
  foreach ($d in $devices) {
    $docId = "dev_" + ($d.mac -replace "-", "")
    $df = @{ name = $(if ($d.name) { $d.name } else { "جهاز " + $d.ip }); mac = $d.mac; ip = $d.ip; homeId = $homeId; memberId = ""; blocked = $false; archived = $false; source = "assistant"; lastSeen = $nowIso }
    $dmask = ($df.Keys | ForEach-Object { "updateMask.fieldPaths=$_" }) -join "&"
    $dbody = @{ fields = @{} }; foreach ($k in $df.Keys) { $dbody.fields[$k] = FsVal $df[$k] }
    Invoke-RestMethod -Method Patch -Uri "$base/tenants/$uid/devices/$docId`?$dmask" -Headers $headers -Body ($dbody | ConvertTo-Json -Depth 6) -ContentType "application/json" | Out-Null
  }
  Write-Host "  Sent. Open your dashboard: your real network and devices are there." -ForegroundColor Green
} catch {
  Write-Host "  Sending failed: $($_.Exception.Message)" -ForegroundColor Yellow
  Write-Host "  Your local report is still open; nothing was stored."
}
