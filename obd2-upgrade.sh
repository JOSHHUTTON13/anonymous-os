#!/bin/bash
# ANONYMOUS OBD2 1.3.0 - install BlueZ (bluetoothctl) + adapter
# firmware, enable bluetooth service, definitive adapter check.
# 1.2.9 tried a silent sudo install with no apt update; if sudo needs
# a password that failed without a word. 1.3.0 prompts properly.
# Diagnostics only - no keys/immobiliser/tuning/flashing/odometer.
set -u
VERSION="ANONYMOUS OBD2 1.3.0 32-bit"
BIN="$HOME/.local/bin"
CFG="$HOME/.config/anonymous-obd2"
mkdir -p "$BIN" "$CFG" "$CFG/backup-1.3.0" "$HOME/Desktop"
LOG="$HOME/anonymous-obd2-1.3.0.log"
echo "== $VERSION $(date) ==" >> "$LOG"
[ -f "$BIN/evadn-obd2" ] && cp -a "$BIN/evadn-obd2" "$CFG/backup-1.3.0/evadn-obd2.prev" 2>/dev/null || true

cat > "$BIN/anonymous-obd2-bluetooth-install" <<'ANON_EOF_ROOT'
#!/bin/sh
# ANONYMOUS OBD2 1.3.0 root helper: install BlueZ + Bluetooth firmware,
# enable the bluetooth service. Run via sudo/pkexec/terminal by the
# bluetooth check script. Diagnostics only.
TARGET_USER="${1:-$USER}"
export DEBIAN_FRONTEND=noninteractive
echo "== bluetooth root helper $(date) user=$TARGET_USER =="

timeout 300 apt-get update || echo "apt-get update failed (continuing with cached lists)"
timeout 600 apt-get install -y --no-install-recommends bluez rfkill usbutils pciutils \
  || echo "bluez install failed"

# Adapter firmware for the common built-in/USB Bluetooth chip families.
# Only attempted when the package exists in the configured repos
# (needs Debian non-free-firmware; antiX normally has it enabled).
for pkg in firmware-atheros firmware-brcm80211 firmware-iwlwifi firmware-realtek; do
  cand=$(apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/{print $2}')
  if [ -n "$cand" ] && [ "$cand" != "(none)" ]; then
    echo "installing $pkg ($cand)"
    timeout 300 apt-get install -y --no-install-recommends "$pkg" \
      || echo "$pkg install failed (non-fatal)"
  else
    echo "$pkg not available in repos (skipped)"
  fi
done

if [ -f /etc/default/bluetooth ]; then
  sed -i 's/^BLUETOOTH_ENABLED=.*/BLUETOOTH_ENABLED=1/' /etc/default/bluetooth 2>/dev/null || true
fi
timeout 30 update-rc.d dbus defaults 2>/dev/null || true
timeout 30 update-rc.d bluetooth defaults 2>/dev/null || true
timeout 30 service dbus start 2>/dev/null || true
timeout 30 service bluetooth restart 2>/dev/null \
  || timeout 30 service bluetooth start 2>/dev/null \
  || timeout 30 /etc/init.d/bluetooth start 2>/dev/null || true

for mod in bluetooth btusb btrtl btintel btbcm; do
  timeout 15 modprobe "$mod" 2>/dev/null || true
done
timeout 10 rfkill unblock bluetooth 2>/dev/null || true
timeout 10 rfkill unblock all 2>/dev/null || true
if [ -n "$TARGET_USER" ]; then
  timeout 15 usermod -aG bluetooth,dialout "$TARGET_USER" 2>/dev/null || true
fi
timeout 10 hciconfig hci0 up 2>/dev/null || true

if command -v bluetoothctl >/dev/null 2>&1; then
  echo "bluetoothctl present: $(command -v bluetoothctl)"
  exit 0
fi
echo "bluetoothctl STILL MISSING after install attempt"
exit 1
ANON_EOF_ROOT
cat > "$BIN/anonymous-obd2-bluetooth" <<'ANON_EOF_WAKE'
#!/bin/sh
# ANONYMOUS OBD2 bluetooth wake: unblock radio, load modules, start
# service, power adapter on. Every step time-bounded, never hangs.
LOG="$HOME/anonymous-obd2-bluetooth.log"
echo "== bluetooth wake $(date) ==" >> "$LOG"
timeout 5 rfkill unblock bluetooth >>"$LOG" 2>&1 || true
timeout 5 sudo -n rfkill unblock all >>"$LOG" 2>&1 || true
for mod in btusb btrtl btintel btbcm; do
  timeout 10 sudo -n modprobe "$mod" >>"$LOG" 2>&1 || true
done
timeout 15 sudo -n service dbus start >>"$LOG" 2>&1 || true
timeout 15 sudo -n service bluetooth start >>"$LOG" 2>&1 || true
sleep 1
timeout 10 sudo -n hciconfig hci0 up >>"$LOG" 2>&1 || true
timeout 5 bluetoothctl power on >>"$LOG" 2>&1 || true
timeout 5 bluetoothctl pairable on >>"$LOG" 2>&1 || true
exit 0
ANON_EOF_WAKE
cat > "$BIN/anonymous-obd2-bluetooth-check" <<'ANON_EOF_CHECK'
#!/bin/sh
# ANONYMOUS OBD2 1.3.0 Bluetooth check.
# Installs BlueZ first if bluetoothctl is missing (sudo, then a
# password prompt, then a terminal), wakes the adapter, then writes a
# plain verdict report to ~/anonymous-obd2-bluetooth-report.txt
# Usage: anonymous-obd2-bluetooth-check [--show]
BIN="$HOME/.local/bin"
REPORT="$HOME/anonymous-obd2-bluetooth-report.txt"
HELPER="$BIN/anonymous-obd2-bluetooth-install"
SHOW=0
[ "${1:-}" = "--show" ] && SHOW=1

install_bluez() {
  [ -x "$HELPER" ] || return 1
  if [ "$(id -u)" = "0" ]; then
    timeout 900 "$HELPER" "$USER"
    return $?
  fi
  if timeout 10 sudo -n true 2>/dev/null; then
    timeout 900 sudo -n "$HELPER" "$USER"
    return $?
  fi
  if [ -n "${DISPLAY:-}" ] && command -v pkexec >/dev/null 2>&1; then
    echo "Password prompt (pkexec) for Bluetooth install..."
    if timeout 900 pkexec "$HELPER" "$USER"; then
      return 0
    fi
    echo "pkexec did not complete, trying terminal..."
  fi
  if [ -n "${DISPLAY:-}" ]; then
    for term in x-terminal-emulator roxterm lxterminal xfce4-terminal xterm; do
      if command -v "$term" >/dev/null 2>&1; then
        echo "Opening terminal - type your laptop password there..."
        timeout 900 "$term" -e sh -c \
          'sudo "$1" "$2"; echo; echo Bluetooth install finished - press Enter to close; read x' \
          sh "$HELPER" "$USER"
        command -v bluetoothctl >/dev/null 2>&1 && return 0
        return 1
      fi
    done
  fi
  echo "No way to get admin rights (sudo needs a password, no prompt available)."
  return 1
}

if ! command -v bluetoothctl >/dev/null 2>&1; then
  echo "bluetoothctl missing - installing BlueZ + firmware..."
  install_bluez || echo "BlueZ install did not complete."
fi

[ -x "$BIN/anonymous-obd2-bluetooth" ] && timeout 60 "$BIN/anonymous-obd2-bluetooth" || true

TOOLS_OK=0; command -v bluetoothctl >/dev/null 2>&1 && TOOLS_OK=1
CTL_SHOW=""
[ "$TOOLS_OK" = "1" ] && CTL_SHOW=$(timeout 5 bluetoothctl show 2>&1)
HCI=$(timeout 5 hciconfig -a 2>&1)
RFKILL=$(timeout 5 rfkill list 2>&1)
LSUSB=$(timeout 5 lsusb 2>&1)
LSPCI=$(timeout 5 lspci 2>&1)
SYSBT=$(ls /sys/class/bluetooth 2>/dev/null)

CONTROLLER=0
case "$CTL_SHOW" in *Controller*) CONTROLLER=1 ;; esac
case "$HCI" in *hci*) CONTROLLER=1 ;; esac
[ -n "$SYSBT" ] && CONTROLLER=1
POWERED=0
case "$CTL_SHOW" in *"Powered: yes"*) POWERED=1 ;; esac
case "$HCI" in *"UP RUNNING"*) POWERED=1 ;; esac
HW_HINT=$(printf '%s\n%s\n%s\n' "$LSUSB" "$LSPCI" "$RFKILL" | grep -i bluetooth | head -5)

if [ "$TOOLS_OK" = "0" ]; then
  VERDICT="BLUEZ STILL MISSING - install failed. Photo this report / check Wi-Fi, then tap Bluetooth Check again and enter the laptop password if asked."
elif [ "$CONTROLLER" = "1" ] && [ "$POWERED" = "1" ]; then
  VERDICT="ADAPTER FOUND AND POWERED ON - Bluetooth Pair should work now. Ignition ON, dongle light flashing, phone Bluetooth OFF."
elif [ "$CONTROLLER" = "1" ]; then
  VERDICT="ADAPTER FOUND BUT NOT POWERED - wireless switch ON (front of Vaio), reboot, then Bluetooth Pair again."
elif [ -n "$HW_HINT" ]; then
  VERDICT="BLUETOOTH HARDWARE SEEN BUT NO CONTROLLER - firmware/driver not loading. Reboot once (new firmware), wireless switch ON, then check again."
else
  VERDICT="NO BLUETOOTH HARDWARE SEEN - BlueZ is installed but this laptop shows no Bluetooth adapter. This Vaio model may not have built-in Bluetooth. Plug in a USB Bluetooth dongle (then Bluetooth Pair), or use a USB OBD2 cable."
fi

{
  echo "ANONYMOUS OBD2 Bluetooth report - $(date)"
  echo "VERDICT: $VERDICT"
  echo
  echo "-- tools --"
  for t in bluetoothctl rfcomm hciconfig hcitool rfkill; do
    printf '%s: %s\n' "$t" "$(command -v "$t" 2>/dev/null || echo MISSING)"
  done
  echo "-- bluetoothd running --"
  pgrep -a bluetoothd 2>/dev/null || echo "not running"
  echo "-- bluetoothctl show --"; printf '%s\n' "$CTL_SHOW"
  echo "-- hciconfig -a --"; printf '%s\n' "$HCI"
  echo "-- rfkill list --"; printf '%s\n' "$RFKILL"
  echo "-- /sys/class/bluetooth --"; printf '%s\n' "${SYSBT:-empty}"
  echo "-- lsusb --"; printf '%s\n' "$LSUSB"
  echo "-- lspci (wireless/network/bluetooth) --"
  printf '%s\n' "$LSPCI" | grep -i -E 'wireless|network|bluetooth|802\.11' || echo "none matched"
  echo "-- kernel bluetooth/firmware messages --"
  timeout 3 dmesg 2>/dev/null | grep -i -E 'bluetooth|btusb|firmware.*(bt|hci)' | tail -20 \
    || echo "dmesg not readable without admin"
} > "$REPORT" 2>&1

echo "$VERDICT"
echo "Full report: $REPORT"
if [ "$SHOW" = "1" ] && [ -n "${DISPLAY:-}" ]; then
  if command -v zenity >/dev/null 2>&1; then
    timeout 120 zenity --text-info --title="Bluetooth Check" \
      --width=900 --height=600 --filename="$REPORT" >/dev/null 2>&1 &
  elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$REPORT" >/dev/null 2>&1 &
  fi
fi
[ "$CONTROLLER" = "1" ] && exit 0
exit 2
ANON_EOF_CHECK
chmod +x "$BIN/anonymous-obd2-bluetooth-install" \
         "$BIN/anonymous-obd2-bluetooth" \
         "$BIN/anonymous-obd2-bluetooth-check"

# Install BlueZ + firmware if needed, wake adapter, write verdict
# report. May pop a password prompt - that is expected.
"$BIN/anonymous-obd2-bluetooth-check" >> "$LOG" 2>&1
echo "bluetooth check exit: $?" >> "$LOG"
tail -3 "$HOME/anonymous-obd2-bluetooth-report.txt" >> "$LOG" 2>/dev/null || true
grep '^VERDICT:' "$HOME/anonymous-obd2-bluetooth-report.txt" >> "$LOG" 2>/dev/null || true

# Wake Bluetooth at every login (deduped).
for f in "$HOME/.icewm/startup" "$HOME/.desktop-session/startup"; do
  if [ -f "$f" ] && ! grep -q "anonymous-obd2-bluetooth" "$f" 2>/dev/null; then
    echo '"$HOME/.local/bin/anonymous-obd2-bluetooth" &' >> "$f"
  fi
done

# Desktop shortcut so the check can be re-run with one click.
cat > "$HOME/Desktop/Bluetooth Check.desktop" <<'ANON_EOF_DESKTOP'
[Desktop Entry]
Type=Application
Name=Bluetooth Check
Comment=Install/check Bluetooth adapter for OBD2 dongle
Exec=sh -c "$HOME/.local/bin/anonymous-obd2-bluetooth-check --show"
Terminal=false
Categories=Utility;
ANON_EOF_DESKTOP
chmod +x "$HOME/Desktop/Bluetooth Check.desktop" 2>/dev/null || true

# Refresh POWERHOUSE Bluetooth wording for 1.3.0 (exact strings only,
# syntax-checked before writing; backup kept above).
python3 - <<'PYEOF' >> "$LOG" 2>&1
import os
path = os.path.expanduser("~/.local/bin/evadn-obd2")
if os.path.exists(path):
    src = open(path).read()
    orig = src
    src = src.replace(
        "Bluetooth fix 1.2.9: waking adapter + service...",
        "Bluetooth fix 1.3.0: waking adapter + service...")
    src = src.replace(
        "No Bluetooth adapter found. Vaio wireless switch ON, reboot, retry. USB cable still works.",
        "No Bluetooth adapter seen. Tap Bluetooth Check on the desktop for the verdict. "
        "Wireless switch ON + reboot; if still none, this Vaio may have no built-in "
        "Bluetooth - plug in a USB Bluetooth dongle or use a USB OBD2 cable.")
    if src != orig:
        compile(src, path, "exec")
        open(path, "w").write(src)
        os.chmod(path, 0o755)
        print("powerhouse bluetooth wording updated")
    else:
        print("powerhouse wording already current / strings not found")
else:
    print("powerhouse not found, skipped wording update")
PYEOF

echo "$VERSION" > "$CFG/version.txt"

# Close old POWERHOUSE so reopening loads fresh wording.
python3 - <<'PYEOF' >> "$LOG" 2>&1
import os, signal
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) in (os.getpid(), os.getppid()):
        continue
    try:
        argv = [a for a in open("/proc/%s/cmdline" % pid, "rb").read().split(b"\0") if a]
        if argv and b"python" in argv[0] and any(a.endswith(b"/evadn-obd2") for a in argv[1:]):
            os.kill(int(pid), signal.SIGTERM)
            print("closed old powerhouse", pid)
    except Exception:
        pass
PYEOF
echo "done $VERSION" >> "$LOG"
