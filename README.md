# Lava S91 (LT4901) — Zero-Touch MDM Remover

One-click Windows scripts that remove the Google **zero-touch / Android Enterprise Device Owner**
enrollment (Device Policy `com.google.android.apps.work.clouddpc`, Tectoro **Halo** EMM agents, and
the government app payload) from **LAVA S91 / model LT4901** tablets running Android 15, and keep it
from coming back.

Two modes, pick one per tablet:

| | **Standard** (`standard\`) | **Permanent / reset-proof** (`permanent\`) |
|---|---|---|
| Device Owner + zero-touch block | yes | yes |
| Removes the preinstalled bloat list | yes | yes |
| Automatic system updates off | yes | yes |
| Survives reboots, Wi-Fi, Play Store, GMS updates | yes | yes |
| **Survives a factory reset** | no (re-run the script after a reset) | **yes** — boot hook re-applies everything before the setup wizard can enrol |
| Bootloader | stays **locked** | **unlocked** (orange warning at boot) |
| Play Integrity / banking / UPI apps | **work** | fail (apps refuse) |
| Widevine / Netflix | **L1 — HD works** | L3 — SD (480p) only |
| Extra requirements | Windows adb only | usbipd-win + WSL2 fastboot (see below) |

> Both modes are for tablets **you own**. They were built and tested on a LAVA S91 (LT4901)
> running `LAVA/LT4901/LT4901:15/AP3A.240905.015.A2/1792774800:user/release-keys`
> (firmware `LAVA_LT4901_SW_V_V10_HW_V1.0_20261024`, board `tb8786p1_64_k66`). Other builds/firmware
> are untested — the scripts check the model and refuse anything that is not `LT4901`.

---

## Status

- `standard\` — exercised end-to-end on a LAVA S91 (LT4901), Android 15 build
  `15/AP3A.240905.015.A2/1792774800`: block applied, verified before/after reboot and online;
  re-checked after the Safe-Mode prep and after factory resets.
- `permanent\` — the full procedure (unlock -> Magisk patch -> overlay.d hook -> two real factory
  resets with Wi-Fi during setup) was executed and verified manually on the same tablet. The
  one-shot automation in `permanent\permanent_tablet.ps1` mirrors those exact steps and screens
  and is parse-checked, but its first full run on another tablet should be watched: any halt prints
  one red `!!! STOP: <reason>` line and writes `last-run-<serial>.log` next to the script.

---

## How the lock works (what you're removing)

The tablet is enrolled through **Google zero-touch enrollment**: the serial/IMEI is registered by the
reseller to a Tectoro/MediaTek **Halo** enterprise on the Android Management API. On first boot (or
after any factory reset) the Setup Wizard checks in with Google, downloads **Android Device Policy**
(`com.google.android.apps.work.clouddpc`) and hands it **Device Owner** before setup finishes; the EMM
then pushes Halo Agent/Forge/Remote/ThreatX and the government apps (DigiShakti Adhyayan, Yuva Sathi,
Infosys Springboard, …) as required apps.

Why the obvious things don't work:

- The **Device admin apps** toggle cannot deactivate a Device Owner.
- `dpm remove-active-admin` → `SecurityException: Attempt to remove non-test admin` on user builds.
- `pm uninstall --user 0 com.google.android.apps.work.clouddpc` → `DELETE_FAILED_OWNER_BLOCKED`.
- A factory reset wipes `/data`, but the zero-touch record is server-side (by serial/IMEI): the next
  online setup re-enrols.

What the scripts do instead:

1. **Temporary root** via [DirtyFrag](https://github.com/mitschud/DirtyFrag) (CVE-2026-43284,
   ephemeral — gone on reboot) + [KernelSU](https://github.com/tiann/KernelSU) manager as the SU
   provider. They drive the DirtyFrag UI themselves (uiautomator) to run the exploit and grant `su`
   to the adb shell.
2. From a root shell:
   - disable `com.google.android.gms/.enterprise.zerotouch.ui.FactoryResetActivity`
   - disable `com.google.android.gms/.enterprise.zerotouch.businesslogic.ZeroTouchGmsTaskService`
   - disable `com.android.managedprovisioning`
   - lock `/data/data/com.google.android.gms/shared_prefs/zero_touch_prefs.xml`
     (0 bytes, `0444`, `chattr +i`)
   - automatic updates off: `settings put global ota_disable_automatic_update 1` + disable the six GMS
     update components (`SystemUpdateActivity`, `SystemUpdateService`, `SystemUpdateGcmTaskService`,
     `SystemUpdatePersistentListenerService`, `OtaSuggestionActivity`,
     `resumeonreboot.ResumeOnRebootEscrowService`) + `UucNotificationReceiverService` on GMS 26.x
   - disable `com.android.devicelockcontroller` if enabled
   - uninstall the bloat list for user 0 (23 packages — see script; reversible with
     `pm install-existing --user 0 <pkg>`)
3. Verify from a plain shell (no Device Owner, zerotouch 2/2 disabled, update 6/6 disabled,
   `ota_disable_automatic_update=1`, no clouddpc), delete the root residue
   (`/data/adb/ksu`, `/data/adb/ksud`), uninstall DirtyFrag + KernelSU, reboot, re-verify, go online.

### What "Permanent" adds

`permanent\` additionally:

1. backs up stock `init_boot_a` / `init_boot_b` to `permanent\backup\<serial>\`,
2. `fastboot oem unlock` (wipes data),
3. Magisk-patches the stock `init_boot` (Magisk app UI, driven automatically),
4. injects an **`overlay.d` hook** into the patched ramdisk with `magiskboot`:
   - `overlay.d/zte_block.rc` — an init service started on `early-init`
   - `overlay.d/sbin/zte_block.sh` — the hook script,
5. flashes the hooked `init_boot`, verifies, cleans up.

On **every boot** (from init, before `sys.boot_completed` — i.e. before the setup wizard is on
screen) the hook:

- waits for the package service, disables the two zero-touch components + ManagedProvisioning + the
  update components, sets `ota_disable_automatic_update=1` (measured: ~5 s *before* boot completes),
- after `boot_completed`: locks `zero_touch_prefs.xml` (once the GMS data dir exists), disables
  DeviceLockController, removes the bloat list (with retries + verification),
- then stays resident as a **45 s watchdog** that re-applies anything that gets flipped back (it
  catches Play Store auto-updating GMS during setup and re-disables `SystemUpdateActivity` in the
  new GMS within 45 s).

So a factory reset is safe: erase `/data` → boot → hook re-blocks before the wizard can reach the
network. This was verified with real resets (`fastboot -w` → setup wizard with Wi-Fi → no Device
Owner, no clouddpc, no government apps, ZT=2, UPD=6, OTA=1, prefs immutable, debloat 0 remaining).

---

## Requirements

- Windows 10/11 with **PowerShell 5.1+**
- **adb** (Android SDK platform-tools) — `standard\` needs only this
- `permanent\` additionally needs:
  - **usbipd-win** — `winget install dorssel.usbipd-win` (installed to
    `C:\Program Files\usbipd-win\usbipd.exe` by default)
  - **WSL2** with a Linux **fastboot**: inside the distro either `sudo apt install android-tools-fastboot`
    (so `fastboot` is on root's PATH), or download `platform-tools-latest-linux.zip` and pass
    `-WslFastboot /path/to/fastboot`
  - `-WslDistro <name>` selects a specific WSL distro (default: your default distro)
  - unlocking a tablet the first time needs one **UAC prompt** (usbipd bind of its fastboot interface)

The scripts locate `adb.exe` in `%LOCALAPPDATA%\Android\Sdk\platform-tools`, `%USERPROFILE%` or PATH;
otherwise pass `-AdbPath <path>`.

## First run

Double-click **`Fetch-Dependencies.bat`** once. It downloads the three third-party APKs from their
official GitHub releases into `standard\` and/or `permanent\` and verifies their SHA-256:

| File | Source | SHA-256 |
|---|---|---|
| `DirtyFrag-v1.19.apk` | mitschud/DirtyFrag v1.19 | `c764fc7e…` (see script) |
| `KernelSU_v3.3.2-release.apk` | tiann/KernelSU v3.3.2 | `6ec8cf9b…` |
| `Magisk-v31.1.apk` | topjohnwu/Magisk v31.1 | `89cefac0…` |

---

## Standard mode (locked bootloader — banking apps keep working)

Per tablet, the manual part (5 minutes) before the script:

1. Recovery → **Wipe data/factory reset** → reboot.
2. Boot into **Safe Mode before setup**: hold Power → long-press **Restart** → OK
   ("Safe mode" shows bottom-left).
3. Complete the setup wizard in Safe Mode (Wi-Fi is fine).
4. On the home screen: **Wi-Fi OFF** → disable **Google Play Store** → Settings → About tablet →
   **Build number ×7** → Developer options → **USB debugging ON**.
5. **Restart normally** (leaves Safe Mode; Play Store stays disabled). **Airplane mode ON.**
6. Connect USB → tap **Allow USB debugging → Always allow**.
7. Double-click **`standard\Block-Tablet.bat`** → wait 2–4 min → `SUCCESS - tablet <serial> is blocked and clean`.

Why Safe Mode: with Wi-Fi on and Play Store enabled, the zero-touch task downloads Android Device
Policy within minutes of setup. In Safe Mode third-party apps are blocked and the Store is disabled,
so the tablet reaches a clean, unenrolled state that the script can then lock down.

After the script the tablet is online with Play Store enabled and stays blocked through reboots,
Wi-Fi, Play Store use and GMS updates. **A factory reset wipes the block** (it lives in `/data`) —
then redo steps 1–7. If the script stops, it prints one red `!!! STOP: <reason>` line and leaves
the tablet offline; it is safe to re-run. A log is written to `standard\last-run-<serial>.log`.

## Permanent mode (reset-proof — no banking apps / SD Netflix)

For tablets where unlocking the bootloader is acceptable (read the trade-offs in the table above).

1. Prepare the tablet exactly like the **Standard mode** steps 1–7 (it must have USB debugging on
   and **no Device Owner**; a tablet that already ran `Block-Tablet.bat` is ready).
2. Double-click **`permanent\Permanent-Tablet.bat`** → read the warning → type **YES**.
   The script backs up stock `init_boot_a`/`init_boot_b` to `permanent\backup\<serial>\`, then
   unlocks the bootloader (data is wiped).
3. The script pauses. **On the tablet: complete the setup wizard WITHOUT any network**
   ("Connect to Wi-Fi" → *Skip / Set up offline*; no SIM), then Build number ×7 → Developer options
   → USB debugging ON → **Allow** on the PC prompt. The script polls adb and continues by itself.
4. Everything else is automatic: Magisk patch → flash → grant Shell in Magisk → `magiskboot`
   overlay.d injection → flash hook image → verify → cleanup → reboot → re-verify → network on.
   Ends with `SUCCESS - tablet <serial> is now RESET-PROOF`.

Notes:

- After a reset (or any boot), the hook runs before the setup wizard and re-blocks. The Magisk
  *app* is a normal app in `/data` and disappears on reset — the root + hook live in `init_boot` and
  remain. Reinstall `Magisk-v31.1.apk` only if you want a `su` shell yourself.
- To revert to stock: `fastboot flash init_boot_<slot> init_boot_<slot>_stock.img` from
  `permanent\backup\<serial>\` (the bootloader stays unlocked). Do **not** relock the bootloader
  while a modified `init_boot` is flashed.
- `-WslFastboot <path>` / `-WslDistro <name>` / `-UsbipdPath <exe>` / `-AdbPath <exe>` override the
  auto-detected tools.

---

## Repository layout

```
Fetch-Dependencies.bat / .ps1   download + SHA-256-verify the third-party APKs
standard/
  Block-Tablet.bat              one-click locked-bootloader block (Safe-Mode flow)
  block_tablet.ps1              main script
permanent/
  Permanent-Tablet.bat          one-click reset-proof build (unlock + Magisk + hook)
  permanent_tablet.ps1          main script
  zte_block.sh                  the boot hook (block + OTA off + debloat + watchdog)
  zte_block.rc                  init.rc overlay (early-init service)
README.md, LICENSE (MIT), .gitignore
```

Generated at runtime and git-ignored: `backup/`, `last-run-*.log`, downloaded `*.apk`.

## Credits / references

- [mitschud/DirtyFrag](https://github.com/mitschud/DirtyFrag) — temporary root (CVE-2026-43284)
- [tiann/KernelSU](https://github.com/tiann/KernelSU), [topjohnwu/Magisk](https://github.com/topjohnwu/Magisk)
- [lyfofashu05/Lava-S91--removing-restrictions](https://github.com/lyfofashu05/Lava-S91--removing-restrictions) —
  CloudDPC Device Owner removal steps on Lava S91
- [codeturbulent/Acerone8_](https://github.com/codeturbulent/Acerone8_) — same Tectoro / zero-touch
  stack: block_mdm procedure (GMS zerotouch components, `zero_touch_prefs.xml`, devicelockcontroller)
- [Unofficial-Life/Lava-S91-LT4901-Bypass](https://github.com/Unofficial-Life/Lava-S91-LT4901-Bypass),
  [ismailmo9090-del/android-gsi-oneui-playbook](https://github.com/ismailmo9090-del/android-gsi-oneui-playbook) —
  LAVA S91 / LT4901 setup, unlock and Magisk notes
- Google zero-touch docs (the "device resets itself after the first connection to Google servers"
  behaviour): https://support.google.com/a/answer/9508498

## Disclaimer

Provided as-is, no warranty; unlocking/rooting can brick or void warranty and breaks Play Integrity,
banking/UPI apps and Widevine L1. Use only on devices you own and are authorised to modify — do not
use it to bypass management on a school-, workplace- or government-issued device without permission
from its owner. MIT licensed.
