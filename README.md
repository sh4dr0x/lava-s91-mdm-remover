# 🖼️ Lava S91 (LT4901) — Government Wallpaper & MDM Remover

![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011%20(no%20WSL,%20no%20Python)-blue)
![License](https://img.shields.io/badge/license-MIT-green)
![Device](https://img.shields.io/badge/device-LAVA%20S91%20%2F%20LT4901-orange)
![Android](https://img.shields.io/badge/Android-15-brightgreen)

> ### 🔓 Can't change the government wallpaper on your tablet?
> That **Yogi / Modi government wallpaper** on the UP-distributed tablets is locked by the
> **Device Owner** (`Android Device Policy`) — the same government MDM that pushes the Halo spy
> agents and takes the tablet over. This tool removes the Device Owner and the zero-touch enrolment
> that keeps re-installing it, **and the wallpaper lock goes with it**. Set any wallpaper you want;
> the tablet is yours.

Double-click a `.bat` file and the government control on a **LAVA S91 (model LT4901)** tablet is
removed: the locked **government wallpaper**, the **Device Owner** (`Device Policy` / Android Device
Policy), the **zero-touch** enrolment task that keeps re-installing it, the **Tectoro Halo** agents
and the **DigiShakti / Yuva Sathi / Infosys Springboard** apps, plus the preinstalled bloat and
automatic system updates.

Everything installs itself — **Android adb/fastboot, the USB driver, the APKs**. You only need a
Windows PC, a USB cable and internet. No WSL, no commands, no Python.

> ✅ Tested on LAVA S91 (LT4901), Android 15, build `15/AP3A.240905.015.A2/1792774800`
> (`LAVA/LT4901/LT4901:15/...:user/release-keys`). The script refuses any other model.

---

## 🖼️ The locked wallpaper — why you can't change it

The tablet ships enrolled in the UP government's **zero-touch MDM**. The Device Owner
(`Android Device Policy`) holds the Android user restriction **`no_set_wallpaper`** — while that
Device Owner is active the wallpaper picker is blocked (greyed out, or the wallpaper snaps straight
back to the Yogi–Modi picture). It is the same Device Owner that pushes the government apps.

There is no separate wallpaper app to fight. Remove the Device Owner and the restriction is gone:

- **Standard mode** removes the Device Owner and the zero-touch task that re-installs it → pick your
  wallpaper the normal way: long-press an empty spot on the home screen → **Wallpapers & style**, or
  **Settings → Wallpaper & style** → choose a photo. It sticks.
- **Permanent mode** does the same *and* keeps the Device Owner from ever coming back, even after a
  factory reset → the wallpaper stays yours across resets.
- The government picture is just the tablet's default image. Once the Device Owner is gone, changing
  wallpaper is an ordinary wallpaper change.

---

## 🤔 Pick your mode

| | 🟢 **Standard** | 🔴 **Permanent** |
|---|---|---|
| **Change the locked govt (Yogi/Modi) wallpaper** | ✅ | ✅ |
| Removes govt control, Halo apps, bloat | ✅ | ✅ |
| Survives reboot / Wi-Fi / Play Store / updates | ✅ | ✅ |
| **Survives a factory reset** | ❌ re-run the script | ✅ **fully automatic** |
| Bootloader | stays locked 🔒 | unlocked 🔓 |
| Banking / UPI apps, Play Integrity | ✅ work | ❌ refuse to run |
| Netflix / streaming | ✅ HD | ⚠️ SD (480p) |
| **Best for** | your daily tablet | a tablet you want locked down for good |

Ask yourself: *"Do I use banking apps or watch Netflix in HD on this tablet?"*
If **yes** → **Standard**. If no → **Permanent**. You can switch from Standard to Permanent later.

---

## 🧰 What you need

- Windows 10 or 11 PC (with internet) + USB cable
- Your LAVA S91 tablet
- ~2 GB free space (the scripts download their tools themselves)

> 💡 **SmartScreen warning**: Windows may show *"Windows protected your PC"* when you first open the
> `.bat` file. Click **More info → Run anyway**. That is normal for downloaded `.bat` scripts.

---

# 🟢 STANDARD MODE — keep banking apps & HD Netflix

The setup needs a one-time manual part on the tablet (about 5 minutes) so the tablet starts clean
without the government apps. After that the script does everything on its own.

### 1️⃣ Wipe the tablet

1. Turn the tablet **completely off**: press **Power + Volume Up once** → a small menu appears
   (**Power off / Restart / Emergency**) → tap **Power off**.
2. With the tablet off, hold **Volume Up + Power** together. When the LAVA logo appears, let go of
   Power and keep holding Volume Up. A small **boot menu** appears (Recovery Mode / Fastboot Mode /
   Normal Boot).
3. Choose **Recovery Mode**: **Volume Up** moves the highlight, **Volume Down** selects it.
   (No Power button is used here.)
4. In the yellow **Android Recovery** menu use the same keys — **Volume Up** moves, **Volume Down**
   selects. Go to **Wipe data/factory reset** → confirm (**Yes**) → then **Reboot system now**.

### 2️⃣ Start the tablet in Safe Mode

The tablet starts at the welcome screen ("Hi there" / Start).

1. Press **Volume Up + Power** once (together, ~1 second) → a small menu pops up with
   **Power off / Restart / Emergency**. (Touch the screen from here — no Power button needed.)
2. Put your finger on **Restart** and **long-press it** (keep your finger on it for ~2 seconds).
3. A box asks *"Restart in safe mode?"* → tap **OK / Restart**.
4. The tablet restarts. You should see **"Safe mode"** written in the bottom-left corner. ✅

> ⚠️ Do **not** finish the setup in normal mode — you must be in Safe Mode for the setup.

### 3️⃣ Finish the setup in Safe Mode

- Tap **Start**, connect to your **Wi-Fi** when asked, **skip / don't sign in** to Google, finish
  until you reach the home screen. Keep "Safe mode" visible bottom-left. ✅

### 4️⃣ On the home screen — 4 quick switches

1. **Wi-Fi OFF** — swipe down from the top, tap the **Wi-Fi** button.
2. **Disable Google Play Store** — Settings → **Apps** → **See all apps** → **Google Play Store** →
   **Disable** → confirm.
3. **Developer options** — Settings → **About tablet** → tap **Build number** 7 times (enter your PIN
   if it asks; if it asks you to set a PIN, set one and remember it).
4. **USB debugging** — Settings → **System** → **Developer options** → turn **USB debugging** ON → OK.

### 5️⃣ Restart normally

Press **Volume Up + Power** once → the small menu appears → tap **Restart** (a normal quick tap).
The tablet restarts into normal mode — "Safe mode" is gone. *(Google Play Store stays disabled — that's what we want.)*

### 6️⃣ Turn on Airplane mode

Swipe down → tap the **Airplane** ✈️ button.

### 7️⃣ Connect to the PC

Plug the USB cable into the PC. On the tablet a box appears:
**"Allow USB debugging?"** → tick **Always allow** → tap **Allow**.

### 8️⃣ Run the script

Open the `standard` folder and **double-click `Block-Tablet.bat`**.
Wait 2–4 minutes. The window ends with:

```
 SUCCESS - tablet <serial> is blocked and clean
```

Unplug. Connect Wi-Fi again and use the tablet normally. 🎉

- ✅ Banking/UPI apps keep working, Netflix HD works, system updates are off, bloat is gone.
- 🖼️ The government wallpaper is unlocked — **Settings → Wallpaper & style** (or long-press the home
  screen → **Wallpapers & style**) → pick your own.
- ⚠️ If you ever **factory reset** this tablet → just do steps 1–8 again (that's the trade-off).
- If the script prints a red `!!! STOP: ...` line it tells you exactly what to do; it is safe to run again.

---

# 🔴 PERMANENT MODE — survives a factory reset (no banking apps, SD Netflix)

Do the **Standard steps 1–7 first** (the tablet must be clean, in Airplane mode, with USB debugging
on and "Always allow" granted). Then:

### 1️⃣ Run the permanent script

Open the `permanent` folder and **double-click `Permanent-Tablet.bat`**.

- Read the yellow warning → type **YES** and press Enter.
- The script backs up your boot image to `permanent\backup\<serial>\`, restarts the tablet into the
  bootloader, **unlocks it** and **wipes it**. (First time only: a **Windows UAC prompt** pops up to
  install the USB driver → click **Yes**.)
- The account/Google data on the tablet is erased — that is normal for unlocking.

### 2️⃣ The script stops and waits — do this on the tablet

The tablet restarts at the setup wizard. The script window says **ON THE TABLET NOW**. Do exactly this:

1. **Complete the setup wizard WITHOUT any network** — on **"Connect to Wi-Fi"** tap **Skip**
   (or **Set up offline**). **Do not insert a SIM card.** Skip Google sign-in.
2. Settings → **About tablet** → tap **Build number** 7 times.
3. Settings → **System** → **Developer options** → **USB debugging** ON.
4. On the PC prompt on the tablet: **Allow USB debugging** → **Always allow** → **Allow**.

The script detects the tablet by itself and continues. Wait a few minutes — it patches the boot
image, installs the permanent guard, verifies everything, restarts, verifies again and ends with:

```
 SUCCESS - tablet <serial> is now RESET-PROOF
```

Then connect Wi-Fi in Settings normally. 🎉

### What you get after this

- **Factory reset the tablet whenever you want** — the guard runs *before* the setup wizard can even
  load and re-blocks everything automatically. No PC needed. No govt app ever installs again.
- 🖼️ **The locked government wallpaper is gone for good** — the Device Owner restriction
  (`no_set_wallpaper`) never comes back, so change wallpaper in Settings → Wallpaper & style.
- Bloat apps, updates-off and the block all re-apply on every boot (a 45-second watchdog also undoes
  anything that tries to flip them back).
- 🔓 Bootloader stays unlocked: at every boot you see an orange "device is unlocked" warning →
  just press **Power** to continue.
- ❌ Banking/UPI apps will refuse to run (Play Integrity fails).
- ⚠️ Netflix / streaming play in **SD** (unlocking the bootloader drops Widevine from L1 to L3).
- The **Magisk app** (the root manager) disappears after a factory reset — that's normal. The root
  and the guard live in the boot image and stay. Reinstall `Magisk-v31.1.apk` only if you want a
  root shell yourself.
- **To go back to stock**: flash `permanent\backup\<serial>\init_boot_a_stock.img` with fastboot
  (`fastboot flash init_boot_a init_boot_a_stock.img`). Don't re-lock the bootloader while a
  modified boot image is on the tablet.

---

## 🔧 Common problems

| Problem | Fix |
|---|---|
| "Windows protected your PC" | More info → **Run anyway** |
| `adb` says "unauthorized" | Tap **Allow** (Always allow) on the tablet; re-plug the cable |
| Script says `A Device Owner is already present` | Tablet is still enrolled → do the Standard steps 1–7 (Safe-Mode setup) first |
| Script says `Device Owner appeared after unlock/setup` | You connected Wi-Fi during the setup wizard → factory reset, complete setup **offline** (Skip), run again |
| `fastboot still cannot see the tablet` | Another USB port / cable; the driver install UAC was cancelled → run again and click Yes |
| Script stops with `!!! STOP:` | It tells you the reason; fix it and run the same `.bat` again (safe to re-run) |
| Wallpaper is still locked / "Change wallpaper" greyed out | The Device Owner is still active → run the script. After `SUCCESS` the restriction is gone (Settings → Wallpaper & style). In Standard mode, if the lock returns after a reset, redo the Safe-Mode steps and run the script again |
| Everything looks fine but I want proof | After Standard: Settings → Security → Device admin apps is empty. After Permanent: same, plus the hook log is at `/data/local/tmp/zte_block.log` |

A log of the last run is saved next to the script as `last-run-<serial>.log`.

---

## 🧠 How it works (short)

The tablet is enrolled via **Google zero-touch enrollment**: its serial/IMEI is registered to a
Tectoro **Halo** enterprise on the Android Management API. On every first boot / factory reset the
setup wizard checks in with Google, downloads **Android Device Policy**
(`com.google.android.apps.work.clouddpc`) and makes it **Device Owner** before setup finishes; the
EMM then pushes the Halo agents and the government apps. The Device Owner also holds the
`no_set_wallpaper` user restriction — that is what locks the Yogi/Modi wallpaper. Both modes below
remove the Device Owner, so the restriction goes with it.

- **Standard** uses a temporary root ([DirtyFrag](https://github.com/mitschud/DirtyFrag), CVE-2026-43284,
  gone on reboot) to disable the two zero-touch components in Google Play Services
  (`…enterprise.zerotouch.ui.FactoryResetActivity`, `…businesslogic.ZeroTouchGmsTaskService`), disable
  `com.android.managedprovisioning`, lock `zero_touch_prefs.xml` (`0` bytes, `0444`, `chattr +i`),
  disable the 6 GMS update components + `ota_disable_automatic_update=1`, disable
  `devicelockcontroller`, uninstall the bloat list, verify, delete the root residue and uninstall
  DirtyFrag/KernelSU. Bootloader untouched → Play Integrity stays clean.
- **Permanent** additionally unlocks the bootloader, Magisk-patches `init_boot`, and injects an
  `overlay.d` hook (`zte_block.rc` + `zte_block.sh`) into the boot ramdisk. On every boot, from
  `early-init` (before the wizard is on screen), the hook re-applies all of the above; after boot it
  locks the prefs file, re-does the debloat, and stays as a 45 s watchdog that re-disables anything
  that gets flipped back (e.g. Play Store auto-updating Google Play Services during setup).
- The USB driver for the tablet's fastboot interface (MediaTek `VID_0E8D PID_201C`) is the signed
  **MediaTek "Android ADB Interface"** package from the Microsoft Update Catalog, installed once
  automatically. Platform-tools (`adb`/`fastboot`) and the three APKs are downloaded from their
  official releases and SHA-256-verified (`Fetch-Dependencies.bat` is an optional standalone copy of
  that step — the main scripts already do it themselves).

### Repo layout

```
standard/    Block-Tablet.bat + block_tablet.ps1            (locked bootloader, banking-safe)
permanent/   Permanent-Tablet.bat + permanent_tablet.ps1
             zte_block.sh + zte_block.rc                    (the overlay.d boot hook)
Fetch-Dependencies.bat/.ps1   optional: pre-download the APKs (scripts do it automatically anyway)
README.md, LICENSE (MIT), .gitignore (ignores backup/, tools/, *.apk, *.log)
```

Generated at runtime: `tools\` (platform-tools if downloaded), `backup\<serial>\`, `*.apk`,
`last-run-<serial>.log` — all git-ignored.

## 🙏 Credits

- [mitschud/DirtyFrag](https://github.com/mitschud/DirtyFrag) — temporary root (CVE-2026-43284)
- [tiann/KernelSU](https://github.com/tiann/KernelSU) · [topjohnwu/Magisk](https://github.com/topjohnwu/Magisk)
- [lyfofashu05/Lava-S91--removing-restrictions](https://github.com/lyfofashu05/Lava-S91--removing-restrictions) ·
  [codeturbulent/Acerone8_](https://github.com/codeturbulent/Acerone8_) ·
  [Unofficial-Life/Lava-S91-LT4901-Bypass](https://github.com/Unofficial-Life/Lava-S91-LT4901-Bypass) ·
  [ismailmo9090-del/android-gsi-oneui-playbook](https://github.com/ismailmo9090-del/android-gsi-oneui-playbook)
- Google zero-touch docs: <https://support.google.com/a/answer/9508498>

## ⚠️ Disclaimer

Provided as-is, no warranty. Unlocking/rooting can brick a device or void its warranty, and breaks
Play Integrity / banking apps / Widevine L1. Use only on devices **you own** and are authorised to
modify — don't use it to bypass management on a school-, workplace- or government-issued device
without the owner's permission. MIT licensed.
