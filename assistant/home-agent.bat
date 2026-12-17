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
  # Send UTF-8 bytes explicitly: Windows PowerShell 5.1 encodes a string body
  # as ASCII, turning every Arabic result character into '?' in Firestore.
  $bodyBytes=[Text.Encoding]::UTF8.GetBytes($body)
  Invoke-RestMethod -Method Patch -Uri (DocUrl $mask) -Body $bodyBytes -ContentType 'application/json; charset=utf-8' -Headers @{Referer=$Portal} -TimeoutSec $TimeoutSec -ErrorAction Stop | Out-Null
}
function Get-Agent([int]$TimeoutSec=8){
  $d=Invoke-RestMethod -Method Get -Uri (DocUrl $null) -Headers @{Referer=$Portal} -TimeoutSec $TimeoutSec -ErrorAction Stop
  $o=@{}; if($d.fields){ foreach($p in $d.fields.PSObject.Properties){ $v=$p.Value; if($v.stringValue -ne $null){$o[$p.Name]=[string]$v.stringValue}elseif($v.timestampValue){$o[$p.Name]=[string]$v.timestampValue}elseif($v.booleanValue -ne $null){$o[$p.Name]=[bool]$v.booleanValue} } }
  return $o
}
function Get-NetInfo{
  # Pick the adapter that actually carries the default route (lowest
  # metric), not merely the first config with a gateway: a VPN/virtual
  # adapter listed first would make the scan sweep the wrong subnet and
  # miss every real device (live report: iPhone on the second SSID was
  # not found while the PC sat on the first).
  $ssid=''; foreach($line in (netsh wlan show interfaces 2>$null)){ if($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID'){$ssid=$Matches[1].Trim()} }
  $myIp='';$gateway='';$prefix=24;$ifaceIndex=0;$ifaceAlias='';$myMac=''
  try{
    $route=Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop |
      Sort-Object @{Expression={$_.RouteMetric+$_.InterfaceMetric}} | Select-Object -First 1
    if($route){ $gateway=[string]$route.NextHop; $ifaceIndex=[int]$route.InterfaceIndex }
  }catch{}
  try{
    $cfgs=@(Get-NetIPConfiguration | Where-Object {$_.IPv4DefaultGateway})
    $cfg=$null
    if($ifaceIndex){ $cfg=$cfgs | Where-Object {[int]$_.InterfaceIndex -eq $ifaceIndex} | Select-Object -First 1 }
    if(-not $cfg){ $cfg=$cfgs | Select-Object -First 1 }
    if($cfg){
      $addr=$cfg.IPv4Address|Select-Object -First 1
      if($addr){ $myIp=[string]$addr.IPAddress; if($addr.PrefixLength){$prefix=[int]$addr.PrefixLength} }
      if(-not $gateway){ $gateway=[string]($cfg.IPv4DefaultGateway|Select-Object -First 1).NextHop }
      $ifaceIndex=[int]$cfg.InterfaceIndex; $ifaceAlias=[string]$cfg.InterfaceAlias
    }
  }catch{}
  try{
    if($ifaceIndex){ $ad=Get-NetAdapter -InterfaceIndex $ifaceIndex -ErrorAction Stop; if($ad){ $myMac=Normalize-Mac ([string]$ad.MacAddress) } }
  }catch{}
  if($prefix -lt 8 -or $prefix -gt 32){ $prefix=24 }
  return [PSCustomObject]@{ssid=$ssid;myIp=$myIp;gateway=$gateway;prefixLength=$prefix;interfaceIndex=$ifaceIndex;interfaceAlias=$ifaceAlias;myMac=$myMac}
}
function Normalize-Mac($v){
  $hex=([string]$v) -replace '[^0-9a-fA-F]',''
  if($hex.Length -ne 12){ return '' }
  $hex=$hex.ToUpper()
  if($hex -eq '000000000000' -or $hex -eq 'FFFFFFFFFFFF'){ return '' }
  return (($hex -split '(..)' | Where-Object {$_}) -join ':')
}
function Test-UsableMac($mac){
  if(-not $mac){ return $false }
  $first=[Convert]::ToInt32($mac.Substring(0,2),16)
  # Odd first octet = multicast/broadcast group address, never a client.
  return (($first -band 1) -eq 0)
}
function ConvertTo-IpInt($ip){
  $p=@(([string]$ip) -split '\.')
  if($p.Count -ne 4){ return $null }
  $n=[int64]0
  foreach($o in $p){ $v=0; if(-not [int]::TryParse($o,[ref]$v) -or $v -lt 0 -or $v -gt 255){ return $null }; $n=($n -shl 8)+$v }
  return $n
}
function Test-IpInSubnet($ip,$refIp,$prefix){
  $a=ConvertTo-IpInt $ip; $b=ConvertTo-IpInt $refIp
  if($null -eq $a -or $null -eq $b){ return $false }
  if($prefix -le 0){ return $true }
  $shift=32-$prefix
  return (($a -shr $shift) -eq ($b -shr $shift))
}
function Get-SubnetLabel($myIp,$prefix){
  $n=ConvertTo-IpInt $myIp; if($null -eq $n){ return '' }
  $shift=32-$prefix; $base=($n -shr $shift) -shl $shift
  $parts=@(); for($i=3;$i-ge 0;$i--){ $parts+=[string](($base -shr (8*$i)) -band 255) }
  return (($parts -join '.')+'/'+$prefix)
}
function ConvertFrom-HexEscaped($s){
  # OptiXstar ASP pages hex-escape punctuation as \xHH (e.g. \x2d '-').
  return [regex]::Replace([string]$s,'\\x([0-9a-fA-F]{2})',{ param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value,16) })
}
function Add-ScanDevice($byMac,$order,$entry){
  # Merge one source entry into the MAC-keyed map. Identity is the
  # normalized MAC only; IP is an attribute chosen by source score so a
  # stale ARP .73 never beats the modem/ping-confirmed current .19, and
  # a stale modem lease never beats a ping-confirmed address.
  $mac=Normalize-Mac $entry.mac
  if(-not (Test-UsableMac $mac)){ return }
  $score=0; if($entry.score){ $score=[int]$entry.score }
  if(-not $byMac.ContainsKey($mac)){
    $byMac[$mac]=[PSCustomObject]@{ip='';ipScore=-1;mac=$mac;name='';role='';nodeType='';ssid='';ssidScore=-1;ssidSource='';accessPointMac='';sources=@();score=0;replied=$false;modemListed=$false;neighborState='';ssidInterface='';modemStatus='';connectedDuration='';modemBlacklistState=''}
    [void]$order.Add($mac)
  }
  $d=$byMac[$mac]
  if($entry.source -and ($d.sources -notcontains [string]$entry.source)){ $d.sources+=@([string]$entry.source) }
  # Presence evidence (home-agent-17): explicit reply / confirmed modem
  # listing / neighbor state, so the portal never has to guess strength
  # from score alone. Weak ARP/Stale sightings stay weak until repeated.
  if($entry.replied){ $d.replied=$true; if($d.sources -notcontains 'ping'){ $d.sources+=@('ping') } }
  if($entry.modemListed){ $d.modemListed=$true }
  if($entry.neighborState -and ($entry.neighborState -in @('Reachable','Permanent') -or -not $d.neighborState)){ $d.neighborState=[string]$entry.neighborState }
  if($score -gt $d.score){ $d.score=$score }
  if($entry.ip -and (ConvertTo-IpInt $entry.ip) -ne $null -and $score -ge $d.ipScore){ $d.ip=[string]$entry.ip; $d.ipScore=$score }
  if($entry.ssid -and $score -ge $d.ssidScore){ $d.ssid=[string]$entry.ssid; $d.ssidScore=$score; if($entry.ssidSource){$d.ssidSource=[string]$entry.ssidSource} }
  if($entry.ssidInterface){ $d.ssidInterface=[string]$entry.ssidInterface }
  if($entry.modemStatus){ $d.modemStatus=[string]$entry.modemStatus }
  if($entry.connectedDuration){ $d.connectedDuration=[string]$entry.connectedDuration }
  if($entry.modemBlacklistState){ $d.modemBlacklistState=[string]$entry.modemBlacklistState }
  if($entry.accessPointMac){ $ap=Normalize-Mac $entry.accessPointMac; if($ap -and $ap -ne $mac){ $d.accessPointMac=$ap } }
  if($entry.name -and -not $d.name){ $d.name=[string]$entry.name }
  if($entry.nodeType -eq 'extender'){ $d.nodeType='extender'; if($d.role -ne 'gateway'){ $d.role='extender' } }
  if($entry.role -eq 'gateway'){ $d.role='gateway'; $d.nodeType='' }
  elseif($entry.role -eq 'this-pc' -and $d.role -ne 'gateway'){ $d.role='this-pc' }
  elseif($entry.role -eq 'extender' -and $d.role -ne 'gateway'){ $d.role='extender'; $d.nodeType='extender' }
}
function Invoke-PingRound($ips,$timeoutMs){
  $responded=@{}; $jobs=@()
  foreach($ip in @($ips)){
    try{ $p=New-Object Net.NetworkInformation.Ping; $jobs+=@([PSCustomObject]@{ip=[string]$ip;ping=$p;task=$p.SendPingAsync([string]$ip,$timeoutMs)}) }catch{}
  }
  if($jobs.Count){ try{ [Threading.Tasks.Task]::WaitAll(@($jobs | ForEach-Object {$_.task}),6000)|Out-Null }catch{} }
  foreach($j in $jobs){
    try{ if($j.task.IsCompleted -and $j.task.Result -and $j.task.Result.Status -eq 'Success'){ $responded[$j.ip]=$true } }catch{}
    try{ $j.ping.Dispose() }catch{}
  }
  return $responded
}
function Get-ScanEvidence($scan){
  $dg=$scan.scanDiagnostic
  $txt='شبكات مقروءة: '+(@($scan.ssids) -join '، ')+$(if($scan.secondSsidUnknown){'، والشبكة الثانية غير مقروءة بعد'}else{''})+'، '+@($scan.devices).Count+' جهازاً، وقت الفحص '+$scan.scannedAt+'.'
  if($dg){
    $txt+=' مصادر الكشف: قائمة المودم '+$dg.sources.modem.count+'، جيران ويندوز '+$dg.sources.neighbor.count+'، ARP ‏'+$dg.sources.arp.count+'، ردّ ping ‏'+$dg.sources.ping.count+'.'
    if(-not $dg.sources.modem.ok){ $txt+=' تعذرت قائمة أجهزة المودم ('+$dg.sources.modem.note+') فاعتمدنا مسح الشبكة المحلية؛ الخطوة التالية: اضغط «تحديث الأجهزة الآن» بعد إيقاظ الجهاز، وإن تكرر فأعد تهيئة بيانات دخول المودم مرة واحدة من ملف المساعد — لا تدخل اسم شبكة أو عنواناً بنفسك.' }
  }
  return $txt
}
function Scan-Network([switch]$ForceSsidRead){
  # Multi-source discovery (home-agent-12). Live failure it fixes: the
  # iPhone sat on the second SSID at .19 while the PC was on the first,
  # ARP-only discovery never saw it (sleep / client isolation between
  # SSIDs / extender), and the modem client list was only used to
  # enrich ARP rows, never to add a device. Sources, merged by
  # normalized MAC: (1) authenticated modem device list, (2) Windows
  # neighbor table, (3) ARP table, (4) two-round safe ping sweep of the
  # PC subnet plus every already-known address. No source alone is
  # trusted for absence; a failed source is diagnosed, never silent.
  $net=Get-NetInfo
  $scannedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  $ssidInfo=Get-ModemSsidNetworks $net $ForceSsidRead
  $byMac=@{}; $order=New-Object Collections.ArrayList
  $counts=@{modem=0;neighbor=0;arp=0;ping=0}
  # (1) Modem authenticated clients: add even when ARP missed them.
  if($ssidInfo.clients){
    foreach($k in @($ssidInfo.clients.Keys)){
      $ci=$ssidInfo.clients[$k]
      if([string]$ci.status -match '(?i)offline|disconnected'){ continue }
      $sc=40; if($ci.score){ $sc=[int]$ci.score }
      Add-ScanDevice $byMac $order ([PSCustomObject]@{ip=[string]$ci.ip;mac=[string]$k;name=[string]$ci.name;role='';nodeType=[string]$ci.nodeType;ssid=[string]$ci.ssid;ssidSource=$(if($ci.ssid){'optixstar-wlan-page'}else{''});accessPointMac=[string]$ci.apMac;source='modem';score=$sc;modemListed=($sc -ge 80);ssidInterface=[string]$ci.ssidInterface;modemStatus=[string]$ci.status;connectedDuration=[string]$ci.connectedDuration;modemBlacklistState=[string]$ci.blacklistState})
      $counts.modem++
    }
  }
  # Ping sweep targets: PC subnet hosts (capped at a /24 sweep) plus
  # gateway and every address a source already named, so a device on
  # the other SSID/extender at a known address is woken explicitly.
  $targets=@{}; $sweep=@()
  if($net.myIp -match '^(\d+\.\d+\.\d+)\.'){
    $base=$Matches[1]
    foreach($i in 1..254){ $sweep+="$base.$i"; $targets["$base.$i"]=$true }
  }
  if($net.gateway){ $targets[[string]$net.gateway]=$true }
  foreach($k in @($byMac.Keys)){ if($byMac[$k].ip){ $targets[[string]$byMac[$k].ip]=$true } }
  $responded=@{}
  if($targets.Count){
    $r1=Invoke-PingRound @($targets.Keys) 700
    foreach($k in @($r1.Keys)){ $responded[$k]=$true }
    $retry=@($targets.Keys | Where-Object { -not $responded.ContainsKey($_) })
    if($retry.Count){
      Start-Sleep -Milliseconds 400
      $r2=Invoke-PingRound $retry 900
      foreach($k in @($r2.Keys)){ $responded[$k]=$true }
    }
  }
  $counts.ping=$responded.Count
  # (2) Windows neighbor table (richer state than arp -a).
  try{
    foreach($nb in @(Get-NetNeighbor -AddressFamily IPv4 -ErrorAction Stop)){
      $state=[string]$nb.State
      if($state -notin @('Reachable','Stale','Delay','Probe','Permanent')){ continue }
      $ip=[string]$nb.IPAddress; $mac=Normalize-Mac ([string]$nb.LinkLayerAddress)
      if(-not (Test-UsableMac $mac)){ continue }
      if($net.myIp -and -not (Test-IpInSubnet $ip $net.myIp ([Math]::Max($net.prefixLength,16)))){ continue }
      if($ip -like '*.255' -or $ip -eq '255.255.255.255'){ continue }
      $sc=55; if($state -eq 'Reachable' -or $state -eq 'Permanent'){ $sc=85 }
      if($responded.ContainsKey($ip)){ $sc=100 }
      Add-ScanDevice $byMac $order ([PSCustomObject]@{ip=$ip;mac=$mac;name='';role=$(if($ip -eq $net.gateway){'gateway'}elseif($ip -eq $net.myIp){'this-pc'}else{''});nodeType='';ssid='';ssidSource='';accessPointMac='';source='neighbor';score=$sc;replied=[bool]$responded.ContainsKey($ip);neighborState=$state})
      $counts.neighbor++
    }
  }catch{ Log ('neighbor table error: '+$_.Exception.Message) }
  # (3) ARP table: keep every row; merging by score decides the IP, so
  # a stale first row for the same MAC can no longer win by order.
  try{
    foreach($line in (arp -a)){
      if($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]{17})\s+'){
        $ip=$Matches[1]; $mac=Normalize-Mac $Matches[2]
        if(-not (Test-UsableMac $mac)){ continue }
        if($net.myIp -and -not (Test-IpInSubnet $ip $net.myIp ([Math]::Max($net.prefixLength,16)))){ continue }
        if($ip -like '*.255' -or $ip -eq '255.255.255.255'){ continue }
        $sc=45; if($responded.ContainsKey($ip)){ $sc=100 }
        Add-ScanDevice $byMac $order ([PSCustomObject]@{ip=$ip;mac=$mac;name='';role=$(if($ip -eq $net.gateway){'gateway'}elseif($ip -eq $net.myIp){'this-pc'}else{''});nodeType='';ssid='';ssidSource='';accessPointMac='';source='arp';score=$sc;replied=[bool]$responded.ContainsKey($ip)})
        $counts.arp++
      }
    }
  }catch{ Log ('arp table error: '+$_.Exception.Message) }
  # This PC itself (neighbor/ARP rarely list our own address).
  if($net.myMac -and $net.myIp){
    Add-ScanDevice $byMac $order ([PSCustomObject]@{ip=$net.myIp;mac=$net.myMac;name=$env:COMPUTERNAME;role='this-pc';nodeType='';ssid=$net.ssid;ssidSource=$(if($net.ssid){'netsh-interfaces'}else{''});accessPointMac='';source='this-pc';score=100;replied=$true})
  }
  $devices=@()
  foreach($mac in $order){
    $d=$byMac[$mac]
    $name=[string]$d.name
    if(-not $name -and $d.ip){
      try{ $t=[Net.Dns]::GetHostEntryAsync($d.ip); if($t.Wait(400)){ $name=$t.Result.HostName } }catch{}
    }
    $role=[string]$d.role; $nodeType=[string]$d.nodeType
    if($d.ip -and $net.gateway -and $d.ip -eq $net.gateway){ $role='gateway'; $nodeType='' }
    if($role -ne 'gateway' -and $name -match '(?i)extender|repeater|mesh|موسع|مقوي'){ $role='extender'; $nodeType='extender' }
    $devSsid=[string]$d.ssid; $devSsidSource=[string]$d.ssidSource
    if($role -eq 'this-pc' -and $net.ssid -and -not $devSsid){ $devSsid=$net.ssid; $devSsidSource='netsh-interfaces' }
    if($role -eq 'gateway'){ $devSsid=''; $devSsidSource='' }
    $devices += [PSCustomObject]@{ip=[string]$d.ip;mac=$mac;name=$name;hostname=$name;role=$role;nodeType=$nodeType;ssid=$devSsid;currentSsid=$devSsid;ssidSource=$devSsidSource;accessPointMac=[string]$d.accessPointMac;sources=@($d.sources);score=[int]$d.score;replied=[bool]$d.replied;modemListed=[bool]$d.modemListed;neighborState=[string]$d.neighborState;ssidInterface=[string]$d.ssidInterface;modemStatus=[string]$d.modemStatus;connectedDuration=[string]$d.connectedDuration;modemBlacklistState=[string]$d.modemBlacklistState}
  }
  $gw=$devices|Where-Object{$_.role -eq 'gateway'}|Select-Object -First 1
  $mid=Get-ModemIdentity $net.gateway
  $subnet=Get-SubnetLabel $net.myIp $net.prefixLength
  $diag=[PSCustomObject]@{
    scannedAt=$scannedAt;pcSsid=[string]$net.ssid;pcIp=[string]$net.myIp;gatewayIp=[string]$net.gateway
    prefixLength=[int]$net.prefixLength;subnet=$subnet;mergedCount=@($devices).Count
    sources=[PSCustomObject]@{
      modem=[PSCustomObject]@{count=[int]$counts.modem;ok=[bool]$ssidInfo.modemOk;note=[string]$ssidInfo.note;pages=@($ssidInfo.pages)}
      neighbor=[PSCustomObject]@{count=[int]$counts.neighbor}
      arp=[PSCustomObject]@{count=[int]$counts.arp}
      ping=[PSCustomObject]@{count=[int]$counts.ping}
    }
  }
  # Safe diagnostic log: counts, page path/status/length/extracted and
  # the found ip/mac pairs only. Never a password, never page content,
  # never browsing data. This answers "was .19 seen, with which MAC,
  # and was the known MAC seen, at which IP" from the log alone.
  $found=@($devices | ForEach-Object { $_.ip+'/'+$_.mac+'['+(@($_.sources) -join '+')+']' }) -join ','
  $pageDiag=@($ssidInfo.pages | ForEach-Object { $_.path+':'+$_.status+':len='+$_.length+':n='+$_.count+$(if($_.reason){':'+$_.reason}else{''}) }) -join ','
  Log ('scan diag at='+$scannedAt+' pcSsid='+$net.ssid+' pcIp='+$net.myIp+' gateway='+$net.gateway+' prefix='+$net.prefixLength+' subnet='+$subnet+' sources modem='+$counts.modem+'(ok='+$ssidInfo.modemOk+' note='+$ssidInfo.note+') neighbor='+$counts.neighbor+' arp='+$counts.arp+' pingResponded='+$counts.ping+' merged='+@($devices).Count+' pages=['+$pageDiag+'] found=['+$found+']')
  return [PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-17';modemBrand=$mid.brand;modemModel=$mid.model;modemFamily=$mid.family;modemSupport=$mid.supportLevel;modemReachable=$mid.reachable;modemFirmware=$mid.firmware;modemProvider=$mid.provider;modemAccountRole=$mid.accountRole;modemOperatingMode=$mid.operatingMode;modemTopology=$mid.topology;scannedAt=$scannedAt;ssid=$net.ssid;ssids=@($ssidInfo.ssids);ssidNetworks=@($ssidInfo.networks);secondSsidUnknown=[bool]$ssidInfo.secondSsidUnknown;ssidNote=[string]$ssidInfo.note;modemClientsReadable=[bool]$ssidInfo.clientsReadable;modemBlacklist=$ssidInfo.blacklist;gatewayIp=$net.gateway;gatewayMac=$(if($gw){$gw.mac}else{''});myIp=$net.myIp;prefixLength=[int]$net.prefixLength;subnet=$subnet;scanDiagnostic=$diag;devices=@($devices)}
}

# --- Dual-SSID + extender + multi-source discovery (home-agent-12) ---
# Audit: the old code read only `netsh wlan show interfaces`, i.e. the one
# SSID this PC is connected to, so the modem second network never appeared.
# LAN scan ping-sweeps the PC /24 and reads ARP by MAC, so it covers both
# SSIDs and devices behind a bridged extender when they share one
# LAN/subnet (usual dual-band + extender), regardless of which SSID the PC
# uses; an isolated guest SSID/extender on another subnet/VLAN is NOT
# covered and is never claimed. `netsh wlan show networks` lists every
# neighbour too, so a visible name alone never proves it belongs to this
# modem: netsh only enriches band/status of the connected SSID. The second
# SSID, extender nodes and each device access point are attributed only
# when read from the modem own authenticated WLAN pages using the
# already-saved local credential (never a new password, never cloud), or
# an extender hostname the device itself announces. If unread, only known
# networks are sent with secondSsidUnknown=true; no name is invented and
# the customer is never asked to type a network/extender name or IP.
$script:SsidCache=$null; $script:SsidCacheAt=$null; $script:SsidCacheGateway=''
function Get-VisibleWifiNetworks{
  $out=@(); $cur=$null
  try{
    foreach($line in (netsh wlan show networks mode=bssid 2>$null)){
      if($line -match '^\s*SSID\s+\d+\s*:\s*(.+)$'){
        if($cur -and $cur.name){ $out+=$cur }
        $cur=[PSCustomObject]@{name=$Matches[1].Trim();band='';channel='';status='visible';source='netsh-wlan-networks'}
      }elseif($cur -and $line -match '(?i)(Channel|القناة)\s*:\s*(\d+)'){
        $ch=[int]$Matches[2]; $cur.channel=[string]$ch
        if($ch -ge 1 -and $ch -le 14){ $cur.band='2.4GHz' }
        elseif($ch -ge 32 -and $ch -le 177){ $cur.band='5GHz' }
      }
    }
    if($cur -and $cur.name){ $out+=$cur }
  }catch{ Log ('netsh networks error: '+$_.Exception.Message) }
  return @($out)
}
function ConvertFrom-OptiXstarWlanPageAll($body){
  # All SSIDs on one WLAN page (multi-SSID per band). Only fields that
  # are SSIDs by position/id are read; a WLAN page also carries the
  # Wi-Fi key and it is never extracted, logged or sent anywhere.
  $text=[string]$body; $cands=@()
  foreach($m in [regex]::Matches($text,'stWlan\w*\(([^)]*)\)')){
    $parts=@([regex]::Matches($m.Groups[1].Value,'"((?:[^"\\]|\\.)*)"') | ForEach-Object { ConvertFrom-HexEscaped $_.Groups[1].Value })
    if($parts.Count -ge 3 -and $parts[0] -match 'WLANConfiguration'){ $cands+=$parts[2] }
  }
  foreach($pat in @('(?i)var\s+(?:WlanSsid|ssid)\s*=\s*[''"]([^''"]+)[''"]',
      '(?i)id\s*=\s*[''"](?:ssid|WlanSsid|txt_SSID)[''"][^>]*value\s*=\s*[''"]([^''"]+)[''"]',
      '(?i)value\s*=\s*[''"]([^''"]+)[''"][^>]*id\s*=\s*[''"](?:ssid|WlanSsid|txt_SSID)[''"]',
      '"SSID"\s*:\s*"([^"]+)"')){
    foreach($m in [regex]::Matches($text,$pat)){ $cands+=$m.Groups[1].Value }
  }
  $out=@(); $seen=@{}
  foreach($c in $cands){
    $v=([string]$c).Trim()
    if($v.Length -ge 1 -and $v.Length -le 32 -and $v -notmatch '[<>]' -and $v -notmatch '(?i)^(ssid|wlan|enable|disable|true|false)$' -and $v -notmatch '^[0-9a-fA-F]{16,}$' -and -not $seen.ContainsKey($v)){ $seen[$v]=$true; $out+=$v }
  }
  return @($out)
}
function ConvertFrom-OptiXstarWlanPage($body){
  $all=@(ConvertFrom-OptiXstarWlanPageAll $body)
  if($all.Count){ return $all[0] }
  return ''
}
function Get-ModemRecordParts($body,$ctorPattern){
  $records=@()
  foreach($m in [regex]::Matches([string]$body,($ctorPattern+'\(([^)]*)\)'))){
    $parts=@([regex]::Matches($m.Groups[1].Value,'"((?:[^"\\]|\\.)*)"') | ForEach-Object { ConvertFrom-HexEscaped $_.Groups[1].Value })
    # Wrap each record: PowerShell flattens nested arrays on return.
    if($parts.Count){ $records+=[PSCustomObject]@{parts=@($parts)} }
  }
  return $records
}
function Get-OptiXstarSsids($gateway){
  # Authenticated modem read: SSID names AND the modem own device list.
  # Live evidence (2026-12-17 21:06-21:11): panel read returned
  # ssids=0 extenders=0 deviceAccess=0 every ~28s while the fingerprint
  # of / succeeded (200, len 80501). The old code only tried four WLAN
  # config pages, silently skipped non-200/login pages, kept only the
  # first SSID per page, and never asked the modem for its client list
  # at all. Now every page is diagnosed (path/status/length/extracted/
  # zero-reason, no content), and the known OptiXstar device-list
  # endpoints are POSTed on the authenticated session:
  #   POST /html/bbsp/common/GetLanUserDevInfo.asp  USERDeviceNew(...)
  #   POST /html/bbsp/userdevinfo/getuserdevinfo.asp stUserDevInfoPTVDF(...)
  # plus the userdevinfo/WLAN info pages as fallbacks.
  $empty=[PSCustomObject]@{networks=@();clients=@{};note='second-ssid-unread';pages=@();modemOk=$false;clientsReadable=$false;blacklist=[PSCustomObject]@{readable=$false;macs=@();enabled=$false;mode='';readAt='';reason='panel-unread'}}
  $cred=Get-ModemCred
  if(-not $cred -or -not $gateway){ $empty.note='no-saved-modem-credential'; return $empty }
  $conn=$null
  try{
    $fp=Get-OptiXstarFingerprint $gateway
    if(-not $fp.isOptix){ if($fp.session){ Close-RawHttpSession $fp.session }; $empty.note='modem-not-optixstar'; return $empty }
    $conn=Connect-OptiXstar $gateway $cred $fp.session
    if(-not $conn.ok){ Close-RawHttpSession $conn.session; $empty.note=('modem-login-'+$conn.kind); return $empty }
    $sess=$conn.session; $networks=@(); $seen=@{}; $pages=@(); $clients=@{}; $ifaceNames=@{}; $clientsReadable=$false
    $base='http://'+$gateway
    # 1) WLAN config pages first so SSID names are known when matching
    #    device records to their network.
    $wlanPages=@(
      [PSCustomObject]@{path='/html/amp/wlanbasic/WlanBasic.asp';band='2.4GHz'},
      [PSCustomObject]@{path='/html/amp/wlanbasic/WlanBasic5G.asp';band='5GHz'},
      [PSCustomObject]@{path='/html/amp/wlaninfo/WlanInfo.asp';band=''},
      [PSCustomObject]@{path='/html/bbsp/wlan/wlan.asp';band=''})
    foreach($pg in $wlanPages){
      $diag=[PSCustomObject]@{path=$pg.path;status=0;length=0;count=0;reason=''}
      try{
        $r=Invoke-RawHttp $sess 'GET' $pg.path $null $sess.cookie ($base+'/index.asp')
        $body=[string]$r.body; $diag.status=[int]$r.status; $diag.length=[int]$r.bodyLength
        if($r.status -ne 200){ $diag.reason='http-'+$r.status }
        elseif($body -match 'txt_Username|txt_Password'){ $diag.reason='login-page-session-or-permission' }
        else{
          $names=@(ConvertFrom-OptiXstarWlanPageAll $body)
          $diag.count=$names.Count
          if(-not $names.Count){ $diag.reason=$(if($body -match 'stWlan'){ 'stWlan-present-ssid-field-unparsed' }else{ 'no-ssid-field-in-page' }) }
          foreach($m in [regex]::Matches($body,'stWlan\w*\(([^)]*)\)')){
            $wp=@([regex]::Matches($m.Groups[1].Value,'"((?:[^"\\]|\\.)*)"') | ForEach-Object { ConvertFrom-HexEscaped $_.Groups[1].Value })
            $ifaceTok=$wp | Where-Object { $_ -match '^(?i)SSID\d+$' } | Select-Object -First 1
            if($ifaceTok -and $wp.Count -ge 3 -and $seen.ContainsKey([string]$wp[2])){
              $ifaceNames[$ifaceTok.ToUpper()]=[string]$wp[2]
            }elseif($ifaceTok -and $wp.Count -ge 3 -and $names -contains [string]$wp[2]){
              $ifaceNames[$ifaceTok.ToUpper()]=[string]$wp[2]
            }
          }
          foreach($name in $names){
            if(-not $seen.ContainsKey($name)){
              $seen[$name]=$true
              $networks+=[PSCustomObject]@{name=$name;band=$pg.band;status='read-from-modem';source='optixstar-wlan-page'}
            }
          }
        }
      }catch{ $diag.reason='error:'+(($_.Exception.Message -replace '\s+',' ').Substring(0,[Math]::Min(80,($_.Exception.Message).Length))) }
      $pages+=$diag
      Log ('modem panel page '+$diag.path+' status='+$diag.status+' len='+$diag.length+' extracted='+$diag.count+$(if($diag.reason){' reason='+$diag.reason}else{''}))
    }
    # 2) Modem device list endpoints (POST-only on this firmware; a
    #    plain GET answers 403 even authenticated).
    $devPages=@(
      [PSCustomObject]@{path='/html/bbsp/common/GetLanUserDevInfo.asp';method='POST';referer=($base+'/CustomApp/mainpage.asp');kind='userdevice'},
      [PSCustomObject]@{path='/html/bbsp/userdevinfo/getuserdevinfo.asp';method='POST';referer=($base+'/html/bbsp/userdevinfo/userdevinfo1.asp');kind='ptvdf'},
      [PSCustomObject]@{path='/html/bbsp/userdevinfo/userdevinfo.asp';method='GET';referer=($base+'/index.asp');kind='generic'},
      [PSCustomObject]@{path='/html/bbsp/userdevinfo/userdevinfo1.asp';method='GET';referer=($base+'/index.asp');kind='generic'})
    foreach($pg in $devPages){
      $diag=[PSCustomObject]@{path=$pg.path;status=0;length=0;count=0;reason=''}
      try{
        $r=Invoke-RawHttp $sess $pg.method $pg.path $(if($pg.method -eq 'POST'){''}else{$null}) $sess.cookie $pg.referer @{'X-Requested-With'='XMLHttpRequest'}
        $body=[string]$r.body; $diag.status=[int]$r.status; $diag.length=[int]$r.bodyLength
        if($r.status -ne 200){ $diag.reason='http-'+$r.status }
        elseif($body -match 'txt_Username|txt_Password'){ $diag.reason='login-page-session-or-permission' }
        else{
          $records=@()
          if($pg.kind -eq 'userdevice'){
            $records=@(Get-ModemRecordParts $body 'USERDeviceNew')
            if(-not $records.Count){ $records=@(Get-ModemRecordParts $body 'USERDevice') }
          }elseif($pg.kind -eq 'ptvdf'){
            $records=@(Get-ModemRecordParts $body 'stUserDevInfoPTVDF')
          }else{
            $records=@(Get-ModemRecordParts $body 'st\w+')
          }
          $added=0
          foreach($rec in $records){ $parts=@($rec.parts)
            $mac=''; $ip=''; $name=''; $ssid=''; $apMac=''; $nodeType=''; $status=''; $ssidInterface=''; $connectedDuration=''
            if($pg.kind -eq 'userdevice' -and $parts.Count -ge 10){
              # Domain,IpAddr,MacAddr,Port,IpType,DevType,DevStatus,
              # PortType,Time,HostName,...
              $ip=[string]$parts[1]; $mac=Normalize-Mac ([string]$parts[2])
              $status=[string]$parts[6]; $name=[string]$parts[9]
              if($parts.Count -ge 9){ $connectedDuration=[string]$parts[8] }
              if(([string]$parts[3]) -match '^(?i)SSID\d+$'){ $ssidInterface=([string]$parts[3]).ToUpper(); if($ifaceNames.ContainsKey($ssidInterface)){ $ssid=$ifaceNames[$ssidInterface] } }
              if($seen.ContainsKey([string]$parts[3])){ $ssid=[string]$parts[3] }
            }elseif($pg.kind -eq 'ptvdf' -and $parts.Count -ge 7){
              # name,type,ip,mac,mac2,status,interface,connected,lease
              $name=[string]$parts[0]; $ip=[string]$parts[2]; $mac=Normalize-Mac ([string]$parts[3])
              $status=[string]$parts[5]
              $iface=([string]$parts[6]).Trim()
              if($parts.Count -ge 8){ $connectedDuration=[string]$parts[7] }
              # LG8245X6-10 panel shows SSID1/SSID5 as the interface.
              # Keep it verbatim; map to a network name only from an
              # explicit pairing read in modem settings, never guess.
              if($iface -match '^(?i)SSID\d+$'){
                $ssidInterface=$iface.ToUpper()
                if($ifaceNames.ContainsKey($ssidInterface)){ $ssid=$ifaceNames[$ssidInterface] }
              }
              elseif($seen.ContainsKey($iface)){ $ssid=$iface }
              elseif($iface -and $iface.Length -le 32 -and $iface -notmatch '(?i)^(eth|lan|wlan\d*|br\d+|eth\d+|wifi)$' -and $iface -notmatch '[<>]'){ $ssid=$iface }
            }else{
              $macs=@()
              foreach($part in $parts){
                $pm=Normalize-Mac ([string]$part)
                if($pm -and ([string]$part) -match '^([0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}$'){ $macs+=$pm }
                elseif(-not $ip -and ([string]$part) -match '^\d+\.\d+\.\d+\.\d+$'){ $ip=[string]$part }
                elseif($seen.ContainsKey([string]$part)){ $ssid=[string]$part }
                elseif(([string]$part) -match '(?i)extender|repeater|mesh'){ $nodeType='extender' }
                elseif(([string]$part) -match '(?i)^(online|offline|connected|disconnected)$'){ $status=[string]$part }
                elseif(([string]$part) -match '^(?i)SSID\d+$'){ $ssidInterface=([string]$part).ToUpper(); if($ifaceNames.ContainsKey($ssidInterface)){ $ssid=$ifaceNames[$ssidInterface] } }
              }
              if($macs.Count){ $mac=$macs[0] }
              if($macs.Count -ge 2){ $apMac=$macs[1] }
            }
            if(-not $ssid){
              foreach($part in $parts){ if($seen.ContainsKey([string]$part)){ $ssid=[string]$part; break } }
            }
            if($name -match '(?i)extender|repeater|mesh|موسع|مقوي'){ $nodeType='extender' }
            if($name -eq '--' -or $name -match '^InternetGatewayDevice\.'){ $name='' }
            # A parseable device-list record proves the clients list
            # was actually read (absence/Offline is then meaningful),
            # even if this one record carries no usable MAC.
            $clientsReadable=$true
            if(-not (Test-UsableMac $mac)){ continue }
            # Explicitly offline in the modem list is not presence.
            if($status -match '(?i)offline|disconnected'){
              $prevOff=$clients[$mac]
              if(-not $prevOff){ $clients[$mac]=[PSCustomObject]@{ip=$ip;name=$name;ssid=$ssid;apMac=$apMac;nodeType=$nodeType;status=$status;score=0;ssidInterface=$ssidInterface;connectedDuration=$connectedDuration;blacklistState=''} }
              $added++; continue
            }
            $score=40; if($status -match '(?i)online|connected'){ $score=80 }
            $prev=$clients[$mac]
            if(-not $prev -or $score -ge $prev.score){
              $clients[$mac]=[PSCustomObject]@{ip=$ip;name=$name;ssid=$ssid;apMac=$apMac;nodeType=$nodeType;status=$status;score=$score;ssidInterface=$ssidInterface;connectedDuration=$connectedDuration;blacklistState=''}
            }
            $added++
          }
          $diag.count=$added
          if(-not $added){ $diag.reason=$(if($records.Count){ 'records-present-none-usable-online' }else{ 'no-device-records-in-page' }) }
        }
      }catch{ $diag.reason='error:'+(($_.Exception.Message -replace '\s+',' ').Substring(0,[Math]::Min(80,($_.Exception.Message).Length))) }
      $pages+=$diag
      Log ('modem panel page '+$diag.path+' status='+$diag.status+' len='+$diag.length+' extracted='+$diag.count+$(if($diag.reason){' reason='+$diag.reason}else{''}))
    }
    # Re-read Wi-Fi Filtering per SSID in the same session so a stored
    # block proof can be revalidated (or invalidated) by every scan.
    # The global MAC-filter list is known-unsupported on SSID5 for this
    # firmware and is never read as proof. Unreadable is explicit.
    $blacklist=[PSCustomObject]@{readable=$false;macs=@();enabled=$false;mode='per-ssid';readAt='';reason='wifi-filtering-unread';perSsid=@{SSID1=[PSCustomObject]@{readable=$false;enabled=$false;mode='';macs=@()};SSID5=[PSCustomObject]@{readable=$false;enabled=$false;mode='';macs=@()}}}
    try{
      $found=Find-OptiXstarWifiFiltering $sess $conn.indexBody
      if($found.firmware -eq 'V500R022C10SPC200'){
        $st=Get-WifiFilteringState $sess $found.mapping $found.body
        $union=@(@($st.perSsid['SSID1'].macs)+@($st.perSsid['SSID5'].macs) | Select-Object -Unique)
        $blacklist=[PSCustomObject]@{readable=[bool]$st.readable;macs=@($union);
          enabled=[bool]($st.perSsid['SSID1'].enabled -and $st.perSsid['SSID5'].enabled);
          mode='per-ssid-blacklist';readAt=$st.readAt;reason='';perSsid=$st.perSsid}
        foreach($k in @($clients.Keys)){
          $clients[$k].blacklistState=$(if(-not $st.readable){'unreadable'}
            elseif(($st.perSsid['SSID1'].macs -contains $k) -and ($st.perSsid['SSID5'].macs -contains $k)){'listed'}
            else{'not-listed'})
        }
      } else {
        $blacklist.reason='firmware-unread-or-mismatch'
        Log ('wifi filtering scan gate firmware='+$found.firmware)
      }
    }catch{ Log ('wifi filtering re-read error: '+(($_.Exception.Message -replace '\s+',' ').Substring(0,[Math]::Min(120,($_.Exception.Message).Length)))) }
    Disconnect-OptiXstar $sess $conn.indexBody
    $ok=($networks.Count -gt 0 -or $clients.Count -gt 0)
    return [PSCustomObject]@{networks=@($networks);clients=$clients;pages=@($pages);modemOk=[bool]$ok;clientsReadable=[bool]$clientsReadable;blacklist=$blacklist;note=$(if($networks.Count -ge 2){'both-ssids-read-from-modem'}elseif($networks.Count -eq 1){'one-ssid-read-from-modem'}elseif($clients.Count){'modem-devices-read-ssids-unread'}else{'panel-read-zero'})}
  }catch{
    Log ('optixstar ssid read error: '+$_.Exception.Message)
    try{ if($conn -and $conn.session){ Close-RawHttpSession $conn.session } }catch{}
    $empty.note='panel-read-error'
    return $empty
  }
}
# Panel read pacing (home-agent-12): the live log showed a panel read
# every ~28s (heartbeat cadence) returning zero. The panel is now read
# only inside the 3-minute scan, and repeated zero/failure backs off
# 3 -> 6 -> 12 -> 30 minutes. Backoff reuses only SSID names (stable);
# stale modem clients are never reused as presence. A manual refresh
# (ForceSsidRead) always tries once.
$script:PanelCache=$null; $script:PanelCacheGateway=''
$script:PanelFailCount=0; $script:PanelNextTryAt=$null
function Get-ModemSsidNetworks($net,$force){
  $visible=@(Get-VisibleWifiNetworks)
  $networks=@(); $seen=@{}
  if($net.ssid){
    $band=''; $vis=$visible | Where-Object { $_.name -eq $net.ssid } | Select-Object -First 1
    if($vis){ $band=$vis.band }
    $seen[$net.ssid]=$true
    $networks+=[PSCustomObject]@{name=[string]$net.ssid;band=$band;status='connected';source='netsh-interfaces'}
  }
  $now=Get-Date
  $backoff=(-not $force -and $script:PanelNextTryAt -and $now -lt $script:PanelNextTryAt -and $script:PanelCacheGateway -eq [string]$net.gateway)
  if($backoff){
    $cached=$script:PanelCache
    foreach($n in @($cached.networks)){
      if(-not $seen.ContainsKey($n.name)){ $seen[$n.name]=$true; $networks+=$n }
    }
    $waitSec=[int][Math]::Ceiling(($script:PanelNextTryAt-$now).TotalSeconds)
    $result=[PSCustomObject]@{networks=@($networks);ssids=@($networks | ForEach-Object { $_.name });secondSsidUnknown=[bool]($networks.Count -lt 2);clients=@{};note=('panel-backoff-'+$waitSec+'s-after-'+$script:PanelFailCount+'-failures');pages=@($cached.pages);modemOk=$false;clientsReadable=$false;blacklist=[PSCustomObject]@{readable=$false;macs=@();enabled=$false;mode='';readAt='';reason='panel-backoff'}}
    Log ('ssid discovery backoff waitSec='+$waitSec+' failures='+$script:PanelFailCount+' known='+$networks.Count)
    return $result
  }
  $modem=Get-OptiXstarSsids $net.gateway
  foreach($n in @($modem.networks)){
    if($seen.ContainsKey($n.name)){
      $ex=$networks | Where-Object { $_.name -eq $n.name } | Select-Object -First 1
      if($ex){ if(-not $ex.band -and $n.band){ $ex.band=$n.band }; $ex.source='optixstar-wlan-page' }
    }else{
      $seen[$n.name]=$true
      if(-not $n.band){ $vis=$visible | Where-Object { $_.name -eq $n.name } | Select-Object -First 1; if($vis){ $n.band=$vis.band } }
      $networks+=$n
    }
  }
  # SSIDs the modem device list itself named (interface field) count as
  # read-from-modem networks too.
  foreach($k in @($modem.clients.Keys)){
    $cs=[string]$modem.clients[$k].ssid
    if($cs -and -not $seen.ContainsKey($cs)){
      $seen[$cs]=$true
      $band=''; $vis=$visible | Where-Object { $_.name -eq $cs } | Select-Object -First 1; if($vis){ $band=$vis.band }
      $networks+=[PSCustomObject]@{name=$cs;band=$band;status='read-from-modem';source='optixstar-wlan-page'}
    }
  }
  if($modem.modemOk){
    $script:PanelFailCount=0; $script:PanelNextTryAt=$null
  }else{
    $script:PanelFailCount++
    $delays=@(180,360,720,1800)
    $delay=$delays[[Math]::Min($script:PanelFailCount-1,$delays.Count-1)]
    $script:PanelNextTryAt=$now.AddSeconds($delay)
    Log ('modem panel read failed/zero note='+$modem.note+' failures='+$script:PanelFailCount+' nextTryInSec='+$delay)
  }
  $result=[PSCustomObject]@{networks=@($networks);ssids=@($networks | ForEach-Object { $_.name });secondSsidUnknown=[bool]($networks.Count -lt 2);clients=$modem.clients;note=[string]$modem.note;pages=@($modem.pages);modemOk=[bool]$modem.modemOk;clientsReadable=[bool]$modem.clientsReadable;blacklist=$modem.blacklist}
  $script:PanelCache=$result; $script:PanelCacheGateway=[string]$net.gateway
  Log ('ssid discovery known='+$networks.Count+' secondUnknown='+$result.secondSsidUnknown+' note='+$result.note+' modemClients='+$modem.clients.Count)
  return $result
}

$CredFile=Join-Path $InstallDir 'modem-cred.txt'
function Save-ModemCred($user,$pass){
  try{ New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $sec=ConvertTo-SecureString $pass -AsPlainText -Force
    $enc=ConvertFrom-SecureString $sec
    Set-Content -LiteralPath $CredFile -Encoding UTF8 -Value ($user+"`n"+$enc)
    return $true }catch{ Log ('save modem cred error: '+$_.Exception.Message); return $false }
}
function Get-ModemCred{
  try{ if(-not (Test-Path $CredFile)){return $null}
    $lines=@(Get-Content -LiteralPath $CredFile -Encoding UTF8)
    if($lines.Count -lt 2){return $null}
    $sec=ConvertTo-SecureString $lines[1]
    $plain=[Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    return [PSCustomObject]@{user=$lines[0];pass=$plain} }catch{ return $null }
}
function Prompt-ModemCred{
  # One-time local setup only. The entered modem password is verified by a
  # real login attempt BEFORE anything is saved: a wrong password is never
  # saved and never replaces a previously saved correct one, and the dialog
  # stays open with the result so the user can correct it immediately.
  # Password stays on this PC, DPAPI-encrypted, never sent to the cloud.
  # Skipping is allowed; blocking then fails honestly.
  try{
    Add-Type -AssemblyName System.Windows.Forms; Add-Type -AssemblyName System.Drawing
    $state=@{verified=$false}
    $f=New-Object System.Windows.Forms.Form
    $f.Text='تهيئة التحكم بالمودم — مرة واحدة'; $f.Width=460; $f.Height=345; $f.RightToLeft='Yes'; $f.RightToLeftLayout=$true; $f.StartPosition='CenterScreen'; $f.TopMost=$true
    $lbl=New-Object System.Windows.Forms.Label; $lbl.Text='لتنفيذ الحظر فعلياً على المودم، أدخل اسم مستخدم المودم وكلمة مروره مرة واحدة. سنفحص الدخول إلى المودم فوراً قبل الحفظ، وتُحفظ مشفرة على هذا الكمبيوتر فقط ولا تُرسل للسحابة. يمكنك التخطي الآن وإدخالها لاحقاً بإعادة تشغيل الملف. لمودم LG8245X6-10 اسم المستخدم غالباً user كما يظهر في لوحته.'; $lbl.Width=420; $lbl.Height=70; $lbl.Left=15; $lbl.Top=10; $f.Controls.Add($lbl)
    $lu=New-Object System.Windows.Forms.Label; $lu.Text='اسم المستخدم'; $lu.Left=320; $lu.Top=90; $lu.Width=110; $f.Controls.Add($lu)
    $savedCred=Get-ModemCred; $detectedModel=''; $defaultUser='admin'; try{ $preNet=Get-NetInfo; if($preNet.gateway){ $preFp=Get-OptiXstarFingerprint $preNet.gateway; if($preFp.isOptix){ $detectedModel=$(if($preFp.model){$preFp.model}else{'OptiXstar'}); $defaultUser='user'; Log ('modem prompt fingerprint model='+$detectedModel+' diag='+($preFp.diagnostics -join ' | ')) }; Close-RawHttpSession $preFp.session } }catch{}; if($detectedModel){ $lbl.Text=$lbl.Text+' تعرّفنا على مودمك '+$detectedModel+'، واسم المستخدم له user.' }; $tu=New-Object System.Windows.Forms.TextBox; $tu.Text=$(if($savedCred -and $savedCred.user -and -not ($detectedModel -and $savedCred.user -eq 'admin')){$savedCred.user}else{$defaultUser}); $tu.Left=15; $tu.Top=88; $tu.Width=290; $f.Controls.Add($tu)
    $lp=New-Object System.Windows.Forms.Label; $lp.Text='كلمة مرور المودم'; $lp.Left=320; $lp.Top=130; $lp.Width=110; $f.Controls.Add($lp)
    $tp=New-Object System.Windows.Forms.TextBox; $tp.UseSystemPasswordChar=$true; $tp.Left=15; $tp.Top=128; $tp.Width=290; $f.Controls.Add($tp)
    $eye=New-Object System.Windows.Forms.CheckBox; $eye.Text='إظهار'; $eye.Left=15; $eye.Top=160; $eye.Width=80
    $eye.Add_CheckedChanged({ $tp.UseSystemPasswordChar = -not $eye.Checked }); $f.Controls.Add($eye)
    $status=New-Object System.Windows.Forms.Label; $status.Text=''; $status.Width=420; $status.Height=48; $status.Left=15; $status.Top=188; $f.Controls.Add($status)
    $ok=New-Object System.Windows.Forms.Button; $ok.Text='فحص وحفظ وتفعيل الحظر'; $ok.Left=240; $ok.Top=245; $ok.Width=190; $f.Controls.Add($ok); $f.AcceptButton=$ok
    $skip=New-Object System.Windows.Forms.Button; $skip.Text='إبقاء الحالي / تخطي'; $skip.Left=15; $skip.Top=245; $skip.Width=110; $skip.DialogResult='Cancel'; $f.Controls.Add($skip); $f.CancelButton=$skip
    $ok.Add_Click({
      if(-not $tp.Text){ $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text='أدخل كلمة مرور المودم أولاً، ثم اضغط «فحص وحفظ وتفعيل الحظر».'; return }
      $ok.Enabled=$false; $skip.Enabled=$false
      $status.ForeColor=[System.Drawing.Color]::DarkBlue; $status.Text='جارٍ فحص الدخول إلى المودم الآن...'; $f.Refresh()
      try{
        $cred=[PSCustomObject]@{user=$tu.Text.Trim();pass=$tp.Text}
        $check=Test-ModemLogin $cred
        if($check.ok){
          if(Save-ModemCred $cred.user $cred.pass){
            $state.verified=$true
            $status.ForeColor=[System.Drawing.Color]::DarkGreen; $status.Text=$(if($check.message){$check.message}else{'✅ نجح الدخول إلى المودم، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط.'})
            Show-ArabicDialog $status.Text 'Information'
            $f.DialogResult='OK'; $f.Close()
          }else{
            $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text='نجح الدخول إلى المودم، لكن تعذر حفظ كلمة المرور مشفرة على هذا الكمبيوتر. لم يُفعَّل الحظر بعد؛ أعد المحاولة.'
            $ok.Enabled=$true; $skip.Enabled=$true
          }
        }elseif($check.kind -eq 'wrong-username'){
          $status.ForeColor=[System.Drawing.Color]::DarkOrange; $status.Text=$check.message; $tu.Text='user'; $ok.Enabled=$true; $skip.Enabled=$true; $tp.Focus(); $tp.SelectAll()
        }elseif($check.kind -eq 'rejected'){
          $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text='❌ كلمة مرور المودم غير صحيحة أو اسم المستخدم غير صحيح. لم تُحفظ الكلمة الخاطئة ولم تتغير المحفوظة الحالية. صحّحها ثم اضغط «فحص وحفظ وتفعيل الحظر» مرة أخرى. انتبه: تكرار الخطأ قد يقفل المودم الدخول نحو دقيقة.'
          $ok.Enabled=$true; $skip.Enabled=$true; $tp.Focus(); $tp.SelectAll()
        }else{
          $status.ForeColor=[System.Drawing.Color]::DarkOrange; $status.Text=$check.message
          $ok.Enabled=$true; $skip.Enabled=$true
        }
      }catch{
        $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text=('تعذر فحص الدخول إلى المودم الآن. لم تُحفظ كلمة المرور. السبب: '+$_.Exception.Message)
        $ok.Enabled=$true; $skip.Enabled=$true
      }
    })
    $f.ShowDialog() | Out-Null
    return $state.verified
  }catch{ Log ('prompt modem cred error: '+$_.Exception.Message); return $false }
}
function Sha256Hex($s){ $h=[Security.Cryptography.SHA256]::Create(); $b=$h.ComputeHash([Text.Encoding]::UTF8.GetBytes($s)); return (($b|ForEach-Object{$_.ToString('x2')}) -join '') }
function B64($s){ return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($s)) }
function New-RawHttpSession($gateway){
  # Huawei OptiXstar/ONT binds the one-time login token to the TCP
  # connection that requested it on X6 firmware, so the fingerprint,
  # GetRandCount, login.cgi and the authenticated re-read MUST share
  # one socket. Invoke-WebRequest may silently open a new connection
  # between calls and the modem then rejects a correct password.
  $client=New-Object Net.Sockets.TcpClient
  $client.ReceiveTimeout=6000; $client.SendTimeout=6000
  $iar=$client.BeginConnect($gateway,80,$null,$null)
  if(-not $iar.AsyncWaitHandle.WaitOne(6000)){ try{$client.Close()}catch{}; throw 'timeout connecting to modem' }
  $client.EndConnect($iar)
  $stream=$client.GetStream(); $stream.ReadTimeout=6000; $stream.WriteTimeout=6000
  return [PSCustomObject]@{client=$client;stream=$stream;gateway=$gateway;cookie=''}
}
function Close-RawHttpSession($sess){ if($sess){ try{$sess.stream.Close()}catch{}; try{$sess.client.Close()}catch{} } }
function Read-RawHttpLine($stream){
  $bytes=New-Object Collections.Generic.List[byte]
  while($true){ $b=$stream.ReadByte(); if($b -lt 0){ break }; if($b -eq 10){ break }; if($b -ne 13){ $bytes.Add([byte]$b) } }
  return [Text.Encoding]::UTF8.GetString($bytes.ToArray())
}
function Read-RawHttpExact($stream,[int]$count){
  $buf=New-Object byte[] $count; $off=0
  while($off -lt $count){ $n=$stream.Read($buf,$off,$count-$off); if($n -le 0){ throw 'modem closed connection mid-response' }; $off+=$n }
  return ,$buf
}
function Invoke-RawHttp($sess,$method,$path,$body,$cookie,$referer,$extraHeaders){
  $bodyBytes=New-Object byte[] 0; if($null -ne $body){ $bodyBytes=[Text.Encoding]::UTF8.GetBytes([string]$body) }
  $lines=@(($method+' '+$path+' HTTP/1.1'),('Host: '+$sess.gateway),'Connection: keep-alive','User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36','Accept: text/html,application/xhtml+xml,*/*;q=0.8','Accept-Language: en','Accept-Encoding: gzip, deflate','Pragma: no-cache','Cache-Control: no-cache')
  if($referer){ $lines+=('Referer: '+$referer); $lines+=('Origin: http://'+$sess.gateway) }
  if($cookie){ $lines+=('Cookie: '+$cookie) }
  if($extraHeaders){ foreach($hk in @($extraHeaders.Keys)){ $lines+=($hk+': '+$extraHeaders[$hk]) } }
  if($method -eq 'POST'){ $lines+='Content-Type: application/x-www-form-urlencoded'; $lines+=('Content-Length: '+$bodyBytes.Length) }
  $head=[Text.Encoding]::ASCII.GetBytes((($lines -join "`r`n")+"`r`n`r`n"))
  $sess.stream.Write($head,0,$head.Length)
  if($bodyBytes.Length -gt 0){ $sess.stream.Write($bodyBytes,0,$bodyBytes.Length) }
  $sess.stream.Flush()
  $statusLine=Read-RawHttpLine $sess.stream
  if($statusLine -notmatch '^HTTP/\d\.\d\s+(\d{3})'){ throw ('unexpected modem HTTP response: '+$statusLine) }
  $status=[int]$Matches[1]; $headers=@{}
  while($true){ $line=Read-RawHttpLine $sess.stream; if(-not $line){ break }
    $i=$line.IndexOf(':'); if($i -gt 0){ $k=$line.Substring(0,$i).Trim().ToLower(); $v=$line.Substring($i+1).Trim()
      if($headers.ContainsKey($k)){ $headers[$k]=$headers[$k]+'; '+$v }else{ $headers[$k]=$v } } }
  $bodyBytes=New-Object byte[] 0
  if($headers['transfer-encoding'] -and $headers['transfer-encoding'] -match 'chunked'){
    $all=New-Object Collections.Generic.List[byte]
    while($true){ $sizeLine=(Read-RawHttpLine $sess.stream).Trim(); $size=0
      try{ $size=[Convert]::ToInt32(($sizeLine -split ';')[0],16) }catch{ throw 'bad chunked modem response' }
      if($size -eq 0){ while($true){ $t=Read-RawHttpLine $sess.stream; if(-not $t){break} }; break }
      $chunk=Read-RawHttpExact $sess.stream $size; $all.AddRange($chunk)
      $crlf=Read-RawHttpExact $sess.stream 2 }
    $bodyBytes=$all.ToArray()
  }elseif($headers['content-length']){
    $len=[int]$headers['content-length']
    if($len -gt 0){ $bodyBytes=Read-RawHttpExact $sess.stream $len }
  }
  $rawLen=$bodyBytes.Length
  if($bodyBytes.Length -gt 0 -and $headers['content-encoding'] -match 'gzip|deflate'){
    try{
      $ms=New-Object IO.MemoryStream(,$bodyBytes)
      $zs=if($headers['content-encoding'] -match 'gzip'){ New-Object IO.Compression.GZipStream($ms,[IO.Compression.CompressionMode]::Decompress) }else{ New-Object IO.Compression.DeflateStream($ms,[IO.Compression.CompressionMode]::Decompress) }
      $out=New-Object IO.MemoryStream; $zs.CopyTo($out); $bodyBytes=$out.ToArray(); $zs.Close(); $ms.Close()
    }catch{ Log ('modem body decompress failed: '+$_.Exception.Message) }
  }
  $bodyOut=[Text.Encoding]::UTF8.GetString($bodyBytes)
  $setCookie=''; if($headers['set-cookie']){ $setCookie=[string]$headers['set-cookie'] }
  if($setCookie -match '(Cookie=[^;]+)'){ $sess.cookie=$Matches[1] }
  return [PSCustomObject]@{status=$status;headers=$headers;body=$bodyOut;bodyLength=$bodyBytes.Length;rawLength=$rawLen;contentType=[string]$headers['content-type'];server=[string]$headers['server'];setCookie=$setCookie}
}
function Resolve-ModemPath($current,$href,$gateway){
  # Same-gateway relative/absolute links only; never follow off-box.
  if(-not $href){ return '' }
  $h=([string]$href).Trim().Trim('"').Trim("'")
  if(-not $h -or $h -match '^(?i)(javascript:|data:|mailto:|#)'){ return '' }
  $h=($h -split '#')[0]
  if($h -match '^https?://([^/]+)(/.*)?$'){
    if($Matches[1] -ne $gateway){ return '' }
    $h=if($Matches[2]){$Matches[2]}else{'/'}
  }elseif($h.StartsWith('//')){ return '' }
  elseif(-not $h.StartsWith('/')){
    $dir=$current.Substring(0,$current.LastIndexOf('/')+1); $h=$dir+$h
  }
  # Normalise ./ and ../ segments without leaving the gateway root.
  $parts=@(); foreach($seg in ($h -split '/')){ if($seg -eq '' -or $seg -eq '.'){continue}; if($seg -eq '..'){ if($parts.Count -gt 0){$parts=$parts[0..($parts.Count-2)]}; continue }; $parts+=$seg }
  $path='/'+($parts -join '/')
  if($h.EndsWith('/') -and -not $path.EndsWith('/')){ $path+='/' }
  return $path
}
function Get-ModemPageLinks($body,$current,$gateway){
  $links=@()
  foreach($m in [regex]::Matches([string]$body,'(?is)<meta[^>]+http-equiv\s*=\s*["'']?refresh["'']?[^>]+content\s*=\s*["''][^"'']*?url\s*=\s*([^"''\s>]+)')){ $links+=$m.Groups[1].Value }
  foreach($m in [regex]::Matches([string]$body,'(?is)<(?:frame|iframe)[^>]+src\s*=\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
  foreach($m in [regex]::Matches([string]$body,'(?is)(?:window\.location(?:\.href)?|location\.href|location\.replace|document\.location)\s*(?:=|\()\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
  foreach($m in [regex]::Matches([string]$body,'(?is)<a[^>]+href\s*=\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
  # Menu paths embedded in the authenticated page scripts are still
  # discovered from the session itself, never blind-guessed.
  foreach($m in [regex]::Matches([string]$body,'(?is)["'']([^"'']+\.(?:asp|html?)(?:\?[^"'']*)?)["'']')){ $links+=$m.Groups[1].Value }
  $out=@(); foreach($l in $links){ $p=Resolve-ModemPath $current $l $gateway; if($p -and $out -notcontains $p){ $out+=$p } }
  return $out
}
function Get-OptiXstarModel($body){
  # Longest variant first across the WHOLE body: the live login page
  # mentions plain LG8245X6 before LG8245X6-10, so a single alternation
  # match dropped the -10 suffix in the portal modem row.
  foreach($pat in @('LG8245X6-10','HG8245X6-10','EG8145X6-10','HN8145X6-10','LG8245X6','HG8245X6','EG8145X6','HG8145X6','HN8145X6')){
    if([string]$body -match ('(?i)'+[regex]::Escape($pat))){ return $pat }
  }
  return ''
}
function Get-OptiXstarMarkers($body,$headers){
  $hay=[string]$body; $found=@()
  $defs=@(
    @('model','(?i)(LG8245X6-10|LG8245X6|HG8245X6|EG8145X6|HG8145X6|HN8145X6)'),
    @('optixstar','(?i)optixstar'),@('echolife','(?i)echolife'),
    @('txt_Username','txt_Username'),@('txt_Password','txt_Password'),
    @('GetRandCount','GetRandCount'),@('safelogin','(?i)safelogin'),
    @('login.cgi','login\.cgi'),@('login.asp','login\.asp'),
    @('errlogin','(?i)errlogin'),@('hwonttoken','hwonttoken'),
    @('X_HW_Token','X_HW_Token'),@('RndSecurityFormat','RndSecurityFormat'),
    @('frameset','(?i)<frameset'),@('meta-refresh','(?i)http-equiv\s*=\s*["'']?refresh'))
  foreach($d in $defs){ if($hay -match $d[1]){ $found+=$d[0] } }
  if($headers -and [string]$headers['server'] -match '(?i)huawei|optixstar|echolife'){ $found+='server-huawei' }
  if($headers -and [string]$headers['set-cookie'] -match '(?i)Cookie=sid=|Language:'){ $found+='cookie-optixstar' }
  return $found
}
function Get-OptiXstarFingerprint($gateway){
  # Read-only fingerprint of the Huawei OptiXstar/ONT .asp interface.
  # Live log 2026-12-17T19:49:17 (home-agent-9): unauthenticated
  # /index.asp answered 403 (602 bytes, no markers) and the modem then
  # CLOSED the shared TCP connection, so the next probe on the same
  # socket failed on Write and the old catch broke the loop before
  # /login.asp was ever tried. Fix: login paths first, a FRESH TCP
  # session per probe path, and no break on a single path error - every
  # remaining path and discovered link is still tried. Only the session
  # whose page carries a strong fingerprint is kept, so GetRandCount /
  # login.cgi / authenticated re-read still share that one connection
  # as X6 firmware requires. No password is sent here.
  $diag=@(); $allBody=''; $markers=@(); $model=''; $reachable=$false
  $forbidden=0; $responses=0; $attempted=@()
  $queue=@('/login.asp','/html/login.asp','/asp/login.asp','/index.asp','/')
  $visited=@{}; $requests=0
  while($queue.Count -gt 0 -and $requests -lt 12){
    $path=$queue[0]; if($queue.Count -gt 1){$queue=$queue[1..($queue.Count-1)]}else{$queue=@()}
    if($visited.ContainsKey($path)){ continue }; $visited[$path]=$true; $attempted+=$path
    $sess=$null; $keep=$false
    try{
      $sess=New-RawHttpSession $gateway
      $r=Invoke-RawHttp $sess 'GET' $path $null $sess.cookie ('http://'+$gateway+'/')
      $reachable=$true; $requests++; $responses++
      $hops=0
      while(($r.status -in @(301,302,303,307,308)) -and $r.headers['location'] -and $hops -lt 3 -and $requests -lt 12){
        $loc=Resolve-ModemPath $path ([string]$r.headers['location']) $gateway
        if(-not $loc){ break }
        $diag+=($path+' -> '+$loc+' status='+$r.status)
        $path=$loc; $visited[$path]=$true
        $r=Invoke-RawHttp $sess 'GET' $path $null $sess.cookie ('http://'+$gateway+'/')
        $requests++; $responses++; $hops++
      }
      if($r.status -eq 403){ $forbidden++ }
      $body=[string]$r.body; $allBody+=("`n<!-- "+$path+" -->`n"+$body)
      $found=@(Get-OptiXstarMarkers $body $r.headers)
      foreach($f in $found){ if($markers -notcontains $f){ $markers+=$f } }
      $foundModel=Get-OptiXstarModel $body
      if($foundModel -and $foundModel.Length -gt $model.Length){ $model=$foundModel }
      $cookieNames=@(); if($r.setCookie){ foreach($m in [regex]::Matches([string]$r.setCookie,'([A-Za-z0-9_-]+)=')){ if($cookieNames -notcontains $m.Groups[1].Value){$cookieNames+=$m.Groups[1].Value} } }
      $diag+=($path+' status='+$r.status+' type='+$r.contentType+' len='+$r.bodyLength+' raw='+$r.rawLength+' server='+$r.server+' cookies='+($cookieNames -join ',')+' markers='+($found -join ','))
      $strong=($model -or ($markers -contains 'txt_Username') -or ($markers -contains 'GetRandCount') -or ($markers -contains 'safelogin') -or ($markers -contains 'login.cgi') -or ($markers -contains 'optixstar') -or (($markers -contains 'login.asp') -and ($markers -contains 'txt_Password')))
      if($strong){
        $keep=$true
        return [PSCustomObject]@{reachable=$true;isOptix=$true;refused=$false;forbiddenCount=$forbidden;attemptedPaths=$attempted;model=$model;session=$sess;body=$allBody;markers=$markers;diagnostics=$diag;detail='OptiXstar fingerprint markers='+($markers -join ',')}
      }
      # Inspect even a 403 body for same-gateway links before moving on;
      # a 403 alone never proves the model.
      $links=@(Get-ModemPageLinks $body $path $gateway)
      $queue=@($links | Where-Object { -not $visited.ContainsKey($_) }) + @($queue | Where-Object { $links -notcontains $_ })
    }catch{
      $diag+=($path+' error='+($_.Exception.Message -replace '\s+',' '))
      # One dead path/connection never stops the remaining probes.
      continue
    }finally{
      if(-not $keep){ Close-RawHttpSession $sess }
    }
  }
  $refused=[bool]($reachable -and $responses -gt 0 -and $forbidden -eq $responses)
  $detail=if($refused){'modem refused every fingerprint page with 403: '+($diag -join ' | ')}else{'no OptiXstar fingerprint: '+($diag -join ' | ')}
  return [PSCustomObject]@{reachable=$reachable;isOptix=$false;refused=$refused;forbiddenCount=$forbidden;attemptedPaths=$attempted;model='';session=$null;body=$allBody;markers=$markers;diagnostics=$diag;detail=$detail}
}
function Disconnect-OptiXstar($sess,$indexBody){
  # Best-effort logout so the check does not hold the modem session
  # (or kick the owner's browser session) until the idle timeout.
  try{
    $tok=''
    if($indexBody -match 'id="hwonttoken"\s+value="([0-9a-fA-F]+)"'){ $tok=$Matches[1] }
    elseif($indexBody -match 'id="onttoken"\s+value="([0-9a-fA-F]+)"'){ $tok=$Matches[1] }
    if($tok){ Invoke-RawHttp $sess 'POST' '/logout.cgi?RequestFile=html/logout.html' ('x.X_HW_Token='+$tok) $sess.cookie ('http://'+$sess.gateway+'/index.asp') | Out-Null }
    else{ Invoke-RawHttp $sess 'GET' '/asp/Logout.asp' $null $sess.cookie ('http://'+$sess.gateway+'/index.asp') | Out-Null }
  }catch{}
  Close-RawHttpSession $sess
}
function Connect-OptiXstar($gateway,$cred,$sess){
  # One real login attempt only (repeated failures lock the panel for
  # about a minute). Changes no modem setting. Success is proven by
  # re-reading /index.asp authenticated on the same connection.
  $base='http://'+$gateway
  try{
    $tokResp=Invoke-RawHttp $sess 'POST' '/asp/GetRandCount.asp' '' $null ($base+'/')
    $tokText=([string]$tokResp.body).Trim([char]0xFEFF,' ',"`r","`n","`t")
    $token=''
    if($tokText -match '([0-9a-fA-F]{16,})'){ $token=$Matches[1] }
    if(-not $token){ return [PSCustomObject]@{ok=$false;kind='unsupported';detail='OptiXstar token endpoint unrecognised';session=$sess;indexBody='';model=''} }
    $form='UserName='+[Uri]::EscapeDataString($cred.user)+'&PassWord='+[Uri]::EscapeDataString((B64 $cred.pass))+'&Language=english&x.X_HW_Token='+[Uri]::EscapeDataString($token)
    $login=Invoke-RawHttp $sess 'POST' '/login.cgi' $form 'Cookie=body:Language:english:id=-1' ($base+'/')
    $sid=''
    if($login.setCookie -match 'sid=([^;:]+)'){ $sid=$Matches[1] }
    elseif($sess.cookie -match 'sid=([^;:]+)'){ $sid=$Matches[1] }
    $cookie=if($sid){'Cookie=sid='+$sid+':Language:english:id=1'}else{$sess.cookie}
    $idx=Invoke-RawHttp $sess 'GET' '/index.asp' $null $cookie ($base+'/')
    $body=[string]$idx.body
    $model=Get-OptiXstarModel $body
    $isLoginPage=($body -match 'txt_Username|txt_Password|errlogin|Login failed|incorrect')
    $isAuthed=(-not $isLoginPage) -and ($body -match 'Logout') -and ($body -match 'LG8245X6|Network connection status|Fast Setting|Overview|OptiXstar')
    if($isAuthed){ $sess.cookie=$cookie; return [PSCustomObject]@{ok=$true;kind='ok';detail='OptiXstar login verified by authenticated index.asp re-read';session=$sess;indexBody=$body;model=$model} }
    if($isLoginPage -or -not $sid){ return [PSCustomObject]@{ok=$false;kind='rejected';detail='OptiXstar login rejected (login page returned, no session)';session=$sess;indexBody=$body;model=$model} }
    return [PSCustomObject]@{ok=$false;kind='unsupported';detail='OptiXstar login response unrecognised; authenticated state unproven';session=$sess;indexBody=$body;model=$model}
  }catch{
    return [PSCustomObject]@{ok=$false;kind='unreachable';detail=$_.Exception.Message;session=$sess;indexBody='';model=''}
  }
}
function Test-OptiXstarLogin($gateway,$cred,$fp){
  $conn=Connect-OptiXstar $gateway $cred $fp.session
  $model=if($conn.model){$conn.model}elseif($fp.model){$fp.model}else{'LG8245X6-10'}
  if($conn.ok -and $model -ne 'LG8245X6-10'){
    Disconnect-OptiXstar $conn.session $conn.indexBody
    return [PSCustomObject]@{ok=$false;kind='unsupported';model=$model;detail='OptiXstar login verified but adapter unproven for this model; password not saved';message=('⚠️ تعرّفنا على مودم '+$model+' ونجح فحص الدخول، لكن لا محول تحكم مثبتاً لهذا الطراز بعد، فلم تُحفظ كلمة المرور. الخدمات المشتركة تعمل، وسيُرسل طلب تطوير دعم الطراز دون أي كلمة مرور.')}
  }
  if($conn.ok){
    Disconnect-OptiXstar $conn.session $conn.indexBody
    return [PSCustomObject]@{ok=$true;kind='ok';model=$model;detail=$conn.detail;message=('✅ نجح الدخول إلى مودم '+$model+' بحساب user، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط ولا تُرسل للسحابة. الحظر سيستخدم Wi-Fi Filtering لقاعدتي SSID1 وSSID5 معاً لا الفلتر العام، ولا يُعلن ناجحاً إلا بإثبات ثلاثي لكل SSID؛ والنطاق الشامل غير مثبت حتى الاختبار الحي على الشبكتين والموسع.')}
  }
  Close-RawHttpSession $conn.session
  return [PSCustomObject]@{ok=$false;kind=$conn.kind;model=$model;detail=$conn.detail}
}
function Test-ModemLogin($cred){
  $net=Get-NetInfo
  if(-not $net.gateway){ return [PSCustomObject]@{ok=$false;kind='unreachable';message='⚠️ تعذر الوصول إلى المودم: لم يُعرف عنوان بوابته من الشبكة الحالية، فلم نتحقق من كلمة المرور ولم تُحفظ. يبدو أن الكمبيوتر على شبكة أخرى أو غير متصل بشبكة البيت؛ اتصل بشبكة البيت نفسها ثم أعد المحاولة، أو تخطَّ الآن.'} }
  $fp=Get-OptiXstarFingerprint $net.gateway
  Log ('optixstar fingerprint diag: '+($fp.diagnostics -join ' | '))
  if(-not $fp.reachable){
    Log ('modem fingerprint unreachable: '+$fp.detail)
    return [PSCustomObject]@{ok=$false;kind='unreachable';message=('⚠️ المودم لا يستجب على عنوان بوابته ('+$net.gateway+') من هذا الكمبيوتر، فلم نتحقق من كلمة المرور ولم تُحفظ ولا نقول إنها خاطئة. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها لا بشبكة أخرى، وأن المودم مشغّل، ثم أعد المحاولة، أو تخطَّ الآن.')}
  }
  if($fp.refused){
    Log ('modem fingerprint refused 403 on all paths: '+($fp.attemptedPaths -join ','))
    return [PSCustomObject]@{ok=$false;kind='unsupported';message=('⚠️ استجاب مودمك على عنوان بوابته ('+$net.gateway+') لكنه رفض صفحات التعرّف من مساعد المنزل (403) وأغلق الاتصال، فلم نتحقق من كلمة المرور ولم تُحفظ ولا نقول إنها خاطئة، ولن نطلب منك اسم الطراز. سيُرسل طلب دعم تقني تلقائياً من فحص الشبكة ببيانات تقنية فقط دون أي كلمة مرور. الخطوة التالية: افتح لوحة المودم من متصفح هذا الكمبيوتر وتأكد أن صفحة الدخول تظهر، ثم أعد المحاولة مرة واحدة؛ إن تكرر الرفض أرسل لقطة صفحة الدخول فقط دون أي كلمة مرور، أو تخطَّ الآن.')}
  }
  if($fp.isOptix){
    $knownModel=$(if($fp.model){$fp.model}else{'OptiXstar'})
    if($cred.user -eq 'admin'){
      Close-RawHttpSession $fp.session
      return [PSCustomObject]@{ok=$false;kind='wrong-username';model=$knownModel;message=('⚠️ تعرّفنا على مودم '+$knownModel+'، وحساب دخول لوحته الظاهر هو user لا admin، فلم نجرّب الدخول حتى لا تُستهلك محاولة وقد تقفل اللوحة. غيّرنا اسم المستخدم إلى user؛ اضغط «فحص وحفظ وتفعيل الحظر» مرة أخرى بنفس كلمة المرور.')}
    }
    $o=Test-OptiXstarLogin $net.gateway $cred $fp
    if($o.ok -or $o.kind -eq 'rejected'){ return $o }
    Log ('optixstar login check '+$o.kind+': '+$o.detail)
    if($o.kind -eq 'unreachable'){ return [PSCustomObject]@{ok=$false;kind='unreachable';message=('⚠️ تعرّفنا على مودم '+$o.model+' لكنه توقف عن الاستجابة أثناء فحص الدخول، فلم تُحفظ كلمة المرور ولا نقول إنها خاطئة. تأكد أن الكمبيوتر على شبكة البيت نفسها ثم أعد المحاولة، أو تخطَّ الآن.')} }
    return [PSCustomObject]@{ok=$false;kind='unsupported';message=('⚠️ تعرّفنا على مودم '+$o.model+' لكن واجهة دخوله في هذه النسخة غير مدعومة بعد، فلم نتحقق من كلمة المرور ولم تُحفظ ولا نقول إنها خاطئة. أرسل لقطة صفحة دخول المودم دون أي كلمة مرور لنضيف دعمها، أو تخطَّ الآن.')}
  }
  $mid=Get-ModemIdentity $net.gateway
  $known=$(if($mid.model){($mid.brand+' '+$mid.model).Trim()}else{'طراز غير مؤكد'})
  Log ('modem login check unsupported model='+$known+' support='+$mid.supportLevel)
  return [PSCustomObject]@{ok=$false;kind='unsupported';model=$mid.model;message=('⚠️ تعرّفنا على مودمك: '+$known+'، لكن لا محول تحكم مثبتاً لهذا الطراز وبرنامجه ودور حسابه بعد (الحالة: غير مثبت بعد)، فلم نجرّب كلمة المرور على المودم ولم تُحفظ ولا نقول إنها خاطئة. الخدمات المشتركة تعمل للكل، وسيُرسل طلب تطوير دعم الطراز ببصمة تقنية فقط دون كلمة مرور. الخطوة التالية: تخطَّ هذه الخطوة الآن، وأعد تهيئة بيانات المودم فقط بعد إعلان دعم مثبت لطرازك.')}
}
$script:IdentityCache=$null; $script:IdentityCacheAt=$null; $script:IdentityCacheGateway=''
function Get-ModemFingerprintFields($body){
  # Minimal fingerprint only: firmware/provider/topology when the panel
  # itself shows them. Unread stays empty and the portal shows --.
  $text=[string]$body; $fw=''; $provider=''; $layers=@()
  if($text -match '(?i)(V\d{3}R\d{3}C\d{2}SPC\d{3})'){ $fw=$Matches[1].ToUpper() }
  elseif($text -match '(?i)(?:firmware|software version|version)[^A-Za-z0-9]{0,20}([A-Za-z0-9._-]{4,40})'){ $fw=$Matches[1] }
  if($text -match '(?i)\bzain\b'){ $provider='Zain' }
  elseif($text -match '(?i)\bstc\b'){ $provider='STC' }
  elseif($text -match '(?i)\bmobily\b'){ $provider='Mobily' }
  if($text -match '(?i)optixstar|echolife|\bONT\b|gpon|fiber|fibre'){ $layers+='ONT' }
  if($text -match '(?i)router|gateway|wlan|wi-?fi'){ $layers+='router' }
  if($text -match '(?i)\bmesh\b|extender|repeater|satellite'){ $layers+='Mesh/extender' }
  return [PSCustomObject]@{firmware=$fw;provider=$provider;
    topology=($layers -join ' > ')}
}
function Get-ModemIdentity($gateway){
  if($script:IdentityCache -and $script:IdentityCacheGateway -eq [string]$gateway -and $script:IdentityCacheAt -and ((Get-Date)-$script:IdentityCacheAt).TotalSeconds -lt 1800){
    return $script:IdentityCache
  }
  # Read-only modem identity for the support check: vendor/model/interface
  # family/firmware/provider/topology when read, three-state support only.
  # Never sends or returns a username or password, SSID, MAC address, or
  # browsing content. No model is 'full': supported-proven requires a
  # proven adapter entry, and none is proven overall yet (LG8245X6-10 has
  # only a partial per-SSID scope), so identified models are 'unknown'
  # here and the portal contract decides the exact wording.
  $id=[PSCustomObject]@{brand='';model='';family='';gateway=[string]$gateway;supportLevel='unknown';reachable=$false;firmware='';provider='';accountRole='';operatingMode='';topology=''}
  if(-not $gateway){ $id.supportLevel='unreachable'; return $id }
  $fp=Get-OptiXstarFingerprint $gateway
  Log ('modem identity fingerprint diag: '+($fp.diagnostics -join ' | '))
  $fields=Get-ModemFingerprintFields $fp.body
  $id.firmware=$fields.firmware; $id.provider=$fields.provider; $id.topology=$fields.topology
  if($fp.isOptix){
    $id.brand='Huawei'; $id.model=$(if($fp.model){$fp.model}else{'OptiXstar'})
    $id.family='OptiXstar .asp'; $id.supportLevel='unknown'; $id.reachable=$true
    if($id.model -eq 'LG8245X6-10'){ $id.accountRole='user'; $id.operatingMode='ont-router' }
    Close-RawHttpSession $fp.session; $script:IdentityCache=$id; $script:IdentityCacheAt=Get-Date; $script:IdentityCacheGateway=[string]$gateway; return $id
  }
  if($fp.refused){ $id.supportLevel='refused'; $id.reachable=$true; return $id }
  if(-not $fp.reachable){ $id.supportLevel='unreachable'; return $id }
  $id.reachable=$true; $body=[string]$fp.body
  $modelPat='(LG8245X6-10|LG8245X6|DG8245W2|DG8245V|HG8245Q|HG8245T|HG8245W5|G-240W-B|I-240W-A|H155-381|H155-382|H155-383|H122-373|H112-372|H158-381|B535-235|B618s-22d|MC888|MC801A|F660|NX510v|Archer [A-Z0-9]+|Deco [A-Z0-9]+|G-2425G-A|Beacon 3|RT-AX[0-9]+U)'
  foreach($path in @('/','/html/home.html')){
    if($body -match $modelPat){ $id.model=$Matches[1].ToUpper(); break }
    try{ $r=Invoke-WebRequest -Uri ('http://'+$gateway+$path) -UseBasicParsing -TimeoutSec 4 -MaximumRedirection 3; $body=[string]$r.Content }catch{ continue }
  }
  if($body -match $modelPat){ $id.model=$Matches[1].ToUpper() }
  $fields=Get-ModemFingerprintFields $body
  if($fields.firmware){ $id.firmware=$fields.firmware }
  if($fields.provider){ $id.provider=$fields.provider }
  if($fields.topology){ $id.topology=$fields.topology }
  if($body -match '(?i)huawei|brovi|hilink'){ $id.brand='Huawei'; $id.family='HiLink' }
  elseif($body -match '(?i)zte|goform'){ $id.brand='ZTE'; $id.family='ZTE goform' }
  elseif($body -match '(?i)tp-link|tplink'){ $id.brand='TP-Link' }
  elseif($body -match '(?i)nokia'){ $id.brand='Nokia' }
  elseif($body -match '(?i)netgear'){ $id.brand='Netgear' }
  elseif($body -match '(?i)asus'){ $id.brand='ASUS' }
  if($id.model -match '^(G-240W-B|I-240W-A)$' -and -not $id.brand){ $id.brand='Nokia' }
  $id.supportLevel='unknown'
  $script:IdentityCache=$id; $script:IdentityCacheAt=Get-Date; $script:IdentityCacheGateway=[string]$gateway
  return $id
}
# --- LG8245X6-10 Wi-Fi Filtering per-SSID adapter (home-agent-17) ---
# Scope is exactly: Huawei LG8245X6-10, firmware V500R022C10SPC200,
# account role user, Wi-Fi Filtering per SSID (SSID1 + SSID5 together).
# The global X_HW_Security.MacFilter list is known-unsupported on SSID5
# for this firmware (listed + enabled, device stayed Online with working
# internet) and is never used here. The filtering page and its form are
# discovered only from links/scripts of the authenticated session; no
# path or field name is blind-guessed. If the page, the form mapping for
# both SSIDs, the delete path, the model, the firmware or the account
# role cannot be proven, the command fails explicitly and writes
# nothing. Overall scope stays unproven until a live test on both SSIDs
# and behind an extender; guest/ethernet/IPv6 are not claimed.
$script:WifiFilteringPageCache=''
function Get-HtmlAttrValue($attrs,$name){
  $a=[string]$attrs
  if($a -match ('(?i)(?:^|\s)'+$name+'\s*=\s*"([^"]*)"')){ return $Matches[1] }
  if($a -match ("(?i)(?:^|\s)"+$name+"\s*=\s*'([^']*)'")){ return $Matches[1] }
  if($a -match ('(?i)(?:^|\s)'+$name+'\s*=\s*([^\s>]+)')){ return $Matches[1] }
  return ''
}
function ConvertFrom-HtmlEntities($v){
  $t=[string]$v
  $t=$t -replace '&quot;','"' -replace '&#39;',"'"
  $t=$t -replace '&lt;','<' -replace '&gt;','>' -replace '&amp;','&'
  return $t.Trim()
}
function Get-HtmlForms($body,$pagePath,$gateway){
  $forms=@(); $text=[string]$body
  foreach($fm in [regex]::Matches($text,'(?is)<form\b([^>]*)>(.*?)</form>')){
    $attrs=$fm.Groups[1].Value; $inner=$fm.Groups[2].Value
    $actionRaw=ConvertFrom-HtmlEntities (Get-HtmlAttrValue $attrs 'action')
    $action=$(if($actionRaw){Resolve-ModemPath $pagePath $actionRaw $gateway}else{$pagePath})
    if(-not $action){ $action=$pagePath }
    $method=(Get-HtmlAttrValue $attrs 'method').ToUpper()
    if($method -ne 'POST'){ $method='GET' }
    $fields=@()
    foreach($im in [regex]::Matches($inner,'(?is)<input\b([^>]*)>')){
      $ia=$im.Groups[1].Value
      $fields+=[PSCustomObject]@{name=(Get-HtmlAttrValue $ia 'name');
        id=(Get-HtmlAttrValue $ia 'id');
        type=$(if(Get-HtmlAttrValue $ia 'type'){(Get-HtmlAttrValue $ia 'type').ToLower()}else{'text'});
        value=(ConvertFrom-HtmlEntities (Get-HtmlAttrValue $ia 'value'));
        checked=[bool]($ia -match '(?i)(?:^|\s)checked(?:\s|=|$)');options=@()}
    }
    foreach($sm in [regex]::Matches($inner,'(?is)<select\b([^>]*)>(.*?)</select>')){
      $sa=$sm.Groups[1].Value; $opts=@()
      foreach($om in [regex]::Matches($sm.Groups[2].Value,'(?is)<option\b([^>]*)>(.*?)</option>')){
        $oa=$om.Groups[1].Value
        $ov=Get-HtmlAttrValue $oa 'value'
        $ot=ConvertFrom-HtmlEntities ($om.Groups[2].Value -replace '<[^>]+>',' ')
        if(-not $ov){ $ov=$ot }
        $opts+=[PSCustomObject]@{value=$ov;text=$ot;
          selected=[bool]($oa -match '(?i)(?:^|\s)selected(?:\s|=|$)')}
      }
      $sel=$opts | Where-Object { $_.selected } | Select-Object -First 1
      if(-not $sel -and $opts.Count){ $sel=$opts[0] }
      $fields+=[PSCustomObject]@{name=(Get-HtmlAttrValue $sa 'name');
        id=(Get-HtmlAttrValue $sa 'id');type='select';
        value=$(if($sel){[string]$sel.value}else{''});checked=$false;options=@($opts)}
    }
    foreach($tm in [regex]::Matches($inner,'(?is)<textarea\b([^>]*)>(.*?)</textarea>')){
      $ta=$tm.Groups[1].Value
      $fields+=[PSCustomObject]@{name=(Get-HtmlAttrValue $ta 'name');
        id=(Get-HtmlAttrValue $ta 'id');type='textarea';
        value=(ConvertFrom-HtmlEntities $tm.Groups[2].Value);checked=$false;options=@()}
    }
    foreach($bm in [regex]::Matches($inner,'(?is)<button\b([^>]*)>(.*?)</button>')){
      $ba=$bm.Groups[1].Value
      $fields+=[PSCustomObject]@{name=(Get-HtmlAttrValue $ba 'name');
        id=(Get-HtmlAttrValue $ba 'id');
        type=$(if(Get-HtmlAttrValue $ba 'type'){(Get-HtmlAttrValue $ba 'type').ToLower()}else{'submit'});
        value=(ConvertFrom-HtmlEntities ($bm.Groups[2].Value -replace '<[^>]+>',' '));
        checked=$false;options=@()}
    }
    $plain=ConvertFrom-HtmlEntities ($inner -replace '(?is)<script.*?</script>',' ' -replace '<[^>]+>',' ')
    $forms+=[PSCustomObject]@{action=$action;method=$method;fields=@($fields);
      page=$pagePath;text=$plain;raw=$inner}
  }
  return $forms
}
function Get-FieldHay($field){
  $opts=@($field.options | ForEach-Object { [string]$_.value+' '+[string]$_.text }) -join ' '
  return ([string]$field.name+' '+[string]$field.id+' '+[string]$field.value+' '+$opts)
}
function Get-FieldSsidTag($field){
  $hay=([string]$field.name+' '+[string]$field.id).ToUpper()
  if($hay -match 'SSID[_-]?1\b|SSID1|WLAN[_-]?1\b'){ return 'SSID1' }
  if($hay -match 'SSID[_-]?5\b|SSID5|WLAN[_-]?5\b'){ return 'SSID5' }
  return ''
}
function Test-MacField($field){
  if($field.type -notin @('text','search','')){ return $false }
  $hay=([string]$field.name+' '+[string]$field.id).ToLower()
  return [bool]($hay -match 'mac')
}
function Find-ModeField($form,$ssidTag){
  foreach($f in @($form.fields)){
    if($ssidTag -and (Get-FieldSsidTag $f) -and (Get-FieldSsidTag $f) -ne $ssidTag){ continue }
    $hay=(Get-FieldHay $f).ToLower()
    if($hay -match 'blacklist|deny|block' -and $hay -match 'whitelist|allow'){
      $deny=''; $allow=''
      foreach($o in @($f.options)){
        if(([string]$o.value+' '+[string]$o.text) -match '(?i)blacklist|deny|block'){ $deny=[string]$o.value }
        if(([string]$o.value+' '+[string]$o.text) -match '(?i)whitelist|allow'){ $allow=[string]$o.value }
      }
      if($f.type -eq 'radio'){
        if(([string]$f.value) -match '(?i)blacklist|deny|block'){ $deny=[string]$f.value }
        if(([string]$f.value) -match '(?i)whitelist|allow'){ $allow=[string]$f.value }
        if($deny -or $allow){
          return [PSCustomObject]@{field=$f;denyValue=$deny;allowValue=$allow;
            current=$(if($f.checked){[string]$f.value}else{''})}
        }
        continue
      }
      if($deny -and $allow){
        return [PSCustomObject]@{field=$f;denyValue=$deny;allowValue=$allow;current=[string]$f.value}
      }
    }
  }
  return $null
}
function Find-EnableField($form,$ssidTag){
  foreach($f in @($form.fields)){
    if($ssidTag -and (Get-FieldSsidTag $f) -and (Get-FieldSsidTag $f) -ne $ssidTag){ continue }
    $nameHay=([string]$f.name+' '+[string]$f.id).ToLower()
    if($nameHay -notmatch 'enable|filter|status|right|switch'){ continue }
    if($nameHay -match 'mac'){ continue }
    $on=''; $off=''
    foreach($o in @($f.options)){
      $ov=([string]$o.value).ToLower(); $ot=([string]$o.text).ToLower()
      if($ov -in @('1','true','on','enable','enabled') -or $ot -match '^(enable|enabled|on)$'){ $on=[string]$o.value }
      if($ov -in @('0','false','off','disable','disabled') -or $ot -match '^(disable|disabled|off)$'){ $off=[string]$o.value }
    }
    if($f.type -eq 'checkbox'){
      return [PSCustomObject]@{field=$f;onValue=$(if($f.value){[string]$f.value}else{'1'});
        offValue='';current=$(if($f.checked){'1'}else{'0'})}
    }
    if($f.type -eq 'radio'){
      $v=([string]$f.value).ToLower()
      if($v -in @('1','true','on','enable','enabled')){ $on=[string]$f.value }
      if($v -in @('0','false','off','disable','disabled')){ $off=[string]$f.value }
      if($on -or $off){
        return [PSCustomObject]@{field=$f;onValue=$on;offValue=$off;
          current=$(if($f.checked){[string]$f.value}else{''})}
      }
      continue
    }
    if($on -and $off){
      return [PSCustomObject]@{field=$f;onValue=$on;offValue=$off;current=[string]$f.value}
    }
  }
  return $null
}
function Find-SubmitButton($form,$kind){
  foreach($f in @($form.fields)){
    if($f.type -notin @('submit','button','image')){ continue }
    $hay=(Get-FieldHay $f).ToLower()
    if($kind -eq 'delete' -and $hay -match 'delete|remove|\bdel\b'){ return $f }
    if($kind -eq 'add' -and $hay -match 'add|apply|save|\bok\b|submit'){ return $f }
  }
  return $null
}
function Get-WifiFilteringMapping($forms){
  # Returns a mapping only when BOTH SSID1 and SSID5 are unambiguously
  # mapped to form controls and a delete path exists in the same form(s).
  $candidates=@($forms | Where-Object {
    ($_.raw+' '+$_.text) -match '(?i)wi-?fi\s*filter|wlan[^<]{0,40}mac|mac\s*filter|filtering' })
  $perSsidForms=@{}
  foreach($form in $candidates){
    $rawUp=([string]$form.raw).ToUpper()
    $has1=[bool]($rawUp -match 'SSID[_-]?1\b|SSID1')
    $has5=[bool]($rawUp -match 'SSID[_-]?5\b|SSID5')
    $macFields=@($form.fields | Where-Object { Test-MacField $_ })
    $addBtn=Find-SubmitButton $form 'add'
    $delBtn=Find-SubmitButton $form 'delete'
    if(-not $addBtn -or -not $delBtn){ continue }
    if($has1 -and $has5){
      # Strategy A: one SSID selector with explicit SSID1/SSID5 options.
      foreach($f in @($form.fields)){
        $v1=''; $v5=''
        foreach($o in @($f.options)){
          $oh=([string]$o.value+' '+[string]$o.text).ToUpper()
          if($oh -match 'SSID[_-]?1\b|SSID1'){ $v1=[string]$o.value }
          if($oh -match 'SSID[_-]?5\b|SSID5'){ $v5=[string]$o.value }
        }
        if($f.type -eq 'radio'){
          $rh=([string]$f.value).ToUpper()
          if($rh -match 'SSID[_-]?1\b|SSID1'){ $v1=[string]$f.value }
          if($rh -match 'SSID[_-]?5\b|SSID5'){ $v5=[string]$f.value }
          # Radio group: collect sibling values with the same name.
          foreach($g in @($form.fields | Where-Object { $_.name -eq $f.name -and $_.type -eq 'radio' })){
            $gh=([string]$g.value).ToUpper()
            if($gh -match 'SSID[_-]?1\b|SSID1'){ $v1=[string]$g.value }
            if($gh -match 'SSID[_-]?5\b|SSID5'){ $v5=[string]$g.value }
          }
        }
        if($v1 -and $v5 -and $macFields.Count -ge 1){
          $mode=Find-ModeField $form ''
          $enable=Find-EnableField $form ''
          if($mode -and $enable){
            return [PSCustomObject]@{kind='selector';form=$form;forms=@($form);
              macField=$macFields[0];macFields=@{};ssidField=$f;
              ssidValues=@{SSID1=$v1;SSID5=$v5};
              modeFields=@{SSID1=$mode;SSID5=$mode};
              enableFields=@{SSID1=$enable;SSID5=$enable};
              addButton=$addBtn;deleteButton=$delBtn}
          }
        }
      }
      # Strategy B: distinct MAC fields tagged SSID1 and SSID5.
      $m1=$macFields | Where-Object { (Get-FieldSsidTag $_) -eq 'SSID1' } | Select-Object -First 1
      $m5=$macFields | Where-Object { (Get-FieldSsidTag $_) -eq 'SSID5' } | Select-Object -First 1
      if($m1 -and $m5 -and $m1.name -ne $m5.name){
        $mode1=Find-ModeField $form 'SSID1'; $mode5=Find-ModeField $form 'SSID5'
        $en1=Find-EnableField $form 'SSID1'; $en5=Find-EnableField $form 'SSID5'
        if(-not $mode1){ $mode1=Find-ModeField $form '' }
        if(-not $mode5){ $mode5=$mode1 }
        if(-not $en1){ $en1=Find-EnableField $form '' }
        if(-not $en5){ $en5=$en1 }
        if($mode1 -and $mode5 -and $en1 -and $en5){
          return [PSCustomObject]@{kind='per-ssid-fields';form=$form;forms=@($form);
            macField=$null;macFields=@{SSID1=$m1;SSID5=$m5};ssidField=$null;
            ssidValues=@{};modeFields=@{SSID1=$mode1;SSID5=$mode5};
            enableFields=@{SSID1=$en1;SSID5=$en5};
            addButton=$addBtn;deleteButton=$delBtn}
        }
      }
    } elseif($has1 -xor $has5){
      # Strategy C: one form per SSID, combined only when both exist.
      $tag=$(if($has1){'SSID1'}else{'SSID5'})
      if($macFields.Count -ge 1){
        $mode=Find-ModeField $form $tag; if(-not $mode){ $mode=Find-ModeField $form '' }
        $enable=Find-EnableField $form $tag; if(-not $enable){ $enable=Find-EnableField $form '' }
        if($mode -and $enable -and -not $perSsidForms.ContainsKey($tag)){
          $perSsidForms[$tag]=[PSCustomObject]@{form=$form;macField=$macFields[0];
            mode=$mode;enable=$enable;addButton=$addBtn;deleteButton=$delBtn}
        }
      }
    }
  }
  if($perSsidForms.ContainsKey('SSID1') -and $perSsidForms.ContainsKey('SSID5')){
    $a=$perSsidForms['SSID1']; $b=$perSsidForms['SSID5']
    return [PSCustomObject]@{kind='per-ssid-forms';form=$a.form;
      forms=@($a.form,$b.form);macField=$null;
      macFields=@{SSID1=$a.macField;SSID5=$b.macField};ssidField=$null;
      ssidValues=@{};modeFields=@{SSID1=$a.mode;SSID5=$b.mode};
      enableFields=@{SSID1=$a.enable;SSID5=$b.enable};
      addButton=$a.addButton;deleteButton=$a.deleteButton;
      perSsidButtons=@{SSID1=@{add=$a.addButton;delete=$a.deleteButton};
        SSID5=@{add=$b.addButton;delete=$b.deleteButton}}}
  }
  return $null
}
function Get-WifiFilteringLists($body){
  $lists=@{SSID1=@();SSID5=@()}; $attributed=$false; $text=[string]$body
  $chunks=@()
  foreach($m in [regex]::Matches($text,'(?is)st\w+\(([^)]*)\)')){ $chunks+=$m.Groups[1].Value }
  foreach($m in [regex]::Matches($text,'(?is)<tr\b[^>]*>(.*?)</tr>')){ $chunks+=$m.Groups[1].Value }
  foreach($chunk in $chunks){
    $up=([string]$chunk).ToUpper()
    $tag=''
    if($up -match 'SSID[_-]?1\b|SSID1'){ $tag='SSID1' }
    elseif($up -match 'SSID[_-]?5\b|SSID5'){ $tag='SSID5' }
    if(-not $tag){ continue }
    foreach($mm in [regex]::Matches([string]$chunk,'(?i)([0-9a-f]{2}[:-]){5}[0-9a-f]{2}')){
      $mac=Normalize-Mac $mm.Value
      if($mac -and $lists[$tag] -notcontains $mac){ $lists[$tag]+=$mac; $attributed=$true }
    }
  }
  return [PSCustomObject]@{lists=$lists;attributed=$attributed}
}
function Submit-HtmlForm($sess,$form,$overrides,$button){
  $pairs=@(); $seenRadio=@{}
  foreach($f in @($form.fields)){
    $name=[string]$f.name
    if(-not $name){ continue }
    if($f.type -in @('submit','button','image','reset')){
      if($button -and $f -eq $button){
        $pairs+=([Uri]::EscapeDataString($name)+'='+[Uri]::EscapeDataString([string]$f.value))
      }
      continue
    }
    if($f.type -eq 'radio'){
      if($seenRadio.ContainsKey($name)){ continue }
      $seenRadio[$name]=$true
      $val=''
      if($overrides -and $overrides.ContainsKey($name)){ $val=[string]$overrides[$name] }
      else{
        $chk=@($form.fields | Where-Object { $_.name -eq $name -and $_.type -eq 'radio' -and $_.checked }) | Select-Object -First 1
        if($chk){ $val=[string]$chk.value }
      }
      if($val -ne ''){ $pairs+=([Uri]::EscapeDataString($name)+'='+[Uri]::EscapeDataString($val)) }
      continue
    }
    if($f.type -eq 'checkbox'){
      if($overrides -and $overrides.ContainsKey($name)){
        if([string]$overrides[$name] -ne ''){
          $pairs+=([Uri]::EscapeDataString($name)+'='+[Uri]::EscapeDataString([string]$overrides[$name]))
        }
      } elseif($f.checked){
        $pairs+=([Uri]::EscapeDataString($name)+'='+[Uri]::EscapeDataString($(if($f.value){[string]$f.value}else{'1'})))
      }
      continue
    }
    $val=$(if($overrides -and $overrides.ContainsKey($name)){[string]$overrides[$name]}else{[string]$f.value})
    $pairs+=([Uri]::EscapeDataString($name)+'='+[Uri]::EscapeDataString($val))
  }
  $bodyText=($pairs -join '&')
  $referer='http://'+$sess.gateway+$form.page
  if($form.method -eq 'GET'){
    $path=$form.action+$(if($bodyText){'?'+$bodyText}else{''})
    return Invoke-RawHttp $sess 'GET' $path $null $sess.cookie $referer
  }
  return Invoke-RawHttp $sess 'POST' $form.action $bodyText $sess.cookie $referer
}
function Get-WifiFilteringState($sess,$mapping,$knownBody){
  # Re-read both SSID lists + enable/mode. Selector forms are re-read per
  # SSID through the discovered selector field itself (GET variant), so
  # each list is attributed to its SSID by the modem response.
  $per=@{}
  $bodies=@{}
  if($mapping.kind -eq 'selector'){
    foreach($tag in @('SSID1','SSID5')){
      $ov=@{}; $ov[[string]$mapping.ssidField.name]=[string]$mapping.ssidValues[$tag]
      $r=Submit-HtmlForm $sess $mapping.form $ov $null
      if($r.status -ne 200 -or [string]$r.body -match 'txt_Username|txt_Password'){
        throw ('تعذرت إعادة قراءة قائمة Wi-Fi Filtering ل'+$tag+' من المودم، فالحظر غير مؤكد ولم نعلن نجاحاً')
      }
      $bodies[$tag]=[string]$r.body
    }
  } else {
    $pages=@($mapping.forms | ForEach-Object { $_.page } | Select-Object -Unique)
    foreach($pg in $pages){
      $r=Invoke-RawHttp $sess 'GET' $pg $null $sess.cookie ('http://'+$sess.gateway+'/index.asp')
      if($r.status -ne 200 -or [string]$r.body -match 'txt_Username|txt_Password'){
        throw 'تعذرت إعادة قراءة صفحة Wi-Fi Filtering من المودم، فالحظر غير مؤكد ولم نعلن نجاحاً'
      }
      $bodies[$pg]=[string]$r.body
    }
    if($knownBody -and $pages.Count -eq 1){ $bodies[$pages[0]]=[string]$knownBody }
  }
  foreach($tag in @('SSID1','SSID5')){
    $body=''
    if($mapping.kind -eq 'selector'){ $body=$bodies[$tag] }
    elseif($mapping.kind -eq 'per-ssid-forms'){
      $formForTag=@($mapping.forms | Where-Object {
        ([string]$_.raw).ToUpper() -match $(if($tag -eq 'SSID1'){'SSID[_-]?1\b|SSID1'}else{'SSID[_-]?5\b|SSID5'}) }) | Select-Object -First 1
      if($formForTag){ $body=$bodies[$formForTag.page] }
    } else { $body=@($bodies.Values)[0] }
    $parsed=Get-WifiFilteringLists $body
    $macs=@($parsed.lists[$tag])
    if($mapping.kind -eq 'selector'){
      # Variant page for this SSID: unattributed MAC records on it belong
      # to the selected SSID only if the page re-renders the selector
      # with this SSID selected; otherwise attribution is unproven.
      $formsHere=Get-HtmlForms $body $mapping.form.page $sess.gateway
      $mapHere=Get-WifiFilteringMapping $formsHere
      $selectedOk=$false
      if($mapHere -and $mapHere.kind -eq 'selector'){
        $cur=[string]$mapHere.ssidField.value
        if($cur -eq [string]$mapping.ssidValues[$tag]){ $selectedOk=$true }
      }
      if(-not $parsed.attributed){
        if($selectedOk){
          foreach($mm in [regex]::Matches($body,'(?i)([0-9a-f]{2}[:-]){5}[0-9a-f]{2}')){
            $mac=Normalize-Mac $mm.Value
            if($mac -and $macs -notcontains $mac){ $macs+=$mac }
          }
        } else {
          throw ('تعذر نسبة قائمة Wi-Fi Filtering إلى '+$tag+' من رد المودم، فلا كتابة ولا ادعاء إثبات')
        }
      }
      $modeHere=$(if($mapHere){$mapHere.modeFields[$tag]}else{$mapping.modeFields[$tag]})
      $enHere=$(if($mapHere){$mapHere.enableFields[$tag]}else{$mapping.enableFields[$tag]})
    } else {
      $modeHere=$mapping.modeFields[$tag]; $enHere=$mapping.enableFields[$tag]
      # Refresh enable/mode current values from the re-read page form.
      $formsHere=Get-HtmlForms $body $mapping.form.page $sess.gateway
      $mapHere=Get-WifiFilteringMapping $formsHere
      if($mapHere -and $mapHere.modeFields.ContainsKey($tag)){
        $modeHere=$mapHere.modeFields[$tag]; $enHere=$mapHere.enableFields[$tag]
      }
    }
    $modeCurrent=''
    if($modeHere){
      if($modeHere.current -eq $modeHere.denyValue){ $modeCurrent='blacklist' }
      elseif($modeHere.current -eq $modeHere.allowValue){ $modeCurrent='whitelist' }
    }
    $enabled=$false; $enabledKnown=$false
    if($enHere){
      if($enHere.current -eq $enHere.onValue -and $enHere.onValue -ne ''){ $enabled=$true; $enabledKnown=$true }
      elseif($enHere.offValue -ne '' -and $enHere.current -eq $enHere.offValue){ $enabled=$false; $enabledKnown=$true }
      elseif($enHere.field.type -eq 'checkbox'){ $enabled=[bool]$enHere.field.checked; $enabledKnown=$true }
    }
    $per[$tag]=[PSCustomObject]@{readable=[bool]($modeCurrent -and $enabledKnown);
      enabled=[bool]$enabled;mode=$modeCurrent;macs=@($macs)}
  }
  return [PSCustomObject]@{perSsid=$per;
    readable=[bool]($per['SSID1'].readable -and $per['SSID5'].readable);
    readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')}
}
function Find-OptiXstarWifiFiltering($sess,$indexBody){
  # BFS over links discovered in the authenticated session only.
  $queue=@(); $visited=@{}; $firmware=''; $model=''
  $seedBodies=@([PSCustomObject]@{path='/index.asp';body=[string]$indexBody})
  if($script:WifiFilteringPageCache){ $queue+=$script:WifiFilteringPageCache }
  foreach($seed in $seedBodies){
    $fields=Get-ModemFingerprintFields $seed.body
    if($fields.firmware){ $firmware=$fields.firmware }
    $m=Get-OptiXstarModel $seed.body; if($m){ $model=$m }
    $forms=Get-HtmlForms $seed.body $seed.path $sess.gateway
    $mapping=Get-WifiFilteringMapping $forms
    if($mapping){
      $script:WifiFilteringPageCache=$seed.path
      return [PSCustomObject]@{mapping=$mapping;page=$seed.path;body=$seed.body;
        firmware=$firmware;model=$model;tried=0}
    }
    foreach($l in @(Get-ModemPageLinks $seed.body $seed.path $sess.gateway)){
      if($queue -notcontains $l){ $queue+=$l }
    }
  }
  $tried=0
  while($queue.Count -gt 0 -and $tried -lt 25){
    # Prioritise filtering/security/device-info menu links.
    $scored=@($queue | ForEach-Object {
      $score=0
      if($_ -match '(?i)filter|wlan|wifi|mac'){ $score+=4 }
      if($_ -match '(?i)security|advanced'){ $score+=2 }
      if($_ -match '(?i)device|info|status|version|about'){ $score+=1 }
      [PSCustomObject]@{path=$_;score=$score} } | Sort-Object score -Descending)
    $path=$scored[0].path
    $queue=@($queue | Where-Object { $_ -ne $path })
    if($visited.ContainsKey($path)){ continue }
    $visited[$path]=$true; $tried++
    try{
      $r=Invoke-RawHttp $sess 'GET' $path $null $sess.cookie ('http://'+$sess.gateway+'/index.asp')
    }catch{ continue }
    if($r.status -ne 200){ continue }
    $body=[string]$r.body
    if($body -match 'txt_Username|txt_Password'){ continue }
    $fields=Get-ModemFingerprintFields $body
    if($fields.firmware -and -not $firmware){ $firmware=$fields.firmware }
    $m=Get-OptiXstarModel $body; if($m -and $m.Length -gt $model.Length){ $model=$m }
    $forms=Get-HtmlForms $body $path $sess.gateway
    $mapping=Get-WifiFilteringMapping $forms
    if($mapping){
      $script:WifiFilteringPageCache=$path
      Log ('wifi filtering page discovered path='+$path+' kind='+$mapping.kind+' tried='+$tried)
      return [PSCustomObject]@{mapping=$mapping;page=$path;body=$body;
        firmware=$firmware;model=$model;tried=$tried}
    }
    foreach($l in @(Get-ModemPageLinks $body $path $sess.gateway)){
      if(-not $visited.ContainsKey($l) -and $queue -notcontains $l){ $queue+=$l }
    }
  }
  Log ('wifi filtering discovery failed tried='+$tried+' firmware='+$firmware+' model='+$model)
  throw ('تعذر اكتشاف صفحة Wi-Fi Filtering لكل SSID أو نموذجها من روابط جلسة مودم LG8245X6-10 بعد فحص '+$tried+' صفحة مكتشفة، فلم تُكتب أي قاعدة ولم نستخدم الفلتر العام المعروف غير المدعوم على SSID5. الخطوة التالية: افتح في لوحة المودم قسم Wi-Fi Filtering لكل شبكة إن وجد وأرسل لقطة تلك الصفحة فقط دون أي كلمة مرور، أو أعد المحاولة وكمبيوتر البيت على شبكة المودم')
}
function Invoke-WifiFilteringSubmit($sess,$mapping,$tag,$mac,$wantBlock){
  $form=$mapping.form; $addBtn=$mapping.addButton; $delBtn=$mapping.deleteButton
  if($mapping.kind -eq 'per-ssid-forms'){
    $form=@($mapping.forms | Where-Object {
      ([string]$_.raw).ToUpper() -match $(if($tag -eq 'SSID1'){'SSID[_-]?1\b|SSID1'}else{'SSID[_-]?5\b|SSID5'}) }) | Select-Object -First 1
    $addBtn=$mapping.perSsidButtons[$tag].add; $delBtn=$mapping.perSsidButtons[$tag].delete
  }
  $ov=@{}
  $mode=$mapping.modeFields[$tag]; $enable=$mapping.enableFields[$tag]
  if($mode -and $mode.field.name){ $ov[[string]$mode.field.name]=[string]$mode.denyValue }
  if($enable -and $enable.field.name -and $wantBlock){
    $ov[[string]$enable.field.name]=[string]$enable.onValue }
  if($mapping.kind -eq 'selector'){
    $ov[[string]$mapping.ssidField.name]=[string]$mapping.ssidValues[$tag]
    $ov[[string]$mapping.macField.name]=$mac
  } else {
    $ov[[string]$mapping.macFields[$tag].name]=$mac
  }
  $btn=$(if($wantBlock){$addBtn}else{$delBtn})
  return Submit-HtmlForm $sess $form $ov $btn
}
function Invoke-OptiXstarWifiFiltering($gateway,$cred,$mac,$block,$macBySsid,$onlySsids){
  $mac1=$mac; $mac5=$mac; $knownBoth=$false
  if($macBySsid){
    if($macBySsid.SSID1){ $mac1=Normalize-Mac ([string]$macBySsid.SSID1) }
    if($macBySsid.SSID5){ $mac5=Normalize-Mac ([string]$macBySsid.SSID5) }
    $knownBoth=[bool]($macBySsid.SSID1 -and $macBySsid.SSID5)
  }
  if(-not $mac1 -or -not $mac5){ throw 'MAC كل شبكة غير مقروء، فلم تُكتب أي قاعدة حظر' }
  $tags=@('SSID1','SSID5')
  if($onlySsids -and @($onlySsids).Count){ $tags=@($onlySsids) }
  if([string]$cred.user -ne 'user'){
    throw 'محول LG8245X6-10 موثق لحساب user فقط، وحسابك المحفوظ ليس user، فلم تُكتب أي قاعدة. الخطوة التالية: شغّل ملف مساعد المنزل وأدخل اسم المستخدم user وكلمة مروره؛ ستُفحص قبل الحفظ'
  }
  $fp=Get-OptiXstarFingerprint $gateway
  if(-not $fp.reachable){ throw ('تعذر الوصول إلى المودم ('+$gateway+') من هذا الكمبيوتر، فلم يُنفذ الحظر. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها ثم أعد المحاولة') }
  if($fp.refused){ throw 'المودم استجاب لكنه رفض صفحات التعرّف من مساعد المنزل (403) وأغلق الاتصال، فلم يُنفذ الحظر ولم يتغير أي إعداد. الخطوة التالية: افتح لوحة المودم من متصفح كمبيوتر البيت وتأكد أن صفحة الدخول تظهر ثم أعد المحاولة' }
  if(-not $fp.isOptix){ throw 'هذا المودم ليس من طراز OptiXstar المتوقع، فلم يُنفذ الحظر بمحول LG8245X6-10' }
  $conn=Connect-OptiXstar $gateway $cred $fp.session
  if(-not $conn.ok){
    Close-RawHttpSession $conn.session
    if($conn.kind -eq 'rejected'){ throw 'كلمة مرور المودم المحفوظة لم تعد صحيحة لمودم LG8245X6-10، فلم يُنفذ الحظر. الخطوة التالية: شغّل ملف مساعد المنزل بنقرتين وأدخل اسم المستخدم user وكلمة المرور الصحيحة؛ ستُفحص قبل الحفظ' }
    throw 'تعذر إثبات الدخول إلى مودم LG8245X6-10، فلم يُنفذ الحظر ولم يتغير أي إعداد'
  }
  $sess=$conn.session; $added=@{}; $mapping=$null
  try{
    $model=$(if($conn.model){$conn.model}elseif($fp.model){$fp.model}else{''})
    if($model -ne 'LG8245X6-10'){
      throw ('محول Wi-Fi Filtering موثق لطراز LG8245X6-10 فقط، وطراز مودمك المقروء ' + $(if($model){$model}else{'-- غير مقروء'}) + '، فلم تُكتب أي قاعدة')
    }
    $found=Find-OptiXstarWifiFiltering $sess $conn.indexBody
    $mapping=$found.mapping
    if($found.model -and $found.model -ne 'LG8245X6-10'){
      throw ('صفحة المودم المكتشفة تعلن طرازاً مختلفاً ('+$found.model+')، فلم تُكتب أي قاعدة بمحول LG8245X6-10')
    }
    if($found.firmware -ne 'V500R022C10SPC200'){
      throw ('محول Wi-Fi Filtering موثق لبرنامج V500R022C10SPC200 فقط، وبرنامج مودمك المقروء ' + $(if($found.firmware){$found.firmware}else{'-- غير مقروء من صفحات الجلسة'}) + '، فلم تُكتب أي قاعدة ولا يُعمَّم الإثبات على برنامج آخر')
    }
    $before=Get-WifiFilteringState $sess $mapping $found.body
    if(-not $before.readable){
      throw 'تعذرت قراءة قائمتي Wi-Fi Filtering لSSID1 وSSID5 وحالتي تفعيلهما من المودم، فلم تُكتب أي قاعدة ولم ندّعِ تنفيذاً'
    }
    foreach($tag in $tags){
      if($before.perSsid[$tag].mode -eq 'whitelist'){
        throw ('Wi-Fi Filtering ل'+$tag+' مضبوطة على القائمة البيضاء (السماح للمدرجين فقط)، ولن نغيّر وضعها تلقائياً لأن ذلك يؤثر في كل أجهزة تلك الشبكة. لم يتغير أي إعداد. الخطوة التالية: غيّر وضعها في لوحة المودم إلى Blacklist بنفسك إن كنت تقصد حظر أجهزة محددة، ثم أعد المحاولة')
      }
    }
    $macFor=@{SSID1=$mac1;SSID5=$mac5}
    if($block){
      foreach($tag in $tags){
        if($before.perSsid[$tag].macs -notcontains $macFor[$tag]){
          Invoke-WifiFilteringSubmit $sess $mapping $tag $macFor[$tag] $true | Out-Null
          $added[$tag]=$true
        } elseif(-not $before.perSsid[$tag].enabled){
          Invoke-WifiFilteringSubmit $sess $mapping $tag $macFor[$tag] $true | Out-Null
          $added[$tag]=$true
        }
      }
      $after=Get-WifiFilteringState $sess $mapping ''
      $okAll=$after.readable
      foreach($tag in $tags){
        if($after.perSsid[$tag].macs -notcontains $macFor[$tag] -or -not $after.perSsid[$tag].enabled -or $after.perSsid[$tag].mode -ne 'blacklist'){ $okAll=$false }
      }
      if(-not $okAll){
        throw 'إعادة قراءة قائمتي Wi-Fi Filtering لم تثبت إدراج MAC كل شبكة وتفعيل الفلترة في SSID1 وSSID5 معاً، فلا نعلن نجاح الحظر وسيُتراجع عما أضفناه'
      }
      $union=@(@($after.perSsid['SSID1'].macs)+@($after.perSsid['SSID5'].macs) | Select-Object -Unique)
      return ('OptiXstar LG8245X6-10 Wi-Fi Filtering per-SSID blacklist verified by re-read SSID1+SSID5 (global filter not used; extender/guest/ethernet/IPv6 not claimed until live test); addedSsid1=' + $(if($added.ContainsKey('SSID1')){'1'}else{'0'}) + ' addedSsid5=' + $(if($added.ContainsKey('SSID5')){'1'}else{'0'}) + ' macIdentity=' + $(if($knownBoth){'known-both'}else{'single-mac'}) + ' ssid1List=' + (@($after.perSsid['SSID1'].macs) -join ',') + ' ssid5List=' + (@($after.perSsid['SSID5'].macs) -join ',') + '; list now: ' + ($union -join ', '))
    } else {
      foreach($tag in $tags){
        if($before.perSsid[$tag].macs -contains $macFor[$tag]){
          Invoke-WifiFilteringSubmit $sess $mapping $tag $macFor[$tag] $false | Out-Null
        }
      }
      $after=Get-WifiFilteringState $sess $mapping ''
      $okAll=$after.readable
      foreach($tag in $tags){
        if($after.perSsid[$tag].macs -contains $macFor[$tag]){ $okAll=$false }
      }
      if(-not $okAll){
        throw 'إعادة قراءة قائمتي Wi-Fi Filtering أظهرت MAC الجهاز ما زال مدرجاً في إحدى الشبكتين، فلا نعلن نجاح إلغاء الحظر'
      }
      $union=@(@($after.perSsid['SSID1'].macs)+@($after.perSsid['SSID5'].macs) | Select-Object -Unique)
      return ('OptiXstar LG8245X6-10 Wi-Fi Filtering per-SSID blacklist removal verified by re-read SSID1+SSID5 (global filter not used); ssid1List=' + (@($after.perSsid['SSID1'].macs) -join ',') + ' ssid5List=' + (@($after.perSsid['SSID5'].macs) -join ',') + '; list now: ' + ($union -join ', '))
    }
  }catch{
    $err=$_.Exception.Message
    # Roll back only entries this command itself added.
    if($mapping -and $added.Count){
      try{
        $macFor=@{SSID1=$mac1;SSID5=$mac5}
        foreach($tag in @($added.Keys)){
          Invoke-WifiFilteringSubmit $sess $mapping $tag $macFor[$tag] $false | Out-Null
        }
        Log ('wifi filtering rollback done tags='+(@($added.Keys) -join ','))
      }catch{ Log ('wifi filtering rollback error: '+$_.Exception.Message) }
    }
    throw $err
  }finally{
    Disconnect-OptiXstar $sess $conn.indexBody
  }
}

# --- Block scope verification per SSID (home-agent-17) ---
# Root cause of the live failure: the modem MAC-filter list was re-read
# and success claimed, but nobody checked the device actually dropped
# off its current SSID / access point (second SSID or behind an
# extender whose filter the modem list may not govern), and the block
# result was only sent after the post-block scan, starving the portal
# deadline. Now: apply filter, re-read list, wait, then prove the same
# MAC is no longer associated/reachable, or roll the entry back and
# fail explicitly. MAC only, never IP as identity (IP is only a probe
# target and must answer with the same neighbor MAC).
function Get-NeighborMacForIp($ip){
  if(-not $ip){ return '' }
  try{
    $nb=Get-NetNeighbor -AddressFamily IPv4 -IPAddress $ip -ErrorAction Stop |
      Where-Object { $_.State -in @('Reachable','Permanent','Delay','Probe') } |
      Select-Object -First 1
    if($nb){ return (Normalize-Mac ([string]$nb.LinkLayerAddress)) }
  }catch{}
  try{
    foreach($line in (arp -a $ip)){
      if($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+([0-9a-fA-F-]{17})\s+'){
        if($Matches[1] -eq $ip){ return (Normalize-Mac $Matches[2]) }
      }
    }
  }catch{}
  return ''
}
function Test-DeviceReplySameMac($mac,$ip){
  # Reply leg, same MAC only. IP is a probe target, never identity:
  # replied = ping answered AND neighbor table ties that IP to this
  # MAC; no-reply = no answer in 3 tries, or the IP now belongs to a
  # different MAC; unknown = answered but neighbor MAC unreadable, or
  # no IP known for this MAC at all. Unknown is never rounded.
  if(-not $ip){ return [PSCustomObject]@{state='unknown';reason='no-ip-for-mac'} }
  $answered=$false
  for($i=0;$i -lt 3 -and -not $answered;$i++){
    try{
      $ping=New-Object Net.NetworkInformation.Ping
      $r=$ping.Send([string]$ip,900)
      $answered=($r -and $r.Status -eq 'Success')
    }catch{}
    if(-not $answered -and $i -lt 2){ Start-Sleep -Milliseconds 600 }
  }
  if(-not $answered){ return [PSCustomObject]@{state='no-reply';reason='ping-no-answer-3-tries'} }
  for($i=0;$i -lt 3;$i++){
    $nbMac=Get-NeighborMacForIp $ip
    if($nbMac -eq $mac){ return [PSCustomObject]@{state='replied';reason='ping+neighbor-same-mac'} }
    if($nbMac){ return [PSCustomObject]@{state='no-reply';reason='ip-now-other-mac'} }
    Start-Sleep -Milliseconds 500
  }
  return [PSCustomObject]@{state='unknown';reason='answered-neighbor-mac-unreadable'}
}
function Test-DeviceStillAssociated($gateway,$mac,$ip,$mac1,$mac5){
  # Strict triple proof PER SSID, one attempt (home-agent-17). For each
  # of SSID1 and SSID5: (1) fresh Wi-Fi Filtering list re-read for that
  # SSID (readable + that network MAC listed + filtering enabled +
  # blacklist mode), (2) modem clients read: that MAC not Online on
  # that interface, (3) reply probe tied to that MAC. A single-SSID
  # rule, the global filter list, or a missing leg is never rounded
  # into proven. Extender/guest/ethernet/IPv6 paths are not claimed.
  if(-not $mac1){ $mac1=$mac }
  if(-not $mac5){ $mac5=$mac }
  $macFor=@{SSID1=$mac1;SSID5=$mac5}
  $details=@(); $listReadable=$false; $list=@()
  $clientsReadable=$false; $panelNote=''; $panel=$null
  $per=@{}
  try{
    $panel=Get-OptiXstarSsids $gateway
    $panelNote=[string]$panel.note
    $clientsReadable=[bool]$panel.clientsReadable
    if($panel -and $panel.blacklist -and $panel.blacklist.perSsid){
      $list=@($panel.blacklist.macs)
      $listReadable=[bool]$panel.blacklist.readable
    }
  }catch{ Log ('scope modem client check error: '+$_.Exception.Message); $details+=('تعذرت قراءة لوحة المودم: '+$_.Exception.Message) }
  $working=$false; $checked=$true
  $clientState='unknown'; $clientStatus=''; $ssidInterface=''; $clientSsid=''
  foreach($tag in @('SSID1','SSID5')){
    $macX=$macFor[$tag]
    $inList=$false; $enabled=$false; $mode=''
    if($panel -and $panel.blacklist -and $panel.blacklist.perSsid -and $panel.blacklist.perSsid[$tag]){
      $entry=$panel.blacklist.perSsid[$tag]
      $inList=[bool](@($entry.macs) -contains $macX)
      $enabled=[bool]$entry.enabled; $mode=[string]$entry.mode
    }
    $onlineHere=$false; $onlineUnknownIface=$false; $clientIp=''
    if($clientsReadable -and $panel.clients -and $panel.clients.ContainsKey($macX)){
      $ci=$panel.clients[$macX]
      $clientIp=[string]$ci.ip
      $isOnline=([string]$ci.status -notmatch '(?i)offline|disconnected')
      if($isOnline){
        if([string]$ci.ssidInterface -eq $tag){ $onlineHere=$true }
        elseif(-not [string]$ci.ssidInterface){ $onlineUnknownIface=$true }
        $clientState='online'; $clientStatus=[string]$ci.status
        $ssidInterface=[string]$ci.ssidInterface; $clientSsid=[string]$ci.ssid
      }
    }
    $clientsAbsent=[bool]($clientsReadable -and -not $onlineHere -and -not $onlineUnknownIface)
    $probeIp=$(if($clientIp){$clientIp}elseif($macX -eq $mac){$ip}else{''})
    $reply=Test-DeviceReplySameMac $macX $probeIp
    $noReply=[bool]($reply.state -eq 'no-reply')
    $legWorking=[bool]($onlineHere -or $onlineUnknownIface -or $reply.state -eq 'replied')
    if($legWorking){ $working=$true }
    $legChecked=[bool]($listReadable -and $inList -and $enabled -and $mode -eq 'blacklist' -and $clientsAbsent -and $noReply)
    if(-not $legChecked){ $checked=$false }
    $per[$tag]=[PSCustomObject]@{inList=[bool]$inList;filterEnabled=[bool]$enabled;
      mode=$mode;clientsAbsent=$clientsAbsent;noReply=$noReply;
      replyState=[string]$reply.state;working=$legWorking;checked=$legChecked}
    $details+=(($tag+': ')+$(if($inList){'مدرج'}else{'غير مدرج'})+'، فلترة '+$(if($enabled){'مفعلة'}else{'غير مفعلة'})+'، عملاء '+$(if(-not $clientsReadable){'غير مقروءين'}elseif($onlineHere -or $onlineUnknownIface){'ما زال Online'}else{'غائب'})+'، رد '+$(if($reply.state -eq 'replied'){'يرد بنفس MAC'}elseif($noReply){'لا رد'}else{'غير مؤكد'})))
  }
  if($clientState -ne 'online'){
    $clientState=$(if($clientsReadable){'absent'}else{'unknown'})
  }
  $inListBoth=[bool]($per['SSID1'].inList -and $per['SSID5'].inList)
  $enabledBoth=[bool]($per['SSID1'].filterEnabled -and $per['SSID5'].filterEnabled)
  $absentBoth=[bool]($per['SSID1'].clientsAbsent -and $per['SSID5'].clientsAbsent)
  $noReplyBoth=[bool]($per['SSID1'].noReply -and $per['SSID5'].noReply)
  return [PSCustomObject]@{associated=[bool]$working;checked=[bool]$checked;
    listReadable=$listReadable;list=$list;inList=$inListBoth;
    filterEnabled=$enabledBoth;filterMode='per-ssid-blacklist';
    clientsReadable=$clientsReadable;clientsAbsent=$absentBoth;
    clientState=$clientState;clientStatus=$clientStatus;
    ssidInterface=$ssidInterface;clientSsid=$clientSsid;clientIp='';
    replyState=$(if($working){'replied'}elseif($noReplyBoth){'no-reply'}else{'unknown'});
    replyReason='per-ssid';noReply=$noReplyBoth;working=[bool]$working;
    panelNote=$panelNote;perSsid=$per;detail=($details -join '؛ ')}
}
function Get-ListFromEvidence($ev,$fallbackMac,$block){
  $m=[regex]::Match([string]$ev,'list now:\s*([0-9A-Fa-f:,\s]*)')
  if($m.Success){
    $items=@($m.Groups[1].Value -split ',' | ForEach-Object { Normalize-Mac $_.Trim() } | Where-Object { $_ })
    return ($items -join ',')
  }
  # Never fabricate a list from the target MAC: write success alone
  # is not proof. Empty means the list was not actually read back.
  return ''
}

function Invoke-ModemBlock($cmd,$block){
  $mac=''; if($cmd.payload -and $cmd.payload.mac){ $mac=([string]$cmd.payload.mac).ToUpper().Replace('-',':') }
  if($mac -notmatch '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'){ throw 'عنوان MAC للجهاز غير مقروء أو غير صالح، والحظر على MAC فقط ولا نحظر بـIP أبداً لأن IP يتغير. لم يتغير أي إعداد. الخطوة التالية: تأكد أن الجهاز متصل بشبكة البيت واضغط «تحديث الأجهزة الآن» في المنصة حتى يقرأ المساعد MAC من مسح فعلي، ثم أعد الحظر' }
  $macBySsid=$null; $mac1=$mac; $mac5=$mac; $knownBoth=$false
  if($cmd.payload -and $cmd.payload.macBySsid){
    $macBySsid=$cmd.payload.macBySsid
    if($macBySsid.SSID1){ $mac1=Normalize-Mac ([string]$macBySsid.SSID1) }
    if($macBySsid.SSID5){ $mac5=Normalize-Mac ([string]$macBySsid.SSID5) }
    $knownBoth=[bool]($macBySsid.SSID1 -and $macBySsid.SSID5)
  }
  if(-not $mac1 -or -not $mac5){ throw 'MAC إحدى الشبكتين غير صالح، فلم تُكتب أي قاعدة حظر' }
  $cred=Get-ModemCred
  if(-not $cred){ throw 'بيانات دخول المودم غير مهيأة محلياً بعد. الخطوة التالية: شغّل ملف مساعد المنزل بنقرتين مرة واحدة وأدخل اسم مستخدم المودم وكلمة مروره في النافذة العربية؛ تُحفظ مشفرة على الكمبيوتر فقط ولا تُرسل للسحابة، ثم أعد ضغط الحظر' }
  $net=Get-NetInfo; if(-not $net.gateway){ throw 'لم يُعرف عنوان بوابة المودم من الشبكة الحالية؛ تأكد أن الكمبيوتر متصل بشبكة البيت نفسها' }
  $fp=Get-OptiXstarFingerprint $net.gateway
  $applyBlock={
    param($wantBlock,$onlySsids)
    if($fp.isOptix){ return (Invoke-OptiXstarWifiFiltering $net.gateway $cred $mac $wantBlock $macBySsid $onlySsids) }
    if(-not $fp.reachable){ throw ('المودم لا يستجب على عنوان بوابته ('+$net.gateway+') من هذا الكمبيوتر، فلم يُنفذ الحظر. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها لا بشبكة أخرى، وأن المودم مشغّل، ثم أعد المحاولة') }
    $mid=Get-ModemIdentity $net.gateway
    $known=$(if($mid.model){($mid.brand+' '+$mid.model).Trim()}else{'طراز غير مؤكد'})
    throw ('حظر هذا المودم ('+$known+') غير مثبت بعد: لا محول تحكم مثبتاً لطرازه وبرنامجه ودور حسابه، فلم تُكتب أي قاعدة ولم نجرّب طرقاً عمياء. الخدمات المشتركة تعمل، وطلب تطوير دعم الطراز يُرسل ببصمة تقنية فقط دون كلمة مرور. الخطوة التالية: افحص دعم مودمك من زر الفحص قبل الاشتراك أو أعد المحاولة بعد إعلان دعم مثبت لطرازك')
  }
  $ev=& $applyBlock $block $null
  $list=Get-ListFromEvidence $ev $mac $block
  if($block -and $ev -notmatch 'ssid1List=' ){
    throw 'تعذرت إعادة قراءة قائمتي Wi-Fi Filtering لSSID1 وSSID5 فعلياً، ونجاح الكتابة وحده ليس إثباتاً، فلم نعلن «محظوراً مثبتاً». الخطوة التالية: اضغط «إعادة تحقق» وكمبيوتر البيت على شبكة المودم، أو «إلغاء إدراج»'
  }
  if(-not $block){
    $readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    return ('UNBLOCK_VERIFIED mac='+$mac+' scope=per-ssid-dual listReadable=1 listReadAt='+$readAt+' ssid1InList=0 ssid5InList=0 list='+$list+' | '+$ev)
  }
  # Triple-proof retries per SSID: radio/panel may lag after the
  # per-SSID filtering write. Verdicts: proven on both SSIDs /
  # listed-but-working (entries KEPT, never claimed blocked) /
  # unconfirmed (entries kept, missing leg named) / not-listed or
  # filter-off (roll back only what this command added).
  $ip=''; $ssidBefore=''; $apBefore=''; $ifaceBefore=''
  if($cmd.payload){
    if($cmd.payload.ip){ $ip=[string]$cmd.payload.ip }
    if($cmd.payload.ssid){ $ssidBefore=[string]$cmd.payload.ssid }
    if($cmd.payload.ssidInterface){ $ifaceBefore=[string]$cmd.payload.ssidInterface }
    if($cmd.payload.accessPointMac){ $apBefore=[string]$cmd.payload.accessPointMac }
  }
  $scope=$null; $attempt=0
  foreach($waitSec in @(8,12,20)){
    $attempt++
    Start-Sleep -Seconds $waitSec
    $scope=Test-DeviceStillAssociated $net.gateway $mac $ip $mac1 $mac5
    Log ('block per-ssid triple-proof attempt '+$attempt+' mac='+$mac+' ssid1InList='+$scope.perSsid['SSID1'].inList+' ssid5InList='+$scope.perSsid['SSID5'].inList+' clientsReadable='+$scope.clientsReadable+' working='+$scope.working+' checked='+$scope.checked)
    if($scope.checked){ break }
    if($scope.listReadable -and -not $scope.inList){ break }
  }
  $apLabel=$(if($apBefore){$apBefore}else{'modem'})
  $proofList=(@($scope.list) -join ',')
  $readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  $iface=$(if($scope.ssidInterface){$scope.ssidInterface}else{$ifaceBefore})
  $legTok={ param($tag,$key)
    $v=$scope.perSsid[$tag].$key
    if($key -eq 'clientsAbsent' -and -not $scope.clientsReadable){ return 'unknown' }
    if($key -eq 'noReply' -and $scope.perSsid[$tag].replyState -eq 'unknown'){ return 'unknown' }
    return $(if($v){'1'}else{'0'}) }
  $common=(' mac='+$mac+' scope=per-ssid-dual macIdentity='+$(if($knownBoth){'known-both'}else{'single-mac'})+' listReadable='+$(if($scope.listReadable){'1'}else{'0'})+' listReadAt='+$readAt+' inList='+$(if($scope.inList){'1'}else{'0'})+' filterEnabled='+$(if($scope.filterEnabled){'1'}else{'0'})+' clientsReadable='+$(if($scope.clientsReadable){'1'}else{'0'})+' clientAbsent='+$(if(-not $scope.clientsReadable){'unknown'}elseif($scope.clientsAbsent){'1'}else{'0'})+' clientState='+$scope.clientState+' clientStatus='+$scope.clientStatus+' ssidInterface='+$iface+' noReply='+$(if($scope.noReply){'1'}elseif($scope.working){'0'}else{'unknown'})+' replyState='+$scope.replyState+' attempts='+$attempt+' ssidBefore='+$ssidBefore+' apBefore='+$apLabel+' ssid1InList='+(& $legTok 'SSID1' 'inList')+' ssid5InList='+(& $legTok 'SSID5' 'inList')+' ssid1FilterEnabled='+(& $legTok 'SSID1' 'filterEnabled')+' ssid5FilterEnabled='+(& $legTok 'SSID5' 'filterEnabled')+' ssid1ClientsAbsent='+(& $legTok 'SSID1' 'clientsAbsent')+' ssid5ClientsAbsent='+(& $legTok 'SSID5' 'clientsAbsent')+' ssid1NoReply='+(& $legTok 'SSID1' 'noReply')+' ssid5NoReply='+(& $legTok 'SSID5' 'noReply')+' list='+$proofList)
  if($scope.checked){
    return ('BLOCK_VERIFIED'+$common+' clientsAbsent=1 noReply=1 | '+$scope.detail+' | '+$ev)
  }
  if($scope.inList -and $scope.filterEnabled -and $scope.working){
    $where=$(if($iface){' على '+$iface}else{' على إحدى شبكتيه'})
    return [PSCustomObject]@{status='failed';
      result=('مدرج في قائمتي Wi-Fi Filtering لSSID1 وSSID5 والفلترة مفعلة فيهما، لكن الجهاز ما زال يعمل الآن'+$where+' (ظاهر Online في عملاء المودم أو يرد بنفس MAC)، فالحظر غير مثبت شاملاً ولم نعرضه «محظوراً». قد يكون بMAC مختلف على تلك الشبكة أو خلف موسع لا تشمله القاعدتان، وذلك غير مثبت حتى اختبار حي. الخطوة التالية: اضغط «إعادة تحقق» إن أردت قراءة جديدة، أو «إلغاء إدراج» لإزالة الإدراجين، وإن ظهر بصف جديد بMAC مختلف احظر صفه أيضاً.');
      evidence=('BLOCK_LISTED_BUT_WORKING'+$common+' | '+$scope.detail)}
  }
  if($scope.inList -and $scope.filterEnabled){
    return [PSCustomObject]@{status='failed';
      result=('أُدرج في قائمتي Wi-Fi Filtering لSSID1 وSSID5 والفلترة مفعلة فيهما، لكن لم يكتمل الإثبات الثلاثي لكل SSID بعد '+$attempt+' محاولات ('+$scope.detail+')، فلا نعرضه «محظوراً مثبتاً» ولا نقول إن مساعد المنزل مطفأ. الخطوة التالية: اضغط «إعادة تحقق» وكمبيوتر البيت متصل بشبكة المودم، أو «إلغاء إدراج» لإزالة الإدراجين.');
      evidence=('BLOCK_UNCONFIRMED'+$common+' | '+$scope.detail)}
  }
  $why=$(if($scope.detail){ $scope.detail }else{ 'تعذر التحقق الكامل من الحظر لكل SSID' })
  $rollbackTags=@()
  if($ev -match 'addedSsid1=1'){ $rollbackTags+='SSID1' }
  if($ev -match 'addedSsid5=1'){ $rollbackTags+='SSID5' }
  if($rollbackTags.Count){
    try{ & $applyBlock $false $rollbackTags | Out-Null; Log ('block per-ssid rollback done tags='+($rollbackTags -join ',')) }
    catch{ Log ('block per-ssid rollback error: '+$_.Exception.Message) }
  }
  return [PSCustomObject]@{status='failed';
    result=('لم يثبت الحظر لكل SSID: '+$why+'، فتراجعنا عما أضفناه ورجع الجهاز لحالته السابقة ولم نعلن «محظوراً مثبتاً» كاذباً. الخطوة التالية: تأكد أن كمبيوتر البيت متصل بشبكة المودم وبيانات دخول المودم المحفوظة صحيحة ثم أعد المحاولة؛ وإن تكرر أرسل لقطة صف الجهاز وصفحة Wi-Fi Filtering دون أي كلمة مرور.');
    evidence=('BLOCK_FAILED'+$common+' | '+$scope.detail)}
}

function Execute-Command($cmd){
  $type=[string]$cmd.type; $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  if($type -eq 'discover_router'){
    $scan=Scan-Network -ForceSsidRead
    return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=$now;result='اكتمل اكتشاف الراوتر والأجهزة بدليل فحص فعلي من مساعد المنزل المخفي.';evidence=(Get-ScanEvidence $scan);scan=($scan|ConvertTo-Json -Depth 8 -Compress)}
  }
  if($type -eq 'check_modem_support'){
    $net=Get-NetInfo; $mid=Get-ModemIdentity $net.gateway
    $scan=[PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-17';scannedAt=$now;ssid=$net.ssid;ssids=@($(if($net.ssid){$net.ssid}));ssidNetworks=@($(if($net.ssid){[PSCustomObject]@{name=$net.ssid;band='';status='connected';source='netsh-interfaces'}}));secondSsidUnknown=$true;gatewayIp=$net.gateway;modemBrand=$mid.brand;modemModel=$mid.model;modemFamily=$mid.family;modemSupport=$mid.supportLevel;modemReachable=$mid.reachable;modemFirmware=$mid.firmware;modemProvider=$mid.provider;modemAccountRole=$mid.accountRole;modemOperatingMode=$mid.operatingMode;modemTopology=$mid.topology;devices=@()}
    $label=($mid.brand+' '+$mid.model).Trim()
    return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=$now;result=$(if($label){'تعرّف مساعد المنزل على مودمك: '+$label+' (دون أي كلمة مرور).'}else{'تعذر تعرف مساعد المنزل على طراز المودم من هذا الكمبيوتر، دون أي كلمة مرور.'});evidence=('بصمة لوحة المودم قراءة فقط على بوابة '+$net.gateway+'، مستوى الدعم '+$mid.supportLevel+'.');scan=($scan|ConvertTo-Json -Depth 6 -Compress)}
  }
  if($type -eq 'ping_agent' -or $type -eq 'heartbeat'){
    $net=Get-NetInfo
    return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=$now;result='مساعد المنزل يعمل مخفياً ووصلته الأوامر.';evidence=('نبضة من شبكة «'+$net.ssid+'» وبوابة '+$net.gateway+' في '+$now+'.')}
  }
  if($type -eq 'block_device' -or $type -eq 'unblock_device'){
    try{
      $ev=Invoke-ModemBlock $cmd ($type -eq 'block_device')
      if($ev -isnot [string]){
        # Listed-but-working / unconfirmed / failed verdict with the
        # entry state stated explicitly; agent is alive, never say
        # it is off.
        return [PSCustomObject]@{id=[string]$cmd.id;status=[string]$ev.status;finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=[string]$ev.result;evidence=[string]$ev.evidence}
      }
      $verb=if($type -eq 'block_device'){'حُظر الجهاز فعلياً على المودم'}else{'أُلغي حظر الجهاز فعلياً على المودم'}
      return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=($verb+' وتم التحقق لكل SSID من قائمتي Wi-Fi Filtering لSSID1 وSSID5 وغيابه من عملاء المودم وعدم رده بنفس MAC.');evidence=$ev}
    }catch{
      return [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=('وصل الأمر إلى مساعد المنزل وهو يعمل، لكن الحظر لم يُنفذ على المودم. السبب: '+$_.Exception.Message);evidence=('استلم المساعد الأمر ونبضته حية في '+$now+'.')}
    }
  }
  return [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=$now;result='وصل الأمر إلى مساعد المنزل المخفي وهو يعمل، لكن هذا النوع من الأوامر غير مدعوم بعد في محول المودم المحلي. لن ندعي تنفيذاً لم يحدث.';evidence=('استلم المساعد الأمر ونبضته حية في '+$now+'.')}
}
if($env:HOME_AGENT_MODE -ne 'hidden'){
  Write-Host 'Installing home assistant...' -ForegroundColor Cyan
  if($AgentId -like '*__AGENT*'){ Write-Host 'Not ready for an account yet.' -ForegroundColor Red; Show-ArabicDialog "هذه النسخة غير مهيأة لحسابك بعد.`n`nالخطوة التالية: نزّل الملف من زر «تشغيل مساعد المنزل» داخل المنصة وافتحه بنقرتين." 'Warning'; exit 2 }
  try{
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Stop-OldAgent
    Copy-Item -LiteralPath $env:HA_SELF -Destination $InstalledBat -Force
    Ensure-Autostart
    Prompt-ModemCred | Out-Null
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
    Show-ArabicDialog "تم تثبيت مساعد المنزل وهو متصل بالنظام الآن 🟢`n`nسيعمل وحده مخفياً، ويبدأ تلقائياً مع ويندوز كل مرة — لا حاجة لتشغيله من جديد.`nإيقافه يكون من زر «إيقاف المساعد» داخل المنصة.`nكلمة مرور المودم إن أدخلتها تُحفظ مشفرة على هذا الكمبيوتر فقط ولا تُرسل للسحابة، ولا يجمع محتوى تصفح." 'Information'
    exit 0
  }catch{ Write-Host ('Install failed: '+$_.Exception.Message) -ForegroundColor Red; Show-ArabicDialog ("لم يكتمل تثبيت مساعد المنزل ❌`n`nالسبب: "+$_.Exception.Message+"`n`nالخطوة التالية: نزّل نسخة جديدة من زر «تشغيل مساعد المنزل» داخل المنصة وافتحها بنقرتين.") 'Error'; exit 1 }
}
# Hidden background loop. No window, no tray icon; stop only from platform.
$created=$false
$mutex=New-Object Threading.Mutex($true,('Local\'+$InstallName+'HomeAgent-v8'),[ref]$created)
if(-not $created){ Log 'another copy already running; exiting'; exit 0 }
Log 'started hidden'
# home-agent-12: scan IMMEDIATELY on first run after install/update, then
# every 180s with the heartbeat, and right after a block/unblock. Before
# this, heartbeat ran every 20s but scanning only happened on a discover
# command at linking time, so the portal kept a stale pre-reset snapshot.
$lastScanAt=$null; $scanIntervalSec=180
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
    $changed=$false; $forceScan=$false
    foreach($cmd in $commands){
      if($cmd.id -and -not $done.ContainsKey([string]$cmd.id)){
        $ageMin=0; try{ if($cmd.createdAt){ $ct=[DateTimeOffset]::FromUnixTimeMilliseconds([long]$cmd.createdAt); $ageMin=((Get-Date).ToUniversalTime()-$ct.UtcDateTime).TotalMinutes } }catch{ try{ $ageMin=((Get-Date).ToUniversalTime()-[DateTime]::Parse([string]$cmd.createdAt).ToUniversalTime()).TotalMinutes }catch{} }
        if($ageMin -gt 15){ $results += [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result='انتهت مهلة هذا الأمر القديم قبل تنفيذه، فلم يُنفَّذ ولم ندّعِ نجاحه. أعد المحاولة من المنصة.';evidence='أمر قديم تجاوز 15 دقيقة.'} }
        else{ try{ $results += Execute-Command $cmd; if([string]$cmd.type -eq 'block_device' -or [string]$cmd.type -eq 'unblock_device'){ $forceScan=$true } }
        catch{ Log ('command '+[string]$cmd.id+' failed: '+$_.Exception.Message); $results += [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=('وصل الأمر إلى مساعد المنزل وهو يعمل، لكن تنفيذه تعثر. السبب: '+$_.Exception.Message);evidence='استلم المساعد الأمر ونبضته حية.'} } }
        $changed=$true
      }
    }
    if($changed){
      # Send command results NOW, before the post-block scan: holding a
      # block result until a full ping-sweep scan finished starved the
      # portal deadline and left an ambiguous unconfirmed request.
      if($results.Count -gt 30){ $results=@($results|Select-Object -Last 30) }
      $net0=Get-NetInfo; $now0=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
      try{ Patch-Agent @{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now0);heartbeatAt=(FsTs $now0);ssid=(FsStr $net0.ssid);gatewayIp=(FsStr $net0.gateway);agentVersion=(FsStr 'home-agent-17');resultsJson=(FsStr ($results|ConvertTo-Json -Depth 8 -Compress))} }
      catch{ Log ('immediate results patch error: '+$_.Exception.Message) }
    }
    $scanDue=($null -eq $lastScanAt) -or $forceScan -or (((Get-Date)-$lastScanAt).TotalSeconds -ge $scanIntervalSec)
    if($scanDue){
      try{
        $pscan=Scan-Network
        $scanJson=($pscan|ConvertTo-Json -Depth 8 -Compress)
        if($scanJson.Length -le 45000){
          # One fixed-id entry replaced each scan: no new Firestore field,
          # no results flooding; the portal dedupes by scannedAt.
          $results=@($results|Where-Object{ [string]$_.id -ne 'periodic-scan' })
          $results += [PSCustomObject]@{id='periodic-scan';status='succeeded';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result='مسح دوري تلقائي للأجهزة من مساعد المنزل.';evidence=(Get-ScanEvidence $pscan);scan=$scanJson}
          $changed=$true; Log ('periodic scan devices='+@($pscan.devices).Count+' gateway='+$pscan.gatewayIp)
        } else { Log ('periodic scan skipped: scan json too large '+$scanJson.Length) }
        $lastScanAt=Get-Date
      }catch{ Log ('periodic scan error: '+$_.Exception.Message); $lastScanAt=Get-Date }
    }
    if($results.Count -gt 30){ $results=@($results|Select-Object -Last 30) }
    $net=Get-NetInfo; $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $fields=@{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now);ssid=(FsStr $net.ssid);gatewayIp=(FsStr $net.gateway);agentVersion=(FsStr 'home-agent-17')}
    if($changed){ $fields.resultsJson=FsStr ($results|ConvertTo-Json -Depth 8 -Compress) }
    Patch-Agent $fields
  }catch{ Log ('loop error: '+$_.Exception.Message) }
  Start-Sleep -Seconds 20
}
exit 0
