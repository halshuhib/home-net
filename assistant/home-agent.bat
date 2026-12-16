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
  return [PSCustomObject]@{format=$Format;version=3;assistantVersion='home-agent-6';scannedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ');ssid=$net.ssid;gatewayIp=$net.gateway;gatewayMac=$(if($gw){$gw.mac}else{''});myIp=$net.myIp;devices=@($devices)}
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
    $lbl=New-Object System.Windows.Forms.Label; $lbl.Text='لتنفيذ الحظر فعلياً على المودم، أدخل اسم مستخدم المودم وكلمة مروره مرة واحدة. سنفحص الدخول إلى المودم فوراً قبل الحفظ، وتُحفظ مشفرة على هذا الكمبيوتر فقط ولا تُرسل للسحابة. يمكنك التخطي الآن وإدخالها لاحقاً بإعادة تشغيل الملف.'; $lbl.Width=420; $lbl.Height=70; $lbl.Left=15; $lbl.Top=10; $f.Controls.Add($lbl)
    $lu=New-Object System.Windows.Forms.Label; $lu.Text='اسم المستخدم'; $lu.Left=320; $lu.Top=90; $lu.Width=110; $f.Controls.Add($lu)
    $tu=New-Object System.Windows.Forms.TextBox; $tu.Text='admin'; $tu.Left=15; $tu.Top=88; $tu.Width=290; $f.Controls.Add($tu)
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
            $status.ForeColor=[System.Drawing.Color]::DarkGreen; $status.Text='✅ نجح الدخول إلى المودم، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط.'
            Show-ArabicDialog '✅ نجح الدخول إلى المودم، كلمة المرور صحيحة وحُفظت مشفرة على هذا الكمبيوتر فقط.' 'Information'
            $f.DialogResult='OK'; $f.Close()
          }else{
            $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text='نجح الدخول إلى المودم، لكن تعذر حفظ كلمة المرور مشفرة على هذا الكمبيوتر. لم يُفعَّل الحظر بعد؛ أعد المحاولة.'
            $ok.Enabled=$true; $skip.Enabled=$true
          }
        }elseif($check.kind -eq 'rejected'){
          $status.ForeColor=[System.Drawing.Color]::DarkRed; $status.Text='❌ كلمة مرور المودم غير صحيحة أو اسم المستخدم غير صحيح. لم تُحفظ الكلمة الخاطئة ولم تتغير المحفوظة الحالية. صحّحها ثم اضغط «فحص وحفظ وتفعيل الحظر» مرة أخرى.'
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
  if(-not $net.gateway){ return [PSCustomObject]@{ok=$false;kind='unreachable';message='⚠️ تعذر الوصول إلى المودم: لم يُعرف عنوان بوابته من الشبكة الحالية، فلم نتحقق من كلمة المرور ولم تُحفظ. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها ثم أعد المحاولة، أو تخطَّ الآن.'} }
  $h=Test-HuaweiLogin $net.gateway $cred
  if($h.ok -or $h.kind -eq 'rejected'){ return $h }
  $z=Test-ZteLogin $net.gateway $cred
  if($z.ok -or $z.kind -eq 'rejected'){ return $z }
  Log ('modem login check unknown: huawei='+$h.detail+' zte='+$z.detail)
  return [PSCustomObject]@{ok=$false;kind='unknown';message=('⚠️ تعذر التأكد من الدخول إلى المودم ('+$net.gateway+'): لم يُعرف طرازه أو لم يستجب، فلا نقول إن كلمة المرور خاطئة ولم تُحفظ. تأكد أن الكمبيوتر متصل بشبكة البيت نفسها ثم أعد المحاولة، أو تخطَّ الآن.')}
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
  return 'Huawei HiLink MAC filter verified on modem; list now: '+($after -join ', ')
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
        if($block -and $vtxt.ToUpper().Contains($mac)){ return 'ZTE MAC filter verified on modem for '+$mac }
        if(-not $block -and -not $vtxt.ToUpper().Contains($mac)){ return 'ZTE MAC filter removal verified on modem for '+$mac }
        $lastErr='ZTE accepted command but verification did not confirm'
      } else { $lastErr='ZTE rejected '+$a.goformId+': '+$txt }
    }catch{ $lastErr=$_.Exception.Message }
  }
  throw $lastErr
}
function Invoke-ModemBlock($cmd,$block){
  $mac=''; if($cmd.payload -and $cmd.payload.mac){ $mac=([string]$cmd.payload.mac).ToUpper().Replace('-',':') }
  if($mac -notmatch '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'){ throw 'عنوان MAC للجهاز غير صالح أو مفقود' }
  $cred=Get-ModemCred
  if(-not $cred){ throw 'بيانات دخول المودم غير مهيأة محلياً بعد. الخطوة التالية: شغّل ملف مساعد المنزل بنقرتين مرة واحدة وأدخل اسم مستخدم المودم وكلمة مروره في النافذة العربية؛ تُحفظ مشفرة على الكمبيوتر فقط ولا تُرسل للسحابة، ثم أعد ضغط الحظر' }
  $net=Get-NetInfo; if(-not $net.gateway){ throw 'لم يُعرف عنوان بوابة المودم من الشبكة الحالية' }
  $errors=@()
  foreach($fn in @('Invoke-HuaweiMacFilter','Invoke-ZteMacFilter')){
    try{ return (& $fn $net.gateway $cred $mac $block) }catch{ $errors += ($fn+': '+$_.Exception.Message); Log ('modem adapter '+$fn+' failed: '+$_.Exception.Message) }
  }
  throw ('تعذر تنفيذ الحظر على هذا المودم ('+$net.gateway+'). التفاصيل: '+($errors -join ' | ')+'. الخطوة التالية: تأكد من كلمة مرور المودم، وإن استمر الفشل فطراز المودم يحتاج محولاً خاصاً — أرسل اسم الطراز من ملصق المودم دون كلمة المرور')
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
  if($type -eq 'block_device' -or $type -eq 'unblock_device'){
    try{
      $ev=Invoke-ModemBlock $cmd ($type -eq 'block_device')
      $verb=if($type -eq 'block_device'){'حُظر الجهاز فعلياً على المودم'}else{'أُلغي حظر الجهاز فعلياً على المودم'}
      return [PSCustomObject]@{id=[string]$cmd.id;status='succeeded';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=($verb+' وتم التحقق من قائمة المودم بعد التنفيذ.');evidence=$ev}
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
$mutex=New-Object Threading.Mutex($true,('Local\'+$InstallName+'HomeAgent-v6'),[ref]$created)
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
        $ageMin=0; try{ if($cmd.createdAt){ $ct=[DateTimeOffset]::FromUnixTimeMilliseconds([long]$cmd.createdAt); $ageMin=((Get-Date).ToUniversalTime()-$ct.UtcDateTime).TotalMinutes } }catch{ try{ $ageMin=((Get-Date).ToUniversalTime()-[DateTime]::Parse([string]$cmd.createdAt).ToUniversalTime()).TotalMinutes }catch{} }
        if($ageMin -gt 15){ $results += [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result='انتهت مهلة هذا الأمر القديم قبل تنفيذه، فلم يُنفَّذ ولم ندّعِ نجاحه. أعد المحاولة من المنصة.';evidence='أمر قديم تجاوز 15 دقيقة.'} }
        else{ try{ $results += Execute-Command $cmd }
        catch{ Log ('command '+[string]$cmd.id+' failed: '+$_.Exception.Message); $results += [PSCustomObject]@{id=[string]$cmd.id;status='failed';finishedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ');result=('وصل الأمر إلى مساعد المنزل وهو يعمل، لكن تنفيذه تعثر. السبب: '+$_.Exception.Message);evidence='استلم المساعد الأمر ونبضته حية.'} } }
        $changed=$true
      }
    }
    if($results.Count -gt 30){ $results=@($results|Select-Object -Last 30) }
    $net=Get-NetInfo; $now=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $fields=@{agentStatus=(FsStr 'running');lastSeenAt=(FsTs $now);heartbeatAt=(FsTs $now);ssid=(FsStr $net.ssid);gatewayIp=(FsStr $net.gateway);agentVersion=(FsStr 'home-agent-6')}
    if($changed){ $fields.resultsJson=FsStr ($results|ConvertTo-Json -Depth 8 -Compress) }
    Patch-Agent $fields
  }catch{ Log ('loop error: '+$_.Exception.Message) }
  Start-Sleep -Seconds 20
}
exit 0
