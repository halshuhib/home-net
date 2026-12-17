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
  # Presence evidence (home-agent-16): explicit reply / confirmed modem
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
  return [PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-16';modemBrand=$mid.brand;modemModel=$mid.model;modemFamily=$mid.family;modemSupport=$mid.supportLevel;modemReachable=$mid.reachable;scannedAt=$scannedAt;ssid=$net.ssid;ssids=@($ssidInfo.ssids);ssidNetworks=@($ssidInfo.networks);secondSsidUnknown=[bool]$ssidInfo.secondSsidUnknown;ssidNote=[string]$ssidInfo.note;modemClientsReadable=[bool]$ssidInfo.clientsReadable;modemBlacklist=$ssidInfo.blacklist;gatewayIp=$net.gateway;gatewayMac=$(if($gw){$gw.mac}else{''});myIp=$net.myIp;prefixLength=[int]$net.prefixLength;subnet=$subnet;scanDiagnostic=$diag;devices=@($devices)}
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
    # Re-read the MAC-filter/blacklist list in the same session so a
    # stored block proof can be revalidated (or invalidated) by every
    # scan. Unreadable is explicit, never treated as listed/proven.
    $blacklist=[PSCustomObject]@{readable=$false;macs=@();enabled=$false;mode='';readAt='';reason='macfilter-unread'}
    try{
      $mf=Get-OptiXstarMacFilterState $sess
      $blMacs=@($mf.entries | ForEach-Object { Normalize-Mac ([string]$_.mac) } | Where-Object { $_ })
      $blacklist=[PSCustomObject]@{readable=$true;macs=@($blMacs);enabled=[bool]$mf.enabled;mode=[string]$mf.mode;readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');reason=''}
      foreach($k in @($clients.Keys)){
        $clients[$k].blacklistState=$(if($blMacs -contains $k){'listed'}else{'not-listed'})
      }
    }catch{ Log ('macfilter re-read error: '+(($_.Exception.Message -replace '\s+',' ').Substring(0,[Math]::Min(80,($_.Exception.Message).Length)))) }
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
  if($conn.ok){
    Disconnect-OptiXstar $conn.session $conn.indexBody
    return [PSCustomObject]@{ok=$true;kind='ok';model=$model;detail=$conn.detail;message=('✅ نجح الدخول إلى مودم '+$model+'، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط. الحظر لهذا الطراز لا يُعلن ناجحاً إلا بعد إعادة قراءة قائمة فلترة MAC من المودم نفسه عند أول أمر حظر؛ إن لم تتحها صلاحية حسابك فسنعلن ذلك صراحة دون ادعاء نجاح.')}
  }
  Close-RawHttpSession $conn.session
  return [PSCustomObject]@{ok=$false;kind=$conn.kind;model=$model;detail=$conn.detail}
}
function Test-HuaweiLogin($gateway,$cred){
  # Real login attempt only; changes no modem setting. 'rejected' is returned
  # only when the Huawei HiLink endpoint recognised the request and refused
  # the credentials, so a wrong password is reported as wrong, not unknown.
  $base='http://'+$gateway; $sess=New-Object Microsoft.PowerShell.Commands.WebRequestSession
  try{ $tokInfo=Invoke-RestMethod -Uri ($base+'/api/webserver/SesTokInfo') -WebSession $sess -TimeoutSec 6 -ErrorAction Stop }catch{ return [PSCustomObject]@{ok=$false;kind='unknown';detail=$_.Exception.Message} }
  $token=[string]$tokInfo.response.TokInfo
  if(-not $token){ return [PSCustomObject]@{ok=$false;kind='unknown';detail='no Huawei token'} }
  $pwd=B64 (Sha256Hex ($cred.user + (B64 (Sha256Hex $cred.pass)) + $token))
  $userXml=[Security.SecurityElement]::Escape($cred.user)
  $loginXml='<?xml version="1.0" encoding="UTF-8"?><request><Username>'+$userXml+'</Username><Password>'+$pwd+'</Password><password_type>4</password_type></request>'
  try{ $lr=Invoke-RestMethod -Method Post -Uri ($base+'/api/user/login') -Body $loginXml -ContentType 'text/xml' -WebSession $sess -Headers @{'__RequestVerificationToken'=$token} -TimeoutSec 6 -ErrorAction Stop }catch{ return [PSCustomObject]@{ok=$false;kind='unknown';detail=$_.Exception.Message} }
  if([string]$lr.response -eq 'OK'){ return [PSCustomObject]@{ok=$true;kind='ok';detail='Huawei HiLink login verified'} }
  return [PSCustomObject]@{ok=$false;kind='rejected';detail='Huawei login rejected'}
}
function Test-ZteLogin($gateway,$cred){
  # Real login attempt only; changes no modem setting. 'rejected' only when
  # the ZTE goform endpoint answered with a login result refusing entry.
  $base='http://'+$gateway; $sess=New-Object Microsoft.PowerShell.Commands.WebRequestSession
  $headers=@{Referer=($base+'/')}
  $ld=''; $ldSeen=$false
  try{ $g=Invoke-RestMethod -Uri ($base+'/goform/goform_get_cmd_process?isTest=false&cmd=LD') -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop; $ld=[string]$g.LD; $ldSeen=($null -ne $g.PSObject.Properties['LD']) }catch{}
  $passEnc=if($ld){ Sha256Hex ((Sha256Hex $cred.pass)+$ld) }else{ B64 $cred.pass }
  try{ $login=Invoke-RestMethod -Method Post -Uri ($base+'/goform/goform_set_cmd_process') -Body @{isTest='false';goformId='LOGIN';password=$passEnc} -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop }catch{ return [PSCustomObject]@{ok=$false;kind='unknown';detail=$_.Exception.Message} }
  if($null -eq $login.PSObject.Properties['result']){ return [PSCustomObject]@{ok=$false;kind='unknown';detail='no ZTE login result'} }
  if([string]$login.result -eq '0' -or [string]$login.result -eq 'success'){ return [PSCustomObject]@{ok=$true;kind='ok';detail='ZTE login verified'} }
  if($ldSeen -or [string]$login.result){ return [PSCustomObject]@{ok=$false;kind='rejected';detail='ZTE login rejected'} }
  return [PSCustomObject]@{ok=$false;kind='unknown';detail='ZTE login unrecognised'}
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
  $h=Test-HuaweiLogin $net.gateway $cred
  if($h.ok -or $h.kind -eq 'rejected'){ return $h }
  $z=Test-ZteLogin $net.gateway $cred
  if($z.ok -or $z.kind -eq 'rejected'){ return $z }
  Log ('modem login check unknown: huawei='+$h.detail+' zte='+$z.detail)
  return [PSCustomObject]@{ok=$false;kind='unsupported';message=('⚠️ استجاب جهاز البوابة ('+$net.gateway+') لكن طرازه غير مدعوم بعد في مساعد المنزل، فلم نتحقق من كلمة المرور ولم تُحفظ ولا نقول إنها خاطئة. أرسل اسم الطراز كما يظهر في لوحة المودم أو ملصقه دون أي كلمة مرور لنضيف دعمه، أو تخطَّ الآن.')}
}
$script:IdentityCache=$null; $script:IdentityCacheAt=$null; $script:IdentityCacheGateway=''
function Get-ModemIdentity($gateway){
  if($script:IdentityCache -and $script:IdentityCacheGateway -eq [string]$gateway -and $script:IdentityCacheAt -and ((Get-Date)-$script:IdentityCacheAt).TotalSeconds -lt 1800){
    return $script:IdentityCache
  }
  # Read-only modem identity for the support loop: brand/model/family/gateway
  # and support level only. Never sends or returns a username or password,
  # SSID, MAC address, or browsing content.
  $id=[PSCustomObject]@{brand='';model='';family='';gateway=[string]$gateway;supportLevel='unknown';reachable=$false}
  if(-not $gateway){ $id.supportLevel='unreachable'; return $id }
  $fp=Get-OptiXstarFingerprint $gateway
  Log ('modem identity fingerprint diag: '+($fp.diagnostics -join ' | '))
  if($fp.isOptix){
    $id.brand='Huawei'; $id.model=$(if($fp.model){$fp.model}else{'OptiXstar'})
    $id.family='OptiXstar'; $id.supportLevel='partial'; $id.reachable=$true
    Close-RawHttpSession $fp.session; $script:IdentityCache=$id; $script:IdentityCacheAt=Get-Date; $script:IdentityCacheGateway=[string]$gateway; return $id
  }
  if($fp.refused){ $id.supportLevel='refused'; $id.reachable=$true; return $id }
  if(-not $fp.reachable){ $id.supportLevel='unreachable'; return $id }
  $id.reachable=$true; $body=[string]$fp.body
  foreach($path in @('/','/html/home.html')){
    if($body -match '(H155-381|H122-373|H112-372|H158-381|B535-235|B618s-22d|MC888|MC801A|F660|NX510v|Archer [A-Z0-9]+|Deco [A-Z0-9]+|G-2425G-A|Beacon 3|RT-AX[0-9]+U)'){ $id.model=$Matches[1]; break }
    try{ $r=Invoke-WebRequest -Uri ('http://'+$gateway+$path) -UseBasicParsing -TimeoutSec 4 -MaximumRedirection 3; $body=[string]$r.Content }catch{ continue }
  }
  if($body -match '(H155-381|H122-373|H112-372|H158-381|B535-235|B618s-22d|MC888|MC801A|F660|NX510v|Archer [A-Z0-9]+|Deco [A-Z0-9]+|G-2425G-A|Beacon 3|RT-AX[0-9]+U)'){ $id.model=$Matches[1] }
  if($body -match '(?i)huawei|brovi|hilink'){ $id.brand='Huawei'; $id.family='HiLink' }
  elseif($body -match '(?i)zte|goform'){ $id.brand='ZTE'; $id.family='ZTE goform' }
  elseif($body -match '(?i)tp-link|tplink'){ $id.brand='TP-Link' }
  elseif($body -match '(?i)nokia'){ $id.brand='Nokia' }
  elseif($body -match '(?i)netgear'){ $id.brand='Netgear' }
  elseif($body -match '(?i)asus'){ $id.brand='ASUS' }
  if($id.model -in @('H155-381','H122-373','H112-372')){ $id.supportLevel='full' }
  elseif($id.model){ $id.supportLevel='unsupported' }
  $script:IdentityCache=$id; $script:IdentityCacheAt=Get-Date; $script:IdentityCacheGateway=[string]$gateway
  return $id
}
function Get-OptiXstarMacFilterState($sess){
  $r=Invoke-RawHttp $sess 'GET' '/html/bbsp/macfilter/macfilter.asp' $null $sess.cookie ('http://'+$sess.gateway+'/index.asp')
  $body=[string]$r.body
  if($r.status -ne 200 -or $body -match 'txt_Username|txt_Password' -or $body -notmatch 'enableFilter' -or $body -notmatch 'hwonttoken'){
    throw 'نجح الدخول إلى مودم LG8245X6-10، لكن صفحة فلترة MAC غير متاحة لحسابك الحالي أو غير مثبتة لهذا الطراز، فلم يتغير أي إعداد ولم ندّعِ تنفيذ الحظر. الخطوة التالية: افتح في لوحة المودم Advanced ثم Security ثم Wi-Fi MAC Filtering إن وجدت، وأرسل لقطة تلك الصفحة فقط دون أي كلمة مرور'
  }
  $enabled=$false; if($body -match "var enableFilter = '(\d)'"){ $enabled=($Matches[1] -eq '1') }
  $mode='0'; if($body -match "var Mode = '(\d)'"){ $mode=$Matches[1] }
  $token=''; if($body -match 'id="hwonttoken"\s+value="([0-9a-fA-F]+)"'){ $token=$Matches[1] }
  $entries=@()
  foreach($m in [regex]::Matches($body,'stMacFilter\(([^)]*)\)')){
    $parts=@([regex]::Matches($m.Groups[1].Value,'"((?:[^"\\]|\\.)*)"') | ForEach-Object { $_.Groups[1].Value -replace '\\x2d','-' -replace '\\x3a',':' })
    if($parts.Count -ge 2){ $entries += [PSCustomObject]@{domain=$parts[0];mac=$parts[1].ToUpper()} }
  }
  return [PSCustomObject]@{enabled=$enabled;mode=$mode;token=$token;entries=$entries;body=$body}
}
function Invoke-OptiXstarMacFilter($gateway,$cred,$mac,$block){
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
  $sess=$conn.session; $added=$false; $enabledByUs=$false; $origEnabled=$false
  try{
    $st=Get-OptiXstarMacFilterState $sess; $origEnabled=$st.enabled
    if($st.mode -eq '1'){ throw 'فلترة MAC في المودم مضبوطة على القائمة البيضاء (السماح للمدرجين فقط)، ولن نغيّر وضعها تلقائياً لأن ذلك يؤثر في كل أجهزة البيت. لم يتغير أي إعداد. الخطوة التالية: غيّر وضع الفلترة في لوحة المودم إلى Blacklist بنفسك إن كنت تقصد حظر أجهزة محددة، ثم أعد المحاولة' }
    $entry=$st.entries | Where-Object { $_.mac -eq $mac } | Select-Object -First 1
    if($block){
      if(-not $entry){
        $form='x.SourceMACAddress='+[Uri]::EscapeDataString($mac)+'&x.DeviceAlias=&x.X_HW_Token='+$st.token
        Invoke-RawHttp $sess 'POST' '/html/bbsp/macfilter/add.cgi?x=InternetGatewayDevice.X_HW_Security.MacFilter&RequestFile=html/bbsp/macfilter/macfilter.asp' $form $sess.cookie ('http://'+$gateway+'/html/bbsp/macfilter/macfilter.asp') | Out-Null
        $added=$true
        $st=Get-OptiXstarMacFilterState $sess
        $entry=$st.entries | Where-Object { $_.mac -eq $mac } | Select-Object -First 1
        if(-not $entry){ throw 'المودم لم يُظهر الجهاز في قائمة فلترة MAC بعد الإضافة، فلا نعلن نجاح الحظر' }
      }
      if(-not $st.enabled){
        $form='x.MacFilterRight=1&x.MacFilterPolicy=0&x.X_HW_Token='+$st.token
        Invoke-RawHttp $sess 'POST' '/html/bbsp/macfilter/set.cgi?x=InternetGatewayDevice.X_HW_Security&RequestFile=html/bbsp/macfilter/macfilter.asp' $form $sess.cookie ('http://'+$gateway+'/html/bbsp/macfilter/macfilter.asp') | Out-Null
        $enabledByUs=$true
      }
      $chk=Get-OptiXstarMacFilterState $sess
      $okEntry=$chk.entries | Where-Object { $_.mac -eq $mac } | Select-Object -First 1
      if(-not $chk.enabled -or $chk.mode -ne '0' -or -not $okEntry){ throw 'إعادة قراءة قائمة المودم لم تثبت الحظر (الفلترة مفعلة وقائمة سوداء والجهاز مدرج)، فلا نعلن نجاحه' }
      $list=@($chk.entries | ForEach-Object { $_.mac })
      return 'OptiXstar LG8245X6-10 MAC blacklist verified on modem single MAC-filter list (no SSID/extender parameter in modem add form; both-SSID and behind-extender coverage not claimed until live test, and a separate extender filter if any is not claimed); list now: '+($list -join ', ')
    }else{
      # Delete EVERY entry for this MAC (fresh state/token each time), so
      # if the firmware ever keeps per-SSID/per-node entries none remains.
      $guard=0
      while($guard -lt 8){
        $guard++
        $st=Get-OptiXstarMacFilterState $sess
        $entry=$st.entries | Where-Object { $_.mac -eq $mac } | Select-Object -First 1
        if(-not $entry){ break }
        $form=[Uri]::EscapeDataString($entry.domain)+'=&x.X_HW_Token='+$st.token
        Invoke-RawHttp $sess 'POST' '/html/bbsp/macfilter/del.cgi?x=InternetGatewayDevice.X_HW_Security.MacFilter&RequestFile=html/bbsp/macfilter/macfilter.asp' $form $sess.cookie ('http://'+$gateway+'/html/bbsp/macfilter/macfilter.asp') | Out-Null
      }
      $chk=Get-OptiXstarMacFilterState $sess
      if($chk.entries | Where-Object { $_.mac -eq $mac }){ throw 'إعادة قراءة قائمة المودم أظهرت الجهاز ما زال مدرجاً، فلا نعلن نجاح إلغاء الحظر' }
      $list=@($chk.entries | ForEach-Object { $_.mac })
      return 'OptiXstar LG8245X6-10 MAC blacklist removal verified on modem (all matching entries removed from the single MAC-filter list; no SSID/extender parameter in modem form, so a separate extender filter if any is not claimed); list now: '+($list -join ', ')
    }
  }catch{
    $err=$_.Exception.Message
    # Roll back only what this command itself changed.
    try{
      if($added -or $enabledByUs){
        $st2=Get-OptiXstarMacFilterState $sess
        $e2=$st2.entries | Where-Object { $_.mac -eq $mac } | Select-Object -First 1
        if($added -and $e2){
          $form=[Uri]::EscapeDataString($e2.domain)+'=&x.X_HW_Token='+$st2.token
          Invoke-RawHttp $sess 'POST' '/html/bbsp/macfilter/del.cgi?x=InternetGatewayDevice.X_HW_Security.MacFilter&RequestFile=html/bbsp/macfilter/macfilter.asp' $form $sess.cookie ('http://'+$gateway+'/html/bbsp/macfilter/macfilter.asp') | Out-Null
          $st2=Get-OptiXstarMacFilterState $sess
        }
        if($enabledByUs -and -not $origEnabled){
          $form='x.MacFilterRight=0&x.MacFilterPolicy=0&x.X_HW_Token='+$st2.token
          Invoke-RawHttp $sess 'POST' '/html/bbsp/macfilter/set.cgi?x=InternetGatewayDevice.X_HW_Security&RequestFile=html/bbsp/macfilter/macfilter.asp' $form $sess.cookie ('http://'+$gateway+'/html/bbsp/macfilter/macfilter.asp') | Out-Null
        }
      }
    }catch{ Log ('optixstar rollback error: '+$_.Exception.Message) }
    throw $err
  }finally{
    Disconnect-OptiXstar $sess $conn.indexBody
  }
}
function Invoke-HuaweiMacFilter($gateway,$cred,$mac,$block){
  $base='http://'+$gateway; $sess=New-Object Microsoft.PowerShell.Commands.WebRequestSession
  $tokInfo=Invoke-RestMethod -Uri ($base+'/api/webserver/SesTokInfo') -WebSession $sess -TimeoutSec 6 -ErrorAction Stop
  $token=[string]$tokInfo.response.TokInfo
  $pwd=B64 (Sha256Hex ($cred.user + (B64 (Sha256Hex $cred.pass)) + $token))
  $loginXml='<?xml version="1.0" encoding="UTF-8"?><request><Username>'+$cred.user+'</Username><Password>'+$pwd+'</Password><password_type>4</password_type></request>'
  $lr=Invoke-RestMethod -Method Post -Uri ($base+'/api/user/login') -Body $loginXml -ContentType 'text/xml' -WebSession $sess -Headers @{'__RequestVerificationToken'=$token} -TimeoutSec 6 -ErrorAction Stop
  if([string]$lr.response -ne 'OK'){ throw 'Huawei login rejected' }
  $tokInfo=Invoke-RestMethod -Uri ($base+'/api/webserver/SesTokInfo') -WebSession $sess -TimeoutSec 6 -ErrorAction Stop
  $token=[string]$tokInfo.response.TokInfo
  $cur=Invoke-RestMethod -Uri ($base+'/api/wlan/mac-filter') -WebSession $sess -TimeoutSec 6 -ErrorAction Stop
  $macs=@(); for($i=0;$i -lt 10;$i++){ $v=[string]$cur.response.('WifiMacFilterMac'+$i); if($v){$macs+=$v.ToUpper()} }
  if($block){ if($macs -notcontains $mac){ if($macs.Count -ge 10){throw 'Huawei MAC filter list is full (10)'}; $macs+=$mac } }
  else{ $macs=@($macs | Where-Object { $_ -ne $mac }) }
  $status=if($macs.Count -gt 0){2}else{0}
  $slots=''; for($i=0;$i -lt 10;$i++){ $v=if($i -lt $macs.Count){$macs[$i]}else{''}; $slots+='<WifiMacFilterMac'+$i+'>'+$v+'</WifiMacFilterMac'+$i+'>' }
  $xml='<?xml version="1.0" encoding="UTF-8"?><request><WifiMacFilterStatus>'+$status+'</WifiMacFilterStatus>'+$slots+'</request>'
  $pr=Invoke-RestMethod -Method Post -Uri ($base+'/api/wlan/mac-filter') -Body $xml -ContentType 'text/xml' -WebSession $sess -Headers @{'__RequestVerificationToken'=$token} -TimeoutSec 6 -ErrorAction Stop
  if([string]$pr.response -ne 'OK'){ throw 'Huawei MAC filter update rejected' }
  $chk=Invoke-RestMethod -Uri ($base+'/api/wlan/mac-filter') -WebSession $sess -TimeoutSec 6 -ErrorAction Stop
  $after=@(); for($i=0;$i -lt 10;$i++){ $v=[string]$chk.response.('WifiMacFilterMac'+$i); if($v){$after+=$v.ToUpper()} }
  $ok=if($block){ $after -contains $mac }else{ $after -notcontains $mac }
  if(-not $ok){ throw 'Huawei verification failed: MAC list does not match' }
  return 'Huawei HiLink MAC filter verified on modem single MAC list (no SSID/extender parameter; both-SSID/behind-extender coverage not claimed until live test); list now: '+($after -join ', ')
}
function Invoke-ZteMacFilter($gateway,$cred,$mac,$block){
  $base='http://'+$gateway; $sess=New-Object Microsoft.PowerShell.Commands.WebRequestSession
  $headers=@{Referer=($base+'/')}
  $ld=''; try{ $g=Invoke-RestMethod -Uri ($base+'/goform/goform_get_cmd_process?isTest=false&cmd=LD') -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop; $ld=[string]$g.LD }catch{}
  $passEnc=if($ld){ Sha256Hex ((Sha256Hex $cred.pass)+$ld) }else{ B64 $cred.pass }
  $login=Invoke-RestMethod -Method Post -Uri ($base+'/goform/goform_set_cmd_process') -Body @{isTest='false';goformId='LOGIN';password=$passEnc} -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop
  if([string]$login.result -ne '0' -and [string]$login.result -ne 'success'){ throw 'ZTE login rejected' }
  $mode=if($block){'1'}else{'0'}
  $attempts=@(
    @{goformId='SET_WIFI_MAC_FILTER';wifi_mac_filter=$mode;mac_address=$mac},
    @{goformId='WIFI_MAC_FILTER';enabled=$mode;mac=$mac},
    @{goformId='SET_MAC_FILTER';mac_filter_enabled=$mode;mac_address=$mac}
  )
  $lastErr=''
  foreach($a in $attempts){
    try{
      $body=@{isTest='false'}; foreach($k in $a.Keys){$body[$k]=$a[$k]}
      $r=Invoke-RestMethod -Method Post -Uri ($base+'/goform/goform_set_cmd_process') -Body $body -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop
      $txt=$r|ConvertTo-Json -Compress
      if($txt -match '"result"\s*:\s*"?(0|success)'){
        $verify=Invoke-RestMethod -Uri ($base+'/goform/goform_get_cmd_process?isTest=false&multi_data=1&cmd=wifi_mac_filter,mac_filter_list,queryAccessPointInfo') -WebSession $sess -Headers $headers -TimeoutSec 6 -ErrorAction Stop
        $vtxt=$verify|ConvertTo-Json -Depth 6 -Compress
        if($block -and $vtxt.ToUpper().Contains($mac)){ $zmacs=@([regex]::Matches($vtxt.ToUpper(),'([0-9A-F]{2}[:-]){5}[0-9A-F]{2}') | ForEach-Object { Normalize-Mac $_.Value } | Where-Object { $_ } | Select-Object -Unique); return 'ZTE MAC filter verified on modem single MAC list (no SSID/extender parameter; both-SSID/behind-extender coverage not claimed until live test) for '+$mac+'; list now: '+($zmacs -join ', ') }
        if(-not $block -and -not $vtxt.ToUpper().Contains($mac)){ $zmacs=@([regex]::Matches($vtxt.ToUpper(),'([0-9A-F]{2}[:-]){5}[0-9A-F]{2}') | ForEach-Object { Normalize-Mac $_.Value } | Where-Object { $_ } | Select-Object -Unique); return 'ZTE MAC filter removal verified on modem for '+$mac+'; list now: '+($zmacs -join ', ') }
        $lastErr='ZTE accepted command but verification did not confirm'
      } else { $lastErr='ZTE rejected '+$a.goformId+': '+$txt }
    }catch{ $lastErr=$_.Exception.Message }
  }
  throw $lastErr
}
# --- Block scope verification (home-agent-16) ---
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
function Test-DeviceStillAssociated($gateway,$mac,$ip){
  # Strict triple proof, ONE attempt (home-agent-16). Root cause of
  # the 2026-12-17 22:34 live failure: entry + filter enabled were
  # read, but the other two legs were left unknown (single attempt,
  # early return on Online without a reply probe, no IP fallback
  # from the modem client list, neighbor-MAC-empty rounded to
  # no-reply) while the iPhone stayed Online on SSID5 with working
  # internet: a real coverage failure of the single global
  # X_HW_Security.MacFilter list on this model/firmware. No proven
  # per-SSID blacklist or client-kick mechanism exists in this
  # panel code for LG8245X6-10, so none is guessed here.
  # Every leg is attempted every time: (1) fresh blacklist re-read
  # (readable + MAC listed + filter enabled + blacklist mode),
  # (2) modem clients POST read: same MAC present Online/Offline/
  # absent + SSID interface, (3) reply probe tied to same MAC.
  $details=@(); $listReadable=$false; $list=@(); $inList=$false
  $filterEnabled=$false; $filterMode=''; $clientsReadable=$false
  $clientState='unknown'; $clientStatus=''; $ssidInterface=''; $clientSsid=''
  $clientIp=''; $panelNote=''
  try{
    $panel=Get-OptiXstarSsids $gateway
    $panelNote=[string]$panel.note
    if($panel -and $panel.blacklist -and $panel.blacklist.readable){
      $listReadable=$true; $list=@($panel.blacklist.macs)
      $inList=($list -contains $mac)
      $filterEnabled=[bool]$panel.blacklist.enabled
      $filterMode=[string]$panel.blacklist.mode
      if($inList){ $details+=('أُدرج MAC الجهاز في قائمة حظر المودم') }
      else{ $details+=('MAC الجهاز غير مدرج في قائمة حظر المودم (Add to Blacklist)') }
      if($filterEnabled){ $details+=('فلترة MAC مفعلة في المودم') }
      else{ $details+=('فلترة MAC غير مفعلة في المودم') }
    } else { $details+=('تعذرت إعادة قراءة قائمة حظر المودم') }
    if($panel -and $panel.clientsReadable){
      $clientsReadable=$true
      if($panel.clients -and $panel.clients.ContainsKey($mac)){
        $ci=$panel.clients[$mac]
        $clientStatus=[string]$ci.status; $ssidInterface=[string]$ci.ssidInterface
        $clientSsid=[string]$ci.ssid; $clientIp=[string]$ci.ip
        if($clientStatus -match '(?i)offline|disconnected'){
          $clientState='offline'; $details+=('الجهاز Offline في قائمة عملاء المودم')
        }else{
          $clientState='online'
          $details+=('ما زال الجهاز Online في قائمة عملاء المودم'+$(if($ssidInterface){' على '+$ssidInterface}else{''})+$(if($clientSsid){' شبكة «'+$clientSsid+'»'}else{''}))
        }
      } else { $clientState='absent'; $details+=('غير ظاهر في قائمة عملاء المودم') }
    } else { $details+=('تعذرت قراءة قائمة عملاء المودم'+$(if($panelNote){' ('+$panelNote+')'}else{''})) }
  }catch{ Log ('scope modem client check error: '+$_.Exception.Message); $details+=('تعذرت قراءة لوحة المودم: '+$_.Exception.Message) }
  # Probe IP: modem client list IP for this MAC wins (freshest tie
  # to the MAC), payload IP is only a fallback probe target.
  $probeIp=$(if($clientIp){$clientIp}else{$ip})
  $reply=Test-DeviceReplySameMac $mac $probeIp
  if($reply.state -eq 'replied'){ $details+=('ما زال الجهاز نفسه يرد على الشبكة بنفس MAC') }
  elseif($reply.state -eq 'no-reply'){ $details+=('لا رد من الجهاز بنفس MAC') }
  else{ $details+=('تعذر التحقق من رد الجهاز بنفس MAC ('+$reply.reason+')') }
  $clientsAbsent=($clientState -eq 'absent' -or $clientState -eq 'offline')
  $noReply=($reply.state -eq 'no-reply')
  $working=($clientState -eq 'online' -or $reply.state -eq 'replied')
  $checked=($listReadable -and $inList -and $filterEnabled -and $filterMode -ne '1' -and $clientsReadable -and $clientsAbsent -and $noReply)
  return [PSCustomObject]@{associated=[bool]$working;checked=[bool]$checked;
    listReadable=$listReadable;list=$list;inList=[bool]$inList;
    filterEnabled=[bool]$filterEnabled;filterMode=$filterMode;
    clientsReadable=$clientsReadable;clientsAbsent=[bool]$clientsAbsent;
    clientState=$clientState;clientStatus=$clientStatus;
    ssidInterface=$ssidInterface;clientSsid=$clientSsid;clientIp=$clientIp;
    replyState=[string]$reply.state;replyReason=[string]$reply.reason;
    noReply=[bool]$noReply;working=[bool]$working;panelNote=$panelNote;
    detail=($details -join '؛ ')}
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
  $cred=Get-ModemCred
  if(-not $cred){ throw 'بيانات دخول المودم غير مهيأة محلياً بعد. الخطوة التالية: شغّل ملف مساعد المنزل بنقرتين مرة واحدة وأدخل اسم مستخدم المودم وكلمة مروره في النافذة العربية؛ تُحفظ مشفرة على الكمبيوتر فقط ولا تُرسل للسحابة، ثم أعد ضغط الحظر' }
  $net=Get-NetInfo; if(-not $net.gateway){ throw 'لم يُعرف عنوان بوابة المودم من الشبكة الحالية؛ تأكد أن الكمبيوتر متصل بشبكة البيت نفسها' }
  $fp=Get-OptiXstarFingerprint $net.gateway
  $applyBlock={
    param($wantBlock)
    if($fp.isOptix){ return (Invoke-OptiXstarMacFilter $net.gateway $cred $mac $wantBlock) }
    if(-not $fp.reachable){ throw ('المودم لا يستجب على عنوان بوابته ('+$net.gateway+') من هذا الكمبيوتر، فلم يُنفذ الحظر. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها لا بشبكة أخرى، وأن المودم مشغّل، ثم أعد المحاولة') }
    $errors=@()
    foreach($fn in @('Invoke-HuaweiMacFilter','Invoke-ZteMacFilter')){
      try{ return (& $fn $net.gateway $cred $mac $wantBlock) }catch{ $errors += ($fn+': '+$_.Exception.Message); Log ('modem adapter '+$fn+' failed: '+$_.Exception.Message) }
    }
    throw ('تعذر تنفيذ الحظر على هذا المودم ('+$net.gateway+'). التفاصيل: '+($errors -join ' | ')+'. الخطوة التالية: تأكد من كلمة مرور المودم، وإن استمر الفشل فطراز المودم يحتاج محولاً خاصاً — أرسل اسم الطراز من ملصق المودم دون كلمة المرور')
  }
  $ev=& $applyBlock $block
  $list=Get-ListFromEvidence $ev $mac $block
  if(-not $list -and $block){
    try{ & $applyBlock $false | Out-Null }catch{ Log ('block no-list rollback error: '+$_.Exception.Message) }
    throw 'نجحت كتابة فلترة MAC لكن تعذرت إعادة قراءة قائمة حظر المودم فعلياً، ونجاح الكتابة وحده ليس إثباتاً، فأعدنا إزالة الإدراج ورجع الجهاز لحالته السابقة ولم نعلن «محظوراً مثبتاً». الخطوة التالية: تأكد من بيانات دخول المودم المحفوظة واتصال كمبيوتر البيت بشبكة المودم ثم أعد الحظر؛ وإن تكرر أرسل لقطة صف الجهاز ولوحة المودم دون أي كلمة مرور'
  }
  if(-not $block){
    $readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    return ('UNBLOCK_VERIFIED mac='+$mac+' listReadable=1 listReadAt='+$readAt+' list='+$list+' | '+$ev)
  }
  # Triple-proof retries (home-agent-16): the radio/panel may lag,
  # and a single panel session right after the filter write can fail
  # (single-session modem), which used to leave clientAbsent/noReply
  # unknown. Retry the FULL triple (blacklist + clients POST +
  # same-MAC reply) at growing waits inside the portal deadline.
  # Verdicts: proven / listed-but-working (entry KEPT so the user
  # can remove it; never claimed blocked) / unconfirmed (entry kept,
  # exact missing leg named) / not-listed-or-filter-off (rollback).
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
    $scope=Test-DeviceStillAssociated $net.gateway $mac $ip
    Log ('block triple-proof attempt '+$attempt+' mac='+$mac+' inList='+$scope.inList+' filter='+$scope.filterEnabled+' clientsReadable='+$scope.clientsReadable+' clientState='+$scope.clientState+' iface='+$scope.ssidInterface+' reply='+$scope.replyState+' checked='+$scope.checked)
    if($scope.checked){ break }
    if($scope.listReadable -and -not $scope.inList){ break }
  }
  $apLabel=$(if($apBefore){$apBefore}else{'modem'})
  $proofList=(@($scope.list) -join ',')
  $readAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  $iface=$(if($scope.ssidInterface){$scope.ssidInterface}else{$ifaceBefore})
  $common=(' mac='+$mac+' listReadable='+$(if($scope.listReadable){'1'}else{'0'})+' listReadAt='+$readAt+' inList='+$(if($scope.inList){'1'}else{'0'})+' filterEnabled='+$(if($scope.filterEnabled){'1'}else{'0'})+' clientsReadable='+$(if($scope.clientsReadable){'1'}else{'0'})+' clientAbsent='+$(if(-not $scope.clientsReadable){'unknown'}elseif($scope.clientsAbsent){'1'}else{'0'})+' clientState='+$scope.clientState+' clientStatus='+$scope.clientStatus+' ssidInterface='+$iface+' noReply='+$(if($scope.replyState -eq 'unknown'){'unknown'}elseif($scope.noReply){'1'}else{'0'})+' replyState='+$scope.replyState+' attempts='+$attempt+' ssidBefore='+$ssidBefore+' apBefore='+$apLabel+' list='+$proofList)
  if($scope.checked){
    return ('BLOCK_VERIFIED'+$common+' scope=not-associated clientsAbsent=1 noReply=1 | '+$scope.detail+' | '+$ev)
  }
  if($scope.inList -and $scope.filterEnabled -and $scope.working){
    # Real coverage failure: listed + filter on, yet Online/replying
    # (live: SSID5, internet working). Keep the entry, say plainly
    # this path does not block on that interface for this modem, and
    # let the portal offer recheck + remove-listing. No futile retry
    # of the same global filter is promised.
    $where=$(if($iface){' على '+$iface}else{' على شبكته الحالية'})
    return [PSCustomObject]@{status='failed';
      result=('مدرج في قائمة حظر المودم والفلترة مفعلة، لكن الجهاز ما زال يعمل الآن'+$where+' (ظاهر Online في عملاء المودم أو يرد بنفس MAC)، فحظر هذا المودم بهذه القائمة العامة غير مثبت على هذه الشبكة ولم نعرضه «محظوراً». إعادة نفس الحظر بنفس الطريق لن تنفع ما دام على نفس الشبكة. الخطوة التالية: اضغط «إعادة تحقق» إن أردت قراءة جديدة، أو «إلغاء إدراج» لإزالة الإدراج غير الفعّال، وإن انتقل الجهاز لشبكة أخرى أعد الحظر من صفه هناك.');
      evidence=('BLOCK_LISTED_BUT_WORKING'+$common+' | '+$scope.detail)}
  }
  if($scope.inList -and $scope.filterEnabled){
    return [PSCustomObject]@{status='failed';
      result=('أُدرج في قائمة الحظر والفلترة مفعلة، لكن لم نتحقق من غيابه من عملاء المودم وعدم رده بعد '+$attempt+' محاولات ('+$scope.detail+')، فلا نعرضه «محظوراً مثبتاً» ولا نقول إن مساعد المنزل مطفأ. الخطوة التالية: اضغط «إعادة تحقق» وكمبيوتر البيت متصل بشبكة المودم، أو «إلغاء إدراج» لإزالة الإدراج.');
      evidence=('BLOCK_UNCONFIRMED'+$common+' | '+$scope.detail)}
  }
  $why=$(if($scope.detail){ $scope.detail }else{ 'تعذر التحقق الكامل من الحظر' })
  try{ & $applyBlock $false | Out-Null; Log ('block scope rollback done for '+$mac) }
  catch{ Log ('block scope rollback error: '+$_.Exception.Message) }
  return [PSCustomObject]@{status='failed';
    result=('لم يثبت الحظر: '+$why+'، فأعدنا إزالة الإدراج ورجع الجهاز لحالته السابقة ولم نعلن «محظوراً مثبتاً» كاذباً. الخطوة التالية: تأكد أن كمبيوتر البيت متصل بشبكة المودم وبيانات دخول المودم المحفوظة صحيحة ثم أعد المحاولة؛ وإن تكرر أرسل لقطة صف الجهاز ولوحة المودم دون أي كلمة مرور.');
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
    $scan=[PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-16';scannedAt=$now;ssid=$net.ssid;ssids=@($(if($net.ssid){$net.ssid}));ssidNetworks=@($(if($net.ssid){[PSCustomObject]@{name=$net.ssid;band='';status='connected';source='netsh-interfaces'}}));secondSsidUnknown=$true;gatewayIp=$net.gateway;modemBrand=$mid.brand;modemModel=$mid.model;modemFamily=$mid.family;modemSupport=$mid.supportLevel;modemReachable=$mid.reachable;devices=@()}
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
      return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=($verb+' وتم التحقق من قائمة المودم وغيابه من عملائها وعدم رده بنفس MAC.');evidence=$ev}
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
      try{ Patch-Agent @{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now0);heartbeatAt=(FsTs $now0);ssid=(FsStr $net0.ssid);gatewayIp=(FsStr $net0.gateway);agentVersion=(FsStr 'home-agent-16');resultsJson=(FsStr ($results|ConvertTo-Json -Depth 8 -Compress))} }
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
    $fields=@{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now);ssid=(FsStr $net.ssid);gatewayIp=(FsStr $net.gateway);agentVersion=(FsStr 'home-agent-16')}
    if($changed){ $fields.resultsJson=FsStr ($results|ConvertTo-Json -Depth 8 -Compress) }
    Patch-Agent $fields
  }catch{ Log ('loop error: '+$_.Exception.Message) }
  Start-Sleep -Seconds 20
}
exit 0
