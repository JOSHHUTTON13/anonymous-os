#!/bin/bash
# ANONYMOUS OBD2 1.2.9 - Bluetooth ELM327 fix for the Vaio.
# Enables adapter/service, proper pairing agent, rfcomm SPP bind,
# AUTO-DETECT now pairs classic Bluetooth instead of wrongly using BLE.
# Diagnostics only - no keys/immobiliser/tuning/flashing/odometer.
set -u
VERSION="ANONYMOUS OBD2 1.2.9 32-bit"
BIN="$HOME/.local/bin"
CFG="$HOME/.config/anonymous-obd2"
mkdir -p "$BIN" "$CFG" "$CFG/backup-1.2.9"
LOG="$HOME/anonymous-obd2-1.2.9.log"
echo "== $VERSION $(date) ==" >> "$LOG"
[ -f "$BIN/evadn-obd2" ] && cp -a "$BIN/evadn-obd2" "$CFG/backup-1.2.9/evadn-obd2.prev" 2>/dev/null || true

cat > "$BIN/anonymous-obd2-bluetooth" <<'EOS'
#!/bin/sh
LOG="$HOME/anonymous-obd2-bluetooth.log"
echo "== bluetooth wake $(date) ==" >> "$LOG"
rfkill unblock bluetooth >>"$LOG" 2>&1 || sudo -n rfkill unblock bluetooth >>"$LOG" 2>&1 || true
rfkill unblock all >>"$LOG" 2>&1 || true
timeout 10 sudo -n modprobe btusb >>"$LOG" 2>&1 || true
timeout 10 sudo -n modprobe bluetooth >>"$LOG" 2>&1 || true
timeout 10 sudo -n service bluetooth start >>"$LOG" 2>&1 || true
timeout 10 sudo -n /etc/init.d/bluetooth start >>"$LOG" 2>&1 || true
timeout 10 sudo -n systemctl start bluetooth >>"$LOG" 2>&1 || true
sleep 1
timeout 10 sudo -n hciconfig hci0 up >>"$LOG" 2>&1 || hciconfig hci0 up >>"$LOG" 2>&1 || true
timeout 5 bluetoothctl power on >>"$LOG" 2>&1 || true
timeout 5 bluetoothctl pairable on >>"$LOG" 2>&1 || true
{
  echo "-- rfkill --"; timeout 5 rfkill list 2>&1
  echo "-- hciconfig --"; timeout 5 hciconfig -a 2>&1
  echo "-- timeout 5 bluetoothctl show --"; timeout 5 bluetoothctl show 2>&1
  echo "-- lsusb bt --"; lsusb 2>&1 | grep -i -E "bluetooth|0a12|broadcom|intel" || true
} >> "$LOG" 2>&1
EOS
chmod +x "$BIN/anonymous-obd2-bluetooth"

if ! command -v bluetoothctl >/dev/null 2>&1 || ! command -v rfcomm >/dev/null 2>&1; then
  echo "bluez tools missing, trying install" >> "$LOG"
  sudo -n apt-get install -y bluez rfkill >> "$LOG" 2>&1 || true
fi
sudo -n usermod -aG dialout,bluetooth "$USER" >> "$LOG" 2>&1 || true
"$BIN/anonymous-obd2-bluetooth" || true

for f in "$HOME/.icewm/startup" "$HOME/.desktop-session/startup"; do
  if [ -f "$f" ] && ! grep -q "anonymous-obd2-bluetooth" "$f" 2>/dev/null; then
    echo '"$HOME/.local/bin/anonymous-obd2-bluetooth" &' >> "$f"
  fi
done

python3 - <<'PYEOF' >> "$LOG" 2>&1
import os, re
path = os.path.expanduser("~/.local/bin/evadn-obd2")
src = open(path).read()
if "Bluetooth fix 1.2.9" in src:
    print("already patched 1.2.9")
else:
    new_bt = '''
def bt_wake():
    try:
        subprocess.run([os.path.expanduser("~/.local/bin/anonymous-obd2-bluetooth")],
                       timeout=25, capture_output=True)
    except Exception:
        pass
    try:
        subprocess.run(["rfkill","unblock","bluetooth"],timeout=3,capture_output=True)
        subprocess.run(["bluetoothctl","power","on"],timeout=5,capture_output=True)
    except Exception:
        pass

def bt_adapter_ok():
    try:
        out = subprocess.run(["bluetoothctl","show"],timeout=5,capture_output=True,text=True).stdout
        return ("Controller" in out), ("Powered: yes" in out), out.strip().splitlines()[:3]
    except Exception as e:
        return False, False, [str(e)]

def bt_devices(scan=True, log=None):
    devs = []
    bt_wake()
    have, powered, info = bt_adapter_ok()
    if log:
        log("Bluetooth adapter: %s powered: %s" % ("found" if have else "NOT FOUND", "yes" if powered else "no"))
    if scan:
        if log: log("Scanning Bluetooth 15s - dongle light on, ignition ON...")
        try:
            subprocess.run(["bluetoothctl","--timeout","15","scan","on"],
                           timeout=20,capture_output=True,text=True)
        except Exception:
            pass
    try:
        out = subprocess.run(["bluetoothctl","devices"],timeout=5,capture_output=True,text=True).stdout
        for line in out.splitlines():
            m = re.match(r"Device\\s+([0-9A-F:]{17})\\s+(.*)", line.strip(), re.I)
            if m and (m.group(1), m.group(2)) not in devs:
                devs.append((m.group(1), m.group(2)))
    except Exception:
        pass
    if not devs:
        try:
            out = subprocess.run(["hcitool","scan"],timeout=15,capture_output=True,text=True).stdout
            for line in out.splitlines():
                m = re.match(r"\\s*([0-9A-F:]{17})\\s+(.*)", line, re.I)
                if m and (m.group(1), m.group(2)) not in devs:
                    devs.append((m.group(1), m.group(2)))
        except Exception:
            pass
    if log:
        log("Bluetooth devices seen: " + (", ".join("%s (%s)" % (n, a) for a, n in devs) if devs else "none"))
    return devs

'''
    src, n = re.subn(r"\ndef bt_devices\(scan=True\):.*?(?=\ndef looks_obd)", lambda m: "\n" + new_bt, src, flags=re.S)
    print("bt_devices replaced:", n)
    new_pair = '''    def _bt_pair(s):
        s.log("Bluetooth fix 1.2.9: waking adapter + service...")
        devs = bt_devices(True, log=s.log)
        cands = [d for d in devs if looks_obd(d[1])] or devs
        if not cands:
            have, powered, info = bt_adapter_ok()
            if not have:
                s.log("No Bluetooth adapter found. Vaio wireless switch ON, reboot, retry. USB cable still works.")
            else:
                s.log("Adapter on, dongle not seen. Dongle light flashing + ignition ON + phone Bluetooth OFF, retry Bluetooth Pair.")
            return
        for addr, name in cands:
            s.log("Pairing %s %s (PIN 1234/0000 auto)..." % (name, addr))
            script = ("agent NoInputNoOutput\\ndefault-agent\\npower on\\npairable on\\n"
                      "pair %s\\ntrust %s\\nconnect %s\\nquit\\n" % (addr, addr, addr))
            try:
                o = subprocess.run(["bluetoothctl"], input=script, timeout=45,
                                   capture_output=True, text=True)
                for ln in (o.stdout + o.stderr).strip().splitlines()[-4:]:
                    s.log(ln[:160])
            except Exception as e:
                s.log("pair error: %s" % e)
            for cmd in (["rfcomm","release","0"], ["sudo","-n","rfcomm","release","0"]):
                try: subprocess.run(cmd, timeout=5, capture_output=True)
                except Exception: pass
            bound = False
            for cmd in (["sudo","-n","rfcomm","bind","0",addr,"1"],
                        ["rfcomm","bind","0",addr,"1"],
                        ["pkexec","rfcomm","bind","0",addr,"1"]):
                try:
                    o = subprocess.run(cmd, timeout=20, capture_output=True, text=True)
                    if os.path.exists("/dev/rfcomm0"):
                        bound = True; break
                    if o.stderr.strip():
                        s.log(cmd[0] + " rfcomm: " + o.stderr.strip()[:160])
                except Exception as e:
                    s.log(cmd[0] + " rfcomm error: %s" % e)
            if bound or os.path.exists("/dev/rfcomm0"):
                try: subprocess.run(["sudo","-n","chmod","666","/dev/rfcomm0"],timeout=5,capture_output=True)
                except Exception: pass
                s.log("Bluetooth SPP ready: /dev/rfcomm0 - connecting...")
                GLib.idle_add(s.set_port, "/dev/rfcomm0")
                GLib.timeout_add(600, lambda: (s.connect(), False)[1])
                return
            s.log("Paired but no rfcomm for %s - trying next." % name)
        addr, name = cands[0]
        GLib.idle_add(s.set_port, "ble://" + addr)
        s.log("No classic SPP. Set ble://%s - tap Connect. If fails, unpair dongle from phone first." % addr)
'''
    src, n = re.subn(r"    def _bt_pair\(s\):.*?(?=\n    def connect\()", lambda m: new_pair, src, flags=re.S)
    print("_bt_pair replaced:", n)
    old = """        devs=bt_devices(scan=not hits)
        obd=[d for d in devs if looks_obd(d[1])]
        for addr,name in obd:
            s.log("Bluetooth dongle seen: %s (%s) - tap Bluetooth Pair if not connected"%(name,addr))
            hits.append(("ble://"+addr,0,name))"""
    new = """        devs=bt_devices(scan=not hits, log=s.log) if not hits else []
        obd=[d for d in devs if looks_obd(d[1])]
        if obd and not hits:
            s.log("Bluetooth dongle seen: %s - pairing automatically..."%obd[0][1])
            s._bt_pair()
            return False"""
    if old in src:
        src = src.replace(old, new); print("autodetect BT fixed: 1")
    else:
        print("autodetect BT fixed: 0")
    compile(src, path, "exec")
    open(path, "w").write(src)
    os.chmod(path, 0o755)
    print("patched OK")
PYEOF

echo "$VERSION" > "$CFG/version.txt"
python3 - <<'KILLEOF' >> "$LOG" 2>&1
import os, signal
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) in (os.getpid(), os.getppid()):
        continue
    try:
        argv = open("/proc/%s/cmdline" % pid, "rb").read().split(b"\0")
        if argv and b"python" in argv[0] and any(a.endswith(b"/evadn-obd2") for a in argv[1:]):
            os.kill(int(pid), signal.SIGTERM); print("closed old powerhouse", pid)
    except Exception:
        pass
KILLEOF
echo "done $VERSION" >> "$LOG"
