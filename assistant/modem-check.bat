@echo off
chcp 65001 >nul
title فحص دعم المودم — مجاني ودون كلمة مرور
set "MC_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText($env:MC_SELF,[Text.Encoding]::UTF8); iex (($s -split ('#PS'+'START'),2)[1])"
pause
exit /b
#PSSTART
# فحص دعم المودم قبل الاشتراك (1.19.24): قراءة بصمة لوحة المودم فقط بأقل
# بيانات: طراز/برنامج/مزود/طبقات ONT وراوتر وMesh إن ظهرت، وما لم يُقرأ
# يبقى فارغاً وتعرضه البوابة --. لا يطلب اسم مستخدم ولا كلمة مرور، ولا
# يرسل محتوى تصفح ولا اسم شبكة ولا MAC. حالة الدعم ثلاث فقط ولا full
# غير مثبت: هذا الملف لا يعلن supported-proven أبداً وحده.
$Portal='https://halshuhib.github.io/home-net/'
Write-Host ''
Write-Host '  فحص دعم مودمك قبل الاشتراك — مجاني ودون كلمة مرور' -ForegroundColor Cyan
Write-Host '  يقرأ بصمة لوحة المودم فقط ليتعرف على الطراز وطبقات الشبكة، ولا يرسل محتوى تصفح ولا اسم شبكة.'
Write-Host ''
$gateway=''
try{
  $cfg=Get-NetIPConfiguration | Where-Object {$_.IPv4DefaultGateway} | Select-Object -First 1
  if($cfg){ $gateway=($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
}catch{}
$brand=''; $model=''; $family=''; $level='unknown'; $reachable=$false
$firmware=''; $provider=''; $topology=''; $accountRole=''; $operatingMode=''
if($gateway){
  # Unauthenticated /index.asp may be only a frameset/refresh shell;
  # follow same-gateway frame/meta/JS links and probe login paths.
  # Read-only, no credentials are ever sent.
  $queue=@('/login.asp','/html/login.asp','/asp/login.asp','/index.asp','/'); $forbidden=0; $responses=0
  $visited=@{}; $requests=0
  while($queue.Count -gt 0 -and $requests -lt 10 -and -not $model){
    $path=$queue[0]; if($queue.Count -gt 1){$queue=$queue[1..($queue.Count-1)]}else{$queue=@()}
    if($visited.ContainsKey($path)){ continue }; $visited[$path]=$true
    try{
      $status=0; $body=''
      try{
        $r=Invoke-WebRequest -Uri ('http://'+$gateway+$path) -UseBasicParsing -TimeoutSec 5 -MaximumRedirection 3
        $status=[int]$r.StatusCode; $body=[string]$r.Content
      }catch{
        # A 403 still proves the modem answered; inspect its body for
        # same-gateway links and keep probing the remaining paths on
        # fresh connections instead of stopping at the first refusal.
        $resp=$_.Exception.Response
        if(-not $resp){ throw }
        $status=[int]$resp.StatusCode
        try{ $sr=New-Object IO.StreamReader($resp.GetResponseStream()); $body=$sr.ReadToEnd(); $sr.Close() }catch{}
      }
      $reachable=$true; $requests++; $responses++; if($status -eq 403){ $forbidden++ }
      if(-not $firmware -and $body -match '(?i)(V\d{3}R\d{3}C\d{2}SPC\d{3})'){ $firmware=$Matches[1].ToUpper() }
      if(-not $provider -and $body -match '(?i)\bzain\b'){ $provider='Zain' }
      elseif(-not $provider -and $body -match '(?i)\bstc\b'){ $provider='STC' }
      elseif(-not $provider -and $body -match '(?i)\bmobily\b'){ $provider='Mobily' }
      $layers=@()
      if($body -match '(?i)optixstar|echolife|\bONT\b|gpon'){ $layers+='ONT' }
      if($body -match '(?i)router|gateway|wlan|wi-?fi'){ $layers+='router' }
      if($body -match '(?i)\bmesh\b|extender|repeater|satellite'){ $layers+='Mesh/extender' }
      if($layers.Count){ $topology=($layers -join ' > ') }
      if($body -match '(LG8245X6-10|LG8245X6|DG8245W2|DG8245V|HG8245Q|HG8245T|HG8245W5|HG8245X6|EG8145X6|HG8145X6|HN8145X6)'){ $model=$Matches[1].ToUpper(); $brand='Huawei'; $family='OptiXstar .asp'; $level='unknown'; if($model -eq 'LG8245X6-10'){ $accountRole='user'; $operatingMode='ont-router' }; break }
      if($body -match '(?i)optixstar|txt_Username|GetRandCount|safelogin|login\.cgi'){ $model='OptiXstar'; $brand='Huawei'; $family='OptiXstar .asp'; $level='unknown'; break }
      if($body -match '(G-240W-B|I-240W-A|H155-381|H155-382|H155-383|H122-373|H112-372|H158-381|B535-235|B618s-22d|MC888|MC801A|F660|NX510v|Archer [A-Z0-9]+|Deco [A-Z0-9]+|G-2425G-A|Beacon 3|RT-AX[0-9]+U)'){ $model=$Matches[1].ToUpper(); if($model -match '^(G-240W-B|I-240W-A)$'){ $brand='Nokia' } }
      if($body -match '(?i)huawei|brovi'){ $brand='Huawei'; if(-not $family){$family='HiLink'} }
      elseif($body -match '(?i)zte'){ $brand='ZTE'; $family='ZTE goform' }
      elseif($body -match '(?i)tp-link|tplink'){ $brand='TP-Link' }
      elseif($body -match '(?i)nokia'){ $brand='Nokia' }
      elseif($body -match '(?i)netgear'){ $brand='Netgear' }
      elseif($body -match '(?i)asus'){ $brand='ASUS' }
      $links=@()
      foreach($m in [regex]::Matches($body,'(?is)<meta[^>]+http-equiv\s*=\s*["'']?refresh["'']?[^>]+content\s*=\s*["''][^"'']*?url\s*=\s*([^"''\s>]+)')){ $links+=$m.Groups[1].Value }
      foreach($m in [regex]::Matches($body,'(?is)<(?:frame|iframe)[^>]+src\s*=\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
      foreach($m in [regex]::Matches($body,'(?is)(?:window\.location(?:\.href)?|location\.href|location\.replace)\s*(?:=|\()\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
      foreach($m in [regex]::Matches($body,'(?is)<a[^>]+href\s*=\s*["'']([^"'']+)["'']')){ $links+=$m.Groups[1].Value }
      $resolved=@()
      foreach($l in $links){
        $h=([string]$l).Trim(); if(-not $h -or $h -match '^(?i)(javascript:|data:|#)'){ continue }
        $h=($h -split '#')[0]
        if($h -match '^https?://([^/]+)(/.*)?$'){ if($Matches[1] -ne $gateway){ continue }; $h=if($Matches[2]){$Matches[2]}else{'/'} }
        elseif(-not $h.StartsWith('/')){ $h=$path.Substring(0,$path.LastIndexOf('/')+1)+$h }
        if($resolved -notcontains $h){ $resolved+=$h }
      }
      $queue=@($resolved | Where-Object { -not $visited.ContainsKey($_) }) + @($queue | Where-Object { $resolved -notcontains $_ })
      if($brand -and $path -notin @('/index.asp','/')){ break }
    }catch{}
  }
}
# No 'full' and no supported-proven from a fingerprint alone: every
# identified model is unknown (unproven) until a live adapter proof.
$level='unknown'
if(-not $reachable){ $level='unreachable' }
elseif($level -eq 'unknown' -and $responses -gt 0 -and $forbidden -eq $responses){ $level='refused'; $model='طراز غير مؤكد — صفحات التعرّف مرفوضة 403' }
Write-Host ('  عنوان بوابة المودم: '+$(if($gateway){$gateway}else{'--'}))
Write-Host ('  البرنامج: '+$(if($firmware){$firmware}else{'--'})+'  المزود: '+$(if($provider){$provider}else{'--'})+'  طبقات الشبكة: '+$(if($topology){$topology}else{'--'}))
if($brand -or $model){ Write-Host ('  مودمك كما تعرفنا عليه: '+$brand+' '+$model) -ForegroundColor Green }
else{ Write-Host '  تعذر التعرف على طراز المودم من هذا الكمبيوتر.' -ForegroundColor Yellow }
Write-Host '  نفتح البوابة الآن بالنتيجة الصريحة وخطوتك التالية...'
$payload=@{brand=$brand;model=$model;family=$family;gateway=$gateway;supportLevel=$level;reachable=$reachable;firmware=$firmware;provider=$provider;accountRole=$accountRole;operatingMode=$operatingMode;topology=$topology} | ConvertTo-Json -Compress
$b64=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($payload)).Replace('+','-').Replace('/','_').TrimEnd('=')
Start-Process ($Portal+'#modemcheck='+$b64)
Write-Host ''
Write-Host '  انتهى الفحص دون طلب أي كلمة مرور. أغلق هذه النافذة متى شئت.'
