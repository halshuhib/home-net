@echo off
chcp 65001 >nul
title Home Assistant
set "HA_SELF=%~f0"
if /I "%HOME_AGENT_MODE%"=="hidden" (
  powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$c=Get-Content -LiteralPath $env:HA_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])" >nul 2>&1
  exit /b %ERRORLEVEL%
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -LiteralPath $env:HA_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])"
set "HA_RC=%ERRORLEVEL%"
if "%HA_RC%"=="0" (echo Done.) else (echo Not completed. See the message window.)
exit /b %HA_RC%
#PSSTART
$ErrorActionPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
try{ [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12 }catch{}
$AgentId='__AGENT_ID__'; $Project='__PROJECT__'; $ApiKey='__API_KEY__'
$Portal='__PORTAL__'; $AppName='__APP_NAME__'; $InstallName='__INSTALL_NAME__'; $Format='__FORMAT__'
$InstallDir=Join-Path $env:LOCALAPPDATA $InstallName
$InstalledBat=Join-Path $InstallDir 'home-agent.bat'
$LogFile=Join-Path $InstallDir 'home-agent.log'
$StartupDir=[Environment]::GetFolderPath('Startup')
$ShortcutPath=Join-Path $StartupDir ($InstallName+'.lnk')
function Log($m){ try{ New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null; Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value ((Get-Date).ToString('s')+' '+$m) }catch{} }
function Show-ArabicDialog($msg,$iconName){
  # Arabic result in a normal Windows dialog (RTL), never in the black console
  # window: cmd/PowerShell consoles render Arabic reversed character by character.
  try{
    Add-Type -AssemblyName System.Windows.Forms
    $icon=[Enum]::Parse([System.Windows.Forms.MessageBoxIcon],$iconName)
    $opts=[System.Windows.Forms.MessageBoxOptions]::RightAlign -bor [System.Windows.Forms.MessageBoxOptions]::RtlReading
    [System.Windows.Forms.MessageBox]::Show($msg,('مساعد منزل '+$AppName),[System.Windows.Forms.MessageBoxButtons]::OK,$icon,[System.Windows.Forms.MessageBoxDefaultButton]::Button1,$opts) | Out-Null
  }catch{}
}
function Ensure-Autostart{
  # Two autostart entries (Startup shortcut + HKCU Run) so it starts alone with
  # Windows every time; the mutex in hidden mode prevents duplicate copies.
  New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
  $psExe="$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
  $q=[char]39
  $psArgs='-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$env:HOME_AGENT_MODE='+$q+'hidden'+$q+'; & '+$q+$InstalledBat+$q+'"'
  try{
    $shell=New-Object -ComObject WScript.Shell
    $lnk=$shell.CreateShortcut($ShortcutPath)
    $lnk.TargetPath=$psExe; $lnk.Arguments=$psArgs
    $lnk.WorkingDirectory=$InstallDir; $lnk.WindowStyle=7; $lnk.Save()
  }catch{ Log ('shortcut error: '+$_.Exception.Message) }
  try{
    $runKey='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if(-not (Test-Path $runKey)){ New-Item -Path $runKey -Force | Out-Null }
    Set-ItemProperty -Path $runKey -Name $InstallName -Value ('"'+$psExe+'" '+$psArgs)
  }catch{ Log ('run key error: '+$_.Exception.Message) }
}
function Remove-Autostart{
  try{ Remove-Item -LiteralPath $ShortcutPath -Force -ErrorAction SilentlyContinue }catch{}
  try{ Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name $InstallName -ErrorAction SilentlyContinue }catch{}
}
function Stop-OldAgent{
  # An older hidden copy (possibly with broken placeholder values) holds the
  # old mutex and would make every new copy exit before its first heartbeat.
  # Stop any powershell whose command line references the installed bat.
  try{
    $procs=@(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine -like ('*'+$InstalledBat+'*') })
    foreach($pr in $procs){ try{ Stop-Process -Id $pr.ProcessId -Force -ErrorAction Stop; Log ('stopped old agent pid '+$pr.ProcessId) }catch{ Log ('stop old agent failed: '+$_.Exception.Message) } }
    if($procs.Count -gt 0){ Start-Sleep -Milliseconds 800 }
  }catch{ Log ('stop old agent scan error: '+$_.Exception.Message) }
}

function DocUrl($mask){
  $u="https://firestore.googleapis.com/v1/projects/$Project/databases/(default)/documents/homeAgents/$AgentId"
  $q=@(); if($mask){ foreach($f in $mask){ $q += ('updateMask.fieldPaths='+$f) } }
  $q += ('key='+$ApiKey); return $u+'?'+($q -join '&')
}
function FsStr($v){ return @{stringValue=[string]$v} }
function FsTs($v){ return @{timestampValue=([string]$v)} }
function Patch-Agent($fields,[int]$TimeoutSec=8){
  $mask=@($fields.Keys)
  $body=@{fields=$fields} | ConvertTo-Json -Depth 8
  Invoke-RestMethod -Method Patch -Uri (DocUrl $mask) -Body $body -ContentType 'application/json' -Headers @{Referer=$Portal} -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
}
function Get-Agent([int]$TimeoutSec=8){
  $d=Invoke-RestMethod -Method Get -Uri (DocUrl $null) -Headers @{Referer=$Portal} -TimeoutSec $TimeoutSec -ErrorAction Stop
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
  return [PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-2';scannedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ');ssid=$net.ssid;gatewayIp=$net.gateway;gatewayMac=$(if($gw){$gw.mac}else{''});myIp=$net.myIp;devices=@($devices)}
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
  Write-Host 'Installing home assistant...' -ForegroundColor Cyan
  if($AgentId -like '*__AGENT*'){ Write-Host 'Not ready for an account yet.' -ForegroundColor Red; Show-ArabicDialog "هذه النسخة غير مهيأة لحسابك بعد.`n`nالخطوة التالية: نزّل الملف من زر «تشغيل مساعد المنزل» داخل المنصة وافتحه بنقرتين." 'Warning'; exit 2 }
  try{
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Stop-OldAgent
    Copy-Item -LiteralPath $env:HA_SELF -Destination $InstalledBat -Force
    Ensure-Autostart
    $env:HOME_AGENT_MODE='hidden'; $env:HA_SELF=$InstalledBat
    Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-Command',"$env:HOME_AGENT_MODE='hidden'; & '$InstalledBat'") -WindowStyle Hidden | Out-Null
    Write-Host '[OK] Installed and started hidden. Checking connection...' -ForegroundColor Green
    $connected=$false
    $waitDeadline=(Get-Date).AddSeconds(25)
    while((Get-Date) -lt $waitDeadline){
      $remaining=[int][Math]::Ceiling(($waitDeadline-(Get-Date)).TotalSeconds)
      Write-Host ("Checking connection... "+$remaining+"s") -ForegroundColor DarkGray
      try{ $d=Get-Agent 3; if($d.agentStatus -eq 'running' -and $d.heartbeatAt){ $connected=$true; break } }catch{}
      $left=($waitDeadline-(Get-Date)).TotalSeconds
      if($left -gt 0){ Start-Sleep -Milliseconds ([int]([Math]::Min(2,$left)*1000)) }
    }
    if(-not $connected){
      Show-ArabicDialog "ثُبّت مساعد المنزل وسيعمل تلقائياً مع ويندوز ✅`n`nلكن لم يصل اتصاله بالنظام بعد. تأكد أن الكمبيوتر متصل بالإنترنت، وستظهر علامة «🟢 متصل بالنظام الآن» في المنصة عند وصول نبضته." 'Warning'
      exit 0
    }
    Show-ArabicDialog "تم تثبيت مساعد المنزل وهو متصل بالنظام الآن 🟢`n`nسيعمل وحده مخفياً، ويبدأ تلقائياً مع ويندوز كل مرة — لا حاجة لتشغيله من جديد.`nإيقافه يكون من زر «إيقاف المساعد» داخل المنصة.`nلا يطلب كلمة مرور المودم ولا يجمع محتوى تصفح." 'Information'
    exit 0
  }catch{ Write-Host ('Install failed: '+$_.Exception.Message) -ForegroundColor Red; Show-ArabicDialog ("لم يكتمل تثبيت مساعد المنزل ❌`n`nالسبب: "+$_.Exception.Message+"`n`nالخطوة التالية: نزّل نسخة جديدة من زر «تشغيل مساعد المنزل» داخل المنصة وافتحها بنقرتين.") 'Error'; exit 1 }
}
# Hidden background loop. No window, no tray icon; stop only from platform.
$created=$false
$mutex=New-Object Threading.Mutex($true,('Local\'+$InstallName+'HomeAgent-v2'),[ref]$created)
if(-not $created){ Log 'another copy already running; exiting'; exit 0 }
Log 'started hidden'
while($true){
  try{
    $hbNow=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    try{ Patch-Agent @{agentStatus=(FsStr 'running');heartbeatAt=(FsTs $hbNow);lastSeenAt=(FsTs $hbNow)} 5 }catch{ Log ('heartbeat error: '+$_.Exception.Message) }
    $doc=Get-Agent 5
    if($doc.desiredState -eq 'stopped' -or $doc.status -eq 'revoked'){
      Remove-Autostart
      $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
      try{ Patch-Agent @{agentStatus=(FsStr 'stopped');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now)} }catch{}
      Log 'stopped from platform; startup shortcut removed'
      break
    }
    Ensure-Autostart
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
    $fields=@{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now);ssid=(FsStr $net.ssid);gatewayIp=(FsStr $net.gateway);agentVersion=(FsStr 'home-agent-2')}
    if($changed){ $fields.resultsJson=FsStr ($results|ConvertTo-Json -Depth 8 -Compress) }
    Patch-Agent $fields
  }catch{ Log ('loop error: '+$_.Exception.Message) }
  Start-Sleep -Seconds 20
}
exit 0
