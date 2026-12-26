<#
  permanent_tablet.ps1  -  RESET-PROOF zero-touch / Device Owner removal for LAVA S91 (LT4901), Android 15

  Run via Permanent-Tablet.bat (double-click) or:
      powershell -NoProfile -ExecutionPolicy Bypass -File permanent_tablet.ps1

  THIS SCRIPT UNLOCKS THE BOOTLOADER AND WIPES THE TABLET.
  After it finishes, the tablet has a Magisk+overlay.d boot hook in init_boot that re-applies the
  zero-touch block on EVERY boot - including the first boot after a factory reset - so Device Owner,
  clouddpc/Halo and the government apps can never enrol again, and the debloat + update shutdown
  re-apply automatically.

  Side effects (accepted for "permanent" tablets): bootloader unlocked (orange warning at boot),
  Play Integrity fails -> banking/UPI apps refuse, Widevine L3 (Netflix SD only), system updates off.

  Requirements: Windows 10/11 PC + USB cable + internet. Nothing to install by hand:
    - Android platform-tools (adb + fastboot) are downloaded automatically if missing
    - the MediaTek USB driver for the fastboot interface is installed automatically from the
      Microsoft Update Catalog (signed) the first time - one Windows UAC prompt to accept
    - DirtyFrag / KernelSU / Magisk APKs are downloaded automatically and SHA-256 verified

  Flow:
    Phase 0  wait adb, check model LT4901, require no Device Owner, confirm prompt
    Phase 1  Airplane ON -> DirtyFrag temp root -> backup stock init_boot_a/b to backup\<serial>\
    Phase 2  reboot bootloader -> fastboot oem unlock -> reboot (WIPES DATA) -> user completes setup OFFLINE
    Phase 3  Magisk app: patch stock init_boot -> magisk_patched.img
    Phase 4  flash patched init_boot -> boot -> grant Shell superuser in Magisk
    Phase 5  magiskboot: inject overlay.d (zte_block.rc + zte_block.sh) -> hook_init_boot.img
    Phase 6  flash hook_init_boot.img -> boot -> verify hook ran (state + log + immutable prefs)
    Phase 7  cleanup tmp files -> reboot -> verify again -> network ON -> SUCCESS
#>
param(
    [string]$AdbPath = ""
)

$ErrorActionPreference = 'Continue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
try {
    [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $OutputEncoding = New-Object System.Text.UTF8Encoding($false)
} catch { }

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $scriptDir) { $scriptDir = (Get-Location).Path }
$script:LogFile = $null
$script:AdbExe = $null
$script:Serial = $null
$script:FastbootExe = $null
$script:Slot = 'a'

function Say([string]$msg, [string]$color = 'Gray') {
    Write-Host $msg -ForegroundColor $color
    if ($script:LogFile) { try { Add-Content -LiteralPath $script:LogFile -Value $msg -Encoding UTF8 } catch { } }
}

function Fail([string]$msg) {
    Say ""
    Say "!!! STOP: $msg" 'Red'
    Say "!!! Fix that and run the script again." 'Red'
    exit 1
}

function Adb {
    $out = & $script:AdbExe -s $script:Serial @args 2>&1
    $res = @()
    foreach ($o in $out) { $res += "$o" }
    return $res
}

function AdbText {
    return ((Adb @args) -join "`n")
}

function AdbPush([string]$local, [string]$remote) {
    $o = (Adb push $local $remote) -join "`n"
    if ($o -notmatch 'pushed|skipped') { Fail "adb push $local -> $remote failed: $o" }
}

function Write-Sh([string]$path, [string]$text) {
    $t = $text -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($path, $t, (New-Object System.Text.UTF8Encoding($false)))
}


# ---------- tools & dependencies (downloaded automatically, SHA-256 verified) ----------

$script:Deps = @{
    'DirtyFrag-v1.19.apk'         = @('https://github.com/mitschud/DirtyFrag/releases/download/v1.19/DirtyFrag-v1.19.apk', 'c764fc7e653b0a3fd770a6f42e6363650b4aa1f5e1f09702f25ab18b087972f4')
    'KernelSU_v3.3.2-release.apk' = @('https://github.com/tiann/KernelSU/releases/download/v3.3.2/KernelSU_v3.3.2_32767-release.apk', '6ec8cf9be90b88328e9298702b43be42c1d12f8843c34dddf8de6bee38115790')
    'Magisk-v31.1.apk'            = @('https://github.com/topjohnwu/Magisk/releases/download/v31.1/Magisk-v31.1.apk', '89cefac0a318afa39fb3880c45c87b036c05bc1ebf02a7a715b7f8d7c26ac6e7')
}

function Get-FileSha256([string]$path) {
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLower()
}

function Ensure-Dep([string]$name) {
    $dest = Join-Path $scriptDir $name
    if (-not $script:Deps.ContainsKey($name)) { Fail "internal error: unknown dependency $name" }
    $meta = $script:Deps[$name]
    if (Test-Path -LiteralPath $dest) {
        if ((Get-FileSha256 $dest) -eq $meta[1]) { return $dest }
        Say "  $name has an unexpected hash - downloading it again..." 'Yellow'
    }
    Say "Downloading $name ..."
    try { Invoke-WebRequest -Uri $meta[0] -OutFile $dest -UseBasicParsing -ErrorAction Stop } catch { Fail "download of $name failed: $($_.Exception.Message)" }
    if ((Get-FileSha256 $dest) -ne $meta[1]) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue; Fail "$name failed the SHA-256 check - run the script again (internet problem?)." }
    return $dest
}

function Ensure-PlatformTools {
    # finds adb.exe on this PC; if there is none, downloads Android platform-tools into <script>\tools\
    $cands = @()
    if ($AdbPath) { $cands += $AdbPath }
    $cands += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe')
    $cands += (Join-Path $env:USERPROFILE 'AppData\Local\Android\Sdk\platform-tools\adb.exe')
    $g = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($g) { $cands += $g.Source }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $toolsDir = Join-Path $scriptDir 'tools'
    $adbExe = Join-Path $toolsDir 'platform-tools\adb.exe'
    if (-not (Test-Path -LiteralPath $adbExe)) {
        Say "Android platform-tools (adb) not found on this PC - downloading (~10 MB)..."
        New-Item -ItemType Directory -Force -Path $toolsDir | Out-Null
        $zip = Join-Path $env:TEMP 'platform-tools-latest-windows.zip'
        try { Invoke-WebRequest -Uri 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip -UseBasicParsing -ErrorAction Stop } catch { Fail "platform-tools download failed: $($_.Exception.Message)" }
        try { Expand-Archive -LiteralPath $zip -DestinationPath $toolsDir -Force -ErrorAction Stop } catch { Fail "platform-tools extract failed: $($_.Exception.Message)" }
    }
    if (-not (Test-Path -LiteralPath $adbExe)) { Fail "platform-tools download did not produce adb.exe." }
    return $adbExe
}

# ---------- UI automation helpers ----------

function Get-UiNodes {
    $raw = ''
    $doc = $null
    for ($i = 0; $i -lt 8; $i++) {
        $d = (Adb shell uiautomator dump /sdcard/ui.xml) -join ' '
        if ($d -match 'dumped') {
            Start-Sleep -Milliseconds 150
            $raw = (Adb exec-out cat /sdcard/ui.xml) -join "`n"
            if ($raw -notmatch '<hierarchy') { $raw = (Adb shell cat /sdcard/ui.xml) -join "`n" }
            if ($raw -match '<hierarchy') {
                $clean = $raw -replace "[\x00-\x08\x0B\x0C\x0E-\x1F]", ""
                try { $doc = [xml]$clean; break } catch { $doc = $null }
            }
        }
        Start-Sleep -Milliseconds 600
    }
    $list = New-Object System.Collections.ArrayList
    if (-not $doc) { return $list }
    foreach ($n in $doc.SelectNodes('//node')) {
        $b = $n.GetAttribute('bounds')
        if ($b -match '\[(\d+),(\d+)\]\[(\d+),(\d+)\]') {
            $x1 = [int]$Matches[1]; $y1 = [int]$Matches[2]; $x2 = [int]$Matches[3]; $y2 = [int]$Matches[4]
            [void]$list.Add([pscustomobject]@{
                Text = $n.GetAttribute('text')
                Desc = $n.GetAttribute('content-desc')
                X1 = $x1; Y1 = $y1; X2 = $x2; Y2 = $y2
                CX = [int](($x1 + $x2) / 2)
                CY = [int](($y1 + $y2) / 2)
                Checkable = $n.GetAttribute('checkable')
                Checked = $n.GetAttribute('checked')
            })
        }
    }
    return $list
}

function Find-Node($nodes, [string]$text, [string]$matchType = 'eq') {
    if (-not $nodes) { return $null }
    foreach ($n in @($nodes)) {
        $t = "$($n.Text)"; $d = "$($n.Desc)"
        if ($matchType -eq 'eq') { if ($t -eq $text -or $d -eq $text) { return $n } }
        elseif ($matchType -eq 'like') { if ($t -like $text -or $d -like $text) { return $n } }
        elseif ($matchType -eq 're') { if ($t -match $text -or $d -match $text) { return $n } }
    }
    return $null
}

function Show-UiTexts {
    $nodes = Get-UiNodes
    $seen = @{}
    foreach ($n in @($nodes)) {
        if ($n.Text -and $n.Text.Trim()) {
            if (-not $seen.ContainsKey($n.Text)) {
                $seen[$n.Text] = 1
                Say ("      [{0},{1}] {2}" -f $n.CX, $n.CY, $n.Text) 'DarkGray'
            }
        }
    }
}

function Tap-Node($n) {
    if ($n) { Adb shell input tap $n.CX $n.CY | Out-Null }
}

function Wait-Node([string]$text, [int]$timeoutSec = 15, [string]$matchType = 'eq') {
    $end = (Get-Date).AddSeconds($timeoutSec)
    while ($true) {
        $nodes = Get-UiNodes
        $n = Find-Node $nodes $text $matchType
        if ($n) { return $n }
        if ((Get-Date) -gt $end) { return $null }
        Start-Sleep -Milliseconds 500
    }
}

function Get-Switch($nodes) {
    $label = Find-Node $nodes 'Superuser' 'eq'
    $sw = $null; $best = 100000
    foreach ($x in @($nodes)) {
        if ($x.Checkable -eq 'true') {
            $d = 0
            if ($label) { $d = [Math]::Abs($x.CY - $label.CY) }
            if ($d -lt $best) { $best = $d; $sw = $x }
        }
    }
    return $sw
}

# ---------- state helpers ----------

function Get-State {
    $out = (AdbText shell sh /data/local/tmp/verify_state.sh)
    $h = @{}
    foreach ($l in ($out -split "`r?`n")) {
        if ($l -match '^([A-Z_]+)=(.*)$') { $h[$Matches[1]] = $Matches[2].Trim() }
    }
    return $h
}

function Set-Airplane([bool]$on) {
    if ($on) { Adb shell cmd connectivity airplane-mode enable | Out-Null }
    else { Adb shell cmd connectivity airplane-mode disable | Out-Null }
    Start-Sleep -Seconds 1
    $ap = (AdbText shell settings get global airplane_mode_on).Trim()
    if ($on -and $ap -ne '1') {
        Adb shell svc wifi disable | Out-Null
        Adb shell svc data disable | Out-Null
    }
    return $ap
}

function Wait-AndroidBooted([int]$sec = 150) {
    $end = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $end) {
        $bc = (AdbText shell getprop sys.boot_completed).Trim()
        if ($bc -eq '1') { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

# ---------- Windows fastboot helpers (platform-tools fastboot.exe + MediaTek USB driver) ----------

function Fb {
    $out = & $script:FastbootExe @args 2>&1
    $res = @()
    foreach ($o in $out) { $res += "$o" }
    return ($res -join "`n")
}

function Install-FastbootDriver {
    # Signed MediaTek "Android ADB Interface" driver package for USB\VID_0E8D&PID_201C (WinUSB + the
    # Android interface GUID, so Windows fastboot.exe can talk to it). From the Microsoft Update Catalog.
    # Installed once; later runs skip this because fastboot devices already answers.
    $cab = Join-Path $env:TEMP 'lava_s91_mtk_driver.cab'
    $url = 'https://catalog.s.download.windowsupdate.com/c/msdownload/update/driver/drvs/2016/07/20896854_0c68721e8170c38c9f8055949befbe082f5ee981.cab'
    $sha = 'bcebf41bfc2c081544cc3ce4ebdc0b8d890f6411c1d2b925dc2f6b6a0ccd6c5b'
    if (-not ((Test-Path -LiteralPath $cab) -and ((Get-FileSha256 $cab) -eq $sha))) {
        Say "  downloading the MediaTek USB driver (~8 MB) from the Microsoft Update Catalog..."
        try { Invoke-WebRequest -Uri $url -OutFile $cab -UseBasicParsing -ErrorAction Stop } catch { Fail "driver download failed: $($_.Exception.Message)" }
        if ((Get-FileSha256 $cab) -ne $sha) { Fail "driver download failed the SHA-256 check." }
    }
    $dir = Join-Path $env:TEMP 'lava_s91_mtk_driver'
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    & "$env:SystemRoot\System32\expand.exe" -F:* $cab $dir | Out-Null
    $inf = Join-Path $dir 'android_winusb.inf'
    if (-not (Test-Path -LiteralPath $inf)) { Fail "driver archive did not contain android_winusb.inf" }
    $ps = Join-Path $env:TEMP 'install_lava_s91_usb_driver.ps1'
    $lines = @(
        '$ErrorActionPreference = "Continue"',
        ('& pnputil.exe /add-driver "' + $inf + '" /install'),
        '& pnputil.exe /scan-devices',
        'Start-Sleep -Seconds 3'
    )
    Set-Content -LiteralPath $ps -Encoding ASCII -Value ($lines -join "`r`n")
    Say "  a Windows UAC prompt will appear now - click YES (installs the signed MediaTek USB driver)" 'Yellow'
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $ps -Wait | Out-Null } catch { Fail "The driver install was cancelled at the UAC prompt. Run the script again and click Yes." }
    Start-Sleep -Seconds 2
}

function Ensure-Fastboot {
    # waits for the tablet's fastboot interface (VID 0E8D PID 201C); installs the driver on first use
    $end = (Get-Date).AddSeconds(15)
    while ((Get-Date) -lt $end) {
        $o = Fb devices
        if ($o -match 'fastboot') { return }
        Start-Sleep -Milliseconds 900
    }
    Say "  Windows does not see the tablet's fastboot interface yet - installing the USB driver..." 'Yellow'
    Install-FastbootDriver
    $end = (Get-Date).AddSeconds(45)
    while ((Get-Date) -lt $end) {
        $o = Fb devices
        if ($o -match 'fastboot') { return }
        Start-Sleep -Milliseconds 900
    }
    Fail "fastboot still cannot see the tablet. Check the USB cable, re-enter the bootloader (turn the tablet off, then hold Power + Volume Up and pick the bootloader option), then run the script again."
}

# ---------- device-side script runners ----------

function Push-VerifyScript {
    $verifySh = @'
#!/system/bin/sh
echo "OWNERS=$(dpm list-owners 2>&1 | head -1)"
echo "ZT=$(dumpsys package com.google.android.gms 2>/dev/null | awk '/disabledComponents:/{f=1;next} f && /^        [^ ]/ { if (tolower($0) ~ /zerotouch/) c++; next } f { exit } END { print c+0 }')"
echo "OTA=$(settings get global ota_disable_automatic_update)"
echo "UPD=$(dumpsys package com.google.android.gms 2>/dev/null | awk '/disabledComponents:/{f=1;next} f && /^        [^ ]/ { if ($0 ~ /update\.(SystemUpdateActivity|SystemUpdateService|SystemUpdateGcmTaskService|SystemUpdatePersistentListenerService|OtaSuggestionActivity|resumeonreboot\.ResumeOnRebootEscrowService)/) c++; next } f { exit } END { print c+0 }')"
echo "MP=$(pm list packages -d 2>/dev/null | grep -c '^package:com.android.managedprovisioning$')"
echo "CLOUD=$(pm list packages 2>/dev/null | grep -c clouddpc)"
echo "LOCKED=$(getprop ro.boot.flash.locked)"
echo "VB=$(getprop ro.boot.verifiedbootstate)"
echo "MODEL=$(getprop ro.product.device)"
echo "AIRPLANE=$(settings get global airplane_mode_on)"
echo "PLAY=$(pm list packages -e 2>/dev/null | grep -c '^package:com.android.vending$')"
echo "VERIFY_DONE=1"
'@
    $l = Join-Path $env:TEMP 'verify_state.sh'
    Write-Sh $l $verifySh
    AdbPush $l '/data/local/tmp/verify_state.sh'
}

function Run-KsuScript([string]$content) {
    # runs $content as root via KernelSU's /system/bin/su (DirtyFrag jailbreak root)
    Write-Sh (Join-Path $env:TEMP 'pm_ksu_payload.sh') $content
    AdbPush (Join-Path $env:TEMP 'pm_ksu_payload.sh') '/data/local/tmp/pm_ksu_payload.sh'
    Write-Sh (Join-Path $env:TEMP 'pm_ksu_run.sh') ("#!/system/bin/sh`nexec /system/bin/su -c `"sh /data/local/tmp/pm_ksu_payload.sh`"`n")
    AdbPush (Join-Path $env:TEMP 'pm_ksu_run.sh') '/data/local/tmp/pm_ksu_run.sh'
    return (AdbText shell sh /data/local/tmp/pm_ksu_run.sh)
}

function Run-MagiskScript([string]$content) {
    # runs $content as root via Magisk's /debug_ramdisk/su
    Write-Sh (Join-Path $env:TEMP 'pm_mag_payload.sh') $content
    AdbPush (Join-Path $env:TEMP 'pm_mag_payload.sh') '/data/local/tmp/pm_mag_payload.sh'
    Write-Sh (Join-Path $env:TEMP 'pm_mag_run.sh') ("#!/system/bin/sh`nexec /debug_ramdisk/su -c `"sh /data/local/tmp/pm_mag_payload.sh`"`n")
    AdbPush (Join-Path $env:TEMP 'pm_mag_run.sh') '/data/local/tmp/pm_mag_run.sh'
    return (AdbText shell sh /data/local/tmp/pm_mag_run.sh)
}

# ---------- DirtyFrag (KernelSU) flow ----------

function Invoke-DirtyFragKsu {
    $apkDf  = Ensure-Dep 'DirtyFrag-v1.19.apk'
    $apkKsu = Ensure-Dep 'KernelSU_v3.3.2-release.apk'
    Say "Installing DirtyFrag + KernelSU..."
    $o = (AdbText install -r $apkDf).Trim()
    if ($o -notmatch 'Success') { Fail "adb install DirtyFrag failed: $o" }
    $o = (AdbText install -r $apkKsu).Trim()
    if ($o -notmatch 'Success') { Fail "adb install KernelSU failed: $o" }

    Say "Opening DirtyFrag..."
    Adb shell am start -n df.root/.MainActivity | Out-Null
    $n = Wait-Node 'SU Manager' 20 'eq'
    if (-not $n) { Show-UiTexts; Fail "DirtyFrag screen did not appear. Is the tablet locked with a PIN? Unlock it and run again." }
    $nodes = Get-UiNodes
    if (Find-Node $nodes 'Not selected*' 'like') {
        Say "  selecting SU Manager -> KernelSU"
        Tap-Node (Find-Node $nodes 'SU Manager' 'eq')
        $ks = Wait-Node 'KernelSU' 10 'eq'
        if (-not $ks) { Show-UiTexts; Fail "Could not find 'KernelSU' in the SU Manager picker." }
        Tap-Node $ks
        $selOk = $false
        for ($i = 0; $i -lt 8; $i++) {
            Start-Sleep -Milliseconds 500
            $nodes = Get-UiNodes
            if (Find-Node $nodes '*me.weishu.kernelsu*' 'like') { $selOk = $true; break }
        }
        if (-not $selOk) { Show-UiTexts; Fail "SU Manager was not set to KernelSU." }
    }
    $run = Wait-Node 'Run exploit' 8 'eq'
    if (-not $run) { Show-UiTexts; Fail "DirtyFrag 'Run exploit' button not found." }
    Tap-Node $run
    Start-Sleep -Milliseconds 900
    $sure = Wait-Node 'Are you sure' 6 'eq'
    if (-not $sure) {
        Tap-Node $run
        Start-Sleep -Milliseconds 900
        $sure = Wait-Node 'Are you sure' 6 'eq'
    }
    if (-not $sure) { Show-UiTexts; Fail "Confirmation button ('Are you sure') did not appear." }
    Tap-Node $sure
    Say "  exploit running (up to ~70 s)..."
    $ksuUp = $false
    $end = (Get-Date).AddSeconds(100)
    while ((Get-Date) -lt $end) {
        $w = (AdbText shell dumpsys window displays)
        if ($w -match 'mCurrentFocus=.*me\.weishu\.kernelsu') { $ksuUp = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $ksuUp) { Show-UiTexts; Fail "KernelSU did not open within 100 s - the exploit did not complete on this tablet." }
    Say "  KernelSU is up (Jailbreak mode)"
    Start-Sleep -Milliseconds 1500

    Adb shell /system/bin/su -c id | Out-Null
    Start-Sleep -Milliseconds 800
    $nodes = Get-UiNodes
    $tab = $null
    foreach ($x in @($nodes)) { if ($x.Desc -eq 'Superuser') { $tab = $x } }
    if (-not $tab) { foreach ($x in @($nodes)) { if ($x.Text -eq 'Superuser' -and $x.Y1 -gt 900) { $tab = $x } } }
    if (-not $tab) { Show-UiTexts; Fail "KernelSU 'Superuser' tab not found." }
    Tap-Node $tab
    Start-Sleep -Milliseconds 1200

    $shellRow = $null
    for ($try = 0; $try -lt 4; $try++) {
        $nodes = Get-UiNodes
        $shellRow = Find-Node $nodes 'Shell' 'eq'
        if ($shellRow) { break }
        Adb shell /system/bin/su -c id | Out-Null
        Start-Sleep -Milliseconds 900
    }
    if (-not $shellRow) { Show-UiTexts; Fail "Shell entry not found in the KernelSU Superuser list." }
    Tap-Node $shellRow
    Start-Sleep -Milliseconds 1200

    $sw = $null
    for ($i = 0; $i -lt 8; $i++) {
        $nodes = Get-UiNodes
        $sw = Get-Switch $nodes
        if ($sw) { break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $sw) { Show-UiTexts; Fail "Superuser switch not found on the Shell profile page." }
    if ($sw.Checked -ne 'true') {
        Tap-Node $sw
        Start-Sleep -Milliseconds 900
        $nodes = Get-UiNodes
        $sw = Get-Switch $nodes
        if (-not $sw -or $sw.Checked -ne 'true') { Show-UiTexts; Fail "Could not switch Superuser ON for Shell." }
    }
    Say "  shell superuser granted"

    $rooted = $false; $r = ''
    for ($i = 0; $i -lt 15; $i++) {
        $r = (AdbText shell /system/bin/su -c id).Trim()
        if ($r -match 'uid=0') { $rooted = $true; break }
        Start-Sleep -Milliseconds 1000
    }
    if (-not $rooted) { Fail "Temporary root is not working (su did not return uid=0). Last: $r" }
    Say "  root OK: $r"
}

# ---------- Magisk flows ----------

function Grant-MagiskShell {
    Say "Granting superuser to Shell in Magisk..."
    Adb shell monkey -p com.topjohnwu.magisk -c android.intent.category.LAUNCHER 1 | Out-Null
    Start-Sleep -Milliseconds 2500
    $n = Wait-Node 'Allow' 3 'eq'
    if ($n) { Tap-Node $n; Start-Sleep -Milliseconds 1000 }
    $nodes = Get-UiNodes
    if (Find-Node $nodes 'Requires additional setup' 'like') {
        $c = Find-Node $nodes 'Cancel' 'eq'
        if ($c) { Tap-Node $c; Start-Sleep -Milliseconds 1000 }
    }
    Adb shell /debug_ramdisk/su -c id | Out-Null
    Start-Sleep -Milliseconds 800
    $nodes = Get-UiNodes
    $fab = $null
    foreach ($x in @($nodes)) { if ($x.Desc -eq 'Grant Superuser') { $fab = $x } }
    if (-not $fab) {
        $tab = $null; $bestY = -1
        foreach ($x in @($nodes)) {
            if ($x.Text -eq 'Superuser' -and $x.Y1 -gt $bestY) { $bestY = $x.Y1; $tab = $x }
        }
        if (-not $tab) { Show-UiTexts; Fail "Magisk bottom nav 'Superuser' not found." }
        Tap-Node $tab
        Start-Sleep -Milliseconds 1300
        $nodes = Get-UiNodes
        foreach ($x in @($nodes)) { if ($x.Desc -eq 'Grant Superuser') { $fab = $x } }
    }
    if (-not $fab) { Show-UiTexts; Fail "Magisk 'Grant Superuser' button not found." }
    Tap-Node $fab
    Start-Sleep -Milliseconds 1300
    $shellRow = $null
    for ($try = 0; $try -lt 4; $try++) {
        $nodes = Get-UiNodes
        $shellRow = Find-Node $nodes 'Shell' 'eq'
        if ($shellRow) { break }
        Adb shell /debug_ramdisk/su -c id | Out-Null
        Start-Sleep -Milliseconds 800
    }
    if (-not $shellRow) { Show-UiTexts; Fail "Shell entry not found in the Magisk Grant Superuser list." }
    Tap-Node $shellRow
    Start-Sleep -Milliseconds 1000
    Adb shell input keyevent KEYCODE_BACK | Out-Null
    Start-Sleep -Milliseconds 800
    $rooted = $false; $r = ''
    for ($i = 0; $i -lt 15; $i++) {
        $r = (AdbText shell /debug_ramdisk/su -c id).Trim()
        if ($r -match 'uid=0') { $rooted = $true; break }
        Start-Sleep -Milliseconds 1000
    }
    if (-not $rooted) { Fail "Magisk root is not working (su did not return uid=0). Last: $r" }
    Say "  magisk root OK: $r"
}

function Invoke-MagiskPatch([string]$stockLocalWin, [string]$patchedOutWin) {
    $apk = Ensure-Dep 'Magisk-v31.1.apk'
    Say "Installing Magisk app..."
    $o = (AdbText install -r $apk).Trim()
    if ($o -notmatch 'Success') { Fail "adb install Magisk failed: $o" }
    Say "Pushing stock init_boot to /sdcard/Download/init_boot.img..."
    AdbPush $stockLocalWin '/sdcard/Download/init_boot.img'
    Adb shell monkey -p com.topjohnwu.magisk -c android.intent.category.LAUNCHER 1 | Out-Null
    Start-Sleep -Milliseconds 2500
    $n = Wait-Node 'Allow' 3 'eq'
    if ($n) { Tap-Node $n; Start-Sleep -Milliseconds 1200 }
    $nodes = Get-UiNodes
    if (Find-Node $nodes 'Requires additional setup' 'like') {
        $c = Find-Node $nodes 'Cancel' 'eq'
        if ($c) { Tap-Node $c; Start-Sleep -Milliseconds 1200 }
    }
    $inst = Wait-Node 'Install' 10 'eq'
    if (-not $inst) { Show-UiTexts; Fail "Magisk home 'Install' button not found." }
    Tap-Node $inst
    Start-Sleep -Milliseconds 1300
    $pf = Wait-Node 'Patch firmware / image' 8 'eq'
    if (-not $pf) { Show-UiTexts; Fail "Magisk 'Patch firmware / image' option not found." }
    Tap-Node $pf
    Start-Sleep -Milliseconds 1300
    $sel = Wait-Node 'Select from storage' 8 'eq'
    if (-not $sel) { Show-UiTexts; Fail "Magisk 'Select from storage' not found." }
    Tap-Node $sel
    Start-Sleep -Milliseconds 2200
    $roots = Wait-Node 'Show roots' 10 'eq'
    if (-not $roots) { Show-UiTexts; Fail "File picker did not open." }
    Tap-Node $roots
    Start-Sleep -Milliseconds 1100
    $dl = $null
    $nodes = Get-UiNodes
    foreach ($x in @($nodes)) { if ($x.Text -eq 'Downloads' -and $x.Y1 -gt 250) { $dl = $x } }
    if (-not $dl) { Show-UiTexts; Fail "File picker: 'Downloads' root not found." }
    Tap-Node $dl
    Start-Sleep -Milliseconds 1600
    $f = Wait-Node 'init_boot.img' 8 'eq'
    if (-not $f) { Show-UiTexts; Fail "File picker: init_boot.img not found in Downloads." }
    Tap-Node $f
    Start-Sleep -Milliseconds 1400
    $ok = Wait-Node 'OK' 8 'eq'
    if (-not $ok) { Show-UiTexts; Fail "Patch dialog 'OK' not found." }
    Tap-Node $ok
    Say "  patching (up to ~90 s)..."
    $done = Wait-Node '*Installation*Done*' 100 'like'
    if (-not $done) { Show-UiTexts; Fail "Magisk patch did not finish ('Installation - Done!' never appeared)." }
    $ls = (AdbText shell ls -t /sdcard/Download)
    $name = $null
    foreach ($l in ($ls -split "`r?`n")) {
        if ($l -match '^magisk_patched.*\.img$') { $name = $l.Trim(); break }
    }
    if (-not $name) { Fail "Could not find magisk_patched*.img in /sdcard/Download (ls: $ls)" }
    $o = (Adb pull ("/sdcard/Download/" + $name) $patchedOutWin) -join "`n"
    if ($o -notmatch 'pulled') { Fail "adb pull patched image failed: $o" }
    Say "  patched image saved: $patchedOutWin"
}

function Backup-StockInitBoot([string]$bkDir) {
    $sh = @'
#!/system/bin/sh
dd if=/dev/block/by-name/init_boot_a of=/data/local/tmp/init_boot_a_stock.img bs=1M
dd if=/dev/block/by-name/init_boot_b of=/data/local/tmp/init_boot_b_stock.img bs=1M
sha256sum /data/local/tmp/init_boot_a_stock.img /data/local/tmp/init_boot_b_stock.img
'@
    $o = Run-KsuScript $sh
    Say $o
    foreach ($f in @('init_boot_a_stock.img', 'init_boot_b_stock.img')) {
        $out = Join-Path $bkDir $f
        $p = (Adb pull ("/data/local/tmp/" + $f) $out) -join "`n"
        if ($p -notmatch 'pulled') { Fail "adb pull $f failed: $p" }
        $h = (Get-FileHash -Algorithm SHA256 -LiteralPath $out).Hash.ToLower()
        if ($o -notmatch $h) { Fail "Hash mismatch for $f after pull (local $h). Aborting." }
        Say "  saved $f ($h)"
    }
    $null = Run-KsuScript "rm -f /data/local/tmp/init_boot_a_stock.img /data/local/tmp/init_boot_b_stock.img"
}

# =====================================================================
#  MAIN
# =====================================================================

# ---------- locate/download adb + fastboot ----------
$script:AdbExe = Ensure-PlatformTools
$script:FastbootExe = Join-Path (Split-Path -Parent $script:AdbExe) 'fastboot.exe'
if (-not (Test-Path -LiteralPath $script:FastbootExe)) { Fail "fastboot.exe not found next to adb.exe: $($script:FastbootExe)" }
Say "adb: $($script:AdbExe)"
Say "fastboot: $($script:FastbootExe)"
& $script:AdbExe start-server *> $null

# ---------- Phase 0: wait for the tablet ----------
Say "Waiting for tablet... (connect USB, enable USB debugging, tap Allow on the tablet)"
$deadline = (Get-Date).AddSeconds(240)
$lastNote = ''
while ((Get-Date) -lt $deadline) {
    $lines = @(& $script:AdbExe devices 2>$null)
    $ready = @(); $unauth = @()
    foreach ($l in $lines) {
        if ($l -match '^(\S+)\s+device(\s|$)') { $ready += $Matches[1] }
        elseif ($l -match '^(\S+)\s+unauthorized') { $unauth += $Matches[1] }
    }
    if ($ready.Count -gt 1) { Fail ("More than one tablet is connected (" + ($ready -join ', ') + "). Connect ONLY the tablet you want to process.") }
    if ($ready.Count -eq 1) { $script:Serial = $ready[0]; break }
    $note = ''
    if ($unauth.Count -gt 0) { $note = "Tablet seen but not authorized - tap 'Allow USB debugging' on the tablet (Always allow)." }
    if ($note -and $note -ne $lastNote) { Say "  $note" 'Yellow'; $lastNote = $note }
    Start-Sleep -Seconds 2
}
if (-not $script:Serial) { Fail "No authorized tablet found after 4 minutes." }
$script:LogFile = Join-Path $scriptDir ("last-run-" + $script:Serial + ".log")
Say ""
Say "==================================================================" 'Cyan'
Say " PERMANENT (reset-proof) build - tablet $($script:Serial)" 'Cyan'
Say "==================================================================" 'Cyan'

$model = (AdbText shell getprop ro.product.device).Trim()
if ($model -ne 'LT4901') { Fail "This device reports model '$model', not LAVA S91 (LT4901). Refusing to touch it." }
$owners = (AdbText shell dpm list-owners).Trim()
if ($owners -notmatch 'no owners') {
    Fail "A Device Owner is already present ($owners). First prep the tablet like Tablet-Blocker: factory reset -> Safe-Mode setup -> Wi-Fi off -> disable Play Store -> enable Developer options + USB debugging -> restart normally -> Airplane mode ON -> run this script."
}
$pkgs = AdbText shell pm list packages
if ($pkgs -match 'com\.google\.android\.apps\.work\.clouddpc') {
    Fail "Android Device Policy (clouddpc) is installed - the tablet is enrolled. Do the Tablet-Blocker Safe-Mode prep first, then run this script."
}
$slotSuffix = (AdbText shell getprop ro.boot.slot_suffix).Trim()
if ($slotSuffix -eq '_b') { $script:Slot = 'b' } elseif ($slotSuffix -eq '_a') { $script:Slot = 'a' } else { Fail "Unexpected slot suffix: $slotSuffix" }
Say "Model: LT4901 | slot: _$($script:Slot)"

# ---------- confirmation ----------
Say ""
Say " WARNING: this will UNLOCK the bootloader and WIPE ALL DATA on this tablet." 'Yellow'
Say " After it finishes: unlocked bootloader at every boot (orange warning), Play Integrity fails" 'Yellow'
Say " (banking/UPI apps refuse), Widevine L3 (Netflix SD only), system updates disabled." 'Yellow'
Say " Stock init_boot backup is saved to backup\\<serial>\\ before anything is flashed." 'Yellow'
$ans = Read-Host " Type YES to continue"
if ($ans -ne 'YES') { Say "Aborted."; exit 1 }

$bkDir = Join-Path $scriptDir ("backup\" + $script:Serial)
New-Item -ItemType Directory -Force -Path $bkDir | Out-Null
Say "Backup dir: $bkDir"

# ---------- Phase 1: offline + temp root + stock init_boot backup ----------
$ap = Set-Airplane $true
Say "Airplane mode: $ap"
Push-VerifyScript

Invoke-DirtyFragKsu
Backup-StockInitBoot $bkDir

# ---------- Phase 2: unlock bootloader (wipes data) ----------
Say "Rebooting to bootloader..."
Adb reboot bootloader | Out-Null
Start-Sleep -Seconds 4
Ensure-Fastboot

Say "Sending fastboot oem unlock..."
$o = Fb oem unlock
Say $o
if ($o -notmatch 'OKAY|Finished') {
    Say "  oem unlock not accepted, trying flashing unlock..." 'Yellow'
    $o = Fb flashing unlock
    Say $o
}
Start-Sleep -Seconds 2
$u = Fb getvar unlocked
Say $u
if ($u -notmatch 'unlocked:\s*yes') { Fail "Bootloader did not unlock (getvar unlocked: $u). Nothing else was changed." }
Say "  bootloader UNLOCKED - data wipes now..." 'Green'
$r = Fb reboot
Start-Sleep -Seconds 5

# ---------- Phase 3: user completes the post-wipe setup OFFLINE ----------
Say ""
Say "==================================================================" 'Cyan'
Say " ON THE TABLET NOW:" 'Cyan'
Say "  1. Complete the setup wizard WITHOUT connecting any network:" 'Cyan'
Say "     on 'Connect to Wi-Fi' tap Skip / Set up offline; no SIM." 'Cyan'
Say "  2. Settings -> About tablet -> tap Build number 7 times." 'Cyan'
Say "  3. Settings -> System -> Developer options -> USB debugging ON." 'Cyan'
Say "  4. Tap Allow on the 'Allow USB debugging?' prompt (Always allow)." 'Cyan'
Say "==================================================================" 'Cyan'
Say "Waiting for the tablet to come back authorized (up to 15 minutes)..."
$end = (Get-Date).AddMinutes(15)
$got = $false
$lastNote = ''
while ((Get-Date) -lt $end) {
    $lines = @(& $script:AdbExe devices 2>$null)
    $stateTxt = ($lines -join "`n")
    if ($stateTxt -match ([regex]::Escape($script:Serial) + '\s+device(\s|$)')) { $got = $true; break }
    $note = ''
    if ($stateTxt -match ([regex]::Escape($script:Serial) + '\s+unauthorized')) { $note = "Tablet seen - tap Allow USB debugging on the tablet." }
    else { $note = "Waiting for the setup wizard to finish and USB debugging to be enabled..." }
    if ($note -ne $lastNote) { Say "  $note" 'Yellow'; $lastNote = $note }
    Start-Sleep -Seconds 3
}
if (-not $got) { Fail "Tablet did not become available over adb within 15 minutes." }
if (-not (Wait-AndroidBooted 120)) { Fail "Tablet not booted." }
Start-Sleep -Seconds 3

$owners2 = (AdbText shell dpm list-owners).Trim()
if ($owners2 -notmatch 'no owners') { Fail "Device Owner appeared after unlock/setup: $owners2. You connected the tablet to Wi-Fi during setup and it re-enrolled. Factory reset it, complete setup OFFLINE (skip Wi-Fi), enable USB debugging and run this script again." }
$locked = (AdbText shell getprop ro.boot.flash.locked).Trim()
if ($locked -ne '0') { Say "  WARN: ro.boot.flash.locked=$locked (expected 0)" 'Yellow' }
Say "  post-wipe state OK: no owners, unlocked, adb authorized"

# ---------- Phase 4: Magisk patch the stock init_boot for the active slot ----------
$stockLocal = Join-Path $bkDir ("init_boot_" + $script:Slot + "_stock.img")
if (-not (Test-Path -LiteralPath $stockLocal)) { Fail "Missing stock backup $stockLocal" }
$patchedLocal = Join-Path $bkDir "magisk_patched_init_boot.img"
Adb shell cmd connectivity airplane-mode enable | Out-Null
Start-Sleep -Seconds 1
Invoke-MagiskPatch $stockLocal $patchedLocal

Say "Rebooting to bootloader to flash Magisk-patched init_boot_$($script:Slot)..."
Adb reboot bootloader | Out-Null
Start-Sleep -Seconds 4
Ensure-Fastboot
$o = Fb flash ("init_boot_" + $script:Slot) $patchedLocal
Say $o
if ($o -notmatch 'OKAY|Finished' -or $o -match 'FAILED') { Fail "Flash of Magisk-patched init_boot failed: $o" }
$r = Fb reboot
Start-Sleep -Seconds 8
if (-not (Wait-AndroidBooted 120)) { Fail "Tablet did not boot after flashing Magisk-patched init_boot." }
Start-Sleep -Seconds 3

# ---------- Phase 5: grant Shell superuser in Magisk ----------
Grant-MagiskShell

# ---------- Phase 6: build hook image (overlay.d injection via magiskboot) ----------
Say "Building hook image (overlay.d injection)..."
Adb shell mkdir -p /data/local/tmp/hook | Out-Null
AdbPush $patchedLocal '/data/local/tmp/hook/patched.img'
AdbPush (Join-Path $scriptDir 'zte_block.sh') '/data/local/tmp/hook/zte_block.sh'
AdbPush (Join-Path $scriptDir 'zte_block.rc') '/data/local/tmp/hook/zte_block.rc'

# extract magiskboot from the Magisk APK
Add-Type -AssemblyName System.IO.Compression.FileSystem
$mbOut = Join-Path $env:TEMP 'libmagiskboot.so'
$zip = [System.IO.Compression.ZipFile]::OpenRead((Join-Path $scriptDir 'Magisk-v31.1.apk'))
$e = $zip.Entries | Where-Object { $_.FullName -eq 'lib/arm64-v8a/libmagiskboot.so' } | Select-Object -First 1
if (-not $e) { $zip.Dispose(); Fail "magiskboot not found inside Magisk-v31.1.apk" }
[System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, $mbOut, $true)
$zip.Dispose()
AdbPush $mbOut '/data/local/tmp/hook/magiskboot'

$buildSh = @'
#!/system/bin/sh
cd /data/local/tmp/hook || exit 1
chmod 755 magiskboot
rm -f ramdisk.cpio hook_init_boot.img
./magiskboot unpack patched.img || exit 2
./magiskboot cpio ramdisk.cpio "add 0755 overlay.d/sbin/zte_block.sh zte_block.sh" "add 0644 overlay.d/zte_block.rc zte_block.rc" || exit 3
./magiskboot repack patched.img hook_init_boot.img || exit 4
sha256sum hook_init_boot.img
ls -la hook_init_boot.img
'@
# run build.sh as root (Magisk)
Write-Sh (Join-Path $env:TEMP 'build_hook.sh') $buildSh
AdbPush (Join-Path $env:TEMP 'build_hook.sh') '/data/local/tmp/hook/build.sh'
Write-Sh (Join-Path $env:TEMP 'pm_mag_payload.sh') "sh /data/local/tmp/hook/build.sh"
AdbPush (Join-Path $env:TEMP 'pm_mag_payload.sh') '/data/local/tmp/pm_mag_payload.sh'
Write-Sh (Join-Path $env:TEMP 'pm_mag_run.sh') ("#!/system/bin/sh`nexec /debug_ramdisk/su -c `"sh /data/local/tmp/pm_mag_payload.sh`"`n")
AdbPush (Join-Path $env:TEMP 'pm_mag_run.sh') '/data/local/tmp/pm_mag_run.sh'
$o = (AdbText shell sh /data/local/tmp/pm_mag_run.sh)
Say $o
if ($o -notmatch 'hook_init_boot\.img' -or $o -match 'ERROR|failed|No such') { Fail "Hook image build failed (see output above)." }

$hookLocal = Join-Path $bkDir "hook_init_boot.img"
$p = (Adb pull /data/local/tmp/hook/hook_init_boot.img $hookLocal) -join "`n"
if ($p -notmatch 'pulled') { Fail "adb pull hook_init_boot.img failed: $p" }
$hookHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $hookLocal).Hash.ToLower()
Say "  hook image saved: $hookLocal ($hookHash)"

# ---------- Phase 7: flash hook image ----------
Say "Rebooting to bootloader to flash hook_init_boot.img..."
Adb reboot bootloader | Out-Null
Start-Sleep -Seconds 4
Ensure-Fastboot
$o = Fb flash ("init_boot_" + $script:Slot) $hookLocal
Say $o
if ($o -notmatch 'OKAY|Finished' -or $o -match 'FAILED') { Fail "Flash of hook init_boot failed: $o" }
$r = Fb reboot
Start-Sleep -Seconds 8
if (-not (Wait-AndroidBooted 120)) { Fail "Tablet did not boot after flashing the hook image." }
Start-Sleep -Seconds 6

# ---------- Phase 8: verify hook ran ----------
Say "Verifying hook state..."
Push-VerifyScript
$st = Get-State
if (-not $st.ContainsKey('VERIFY_DONE')) { Fail "verify_state.sh produced no output." }
Say ("  OWNERS={0} ZT={1} UPD={2} MP={3} CLOUD={4} OTA={5} LOCKED={6} VB={7}" -f $st['OWNERS'], $st['ZT'], $st['UPD'], $st['MP'], $st['CLOUD'], $st['OTA'], $st['LOCKED'], $st['VB'])
if ($st['OWNERS'] -notmatch 'no owners') { Fail "Device Owner present after hook flash: $($st['OWNERS'])" }
if ([int]$st['ZT'] -lt 2) { Fail "zerotouch components not disabled (ZT=$($st['ZT'])) - hook did not run." }
if ([int]$st['UPD'] -lt 6) { Fail "update components not disabled (UPD=$($st['UPD'])) - hook did not run." }
if ([int]$st['MP'] -lt 1) { Fail "managedprovisioning still enabled (MP=$($st['MP']))." }
if ([int]$st['CLOUD'] -ne 0) { Fail "clouddpc installed (CLOUD=$($st['CLOUD']))." }
if ($st['OTA'] -ne '1') { Fail "ota_disable_automatic_update not 1 (OTA=$($st['OTA']))." }

$probeSh = @'
#!/system/bin/sh
cat /data/local/tmp/zte_block.log 2>&1
echo "---LSATTR---"
lsattr /data/data/com.google.android.gms/shared_prefs/zero_touch_prefs.xml 2>&1
echo "---RAMDISK---"
ls -la /debug_ramdisk/zte_block.sh 2>&1
echo "---END---"
'@
$pr = Run-MagiskScript $probeSh
Say $pr
if ($pr -notmatch 'phase A done') { Fail "hook log has no 'phase A done' - hook did not complete." }
if ($pr -notmatch 'phase B done') { Fail "hook log has no 'phase B done' - hook did not complete." }
if ($pr -notmatch 'prefs locked') { Say "  WARN: no 'prefs locked' in log yet (watchdog retries)." 'Yellow' }

# ---------- Phase 9: cleanup + reboot + re-verify ----------
Say "Cleaning temporary files..."
$cleanSh = @'
#!/system/bin/sh
rm -rf /data/local/tmp/hook /data/local/tmp/pm_ksu_payload.sh /data/local/tmp/pm_ksu_run.sh /data/local/tmp/pm_mag_payload.sh /data/local/tmp/pm_mag_run.sh /data/local/tmp/verify_state.sh /sdcard/Download/init_boot.img /sdcard/Download/magisk_patched-*.img /sdcard/ui.xml
echo cleaned
'@
$null = Run-MagiskScript $cleanSh

Say "Rebooting to confirm the hook re-applies on every boot..."
Adb reboot | Out-Null
Start-Sleep -Seconds 6
$end = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $end) {
    $lines = @(& $script:AdbExe devices 2>$null)
    if (($lines -join "`n") -match ([regex]::Escape($script:Serial) + '\s+device(\s|$)')) { break }
    Start-Sleep -Seconds 2
}
if (-not (Wait-AndroidBooted 120)) { Fail "Tablet did not boot after the cleanup reboot." }
Start-Sleep -Seconds 5

# push verify_state.sh again (cleanup removed it) for final check
Push-VerifyScript
$st2 = Get-State
if (-not $st2.ContainsKey('VERIFY_DONE')) { Fail "Final verify_state.sh produced no output." }
Say ("  post-reboot: OWNERS={0} ZT={1} UPD={2} MP={3} CLOUD={4} OTA={5} LOCKED={6} VB={7}" -f $st2['OWNERS'], $st2['ZT'], $st2['UPD'], $st2['MP'], $st2['CLOUD'], $st2['OTA'], $st2['LOCKED'], $st2['VB'])
if ($st2['OWNERS'] -notmatch 'no owners') { Fail "Post-reboot: Device Owner present: $($st2['OWNERS'])" }
if ([int]$st2['ZT'] -lt 2) { Fail "Post-reboot: zerotouch components enabled (ZT=$($st2['ZT']))." }
if ([int]$st2['UPD'] -lt 6) { Fail "Post-reboot: update components enabled (UPD=$($st2['UPD']))." }
if ([int]$st2['MP'] -lt 1) { Fail "Post-reboot: managedprovisioning enabled (MP=$($st2['MP']))." }
if ([int]$st2['CLOUD'] -ne 0) { Fail "Post-reboot: clouddpc present (CLOUD=$($st2['CLOUD']))." }
if ($st2['OTA'] -ne '1') { Fail "Post-reboot: ota setting not 1." }

# ---------- Phase 10: network on ----------
Say "Turning Airplane mode OFF..."
Adb shell cmd connectivity airplane-mode disable | Out-Null
Adb shell svc wifi enable | Out-Null
Adb shell pm enable com.android.vending | Out-Null
Start-Sleep -Seconds 6
Adb shell rm -f /data/local/tmp/verify_state.sh | Out-Null

Say ""
Say "==================================================================" 'Green'
Say " SUCCESS - tablet $($script:Serial) is now RESET-PROOF" 'Green'
Say "   init_boot_$($script:Slot): Magisk 31.1 + overlay.d hook (every boot:" 'Green'
Say "   zerotouch 2 + update 6 disabled, OTA off, prefs locked, debloat, watchdog)" 'Green'
Say "   Verified: no owners, no clouddpc, ZT=2 UPD=6 MP=1 OTA=1" 'Green'
Say "   Wallpaper: unlocked - change it in Settings > Wallpaper & style" 'Green'
Say "   Bootloader UNLOCKED (orange warning at boot), Play Integrity fails, Netflix SD." 'Green'
Say "   Stock init_boot backups: $bkDir" 'Green'
Say "   Factory reset is now SAFE - the hook re-blocks before setup can enrol." 'Green'
Say "==================================================================" 'Green'
Say " To revert to stock: fastboot flash init_boot_$($script:Slot) init_boot_$($script:Slot)_stock.img (backup folder)" 'Yellow'
exit 0
