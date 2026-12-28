#!/bin/bash
# ANONYMOUS OBD2 1.3.2 - Update Portal unjam: real progress + proof of install
set -u
VERSION="ANONYMOUS OBD2 1.3.2 32-bit"
BIN="$HOME/.local/bin"; CFG="$HOME/.config/anonymous-obd2"; BAK="$CFG/backup-1.3.2"
mkdir -p "$BIN" "$CFG" "$BAK"
LOG="$HOME/anonymous-obd2-1.3.2.log"
say() { echo "$1"; echo "$1" >> "$LOG"; }
say "== $VERSION $(date) =="
say "Step 1/4: backing up old Update Portal..."
[ -f "$BIN/anonymous-update-portal" ] && cp -a "$BIN/anonymous-update-portal" "$BAK/anonymous-update-portal.prev" || true
say "Step 2/4: installing new Update Portal (progress bar, DONE/FAILED proof)..."
cat > "$BIN/anonymous-update-portal.new" <<'PORTALEOF'
#!/usr/bin/env python3
# ANONYMOUS OBD2 Update Portal 1.3.2 - progress, proof, no fake "finished".
# Old portal piped curl into bash and said "finished" even if the download
# failed, never refreshed the installed version, and sat fullscreen forever.
# This one: downloads to a file, verifies it, runs it, checks the exit code
# AND the installed version marker, then shows DONE/FAILED big and clear.
import os, signal, subprocess, sys, tempfile, threading, time
import gi; gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, Gdk, GLib

RAW = "https://raw.githubusercontent.com/JOSHHUTTON13/anonymous-os/main/"
PAGES = "https://joshhutton13.github.io/anonymous-os/"
BIN = os.path.expanduser("~/.local/bin")
CFG = os.path.expanduser("~/.config/anonymous-obd2")
KEY_ALIASES = {"KP_Left": "Left", "KP_Right": "Right", "KP_Up": "Up",
               "KP_Down": "Down", "KP_Enter": "Return", "KP_Space": "space"}


def installed_version():
    # Config marker first: /etc/evadn-release is stale from the ISO build
    # and made Installed look stuck on an old version.
    for p in (os.path.join(CFG, "version"), os.path.join(CFG, "version.txt"),
              "/etc/evadn-release"):
        try:
            v = open(p).read().strip()
            if v:
                return v
        except Exception:
            pass
    return "unknown"


def version_num(text):
    # "ANONYMOUS OBD2 1.3.2 32-bit" -> "1.3.2" ; "1.3.2" -> "1.3.2"
    for tok in str(text).replace("-", " ").split():
        parts = tok.split(".")
        if len(parts) >= 2 and all(p.isdigit() for p in parts):
            return tok
    return str(text).strip()


class Portal(Gtk.Window):
    def __init__(s):
        super().__init__(title="ANONYMOUS OBD2 Update Portal")
        s.busy = False; s.done = False; s.latest = ""; s.proc = None
        s.cancelled = False; s.started = 0; s.idx = 0; s.stage = "Ready"
        s.set_decorated(False); s.fullscreen(); s.set_can_focus(True)
        css = Gtk.CssProvider(); css.load_from_data(b"""
        window{background:#050807}
        .title{color:#ffffff;font-size:34px;font-weight:bold}
        .info{color:#d8ffe6;font-size:24px}
        .status{color:#ffd60a;font-size:30px;font-weight:bold}
        .hint{color:#19c37d;font-size:18px}
        button{background:#102018;color:#eafff0;border:3px solid #19c37d;
        border-radius:16px;font-size:26px;font-weight:bold;padding:24px}
        button.sel{background:#7a1010;border:7px solid #ffd60a;color:#ffffff}
        button.sel label{color:#ffd60a}
        button:disabled{background:#0a120d;color:#5f7a68;border-color:#234534}
        progressbar trough{background:#0a1a11;border:2px solid #19c37d;border-radius:10px;min-height:34px}
        progressbar progress{background:#19c37d;border-radius:8px;min-height:34px}
        progressbar text{color:#ffffff;font-size:20px;font-weight:bold}
        textview{background:#07100b;color:#b9ffd2;font-size:16px}""")
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css, 800)
        box = Gtk.Box(orientation=1, spacing=12); box.set_border_width(22); s.add(box)
        t = Gtk.Label(label="ANONYMOUS OBD2 UPDATE PORTAL")
        t.get_style_context().add_class("title"); box.pack_start(t, False, False, 0)
        s.info = Gtk.Label(label="Checking for updates...")
        s.info.get_style_context().add_class("info"); box.pack_start(s.info, False, False, 0)
        s.buttons = []
        for label, fn in [("LIVE UPDATE NOW", s.live), ("CHECK ONLY", s.check),
                          ("BACK TO MAIN MENU", s.back_to_main)]:
            b = Gtk.Button(label=label); b.set_can_focus(False)
            b.connect("clicked", fn); s.buttons.append(b)
            box.pack_start(b, False, False, 0)
        s.bar = Gtk.ProgressBar(); s.bar.set_show_text(True)
        s.bar.set_text("Ready"); box.pack_start(s.bar, False, False, 0)
        s.status = Gtk.Label(label="")
        s.status.get_style_context().add_class("status")
        box.pack_start(s.status, False, False, 0)
        hint = Gtk.Label(label="Arrows move  \u2022  Enter select  \u2022  Backspace = MAIN MENU")
        hint.get_style_context().add_class("hint"); box.pack_start(hint, False, False, 0)
        s.out = Gtk.TextView(); s.out.set_editable(False); s.out.set_can_focus(False)
        s.out.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
        sw = Gtk.ScrolledWindow(); sw.add(s.out); box.pack_start(sw, True, True, 0)
        s.connect("key-press-event", s.key)
        s.connect("button-press-event", lambda w, e: (s.grab_focus(), False)[1])
        s.connect("destroy", Gtk.main_quit)
        try:
            Gtk.key_snooper_install(lambda w, e, d: s.key(w, e), None)
        except Exception:
            pass
        s.show_all(); s.fullscreen(); s.present(); s.grab_focus(); s.paint()
        s.check()
        for ms in (400, 1200, 2500):
            GLib.timeout_add(ms, s.boot_grab)

    # ---------- UI helpers (main thread only via idle_add) ----------
    def boot_grab(s):
        if not s.busy:
            s.present(); s.grab_focus(); s.paint()
        return False

    def paint(s):
        for j, b in enumerate(s.buttons):
            ctx = b.get_style_context()
            if j == s.idx and b.get_sensitive():
                ctx.add_class("sel")
            else:
                ctx.remove_class("sel")

    def log(s, msg):
        def add():
            buf = s.out.get_buffer()
            buf.insert(buf.get_end_iter(), time.strftime("%H:%M:%S ") + str(msg) + "\n")
            s.out.scroll_to_iter(buf.get_end_iter(), 0.0, False, 0, 1)
            return False
        GLib.idle_add(add)

    def clear_log(s):
        GLib.idle_add(lambda: (s.out.get_buffer().set_text(""), False)[1])

    def set_status(s, text):
        GLib.idle_add(lambda: (s.status.set_text(text), False)[1])

    def set_progress(s, frac, text):
        if text: s.stage = text
        def upd():
            if frac is None:
                s.bar.pulse()
            else:
                s.bar.set_fraction(max(0.0, min(1.0, frac)))
            if text:
                s.bar.set_text(text)
            return False
        GLib.idle_add(upd)

    def refresh_info(s):
        inst = installed_version()
        latest = s.latest or "checking..."
        note = ""
        if s.latest and version_num(inst) == s.latest:
            note = "   \u2014   UP TO DATE"
        GLib.idle_add(lambda: (s.info.set_text(
            "Installed: %s\nLatest: %s%s" % (inst, latest, note)), False)[1])

    def set_busy(s, busy):
        def upd():
            s.busy = busy
            for b in s.buttons:
                b.set_sensitive(not busy)
            if busy:
                s.buttons[2].set_label("WORKING... PLEASE WAIT")
            else:
                s.buttons[2].set_label("BACK TO MAIN MENU")
            s.paint(); s.grab_focus()
            return False
        GLib.idle_add(upd)

    # ---------- keys ----------
    def key(s, w, e):
        name = KEY_ALIASES.get(Gdk.keyval_name(e.keyval) or "",
                               Gdk.keyval_name(e.keyval) or "")
        stamp = (e.time, e.keyval)
        if getattr(s, "_stamp", None) == stamp:
            return True
        s._stamp = stamp
        GLib.idle_add(lambda: setattr(s, "_stamp", None) or False)
        if s.busy:
            return True  # no leaving mid-install; watchdog/cancel handles jams
        if name in ("BackSpace", "Escape"):
            s.back_to_main(); return True
        if name in ("Super_L", "Super_R", "F9"):
            s.iconify(); return True
        move = {"Up": -1, "Left": -1, "ISO_Left_Tab": -1,
                "Down": 1, "Right": 1, "Tab": 1}.get(name)
        if move is not None:
            s.idx = (s.idx + move) % len(s.buttons); s.paint(); return True
        if name in ("Return", "space"):
            s.buttons[s.idx].emit("clicked"); return True
        return False

    def back_to_main(s, *_):
        if s.busy or getattr(s, "_leaving", False):
            return
        s._leaving = True
        sc = os.path.join(BIN, "anonymous-obd2-scanner")
        if os.path.exists(sc):
            try:
                subprocess.Popen([sc], start_new_session=True)
            except Exception:
                pass
        Gtk.main_quit()

    # ---------- update engine ----------
    def fetch(s, name, timeout=20):
        """Try raw GitHub first (no Pages cache), then Pages. Returns text."""
        bust = "?t=%d" % int(time.time())
        last = None
        for base in (RAW, PAGES):
            try:
                return subprocess.check_output(
                    ["curl", "-fsSL", "--connect-timeout", "10",
                     "--max-time", str(timeout), base + name + bust],
                    timeout=timeout + 5, text=True)
            except Exception as e:
                last = e
        raise last

    def check(s, *_):
        if s.busy:
            return
        def run():
            try:
                s.latest = version_num(s.fetch("obd2-version.txt").strip())
                s.log("Latest version online: " + s.latest)
            except Exception as e:
                s.latest = ""
                s.log("Could not check online (%s). Wi-Fi connected?" % e)
            s.refresh_info()
        threading.Thread(target=run, daemon=True).start()

    def live(s, *_):
        if s.busy:
            return
        if s.done:
            s.back_to_main(); return
        s.cancelled = False; s.started = time.time()
        s.clear_log(); s.set_busy(True)
        s.set_status("Updating... do not switch off")
        threading.Thread(target=s._live_run, daemon=True).start()
        GLib.timeout_add(500, s._tick)

    def _tick(s):
        if not s.busy:
            return False
        s.bar.pulse()
        s.bar.set_text("%s  (%ds)" % (s.stage, int(time.time() - s.started)))
        return True

    def _fail(s, why):
        s.log("FAILED: " + why)
        s.set_status("FAILED \u2014 " + why)
        s.set_progress(0.0, "Failed - tap LIVE UPDATE to try again")
        GLib.idle_add(lambda: (s.buttons[0].set_label("TRY LIVE UPDATE AGAIN"), False)[1])
        s.refresh_info(); s.set_busy(False)

    def _live_run(s):
        tmp = None
        try:
            # 1. What is the latest?
            s.set_progress(0.05, "Checking latest version...")
            try:
                s.latest = version_num(s.fetch("obd2-version.txt").strip())
            except Exception as e:
                return s._fail("no internet / cannot reach update server")
            s.log("Latest online: " + s.latest)
            s.refresh_info()
            if version_num(installed_version()) == s.latest:
                s.log("Already on " + s.latest + " - reinstalling anyway to be sure.")
            # 2. Download the upgrade script to a file (never pipe to bash).
            s.set_progress(0.15, "Downloading update " + s.latest + "...")
            fd, tmp = tempfile.mkstemp(prefix="obd2-upgrade-", suffix=".sh")
            os.close(fd)
            ok = False
            for base in (RAW, PAGES):
                url = base + "obd2-upgrade.sh?t=%d" % int(time.time())
                s.log("Downloading from " + base.split("/")[2] + " ...")
                try:
                    r = subprocess.run(
                        ["curl", "-fL", "--connect-timeout", "15",
                         "--max-time", "120", "-o", tmp, url],
                        capture_output=True, text=True, timeout=135)
                    size = os.path.getsize(tmp) if os.path.exists(tmp) else 0
                    if r.returncode == 0 and size > 1000:
                        s.log("Downloaded %d KB." % (size // 1024)); ok = True; break
                    s.log("Download failed (code %s, %d bytes)." % (r.returncode, size))
                except Exception as e:
                    s.log("Download error: %s" % e)
            if not ok:
                return s._fail("download failed - check Wi-Fi and try again")
            # 3. Verify it is really our update for that version.
            s.set_progress(0.35, "Checking download...")
            body = open(tmp, "rb").read(200000).decode("utf-8", "ignore")
            if "ANONYMOUS OBD2" not in body:
                return s._fail("downloaded file is not an ANONYMOUS OBD2 update")
            if ("ANONYMOUS OBD2 " + s.latest) not in body:
                s.log("Warning: script does not name version " + s.latest +
                      " - server may still be publishing. Try again in a minute.")
                return s._fail("update file not ready on server yet, try again shortly")
            r = subprocess.run(["bash", "-n", tmp], capture_output=True, text=True)
            if r.returncode != 0:
                return s._fail("update file is damaged, try again")
            s.log("Download verified: ANONYMOUS OBD2 " + s.latest)
            # 4. Run it, streaming every line, with a watchdog.
            s.set_progress(0.45, "Installing " + s.latest + "...")
            s.proc = subprocess.Popen(["bash", tmp], stdout=subprocess.PIPE,
                                      stderr=subprocess.STDOUT, text=True,
                                      start_new_session=True)
            deadline = time.time() + 600
            def watchdog():
                while s.proc and s.proc.poll() is None:
                    if time.time() > deadline:
                        s.log("Update taking too long - stopping it.")
                        try:
                            os.killpg(os.getpgid(s.proc.pid), signal.SIGTERM)
                        except Exception:
                            pass
                        return
                    time.sleep(2)
            threading.Thread(target=watchdog, daemon=True).start()
            for line in s.proc.stdout:
                line = line.rstrip()
                if line:
                    s.log(line)
            code = s.proc.wait()
            if code != 0:
                return s._fail("installer stopped with code %s (see log above)" % code)
            # 5. Proof: installed marker must now match latest.
            s.set_progress(0.95, "Verifying install...")
            inst = installed_version()
            if version_num(inst) != s.latest:
                return s._fail("installer ran but version still shows " +
                               version_num(inst) + ", not " + s.latest)
            s.done = True
            s.log("DONE. Installed: " + inst)
            s.set_status("DONE \u2014 " + s.latest + " installed")
            s.set_progress(1.0, "DONE " + s.latest)
            GLib.idle_add(lambda: (s.buttons[0].set_label(
                "DONE - BACK TO MAIN MENU"), False)[1])
            s.refresh_info(); s.set_busy(False)
            s.idx = 0
            GLib.idle_add(lambda: (s.paint(), False)[1])
            # Auto-return so the portal never sits there looking jammed.
            for n in (5, 4, 3, 2, 1):
                GLib.timeout_add((5 - n) * 1000 + 1000,
                                 lambda n=n: (s.done and s.set_status(
                                     "DONE \u2014 back to main menu in %d..." % n), False)[1])
            GLib.timeout_add(6000, lambda: (s.done and s.back_to_main(), False)[1])
        except Exception as e:
            s._fail("unexpected error: %s" % e)
        finally:
            s.proc = None
            if tmp and os.path.exists(tmp):
                try:
                    os.unlink(tmp)
                except Exception:
                    pass


if __name__ == "__main__":
    # Single instance: a jammed old portal must not stack up behind this one.
    pf = "/tmp/anonymous-update-portal.pid"
    try:
        old = int(open(pf).read()); os.kill(old, 0)
        if old != os.getpid():
            os.kill(old, signal.SIGTERM); time.sleep(0.4)
    except Exception:
        pass
    try:
        open(pf, "w").write(str(os.getpid()))
    except Exception:
        pass
    Portal(); Gtk.main()
PORTALEOF
chmod +x "$BIN/anonymous-update-portal.new"
if command -v python3 >/dev/null 2>&1; then
  if ! python3 -m py_compile "$BIN/anonymous-update-portal.new" >>"$LOG" 2>&1; then
    say "FAILED: new portal did not pass its syntax check, old portal kept."
    rm -f "$BIN/anonymous-update-portal.new"; exit 1
  fi
fi
mv -f "$BIN/anonymous-update-portal.new" "$BIN/anonymous-update-portal"
say "Step 3/4: writing version markers..."
printf '%s\n' "$VERSION" > "$CFG/version"
printf '%s\n' "$VERSION" > "$CFG/version.txt"
say "Installed version marker: $(cat "$CFG/version")"
say "Step 4/4: reopening portal so you see the new screen..."
cat > "$BIN/anonymous-obd2-portal-reopen" <<'REOPENEOF'
#!/usr/bin/env python3
# Wait, close the old (jammed-looking) portal, open the new one.
import os, signal, subprocess, sys, time
time.sleep(2)
me = os.getpid()
for pid in os.listdir("/proc"):
    if not pid.isdigit() or int(pid) == me:
        continue
    try:
        argv = [a for a in open("/proc/%s/cmdline" % pid, "rb").read().split(b"\0") if a]
    except Exception:
        continue
    if argv and os.path.basename(argv[0].decode("utf-8", "ignore")) in ("python3", "python") \
       and any(os.path.basename(a.decode("utf-8", "ignore")) == "anonymous-update-portal" for a in argv[1:]):
        try: os.kill(int(pid), signal.SIGTERM)
        except Exception: pass
time.sleep(0.6)
portal = os.path.expanduser("~/.local/bin/anonymous-update-portal")
if os.environ.get("DISPLAY") and os.path.exists(portal):
    subprocess.Popen([portal], start_new_session=True,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
REOPENEOF
chmod +x "$BIN/anonymous-obd2-portal-reopen"
if [ -n "${DISPLAY:-}" ]; then
  nohup python3 "$BIN/anonymous-obd2-portal-reopen" >/dev/null 2>&1 &
fi
say "DONE $VERSION - new portal shows progress and only says DONE when the version matches."
