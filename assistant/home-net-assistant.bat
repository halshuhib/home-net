@echo off
rem Home-Net Assistant template: the platform downloads a copy prepared with
rem a one-time 30-minute link code and project key for your account.
rem This repo copy has placeholders (__HN_LINK_CODE__ / __HN_API_KEY__) and
rem will save home-net-network.json on your Desktop for manual import.
chcp 65001 >nul
title Home-Net Assistant
set "HN_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -LiteralPath $env:HN_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])"
set "HN_RC=%ERRORLEVEL%"
echo.
echo   ============================================================
if "%HN_RC%"=="0" (
  echo   RESULT: SUCCESS - your network was sent to your Home-Net account.
  echo   Next step: open the platform and press the check button.
) else (
  echo   RESULT: NOT COMPLETED - read the reason printed above.
  echo   Next step: fix the reason, then run a FRESH assistant from the
  echo   platform ^(link codes last 30 minutes^), or import
  echo   home-net-network.json from your Desktop in the platform.
)
echo   This window stays open until you press a key. It never closes
echo   by itself, so you can read the result above at your pace.
echo   ============================================================
pause >nul
exit /b %HN_RC%
#PSSTART
$ErrorActionPreference='SilentlyContinue'
trap {
  Write-Host ''
  Write-Host '  RESULT: FAILED - the assistant stopped before finishing.' -ForegroundColor Red
  Write-Host "  Reason: $($_.Exception.Message)" -ForegroundColor Red
  Write-Host '  Next step: make sure this PC is connected to your modem network'
  Write-Host '  (Wi-Fi or cable, VPN off), then run a FRESH assistant from the'
  Write-Host '  platform. If home-net-network.json is on your Desktop, you can'
  Write-Host '  also import it in the platform as a backup.'
  exit 1
}
$script:problems=@()
function Note-Problem($msg){ $script:problems += $msg; Write-Host "  [!] $msg" -ForegroundColor Yellow }
Write-Host ''
Write-Host '  Home-Net Assistant - reading your real network from this PC.' -ForegroundColor Cyan
Write-Host '  No install. No browsing content. Technical data only, with your OK in the platform.'
Write-Host '  This window stays open at the end with a clear RESULT - success or failure.'
Write-Host ''
$ssid=''; $signal=''
foreach($line in (netsh wlan show interfaces)){ if($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID'){$ssid=$Matches[1].Trim()}; if($line -match '^\s*Signal\s*:\s*(.+)$'){$signal=$Matches[1].Trim()} }
$cfg=Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
$myIp=''; $gateway=''
if($cfg){ $myIp=($cfg.IPv4Address | Select-Object -First 1).IPAddress; $gateway=($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
if(-not $ssid){$ssid='(wired / no Wi-Fi)'}
Write-Host "  Your network : $ssid" -ForegroundColor Green
Write-Host "  Gateway      : $gateway"
Write-Host '  Looking for connected devices (about 10 seconds)...'
$devices=@()
if($myIp -match '^(\d+\.\d+\.\d+)\.'){ $base=$Matches[1]; $pings=@()
  foreach($i in 1..254){ $p=New-Object System.Net.NetworkInformation.Ping; $pings+=$p.SendPingAsync("$base.$i",700) }
  [System.Threading.Tasks.Task]::WaitAll($pings,6000) | Out-Null
  $seen=@{}
  foreach($line in (arp -a)){ if($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]{17})\s+(\w+)'){
    $ip=$Matches[1]; $mac=$Matches[2].ToUpper()
    if($ip -notlike "$base.*" -or $ip -like '*.255' -or $mac -eq 'FF-FF-FF-FF-FF-FF'){continue}
    if($seen.ContainsKey($mac)){continue}; $seen[$mac]=$true; $name=''
    try{ $t=[System.Net.Dns]::GetHostEntryAsync($ip); if($t.Wait(600)){$name=$t.Result.HostName} }catch{}
    $role=''; if($ip -eq $gateway){$role='gateway'} elseif($ip -eq $myIp){$role='this-pc'}
    $devices+=@{ip=$ip;mac=($mac -replace '-',':');name=$name;role=$role} } } }
if(-not $gateway){ Note-Problem 'No network gateway found. Connect this PC to your modem Wi-Fi or cable and turn off any VPN, then run the assistant again.' }
Write-Host "  Found $($devices.Count) connected device(s)." -ForegroundColor Green
$gatewayMac=''; foreach($d in $devices){ if($d.role -eq 'gateway'){$gatewayMac=$d.mac} }
if($gatewayMac){ Write-Host "  Modem MAC    : $gatewayMac (your network fingerprint)" -ForegroundColor Green }
$modemBrand=''; $modemModel=''
if($gateway){ try{ $r=Invoke-WebRequest -Uri "http://$gateway/" -TimeoutSec 4 -UseBasicParsing; $body=[string]$r.Content
  if($body -match '(H1[0-9]{2}-[0-9]{3}|MC8[0-9]{2}[A-Z]?|Deco [A-Z0-9]+|Archer [A-Z0-9]+)'){$modemModel=$Matches[1]}
  if($body -match '(?i)huawei|brovi'){$modemBrand='Huawei/Brovi'} elseif($body -match '(?i)zte'){$modemBrand='ZTE'} elseif($body -match '(?i)tp-link|tplink'){$modemBrand='TP-Link'} elseif($body -match '(?i)nokia'){$modemBrand='Nokia'} }catch{} }
$nowIso=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
$payload=@{format='home-net-assistant';version=1;scannedAt=$nowIso;ssid=$ssid;signal=$signal;gatewayIp=$gateway;gatewayMac=$gatewayMac;myIp=$myIp;modemBrand=$modemBrand;modemModel=$modemModel;devices=@($devices)}
$desktop=[Environment]::GetFolderPath('Desktop')
($payload | ConvertTo-Json -Depth 6) | Out-File -FilePath (Join-Path $desktop 'home-net-network.json') -Encoding UTF8
$linkCode='__HN_LINK_CODE__'
$sentOk=$false
$sendDetail=''
try{ $scanJson=$payload | ConvertTo-Json -Depth 6 -Compress
  if($scanJson.Length -gt 59000){throw 'scan-too-large'}
  $completedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  $patch=@{fields=@{status=@{stringValue='done'};scan=@{stringValue=$scanJson};completedAt=@{timestampValue=$completedAt}}} | ConvertTo-Json -Depth 6
  $uri='https://firestore.googleapis.com/v1/projects/home-net-a9797/databases/(default)/documents/assistantLinks/'+$linkCode+'?updateMask.fieldPaths=status&updateMask.fieldPaths=scan&updateMask.fieldPaths=completedAt&key=__HN_API_KEY__'
  Invoke-RestMethod -Method Patch -Uri $uri -Body $patch -ContentType 'application/json' -Headers @{Referer='https://halshuhib.github.io/home-net/'} -ErrorAction Stop | Out-Null
  $sentOk=$true; Write-Host '  [OK] Sent to your Home-Net account.' -ForegroundColor Green
}catch{ $sendDetail=$_.Exception.Message; try{ if($_.ErrorDetails.Message){$sendDetail=$_.ErrorDetails.Message} }catch{}
  Write-Host '  [i] Direct send did not work (code may have expired after 30 minutes).' -ForegroundColor Yellow
  Write-Host '      Import home-net-network.json from your Desktop in the platform instead.' }
try{ Start-Process 'https://halshuhib.github.io/home-net/' -ErrorAction Stop }catch{ Note-Problem 'Could not open the platform automatically. Open it yourself: https://halshuhib.github.io/home-net/' }
Write-Host ''
Write-Host '  ============================================================'
if($sentOk -and $script:problems.Count -eq 0){
  Write-Host '  RESULT: SUCCESS' -ForegroundColor Green
  Write-Host "  Your network ($ssid) and $($devices.Count) device(s) were sent to your account."
  Write-Host '  Next step: in the platform press the check button to see them.'
  Write-Host '  ============================================================'
  exit 0
} elseif($sentOk){
  Write-Host "  RESULT: SENT, WITH $($script:problems.Count) WARNING(S) listed above with [!]." -ForegroundColor Yellow
  Write-Host '  Next step: press the check button in the platform; if a device is'
  Write-Host '  missing, fix the warning and run a fresh assistant.'
  Write-Host '  ============================================================'
  exit 0
} else {
  Write-Host '  RESULT: NOT SENT - the scan finished but did not reach your account.' -ForegroundColor Red
  if($sendDetail){ Write-Host "  Reason: $sendDetail" -ForegroundColor Red }
  Write-Host '  Your scan is safe in home-net-network.json on your Desktop.'
  Write-Host '  Next step: download a FRESH assistant from the platform (codes'
  Write-Host '  last 30 minutes) and run it, or import home-net-network.json'
  Write-Host '  in the platform instead.'
  Write-Host '  ============================================================'
  exit 2
}
