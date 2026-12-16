@echo off
rem قالب مساعد شبكتي المنزلية: المنصة تنزّل نسخة مهيأة برمز ربط لمرة واحدة
rem صالح 30 دقيقة ومفتاح مشروع لحسابك. نسخة المستودع فيها رمزان نائبان
rem وتحفظ home-net-network.json على سطح المكتب للاستيراد اليدوي عند الحاجة.
chcp 65001 >nul
title مساعد شبكتي المنزلية
set "HN_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$c=Get-Content -LiteralPath $env:HN_SELF -Raw -Encoding UTF8; iex (($c -split ('#PS'+'START'),2)[1])"
set "HN_RC=%ERRORLEVEL%"
echo.
echo   ============================================================
if "%HN_RC%"=="0" (
  echo   النتيجة: نجاح - أُرسلت شبكتك إلى حسابك في شبكتي المنزلية.
  echo   الخطوة التالية: افتح المنصة واضغط زر التحقق من وصول النتيجة.
) else (
  echo   النتيجة: لم يكتمل - اقرأ السبب المكتوب أعلاه.
  echo   الخطوة التالية: عالج السبب ثم نزّل مساعداً جديداً من المنصة
  echo   فرمز الربط صالح 30 دقيقة فقط، أو استورد ملف
  echo   home-net-network.json من سطح مكتبك داخل المنصة.
)
echo   ستبقى هذه النافذة مفتوحة ولن تغلق من نفسها حتى تقرأ النتيجة.
echo   اضغط Enter للإغلاق متى انتهيت من القراءة.
echo   ============================================================
pause >nul
exit /b %HN_RC%
#PSSTART
$ErrorActionPreference='SilentlyContinue'
trap {
  Write-Host ''
  Write-Host '  النتيجة: لم يكتمل - توقف المساعد قبل أن ينتهي.' -ForegroundColor Red
  Write-Host "  السبب: $($_.Exception.Message)" -ForegroundColor Red
  Write-Host '  الخطوة التالية: تأكد أن هذا الكمبيوتر متصل بشبكة مودم البيت'
  Write-Host '  واي فاي أو كيبل، وأوقف أي VPN، ثم نزّل مساعداً جديداً من'
  Write-Host '  المنصة وشغّله. وإن وجدت home-net-network.json على سطح'
  Write-Host '  مكتبك فيمكنك استيراده في المنصة بديلاً.'
  exit 1
}
$script:problems=@()
function Note-Problem($msg){ $script:problems += $msg; Write-Host "  [!] $msg" -ForegroundColor Yellow }
Write-Host ''
Write-Host '  مساعد شبكتي المنزلية - يقرأ شبكتك الحقيقية من هذا الكمبيوتر.' -ForegroundColor Cyan
Write-Host '  بلا تثبيت وبلا محتوى تصفح وبلا كلمة مرور للمودم: بيانات تقنية فقط وبموافقتك في المنصة.'
Write-Host '  أربع خطوات مرقمة، وفي النهاية نتيجة عربية واضحة: نجاح أو لم يكتمل مع السبب والخطوة التالية.'
Write-Host '  ستبقى النافذة مفتوحة في النهاية حتى تضغط Enter.'
Write-Host ''
Write-Host '  [1/4] التأكد أن الكمبيوتر متصل بشبكة البيت...' -ForegroundColor Cyan
$ssid=''; $signal=''
foreach($line in (netsh wlan show interfaces)){ if($line -match '^\s*SSID\s*:\s*(.+)$' -and $line -notmatch 'BSSID'){$ssid=$Matches[1].Trim()}; if($line -match '^\s*Signal\s*:\s*(.+)$'){$signal=$Matches[1].Trim()} }
$cfg=Get-NetIPConfiguration | Where-Object { $_.IPv4DefaultGateway } | Select-Object -First 1
$myIp=''; $gateway=''
if($cfg){ $myIp=($cfg.IPv4Address | Select-Object -First 1).IPAddress; $gateway=($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
if(-not $ssid){$ssid='(اتصال بكيبل / لا واي فاي)'}
Write-Host "  شبكتك        : $ssid" -ForegroundColor Green
Write-Host "  عنوان المودم : $gateway"
Write-Host ''
Write-Host '  [2/4] البحث عن الأجهزة المتصلة بشبكتك (نحو 10 ثوانٍ)...' -ForegroundColor Cyan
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
if(-not $gateway){ Note-Problem 'لم نجد عنوان المودم. صل هذا الكمبيوتر بواي فاي مودم البيت أو بكيبل منه وأوقف أي VPN، ثم شغّل مساعداً جديداً.' }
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

Write-Host "  وجدنا $($devices.Count) جهازاً متصلاً بشبكتك." -ForegroundColor Green
$gatewayMac=''; foreach($d in $devices){ if($d.role -eq 'gateway'){$gatewayMac=$d.mac} }
if($gatewayMac){ Write-Host "  بصمة المودم MAC : $gatewayMac (بها تُسجل شبكتك لحسابك وحده)" -ForegroundColor Green }
Write-Host ''
Write-Host '  [3/4] التعرف على المودم...' -ForegroundColor Cyan
$modemBrand=''; $modemModel=''
# ما أعلنه المودم نفسه عبر UPnP إن وجد (شركة وطراز) قبل فتح صفحته
if($gateway -and $script:UpnpByIp.ContainsKey([string]$gateway)){
  $gu=$script:UpnpByIp[[string]$gateway]
  if($gu.manufacturer){ $modemBrand=[string]$gu.manufacturer }
  if($gu.model){ $modemModel=[string]$gu.model }
}
if($gateway){ try{ $r=Invoke-WebRequest -Uri "http://$gateway/" -TimeoutSec 4 -UseBasicParsing; $body=[string]$r.Content
  try{ $body=$body+' '+[string]$r.Headers['Server']+' '+[string]$r.Headers['WWW-Authenticate'] }catch{}
  if($body -match '(?i)LG8245X6-10'){$modemModel='LG8245X6-10'; $modemBrand='Huawei'}
  elseif($body -match '(?i)LG8245X6'){$modemModel='LG8245X6'; $modemBrand='Huawei'}
  elseif($body -match '(?i)optixstar'){$modemModel='OptiXstar'; $modemBrand='Huawei'}
  elseif($body -match '(H1[0-9]{2}-[0-9]{3}|HG8[0-9]{3}[A-Z0-9-]*|EG8[0-9]{3}[A-Z0-9-]*|HN8[0-9]{3}[A-Z0-9-]*|MC8[0-9]{2}[A-Z]?|Deco [A-Z0-9]+|Archer [A-Z0-9]+)'){$modemModel=$Matches[1]}
  if(-not $modemBrand){
    if($body -match '(?i)huawei|brovi'){$modemBrand='Huawei/Brovi'} elseif($body -match '(?i)zte'){$modemBrand='ZTE'} elseif($body -match '(?i)tp-link|tplink'){$modemBrand='TP-Link'} elseif($body -match '(?i)nokia'){$modemBrand='Nokia'} }
  }catch{} }
if($modemModel -match '(?i)LG8245X6'){
  $modemBrand='Huawei'
  Write-Host "  المودم: Huawei OptiXstar $modemModel" -ForegroundColor Green
  Write-Host '  دعمه جزئي: قراءة وربط عبر المساعد فقط، دون وعد بالتحكم بالمودم.'
} elseif($modemBrand -or $modemModel){
  Write-Host "  المودم: $modemBrand $modemModel" -ForegroundColor Green
} else {
  Write-Host '  لم يعلن المودم شركته أو طرازه؛ لا مشكلة، ستكمل المنصة ببصمة MAC وعنوانه.' -ForegroundColor Yellow
}
Write-Host ''
Write-Host '  [4/4] إرسال النتيجة إلى حسابك...' -ForegroundColor Cyan
$nowIso=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
$payload=@{format='home-net-assistant';version=2;assistantVersion='1.18.7';scannedAt=$nowIso;ssid=$ssid;signal=$signal;gatewayIp=$gateway;gatewayMac=$gatewayMac;myIp=$myIp;modemBrand=$modemBrand;modemModel=$modemModel;devices=@($devices)}
$desktop=[Environment]::GetFolderPath('Desktop')
($payload | ConvertTo-Json -Depth 6) | Out-File -FilePath (Join-Path $desktop 'home-net-network.json') -Encoding UTF8
$linkCode='__HN_LINK_CODE__'
$sentOk=$false
$sendDetail=''
try{ $scanJson=$payload | ConvertTo-Json -Depth 6 -Compress
  if($scanJson.Length -gt 59000){throw 'نتيجة الفحص أكبر من حد الإرسال المباشر'}
  $completedAt=(Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
  $patch=@{fields=@{status=@{stringValue='done'};scan=@{stringValue=$scanJson};completedAt=@{timestampValue=$completedAt}}} | ConvertTo-Json -Depth 6
  $uri='https://firestore.googleapis.com/v1/projects/home-net-a9797/databases/(default)/documents/assistantLinks/'+$linkCode+'?updateMask.fieldPaths=status&updateMask.fieldPaths=scan&updateMask.fieldPaths=completedAt&key=__HN_API_KEY__'
  Invoke-RestMethod -Method Patch -Uri $uri -Body ([Text.Encoding]::UTF8.GetBytes($patch)) -ContentType 'application/json; charset=utf-8' -Headers @{Referer='https://halshuhib.github.io/home-net/'} -ErrorAction Stop | Out-Null
  $sentOk=$true; Write-Host '  [تم] أُرسلت النتيجة إلى حسابك في شبكتي المنزلية.' -ForegroundColor Green
}catch{ $sendDetail=$_.Exception.Message; try{ if($_.ErrorDetails.Message){$sendDetail=$_.ErrorDetails.Message} }catch{}
  Write-Host '  [تنبيه] لم ينجح الإرسال المباشر؛ ربما انتهت مهلة رمز الربط (30 دقيقة).' -ForegroundColor Yellow
  Write-Host '  الخطوة التالية: استورد home-net-network.json من سطح مكتبك في المنصة.' }
try{ Start-Process 'https://halshuhib.github.io/home-net/' -ErrorAction Stop }catch{ Note-Problem 'تعذر فتح المنصة تلقائياً. افتحها بنفسك: https://halshuhib.github.io/home-net/' }
Write-Host ''
Write-Host '  ============================================================'
if($sentOk -and $script:problems.Count -eq 0){
  Write-Host '  النتيجة: نجاح' -ForegroundColor Green
  Write-Host "  أُرسلت شبكتك ($ssid) وأجهزتها ($($devices.Count) جهازاً) إلى حسابك."
  Write-Host '  الخطوة التالية: في المنصة اضغط زر التحقق من وصول النتيجة لتراها.'
  Write-Host '  ============================================================'
  exit 0
} elseif($sentOk){
  Write-Host "  النتيجة: نجاح الإرسال مع $($script:problems.Count) تنبيه مكتوب أعلاه بعلامة [!]." -ForegroundColor Yellow
  Write-Host '  الخطوة التالية: اضغط زر التحقق في المنصة؛ وإن نقص جهاز'
  Write-Host '  فعالج التنبيه ثم شغّل مساعداً جديداً.'
  Write-Host '  ============================================================'
  exit 0
} else {
  Write-Host '  النتيجة: لم يكتمل - انتهى الفحص لكنه لم يصل إلى حسابك.' -ForegroundColor Red
  if($sendDetail){ Write-Host "  السبب: $sendDetail" -ForegroundColor Red }
  Write-Host '  نتيجتك محفوظة بأمان في home-net-network.json على سطح مكتبك.'
  Write-Host '  الخطوة التالية: نزّل مساعداً جديداً من المنصة (الرمز صالح'
  Write-Host '  30 دقيقة) وشغّله، أو استورد home-net-network.json'
  Write-Host '  في المنصة بدلاً من ذلك.'
  Write-Host '  ============================================================'
  exit 2
}
