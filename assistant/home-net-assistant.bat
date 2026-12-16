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
# --- Device identity: only what devices/modem actually announce ---
function Clean-DeviceName($v){
  $v=([string]$v).Trim()
  $v=$v -replace '\.(local|home|lan|home\.arpa)$',''
  if(-not $v -or $v -match '^\d+\.\d+\.\d+\.\d+$' -or $v -match 'in-addr\.arpa$' -or $v -eq 'localhost'){ return '' }
  if($v.Length -gt 80){ $v=$v.Substring(0,80) }
  return $v
}
$script:OuiMap=@{'001B63'='Apple';'3C15C2'='Apple';'A483E7'='Apple';'F01898'='Apple';'001124'='Apple';'0017F2'='Apple';'D8BB2C'='Apple';'5C3C27'='Samsung';'8C7712'='Samsung';'001632'='Samsung';'00E0FC'='Huawei';'4846FB'='Huawei';'001E10'='Huawei';'640980'='Xiaomi';'7811DC'='Xiaomi';'50C7BF'='TP-Link';'001D0F'='TP-Link';'0019C6'='ZTE';'34E0CF'='ZTE';'0026CE'='LG';'001C62'='LG';'001A80'='Sony';'AC9B0A'='Sony';'001E8C'='ASUS';'2C56DC'='ASUS';'001E58'='D-Link';'C83A35'='Tenda';'0014BF'='Linksys';'002275'='Belkin'}
function Get-DeviceType($name,$maker,$model,$role,$upnp){
  $hay=(($name+' '+$maker+' '+$model+' '+$upnp).ToLower())
  if($role -eq 'gateway'){ return 'مودم / بوابة شبكة' }
  if($role -eq 'this-pc'){ return 'كمبيوتر' }
  if($hay -match 'iphone'){ return 'آيفون' }
  if($hay -match 'ipad'){ return 'آيباد' }
  if($hay -match 'galaxy|android|redmi|poco|pixel|oneplus|honor'){ return 'جوال أندرويد' }
  if($hay -match 'smart.?tv|bravia|webos|tizen|\btv\b|MediaRenderer|MediaServer'){ return 'تلفاز / مشغل وسائط' }
  if($hay -match 'printer|laserjet|officejet'){ return 'طابعة' }
  if($hay -match 'camera|\bcam\b|nvr|dvr'){ return 'كاميرا / مسجل' }
  if($hay -match 'playstation|ps[45]\b|xbox|nintendo'){ return 'جهاز ألعاب' }
  if($hay -match 'macbook|imac|desktop|laptop|notebook'){ return 'كمبيوتر' }
  if($hay -match 'router|gateway|modem|InternetGatewayDevice'){ return 'راوتر / مودم' }
  if($hay -match 'watch'){ return 'ساعة ذكية' }
  return ''
}
# UPnP/SSDP: TVs, printers, routers and IoT often announce friendly name/model.
$script:UpnpByIp=@{}
try{
  $udp=New-Object System.Net.Sockets.UdpClient
  $udp.Client.ReceiveTimeout=700
  $msg="M-SEARCH * HTTP/1.1`r`nHOST: 239.255.255.250:1900`r`nMAN: `"ssdp:discover`"`r`nMX: 2`r`nST: ssdp:all`r`n`r`n"
  $bytes=[System.Text.Encoding]::ASCII.GetBytes($msg)
  $ep=New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Parse('239.255.255.250'),1900)
  [void]$udp.Send($bytes,$bytes.Length,$ep)
  $deadline=(Get-Date).AddSeconds(3)
  while((Get-Date) -lt $deadline){
    try{
      $remote=New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any,0)
      $data=$udp.Receive([ref]$remote)
      $text=[System.Text.Encoding]::ASCII.GetString($data)
      $loc=''; if($text -match '(?im)^LOCATION:\s*(\S+)'){ $loc=$Matches[1] }
      if($loc -and -not $script:UpnpByIp.ContainsKey($remote.Address.ToString())){
        $info=@{name='';manufacturer='';model='';upnpType=''}
        try{
          $xml=(Invoke-WebRequest -Uri $loc -TimeoutSec 2 -UseBasicParsing).Content
          if($xml -match '<friendlyName>([^<]+)</friendlyName>'){ $info.name=Clean-DeviceName $Matches[1] }
          if($xml -match '<manufacturer>([^<]+)</manufacturer>'){ $info.manufacturer=([string]$Matches[1]).Trim() }
          if($xml -match '<modelName>([^<]+)</modelName>'){ $info.model=([string]$Matches[1]).Trim() }
          if($xml -match '<deviceType>([^<]+)</deviceType>'){ $info.upnpType=([string]$Matches[1]).Trim() }
        }catch{}
        $script:UpnpByIp[$remote.Address.ToString()]=$info
      }
    }catch{ break }
  }
  $udp.Close()
}catch{}
# Parallel reverse-DNS (modem DNS often knows DHCP hostnames), 1.5s budget.
$dnsTasks=@{}
foreach($d in $devices){
  if(-not (Clean-DeviceName $d.name)){
    try{ $dnsTasks[[string]$d.ip]=[System.Net.Dns]::GetHostEntryAsync([string]$d.ip) }catch{}
  }
}
if($dnsTasks.Count -gt 0){
  try{ [System.Threading.Tasks.Task]::WaitAll(@($dnsTasks.Values),1500) | Out-Null }catch{}
}
$enriched=@()
foreach($d in $devices){
  $name=Clean-DeviceName $d.name; $source=''
  if($name){ $source='اسم أعلنه الجهاز أو المودم (DNS)' }
  if(-not $name -and $dnsTasks.ContainsKey([string]$d.ip)){
    try{ $t=$dnsTasks[[string]$d.ip]; if($t.IsCompleted -and -not $t.IsFaulted){ $name=Clean-DeviceName $t.Result.HostName; if($name){$source='اسم أعلنه الجهاز أو المودم (DNS)'} } }catch{}
  }
  if(-not $name){
    try{
      foreach($line in (nbtstat -A $d.ip 2>$null)){
        if($line -match '^\s*(\S.*?)\s+<00>\s+UNIQUE'){ $cand=Clean-DeviceName $Matches[1]; if($cand -and $cand -ne 'WORKGROUP'){ $name=$cand; $source='اسم أعلنه الجهاز (NetBIOS)'; break } }
      }
    }catch{}
  }
  $maker=''; $model=''; $upnp=''
  if($script:UpnpByIp.ContainsKey([string]$d.ip)){
    $u=$script:UpnpByIp[[string]$d.ip]
    if(-not $name -and $u.name){ $name=$u.name; $source='اسم أعلنه الجهاز (UPnP)' }
    $maker=[string]$u.manufacturer; $model=[string]$u.model; $upnp=[string]$u.upnpType
  }
  $macNorm=([string]$d.mac).ToUpper() -replace '-',':'
  $firstByte=0; try{ $firstByte=[Convert]::ToInt32($macNorm.Substring(0,2),16) }catch{}
  $randomized=(($firstByte -band 2) -ne 0)
  if(-not $maker -and -not $randomized){
    $oui=($macNorm -replace ':','').Substring(0,6)
    if($script:OuiMap.ContainsKey($oui)){ $maker=$script:OuiMap[$oui] }
  }
  $type=Get-DeviceType $name $maker $model ([string]$d.role) $upnp
  if(-not $source){ $source=if($maker){'شركة محتملة من بصمة MAC (OUI)'}elseif($randomized){'عنوان MAC خاص/عشوائي؛ الشركة لا تُعرف منه'}else{'لم يعلن الجهاز اسمه'} }
  $note=if($randomized -and -not $name){'يستخدم الجهاز عنوان MAC خاصاً للخصوصية، فلا يمكن معرفة شركته من العنوان.'}else{''}
  $enriched += [PSCustomObject]@{ ip=[string]$d.ip; mac=$macNorm; name=$name; hostname=$name; manufacturer=$maker; deviceType=$type; deviceModel=$model; nameSource=$source; identityNote=$note; randomizedMac=$randomized; role=[string]$d.role }
}
$devices=@($enriched)

Write-Host "  Found $($devices.Count) connected device(s)." -ForegroundColor Green
$gatewayMac=''; foreach($d in $devices){ if($d.role -eq 'gateway'){$gatewayMac=$d.mac} }
if($gatewayMac){ Write-Host "  Modem MAC    : $gatewayMac (your network fingerprint)" -ForegroundColor Green }
$modemBrand=''; $modemModel=''
if($gateway){ try{ $r=Invoke-WebRequest -Uri "http://$gateway/" -TimeoutSec 4 -UseBasicParsing; $body=[string]$r.Content
  if($body -match '(H1[0-9]{2}-[0-9]{3}|MC8[0-9]{2}[A-Z]?|Deco [A-Z0-9]+|Archer [A-Z0-9]+)'){$modemModel=$Matches[1]}
  if($body -match '(?i)huawei|brovi'){$modemBrand='Huawei/Brovi'} elseif($body -match '(?i)zte'){$modemBrand='ZTE'} elseif($body -match '(?i)tp-link|tplink'){$modemBrand='TP-Link'} elseif($body -match '(?i)nokia'){$modemBrand='Nokia'} }catch{} }
$nowIso=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
$payload=@{format='home-net-assistant';version=2;assistantVersion='1.18.6';scannedAt=$nowIso;ssid=$ssid;signal=$signal;gatewayIp=$gateway;gatewayMac=$gatewayMac;myIp=$myIp;modemBrand=$modemBrand;modemModel=$modemModel;devices=@($devices)}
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
