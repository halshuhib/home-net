@echo off
chcp 65001 >nul
title __APP_NAME__ - مساعد المنزل
set "HA_SELF=%~f0"
if /I "%HOME_AGENT_MODE%"=="hidden" (
  powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$c=Get-Content -LiteralPath $env:HA_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])" >nul 2>&1
  exit /b %ERRORLEVEL%
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -LiteralPath $env:HA_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])"
set "HA_RC=%ERRORLEVEL%"
echo.
if "%HA_RC%"=="0" (
  echo النتيجة: تم تثبيت مساعد المنزل.
  echo سيعمل مخفياً في الخلفية ويبدأ تلقائياً عند تسجيل دخول ويندوز.
  echo إيقافه يكون من زر «إيقاف مساعد المنزل» داخل المنصة.
) else (
  echo النتيجة: لم يكتمل التثبيت. اقرأ السبب أعلاه ثم نزّل نسخة جديدة من المنصة.
)
echo اضغط أي مفتاح للإغلاق.
pause >nul
exit /b %HA_RC%
#PSSTART
$ErrorActionPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$AgentId='__AGENT_ID__'; $Project='__PROJECT__'; $ApiKey='__API_KEY__'
$Portal='__PORTAL__'; $AppName='__APP_NAME__'; $InstallName='__INSTALL_NAME__'; $Format='__FORMAT__'
$InstallDir=Join-Path $env:LOCALAPPDATA $InstallName
$InstalledBat=Join-Path $InstallDir 'home-agent.bat'
$LogFile=Join-Path $InstallDir 'home-agent.log'
$StartupDir=[Environment]::GetFolderPath('Startup')
$ShortcutPath=Join-Path $StartupDir ($InstallName+'.lnk')
function Log($m){ try{ New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null; Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value ((Get-Date).ToString('s')+' '+$m) }catch{} }
function DocUrl($mask){
  $u="https://firestore.googleapis.com/v1/projects/$Project/databases/(default)/documents/homeAgents/$AgentId"
  $q=@(); if($mask){ foreach($f in $mask){ $q += ('updateMask.fieldPaths='+$f) } }
  $q += ('key='+$ApiKey); return $u+'?'+($q -join '&')
}
function FsStr($v){ return @{stringValue=[string]$v} }
function FsTs($v){ return @{timestampValue=([string]$v)} }
function Patch-Agent($fields){
  $mask=@($fields.Keys)
  $body=@{fields=$fields} | ConvertTo-Json -Depth 8
  Invoke-RestMethod -Method Patch -Uri (DocUrl $mask) -Body $body -ContentType 'application/json' -Headers @{Referer=$Portal} -TimeoutSec 20 -ErrorAction Stop | Out-Null
}
function Get-Agent{
  $d=Invoke-RestMethod -Method Get -Uri (DocUrl $null) -Headers @{Referer=$Portal} -TimeoutSec 20 -ErrorAction Stop
  $o=@{}; if($d.fields){ foreach($p in $d.fields.PSObject.Properties){ $v=$p.Value; if($v.stringValue -ne $null){$o[$p.Name]=[string]$v.stringValue}elseif($v.timestampValue){$o[$p.Name]=[string]$v.timestampValue}elseif($v.booleanValue -ne $null){$o[$p.Name]=[bool]$v.booleanValue} } }
  return $o
}
function Get-NetInfo{
  $ssid=''; foreach($line in (netsh wlan show interfaces 2>$null)){ if($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID'){$ssid=$Matches[1].Trim()} }
  $cfg=Get-NetIPConfiguration | Where-Object {$_.IPv4DefaultGateway} | Select-Object -First 1
  $myIp='';$gateway=''; if($cfg){$myIp=($cfg.IPv4Address|Select-Object -First 1).IPAddress;$gateway=($cfg.IPv4DefaultGateway|Select-Object -First 1).NextHop}
  return [PSCustomObject]@{ssid=$ssid;myIp=$myIp;gateway=$gateway}
}
function Scan-Network{
  $net=Get-NetInfo; $devices=@()
  if($net.myIp -match '^(\d+\.\d+\.\d+)\.'){
    $base=$Matches[1];$pings=@()
    foreach($i in 1..254){$p=New-Object Net.NetworkInformation.Ping;$pings+=$p.SendPingAsync("$base.$i",600)}
    try{[Threading.Tasks.Task]::WaitAll($pings,5000)|Out-Null}catch{}
    $seen=@{}
    foreach($line in (arp -a)){
      if($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]{17})\s+'){
        $ip=$Matches[1];$mac=$Matches[2].ToUpper().Replace('-',':')
        if($ip -notlike "$base.*" -or $ip -like '*.255' -or $seen.ContainsKey($mac)){continue}
        $seen[$mac]=$true;$name=''
        try{$t=[Net.Dns]::GetHostEntryAsync($ip);if($t.Wait(500)){$name=$t.Result.HostName}}catch{}
        $role=if($ip -eq $net.gateway){'gateway'}elseif($ip -eq $net.myIp){'this-pc'}else{''}
        $devices += [PSCustomObject]@{ip=$ip;mac=$mac;name=$name;hostname=$name;role=$role}
      }
    }
  }
  $gw=$devices|Where-Object{$_.role -eq 'gateway'}|Select-Object -First 1
  return [PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-1';scannedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ');ssid=$net.ssid;gatewayIp=$net.gateway;gatewayMac=$(if($gw){$gw.mac}else{''});myIp=$net.myIp;devices=@($devices)}
}
function Execute-Command($cmd){
  $type=[string]$cmd.type; $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  if($type -eq 'discover_router'){
    $scan=Scan-Network
    return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=$now;result='اكتمل اكتشاف الراوتر والأجهزة بدليل فحص فعلي من مساعد المنزل المخفي.';evidence=('شبكة «'+$scan.ssid+'»، '+@($scan.devices).Count+' جهازاً، وقت الفحص '+$scan.scannedAt+'.');scan=($scan|ConvertTo-Json -Depth 6 -Compress)}
  }
  if($type -eq 'ping_agent' -or $type -eq 'heartbeat'){
    $net=Get-NetInfo
    return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=$now;result='مساعد المنزل يعمل مخفياً ووصلته الأوامر.';evidence=('نبضة من شبكة «'+$net.ssid+'» وبوابة '+$net.gateway+' في '+$now+'.')}
  }
  # Honest modem-control boundary: no modem password is stored by this agent.
  return [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=$now;result='وصل الأمر إلى مساعد المنزل المخفي وهو يعمل، لكنه لم يُنفذ على المودم لأن التحكم بالمودم غير مهيأ: لا توجد بيانات دخول مودم محفوظة محلياً لهذا الطراز. الخطوة التالية: استعد كلمة مرور المودم أو أعد ضبطه، ثم هيئ محول التحكم؛ لن ندعي تنفيذاً لم يحدث.';evidence=('استلم المساعد الأمر ونبضته حية في '+$now+'.')}
}
if($env:HOME_AGENT_MODE -ne 'hidden'){
  Write-Host ''
  Write-Host "تثبيت مساعد منزل $AppName" -ForegroundColor Cyan
  Write-Host 'سيعمل مخفياً في الخلفية، ويبدأ تلقائياً عند تسجيل دخول ويندوز.'
  Write-Host 'يرسل نبضة كل 20 ثانية ويستقبل أوامر المنصة ويرجع بنتيجة ودليل.'
  Write-Host 'إيقافه واضح من زر «إيقاف مساعد المنزل» داخل المنصة.'
  Write-Host 'لا يطلب كلمة مرور المودم ولا يجمع محتوى تصفح.'
  if($AgentId -like '*__AGENT*'){ Write-Host 'هذه النسخة غير مهيأة لحساب. نزّلها من زر مساعد المنزل داخل المنصة.' -ForegroundColor Red; exit 2 }
  try{
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Copy-Item -LiteralPath $env:HA_SELF -Destination $InstalledBat -Force
    $shell=New-Object -ComObject WScript.Shell
    $lnk=$shell.CreateShortcut($ShortcutPath)
    $lnk.TargetPath="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $q=[char]39; $lnk.Arguments='-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$env:HOME_AGENT_MODE='+$q+'hidden'+$q+'; $env:HA_SELF='+$q+$InstalledBat+$q+'; $c=Get-Content -LiteralPath $env:HA_SELF -Raw -Encoding UTF8; iex (($c -split ('+$q+'#PS'+$q+'+'+$q+'START'+$q+'),2)[1])"'
    $lnk.WorkingDirectory=$InstallDir; $lnk.WindowStyle=7; $lnk.Save()
    $env:HOME_AGENT_MODE='hidden'; $env:HA_SELF=$InstalledBat
    Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-Command',"$env:HOME_AGENT_MODE='hidden'; `$env:HA_SELF='$InstalledBat'; `$c=Get-Content -LiteralPath `$env:HA_SELF -Raw -Encoding UTF8; iex ((`$c -split ('#PS'+'START'),2)[1])") -WindowStyle Hidden | Out-Null
    Write-Host '[تم] ثُبت وبدأ مخفياً الآن، وسيبدأ تلقائياً مع ويندوز.' -ForegroundColor Green
    exit 0
  }catch{ Write-Host ('لم يكتمل التثبيت: '+$_.Exception.Message) -ForegroundColor Red; exit 1 }
}
# Hidden background loop. No window, no tray icon; stop only from platform.
$created=$false
$mutex=New-Object Threading.Mutex($true,('Local\'+$InstallName+'HomeAgent'),[ref]$created)
if(-not $created){ exit 0 }
Log 'started hidden'
while($true){
  try{
    $doc=Get-Agent
    if($doc.desiredState -eq 'stopped' -or $doc.status -eq 'revoked'){
      try{ Remove-Item -LiteralPath $ShortcutPath -Force -ErrorAction SilentlyContinue }catch{}
      $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
      try{ Patch-Agent @{agentStatus=(FsStr 'stopped');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now)} }catch{}
      Log 'stopped from platform; startup shortcut removed'
      break
    }
    $commands=@(); if($doc.commandsJson){ try{$commands=@($doc.commandsJson|ConvertFrom-Json)}catch{} }
    $results=@(); if($doc.resultsJson){ try{$results=@($doc.resultsJson|ConvertFrom-Json)}catch{} }
    $done=@{}; foreach($r in $results){ if($r.id){$done[[string]$r.id]=$true} }
    $changed=$false
    foreach($cmd in $commands){
      if($cmd.id -and -not $done.ContainsKey([string]$cmd.id)){
        $results += Execute-Command $cmd; $changed=$true
      }
    }
    if($results.Count -gt 30){ $results=@($results|Select-Object -Last 30) }
    $net=Get-NetInfo; $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $fields=@{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now);ssid=(FsStr $net.ssid);gatewayIp=(FsStr $net.gateway);agentVersion=(FsStr 'home-agent-1')}
    if($changed){ $fields.resultsJson=FsStr ($results|ConvertTo-Json -Depth 8 -Compress) }
    Patch-Agent $fields
  }catch{ Log ('loop error: '+$_.Exception.Message) }
  Start-Sleep -Seconds 20
}
exit 0
