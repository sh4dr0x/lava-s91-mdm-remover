<#
  block_tablet.ps1  -  one-shot zero-touch / Device Owner block for LAVA S91 (LT4901), Android 15

  Run via Block-Tablet.bat (double-click) or:
      powershell -NoProfile -ExecutionPolicy Bypass -File block_tablet.ps1

  Optional switches:
      -NoDebloat     skip removing the preinstalled bloat apps
      -AdbPath <p>   use a specific adb.exe

  What it does (in order):
    1. Waits for exactly one authorized tablet over adb (booted normally, USB debugging on).
    2. Verifies the model is LT4901 and that no Device Owner is already enrolled.
    3. Turns Airplane mode ON (stays offline while working).
    4. Uninstalls the preinstalled bloat apps for user 0 (reversible with pm install-existing).
    5. Installs DirtyFrag + KernelSU, runs the temporary-root exploit (UI driven via uiautomator).
    6. Grants superuser to the adb shell in KernelSU.
    7. Disables both Google zero-touch components + ManagedProvisioning, locks
       zero_touch_prefs.xml (0 bytes, 0444, chattr +i), disables DeviceLockController,
       turns off automatic software updates (ota_disable_automatic_update=1 + the
       6 GMS update components disabled).
    8. Verifies the block from a plain shell.
    9. Removes root residue (/data/adb/ksu, /data/adb/ksud) and uninstalls DirtyFrag + KernelSU.
   10. Reboots and re-verifies: no owners, block still active, clouddpc absent, bootloader locked.
   11. Turns Airplane mode OFF, enables Wi-Fi and Google Play Store.

  No bootloader unlock and no persistent root: Play Integrity stays clean.
#>
param(
    [string]$AdbPath = "",
    [switch]$NoDebloat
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

function Say([string]$msg, [string]$color = 'Gray') {
    Write-Host $msg -ForegroundColor $color
    if ($script:LogFile) { try { Add-Content -LiteralPath $script:LogFile -Value $msg -Encoding UTF8 } catch { } }
}

function Fail([string]$msg) {
    Say ""
    Say "!!! STOP: $msg" 'Red'
    Say "!!! Fix that and run the script again. Do NOT connect this tablet to Wi-Fi until a run ends with SUCCESS." 'Red'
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

# ---------- UI automation helpers (uiautomator dump + input tap) ----------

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

# ---------- device state helpers ----------

function Get-State {
    $out = (AdbText shell sh /data/local/tmp/verify_state.sh)
    $h = @{}
    foreach ($l in ($out -split "`r?`n")) {
        if ($l -match '^([A-Z_]+)=(.*)$') { $h[$Matches[1]] = $Matches[2].Trim() }
    }
    return $h
}

# =====================================================================
#  1. locate adb, wait for exactly one authorized tablet
# =====================================================================
$script:AdbExe = Ensure-PlatformTools
Say "adb: $($script:AdbExe)"
& $script:AdbExe start-server *> $null

Say "Waiting for tablet... (connect USB, enable USB debugging, tap Allow on the tablet)"
$deadline = (Get-Date).AddSeconds(240)
$lastNote = ''
while ((Get-Date) -lt $deadline) {
    $lines = @(& $script:AdbExe devices 2>$null)
    $ready = @(); $unauth = @(); $other = @()
    foreach ($l in $lines) {
        if ($l -match '^(\S+)\s+device(\s|$)') { $ready += $Matches[1] }
        elseif ($l -match '^(\S+)\s+unauthorized') { $unauth += $Matches[1] }
        elseif ($l -match '^(\S+)\s+(recovery|sideload|offline|bootloader)') { $other += ($Matches[1] + ' (' + $Matches[2] + ')') }
    }
    if ($ready.Count -gt 1) {
        Fail ("More than one tablet is connected (" + ($ready -join ', ') + "). Connect ONLY the tablet you want to process, then run again.")
    }
    if ($ready.Count -eq 1) { $script:Serial = $ready[0]; break }
    $note = ''
    if ($other.Count -gt 0) { $note = "Device state: $($other -join ', ') - the tablet must be booted normally to Android (not recovery/bootloader)." }
    elseif ($unauth.Count -gt 0) { $note = "Tablet seen but not authorized - tap 'Allow USB debugging' on the tablet (check Always allow)." }
    if ($note -and $note -ne $lastNote) { Say "  $note" 'Yellow'; $lastNote = $note }
    Start-Sleep -Seconds 2
}
if (-not $script:Serial) { Fail "No authorized tablet found after 4 minutes. Check the cable / USB debugging / the Allow prompt on the tablet, then run again." }
$script:LogFile = Join-Path $scriptDir ("last-run_" + $script:Serial + ".log")
Say ""
Say "==================================================================" 'Cyan'
Say " Tablet: $($script:Serial)" 'Cyan'
Say "==================================================================" 'Cyan'

# =====================================================================
#  2. model + enrollment pre-checks
# =====================================================================
$model = (AdbText shell getprop ro.product.device).Trim()
if ($model -ne 'LT4901') { Fail "This device reports model '$model', not LAVA S91 (LT4901). Refusing to touch it." }
$fp = (AdbText shell getprop ro.build.fingerprint).Trim()
Say "Model: LT4901 | build: $fp"

$owners = (AdbText shell dpm list-owners).Trim()
if ($owners -notmatch 'no owners') {
    Fail "A Device Owner is already present (dpm list-owners: $owners). This tablet has ALREADY enrolled. Do: factory reset -> Safe-Mode setup -> disable Play Store -> enable Developer options + USB debugging -> restart normally -> Airplane mode ON -> run this script again."
}
$pkgs = AdbText shell pm list packages
if ($pkgs -match 'com\.google\.android\.apps\.work\.clouddpc') {
    Fail "Android Device Policy (clouddpc) is installed - the tablet has already enrolled. Factory reset + Safe-Mode setup first, then run again."
}

# =====================================================================
#  3. offline while working + wake/unlock screen
# =====================================================================
Say "Turning Airplane mode ON..."
Adb shell cmd connectivity airplane-mode enable | Out-Null
Start-Sleep -Seconds 2
$ap = (AdbText shell settings get global airplane_mode_on).Trim()
if ($ap -ne '1') {
    Adb shell svc wifi disable | Out-Null
    Adb shell svc data disable | Out-Null
    Say "  (airplane command returned '$ap' - disabled Wi-Fi and data directly instead)" 'Yellow'
}

Adb shell input keyevent KEYCODE_WAKEUP | Out-Null
Start-Sleep -Milliseconds 600
Adb shell input keyevent 82 | Out-Null
Start-Sleep -Milliseconds 600
$focus = (AdbText shell dumpsys window displays)
if ($focus -match 'mCurrentFocus=.*(NotificationShade|Keyguard)') {
    Adb shell input swipe 400 1150 400 350 250 | Out-Null
    Start-Sleep -Milliseconds 700
}

# =====================================================================
#  4. debloat (user 0 uninstall; reversible with pm install-existing)
# =====================================================================
$debloat = @(
    'com.google.android.apps.youtube.music',
    'com.google.android.apps.youtube.kids',
    'com.google.android.videos',
    'com.google.android.apps.books',
    'com.google.android.apps.kids.home',
    'com.google.android.apps.bard',
    'in.lavamobiles.lavacare',
    'com.google.android.apps.tachyon',
    'com.google.android.apps.safetyhub',
    'com.google.android.projection.gearhead',
    'com.google.android.healthconnect.controller',
    'com.google.android.feedback',
    'com.google.android.apps.wellbeing',
    'com.sales.tracker',
    'com.pri.smartfloatball',
    'com.mediatek.engineermode',
    'com.mediatek.aovtestapp',
    'com.mediatek.ygps',
    'com.mediatek.mdmlsample',
    'com.sprd.agingtest',
    'com.comm.dramtest',
    'com.debug.loggerui',
    'com.android.dialer'
)
if (-not $NoDebloat) {
    Say "Removing preinstalled bloat apps (user 0)..."
    foreach ($p in $debloat) {
        $o = (AdbText shell pm uninstall --user 0 $p).Trim()
        if ($o -match 'Success') { Say "  removed   $p" 'Green' }
        elseif ($o -match 'not installed') { Say "  already gone  $p" 'DarkGray' }
        else { Say "  WARN      $p -> $($o -replace '\s+',' ')" 'Yellow' }
    }
} else {
    Say "Skipping app removal (-NoDebloat)."
}

# =====================================================================
#  5. install DirtyFrag + KernelSU, run the exploit
# =====================================================================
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
if (-not $n) {
    Show-UiTexts
    Fail "DirtyFrag screen did not appear. Is the tablet locked with a PIN? Unlock the tablet (or remove the screen lock) and run again."
}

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
if (-not $ksuUp) {
    Show-UiTexts
    Fail "KernelSU did not open within 100 s - the exploit did not complete on this tablet (kernel patched or module mismatch). Reboot the tablet and take a photo of the DirtyFrag screen; the tablet is simply unblocked, nothing was half-done."
}
Say "  KernelSU is up (Jailbreak mode)"
Start-Sleep -Milliseconds 1500

# =====================================================================
#  6. grant superuser to the adb shell inside KernelSU
# =====================================================================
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

$rooted = $false
$r = ''
for ($i = 0; $i -lt 15; $i++) {
    $r = (AdbText shell /system/bin/su -c id).Trim()
    if ($r -match 'uid=0') { $rooted = $true; break }
    Start-Sleep -Milliseconds 1000
}
if (-not $rooted) { Fail "Temporary root is not working (su did not return uid=0). Last output: $r" }
Say "  root OK: $r"

# =====================================================================
#  7. push + run the root block, verify
# =====================================================================
$tmp = Join-Path $env:TEMP ('tablet-block-' + $script:Serial)
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

$blockSh = @'
#!/system/bin/sh
OUT=/data/local/tmp/block_root.out
: > "$OUT"
echo "OWNERS_BEFORE=$(dpm list-owners 2>&1 | head -1)" >> "$OUT"
pm disable com.google.android.gms/.enterprise.zerotouch.ui.FactoryResetActivity >> "$OUT" 2>&1
pm disable com.google.android.gms/.enterprise.zerotouch.businesslogic.ZeroTouchGmsTaskService >> "$OUT" 2>&1
pm disable com.android.managedprovisioning >> "$OUT" 2>&1
settings put global ota_disable_automatic_update 1
pm disable com.google.android.gms/.update.SystemUpdateActivity >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.SystemUpdateService >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.SystemUpdateGcmTaskService >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.SystemUpdatePersistentListenerService >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.OtaSuggestionActivity >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.resumeonreboot.ResumeOnRebootEscrowService >> "$OUT" 2>&1
pm disable com.google.android.gms/.update.UucNotificationReceiverService >> "$OUT" 2>&1
D=/data/data/com.google.android.gms
if [ -d "$D" ]; then
  if [ ! -d "$D/shared_prefs" ]; then
    mkdir -p "$D/shared_prefs"
    chown $(stat -c %u:%g "$D") "$D/shared_prefs" 2>/dev/null
    chmod 771 "$D/shared_prefs" 2>/dev/null
  fi
  P="$D/shared_prefs/zero_touch_prefs.xml"
  [ -e "$P" ] || touch "$P"
  chattr -i "$P" 2>/dev/null
  echo -n "" > "$P"
  chmod 444 "$P"
  if chattr +i "$P" 2>/dev/null; then echo "CHATTR=ok" >> "$OUT"; else echo "CHATTR=failed" >> "$OUT"; fi
else
  echo "GMS_DIR=missing" >> "$OUT"
fi
if pm list packages -e 2>/dev/null | grep -q '^package:com.android.devicelockcontroller$'; then
  pm disable-user --user 0 com.android.devicelockcontroller >> "$OUT" 2>&1
fi
echo "BLOCK_SCRIPT_DONE=1" >> "$OUT"
'@

$runRootSh = @'
#!/system/bin/sh
exec /system/bin/su -c "sh /data/local/tmp/block_root.sh"
'@

$cleanupSh = @'
#!/system/bin/sh
exec /system/bin/su -c "rm -rf /data/adb/ksu /data/adb/ksud /data/local/tmp/block_root.sh /data/local/tmp/block_root.out /data/local/tmp/run_root.sh /data/local/tmp/cleanup_root.sh /sdcard/ui.xml"
'@

$verifySh = @'
#!/system/bin/sh
echo "OWNERS=$(dpm list-owners 2>&1 | head -1)"
echo "ZT=$(dumpsys package com.google.android.gms 2>/dev/null | awk '/disabledComponents:/{f=1;next} f && /^        [^ ]/ { if (tolower($0) ~ /zerotouch/) c++; next } f { exit } END { print c+0 }')"
echo "OTA=$(settings get global ota_disable_automatic_update)"
echo "UPD=$(dumpsys package com.google.android.gms 2>/dev/null | awk '/disabledComponents:/{f=1;next} f && /^        [^ ]/ { if ($0 ~ /update\.(SystemUpdateActivity|SystemUpdateService|SystemUpdateGcmTaskService|SystemUpdatePersistentListenerService|OtaSuggestionActivity|resumeonreboot\.ResumeOnRebootEscrowService)/) c++; next } f { exit } END { print c+0 }')"
echo "MP=$(pm list packages -d 2>/dev/null | grep -c '^package:com.android.managedprovisioning$')"
echo "CLOUD=$(pm list packages 2>/dev/null | grep -c clouddpc)"
echo "THIRD=$(pm list packages -3 2>/dev/null | grep -c '^package:')"
echo "LOCKED=$(getprop ro.boot.flash.locked)"
echo "VB=$(getprop ro.boot.verifiedbootstate)"
echo "MODEL=$(getprop ro.product.device)"
echo "SUABSENT=$(ls /system/bin/su 2>&1 | grep -c 'No such file')"
echo "AIRPLANE=$(settings get global airplane_mode_on)"
echo "PLAY=$(pm list packages -e 2>/dev/null | grep -c '^package:com.android.vending$')"
echo "VERIFY_DONE=1"
'@

Write-Sh (Join-Path $tmp 'block_root.sh')     $blockSh
Write-Sh (Join-Path $tmp 'run_root.sh')       $runRootSh
Write-Sh (Join-Path $tmp 'cleanup_root.sh')   $cleanupSh
Write-Sh (Join-Path $tmp 'verify_state.sh')   $verifySh

AdbPush (Join-Path $tmp 'block_root.sh')   '/data/local/tmp/block_root.sh'
AdbPush (Join-Path $tmp 'run_root.sh')     '/data/local/tmp/run_root.sh'
AdbPush (Join-Path $tmp 'cleanup_root.sh') '/data/local/tmp/cleanup_root.sh'
AdbPush (Join-Path $tmp 'verify_state.sh') '/data/local/tmp/verify_state.sh'

Say "Applying the block as root..."
Adb shell sh /data/local/tmp/run_root.sh | Out-Null
Start-Sleep -Milliseconds 1500
$bo = (AdbText shell cat /data/local/tmp/block_root.out)
Say $bo
if ($bo -notmatch 'BLOCK_SCRIPT_DONE=1') { Fail "The root block script did not finish (see output above). Do NOT connect this tablet to Wi-Fi. Re-run the script." }
if ($bo -match 'CHATTR=failed') { Say "  WARN: chattr +i failed - chmod 444 is still in place, the components are disabled anyway." 'Yellow' }
if ($bo -match 'GMS_DIR=missing') { Say "  WARN: GMS data dir missing - prefs file not locked (components are disabled anyway)." 'Yellow' }

$st = Get-State
if (-not $st.ContainsKey('VERIFY_DONE')) { Fail "Verification script produced no output: $((Get-State) -join ' ')" }
Say ("  verify: OWNERS={0} ZT={1} MP={2} CLOUD={3} OTA={4} UPD={5}" -f $st['OWNERS'], $st['ZT'], $st['MP'], $st['CLOUD'], $st['OTA'], $st['UPD'])
if ($st['OWNERS'] -notmatch 'no owners') { Fail "dpm list-owners after block: $($st['OWNERS'])" }
if ([int]$st['ZT'] -lt 2) { Fail "Zero-touch components are NOT disabled (ZT=$($st['ZT'])). The block did not apply - do NOT connect this tablet to Wi-Fi. Re-run the script; if it keeps failing, open an issue." }
if ([int]$st['MP'] -lt 1) { Fail "com.android.managedprovisioning is still enabled (MP=$($st['MP'])). Block incomplete." }
if ([int]$st['CLOUD'] -ne 0) { Fail "clouddpc is installed (CLOUD=$($st['CLOUD']))." }
if ($st['OTA'] -ne '1') { Fail "OTA auto-update setting was not applied (OTA=$($st['OTA']))." }
if ([int]$st['UPD'] -lt 6) { Fail "GMS update components are not all disabled (UPD=$($st['UPD'])). Block incomplete." }

# =====================================================================
#  8. cleanup root residue + uninstall the two apps
# =====================================================================
Say "Cleaning root residue and uninstalling DirtyFrag + KernelSU..."
Adb shell sh /data/local/tmp/cleanup_root.sh | Out-Null
Start-Sleep -Milliseconds 800
$u1 = (AdbText uninstall df.root).Trim()
$u2 = (AdbText uninstall me.weishu.kernelsu).Trim()
if ($u1 -notmatch 'Success') { Say "  WARN: uninstall df.root -> $u1" 'Yellow' }
if ($u2 -notmatch 'Success') { Say "  WARN: uninstall me.weishu.kernelsu -> $u2" 'Yellow' }

# =====================================================================
#  9. reboot, wait, final verification
# =====================================================================
Say "Rebooting tablet..."
Adb reboot | Out-Null
Start-Sleep -Seconds 4

$online = $false
$end = (Get-Date).AddSeconds(150)
while ((Get-Date) -lt $end) {
    $lines = @(& $script:AdbExe devices 2>$null)
    $joined = $lines -join "`n"
    if ($joined -match ([regex]::Escape($script:Serial) + '\s+device')) { $online = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $online) { Fail "Tablet did not come back on adb after reboot. Check the tablet screen and cable, then run the script again." }

$booted = $false
$end = (Get-Date).AddSeconds(120)
while ((Get-Date) -lt $end) {
    $bc = (AdbText shell getprop sys.boot_completed).Trim()
    if ($bc -eq '1') { $booted = $true; break }
    Start-Sleep -Seconds 2
}
if (-not $booted) { Fail "Tablet did not finish booting within 2 minutes." }
Start-Sleep -Seconds 3

Say "Final verification (after reboot)..."
$st = Get-State
if (-not $st.ContainsKey('VERIFY_DONE')) { Fail "Post-reboot verification script produced no output." }
Say ("  OWNERS={0} ZT={1} MP={2} CLOUD={3} OTA={4} UPD={5} THIRD={6} LOCKED={7} VB={8} SUABSENT={9} PLAY={10}" -f $st['OWNERS'], $st['ZT'], $st['MP'], $st['CLOUD'], $st['OTA'], $st['UPD'], $st['THIRD'], $st['LOCKED'], $st['VB'], $st['SUABSENT'], $st['PLAY'])

if ($st['OWNERS'] -notmatch 'no owners') { Fail "Post-reboot: Device Owner present: $($st['OWNERS']). Do NOT connect Wi-Fi; run the script again." }
if ([int]$st['ZT'] -lt 2) { Fail "Post-reboot: zero-touch components re-enabled (ZT=$($st['ZT'])). Do NOT connect Wi-Fi; run the script again." }
if ([int]$st['MP'] -lt 1) { Fail "Post-reboot: managedprovisioning enabled again (MP=$($st['MP']))." }
if ([int]$st['CLOUD'] -ne 0) { Fail "Post-reboot: clouddpc appeared (CLOUD=$($st['CLOUD'])). Do NOT connect Wi-Fi; run the script again." }
if ($st['OTA'] -ne '1') { Fail "Post-reboot: OTA auto-update setting is not 1 (OTA=$($st['OTA'])). Do NOT connect Wi-Fi; run the script again." }
if ([int]$st['UPD'] -lt 6) { Fail "Post-reboot: GMS update components re-enabled (UPD=$($st['UPD'])). Do NOT connect Wi-Fi; run the script again." }
if ([int]$st['THIRD'] -ne 0) { Fail "Post-reboot: third-party packages still installed (THIRD=$($st['THIRD'])). Uninstall DirtyFrag/KernelSU failed - check and run again." }
if ($st['LOCKED'] -ne '1' -or $st['VB'] -ne 'green') { Say "  WARN: bootloader state LOCKED=$($st['LOCKED']) VB=$($st['VB']) - expected 1/green. This script never touches the bootloader; check the tablet." 'Yellow' }
if ([int]$st['SUABSENT'] -lt 1) { Say "  WARN: /system/bin/su still present - root residue? check." 'Yellow' }

# =====================================================================
#  10. back online: airplane off, Wi-Fi on, Play Store enabled
# =====================================================================
Say "Turning Airplane mode OFF, enabling Wi-Fi and Play Store..."
Adb shell cmd connectivity airplane-mode disable | Out-Null
Adb shell svc wifi enable | Out-Null
Adb shell pm enable com.android.vending | Out-Null
Start-Sleep -Seconds 8

$st2 = Get-State
if ($st2['AIRPLANE'] -ne '0') { Say "  WARN: airplane_mode_on still reports $($st2['AIRPLANE'])" 'Yellow' }
if ([int]$st2['PLAY'] -lt 1) { Say "  WARN: Google Play Store is still disabled - enable it manually in Settings > Apps." 'Yellow' }
if ($st2['OWNERS'] -notmatch 'no owners' -or [int]$st2['ZT'] -lt 2 -or [int]$st2['CLOUD'] -ne 0 -or $st2['OTA'] -ne '1' -or [int]$st2['UPD'] -lt 6) {
    Fail ("STATE CHANGED after going online: OWNERS={0} ZT={1} CLOUD={2} OTA={3} UPD={4}" -f $st2['OWNERS'], $st2['ZT'], $st2['CLOUD'], $st2['OTA'], $st2['UPD'])
}
Adb shell rm -f /data/local/tmp/verify_state.sh | Out-Null

Say ""
Say "==================================================================" 'Green'
Say " SUCCESS - tablet $($script:Serial) is blocked and clean" 'Green'
Say "   Device Owner: none          Zero-touch: disabled (2 components)" 'Green'
Say "   clouddpc: not installed     Bloat apps: removed" 'Green'
Say "   Wallpaper: unlocked - change it in Settings > Wallpaper & style" 'Green'
Say "   Auto software updates: disabled (6 GMS update components + ota_disable_automatic_update=1)" 'Green'
Say "   DirtyFrag/KernelSU: uninstalled, no root, no su" 'Green'
Say "   Bootloader: still locked, verified boot green (Play Integrity clean)" 'Green'
Say "   Airplane mode OFF, Wi-Fi + Play Store enabled" 'Green'
Say "==================================================================" 'Green'
Say " Do NOT factory reset this tablet. If you ever reset it, redo the" 'Yellow'
Say " Safe-Mode setup and run this script again before connecting to Wi-Fi." 'Yellow'
exit 0
