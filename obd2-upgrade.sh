#!/bin/bash
# ANONYMOUS OBD2 1.4.8 - ELM session / ECU reply parsing fix.
# Josh Tiida 2026-12-29: ELM327 v2.1 connected on rfcomm, but codes
# said "none / no reply" and VIN/Calibration showed the ELM banner.
# 1.4.8: prompt-wait ELM init + 0100 ECU probe + ATSP0 fallback,
# validated DTC/VIN parsers, session reuse + rfcomm rebind, ANSI
# stripped from log/report. Diagnostics only.
set -u
VERSION="ANONYMOUS OBD2 1.4.8 32-bit"
BIN="$HOME/.local/bin"
CFG="$HOME/.config/anonymous-obd2"
BACKUP="$CFG/backup-1.4.8"
LOCK="$CFG/upgrading"
TMP="$(mktemp -d /tmp/anonymous-obd2-1.4.8.XXXXXX)"
mkdir -p "$BIN" "$CFG" "$BACKUP"
if [ -f "$LOCK" ]; then
  age=$(( $(date +%s) - $(stat -c %Y "$LOCK" 2>/dev/null || echo 0) ))
  if [ "$age" -lt 600 ]; then echo "Upgrade already running (lock ${age}s old) - not starting another."; exit 1; fi
  echo "Clearing stale upgrade lock (${age}s old)."
fi
touch "$LOCK"
trap 'rm -f "$LOCK"; rm -rf "$TMP"' EXIT
FAIL=0
check_payload() { # file kind
  if ! grep -q "1.4.8" "$1"; then echo "FAIL marker: $1 does not name 1.4.8"; FAIL=1; return; fi
  if [ "$2" = py ]; then
    python3 -m py_compile "$1" 2>/dev/null || { echo "FAIL syntax: $1"; FAIL=1; }
  else
    sh -n "$1" 2>/dev/null || { echo "FAIL syntax: $1"; FAIL=1; }
  fi
}
install_payload() { # tmpfile install-name
  src="$1"; name="$2"; dest="$BIN/$name"
  if [ -f "$dest" ]; then cp -a "$dest" "$BACKUP/$name.local-bin" 2>/dev/null || true; fi
  install -m 755 "$src" "$dest" || { echo "FAIL install $name"; FAIL=1; return; }
  for dir in "$HOME/bin" /usr/local/bin /usr/bin; do
    stale="$dir/$name"
    [ -f "$stale" ] || continue
    tag="$(echo "$dir" | tr / _)"
    cp -a "$stale" "$BACKUP/$name$tag" 2>/dev/null || sudo -n cp -a "$stale" "$BACKUP/$name$tag" 2>/dev/null || true
    if [ -w "$stale" ]; then
      install -m 755 "$src" "$stale" && echo "Replaced stale $stale"
    elif sudo -n install -m 755 "$src" "$stale" 2>/dev/null; then
      echo "Replaced stale $stale (sudo)"
    else
      echo "NOTE stale copy left (no write permission): $stale"
    fi
  done
  echo "Installed $name"
}
cat > "$TMP/p0" <<'OBD2_EOF_0'
#!/usr/bin/env python3
# ANONYMOUS OBD2 desktop panel 1.4.8
# 1.4.8 Dyno keys: this panel is a fullscreen-size window and
# used to stay mapped holding keyboard focus when it launched
# Dyno, so arrows went to the panel behind Dyno and Dyno saw
# nothing (menu keys worked, Dyno keys dead). Now launching
# any app yields: panel iconifies, its key snooper goes quiet
# while the app is open, and watched apps (Dyno/Track/Portal/
# Bluetooth Check) bring the panel back when they close.
# Super / DESKTOP tile raises it any time.
# 1.4.8 jiggle fix: selected border was 4px vs 2px unselected,
# so moving the highlight resized buttons and shifted the menu.
# Border is now 4px in both states (only colour changes),
# buttons no longer expand, hint line is fixed-size.
# Josh 2026-12-29: menu looks mint; wants Up/Down/Left/Right,
# Enter and Backspace working on this menu, and the Terminal
# button fixed (it opened nothing).
#
# Terminal bug: the old candidate list (xfce4-terminal,
# lxterminal, xterm, terminology, st) matched nothing on the
# Vaio's antiX install - xterm is known missing there - and the
# launch failure was swallowed silently. 1.4.0 checks a wide
# list including roxterm and Debian's x-terminal-emulator, the
# 1.4.0 upgrade installs lxterminal if no terminal exists at
# all, and a failed launch now shows on the hint line instead
# of doing nothing.
#
# Keys (panel focused): Down/Right next, Up/Left previous
# (wraps), Enter/Space open, Backspace/Esc back to the scanner
# main menu, Home/End first/last, PageUp/PageDown jump 3.
# Mouse hover moves the red selection so mouse and keys agree.
# Started and kept alive by the boot supervisor; Super key /
# scanner DESKTOP tile raises it via SIGUSR1.
import os
import shutil
import threading
import signal
import subprocess
import sys

import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, Pango

HOME = os.path.expanduser("~")
BIN = os.path.join(HOME, ".local", "bin")
WALLPAPER = os.path.join(HOME, "Pictures", "ANONYMOUS-OBD2-wallpaper.jpg")
HINT = "Arrows move \u2022 Enter opens \u2022 Backspace = Scanner"

TERMINALS = (
    "roxterm", "lxterminal", "xfce4-terminal", "sakura",
    "terminator", "qterminal", "mate-terminal", "gnome-terminal",
    "konsole", "tilix", "alacritty", "kitty", "foot", "wezterm",
    "terminology", "pterm", "urxvt", "rxvt", "aterm", "Eterm",
    "mlterm", "tilda", "guake", "yakuake", "st", "xterm",
    "uxterm", "x-terminal-emulator", "sensible-terminal",
)


def find_terminal():
    for name in TERMINALS:
        path = shutil.which(name)
        if path:
            return path
    return None


def layout(width, height, count):
    """Left-hand button column that fits between the wallpaper
    title at the top and the checker strip / taskbar below."""
    top = max(48, min(118, int(height * 0.145)))
    bottom = 58 if height >= 700 else 40
    hint_h = 24
    gap = 5
    room = height - top - bottom - hint_h - gap * (count - 1)
    btn_h = max(34, min(56, room // count))
    btn_w = max(230, min(320, int(width * 0.25)))
    return {
        "x": max(28, int(width * 0.045)),
        "top": top,
        "btn_w": btn_w,
        "btn_h": btn_h,
        "gap": gap,
        "total_h": btn_h * count + gap * (count - 1) + hint_h,
        "font": 17 if btn_h >= 48 else (15 if btn_h >= 40 else 13),
    }


def kill_rival_desktops():
    """Icon-desktop layers / conky cover this panel; kill them.
    Plain file-manager windows are left alone."""
    killed = 0
    for entry in os.listdir("/proc"):
        if not entry.isdigit() or int(entry) == os.getpid():
            continue
        try:
            with open("/proc/%s/cmdline" % entry, "rb") as fh:
                parts = [p.decode("utf-8", "ignore")
                         for p in fh.read().split(b"\0") if p]
        except Exception:
            continue
        if not parts:
            continue
        base = os.path.basename(parts[0]).lower()
        args = " ".join(parts[1:]).lower()
        rival = (
            base == "conky"
            or (base in ("zzzfm", "spacefm", "pcmanfm")
                and "desktop" in args)
            or (base in ("rox", "rox-filer")
                and ("pinboard" in args or "desktop" in args))
        )
        if rival:
            try:
                os.kill(int(entry), signal.SIGTERM)
                killed += 1
            except Exception:
                pass
    return killed


class Panel(Gtk.Window):
    def __init__(self):
        super().__init__(title="ANONYMOUS OBD2 Desktop 1.4.8")
        kill_rival_desktops()
        self.set_decorated(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        # Must accept focus or the arrow keys never arrive.
        self.set_accept_focus(True)
        self.set_can_focus(True)

        screen = Gdk.Screen.get_default()
        width, height = screen.get_width(), screen.get_height()
        self.items = [
            ("OBD2 Scanner", lambda: self.open_app("anonymous-obd2-scanner")),
            ("Dyno", lambda: self.open_app("anonymous-dyno")),
            ("Track Times", lambda: self.open_app("anonymous-track-times")),
            ("Update Portal", lambda: self.open_app("anonymous-update-portal")),
            ("Bluetooth Check", self.open_bluetooth_check),
            ("Firmware Library",
             lambda: self.open_folder(os.path.join(HOME, "Firmware Library"))),
            ("My Firmware",
             lambda: self.open_folder(
                 os.path.join(HOME, "My Firmware (drop in here)"))),
            ("File Manager", lambda: self.open_folder(HOME)),
            ("Terminal", self.open_terminal),
        ]
        geo = layout(width, height, len(self.items))

        css = Gtk.CssProvider()
        css.load_from_data((
            "button{background:rgba(3,18,12,0.90);color:#ffffff;"
            "border:4px solid #19c37d;border-radius:14px;"
            "font-size:%dpx;font-weight:bold;padding:2px 10px}"
            "button:hover{background:rgba(23,64,42,0.95)}"
            "button.sel{background:#7a1010;border:4px solid #ffd60a;"
            "color:#ffd60a}"
            ".hint{color:#bff5d8;font-size:13px}"
            ".warn{color:#ffd60a;font-size:13px;font-weight:bold}"
            % geo["font"]).encode())
        Gtk.StyleContext.add_provider_for_screen(screen, css, 800)

        fixed = Gtk.Fixed()
        self.add(fixed)
        self.area = Gtk.DrawingArea()
        self.area.set_size_request(width, height)
        self.area.connect("draw", self.draw)
        fixed.put(self.area, 0, 0)
        try:
            self.pix = GdkPixbuf.Pixbuf.new_from_file(WALLPAPER)
        except Exception:
            self.pix = None

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL,
                      spacing=geo["gap"])
        box.set_size_request(geo["btn_w"], geo["total_h"])
        self.buttons = []
        for i, (label, action) in enumerate(self.items):
            btn = Gtk.Button(label=label)
            btn.set_size_request(geo["btn_w"], geo["btn_h"])
            btn.set_can_focus(False)
            btn.connect("clicked", lambda _w, a=action: a())
            btn.connect("enter-notify-event",
                        lambda _w, _e, i=i: self.select(i))
            self.buttons.append(btn)
            box.pack_start(btn, False, False, 0)
        self.hint = Gtk.Label(label=HINT)
        self.hint.get_style_context().add_class("hint")
        self.hint.set_halign(Gtk.Align.START)
        self.hint.set_size_request(geo["btn_w"], 24)
        self.hint.set_ellipsize(Pango.EllipsizeMode.END)
        box.pack_start(self.hint, False, False, 0)
        fixed.put(box, geo["x"], geo["top"])

        self.connect("key-press-event", self.on_key)
        try:
            Gtk.key_snooper_install(self.snoop, None)
        except Exception:
            pass
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        self.connect("button-press-event",
                     lambda _w, _e: self.grab_keys())
        self.connect("destroy", Gtk.main_quit)
        try:
            GLib.unix_signal_add(GLib.PRIORITY_DEFAULT,
                                 signal.SIGUSR1, self.raise_self)
        except Exception:
            pass
        GLib.timeout_add_seconds(3, self.guard)

        self.idx = 0
        self._painted = -1
        self._app_open = False   # launched app owns the keys
        self._watched = None     # Popen we auto-return from
        self.resize(width, height)
        self.show_all()
        self.move(0, 0)
        self.select(0)
        self.grab_keys()

    # ----- launching -------------------------------------------------
    def spawn(self, argv, what, watch=False):
        try:
            proc = subprocess.Popen(argv, start_new_session=True)
        except Exception:
            self.say("%s would not start - photo this" % what, warn=True)
            return False
        self.say(HINT, warn=False)
        self._yield_to_app(proc if watch else None)
        return True

    def _yield_to_app(self, proc):
        # Hand the keyboard to the app we just launched: stop
        # consuming keys at once, iconify shortly after so the
        # app window maps first and takes X focus. (1.4.4 stayed
        # mapped + focused behind Dyno and ate its arrow keys.)
        self._app_open = True
        self._watched = proc
        GLib.timeout_add(400, self._iconify_for_app)
        if proc is not None:
            threading.Thread(target=self._watch_app, args=(proc,),
                             daemon=True).start()

    def _iconify_for_app(self):
        if self._app_open:
            try:
                self.iconify()
            except Exception:
                pass
        return False

    def _watch_app(self, proc):
        try:
            proc.wait()
        except Exception:
            pass
        GLib.idle_add(self._app_closed, proc)

    def _app_closed(self, proc):
        # Watched app closed: bring the menu back, keys and all.
        if self._watched is proc:
            self._watched = None
            self.raise_self()
        return False

    def open_app(self, name):
        path = os.path.join(BIN, name)
        if not os.path.exists(path):
            self.say("%s not installed - run Update Portal" % name,
                     warn=True)
            return
        self.spawn([path], name,
                   watch=name != "anonymous-obd2-scanner")

    def open_bluetooth_check(self):
        # --show: the check opens its own verdict window.
        # Without it the old check ran silently and only wrote
        # a report file, so the button looked dead.
        path = os.path.join(BIN, "anonymous-obd2-bluetooth-check")
        if not os.path.exists(path):
            self.say("Bluetooth Check not installed - "
                     "run Update Portal", warn=True)
            return
        if self.spawn([path, "--show"], "Bluetooth Check",
                      watch=True):
            self.say("Bluetooth Check opening - "
                     "plug the USB dongle in", warn=False)

    def open_folder(self, path):
        if shutil.which("zzzfm"):
            self.spawn(["zzzfm", path], "File manager")
        elif shutil.which("xdg-open"):
            self.spawn(["xdg-open", path], "File manager")
        else:
            self.say("No file manager found - photo this", warn=True)

    def open_terminal(self):
        term = find_terminal()
        if term is None:
            self.say("No terminal installed - run Update Portal",
                     warn=True)
            return
        self.spawn([term], "Terminal")

    def back_to_scanner(self):
        # Backspace/Esc on this menu = back to the main app.
        # Launching the scanner raises it if it is already
        # running (or starts it); iconifying the panel uncovers
        # it either way. Super / DESKTOP tile brings us back.
        path = os.path.join(BIN, "anonymous-obd2-scanner")
        if os.path.exists(path):
            self.spawn([path], "OBD2 Scanner")
        self.iconify()

    def say(self, text, warn):
        self.hint.set_text(text)
        ctx = self.hint.get_style_context()
        ctx.remove_class("warn" if not warn else "hint")
        ctx.add_class("warn" if warn else "hint")

    # ----- window behaviour ------------------------------------------
    def draw(self, _widget, cr):
        alloc = self.area.get_allocation()
        cr.set_source_rgb(0.02, 0.05, 0.03)
        cr.paint()
        if self.pix:
            pw, ph = self.pix.get_width(), self.pix.get_height()
            scale = max(alloc.width / pw, alloc.height / ph)
            nw, nh = int(pw * scale), int(ph * scale)
            scaled = self.pix.scale_simple(
                nw, nh, GdkPixbuf.InterpType.BILINEAR)
            Gdk.cairo_set_source_pixbuf(
                cr, scaled, (alloc.width - nw) // 2,
                (alloc.height - nh) // 2)
            cr.paint()
        return False

    def guard(self):
        if self._app_open:
            return True
        if kill_rival_desktops():
            win = self.get_window()
            if win:
                win.raise_()
        return True

    def raise_self(self, *_args):
        self._app_open = False
        self._watched = None
        kill_rival_desktops()
        self.show_all()
        self.deiconify()
        self.move(0, 0)
        win = self.get_window()
        if win:
            win.raise_()
        self.select(self.idx)
        GLib.idle_add(self.grab_keys)
        return True

    def grab_keys(self):
        try:
            self.grab_focus()
            win = self.get_window()
            if win:
                win.focus(Gdk.CURRENT_TIME)
        except Exception:
            pass
        return False

    # ----- keys --------------------------------------------------------
    def select(self, i):
        self.idx = i % len(self.buttons)
        if self.idx == self._painted:
            return
        self._painted = self.idx
        for j, btn in enumerate(self.buttons):
            ctx = btn.get_style_context()
            if j == self.idx:
                ctx.add_class("sel")
            else:
                ctx.remove_class("sel")

    def snoop(self, grab_widget, event, _data=None):
        # While a launched app is open the keys are theirs, full
        # stop. Otherwise only keys aimed at this window; apps
        # on top keep their own keys, Backspace included.
        if self._app_open:
            return False
        try:
            if event.type != Gdk.EventType.KEY_PRESS:
                return False
            if grab_widget is not None and \
                    grab_widget.get_toplevel() is not self:
                return False
        except Exception:
            pass
        return self.on_key(None, event)

    def on_key(self, _widget, event):
        if self._app_open:
            return False
        key = {
            Gdk.KEY_KP_Up: Gdk.KEY_Up,
            Gdk.KEY_KP_Down: Gdk.KEY_Down,
            Gdk.KEY_KP_Left: Gdk.KEY_Left,
            Gdk.KEY_KP_Right: Gdk.KEY_Right,
            Gdk.KEY_KP_Enter: Gdk.KEY_Return,
        }.get(event.keyval, event.keyval)
        if key in (Gdk.KEY_Down, Gdk.KEY_Right, Gdk.KEY_Tab):
            self.select(self.idx + 1)
        elif key in (Gdk.KEY_Up, Gdk.KEY_Left, Gdk.KEY_ISO_Left_Tab):
            self.select(self.idx - 1)
        elif key == Gdk.KEY_Home:
            self.select(0)
        elif key == Gdk.KEY_End:
            self.select(len(self.buttons) - 1)
        elif key == Gdk.KEY_Page_Down:
            self.select(self.idx + 3)
        elif key == Gdk.KEY_Page_Up:
            self.select(self.idx - 3)
        elif key in (Gdk.KEY_Return, Gdk.KEY_space):
            self.buttons[self.idx].emit("clicked")
        elif key in (Gdk.KEY_BackSpace, Gdk.KEY_Escape):
            self.back_to_scanner()
        else:
            return False
        return True


def main():
    pid_file = "/tmp/anonymous-obd2-desktop.pid"
    try:
        old = int(open(pid_file).read())
        if old != os.getpid():
            os.kill(old, 0)
            with open("/proc/%d/cmdline" % old, "rb") as fh:
                cmd = fh.read().decode("utf-8", "ignore")
            if "anonymous-obd2-desktop" in cmd:
                os.kill(old, signal.SIGUSR1)
                return
    except Exception:
        pass
    with open(pid_file, "w") as fh:
        fh.write(str(os.getpid()))
    Panel()
    Gtk.main()


if __name__ == "__main__":
    main()
OBD2_EOF_0
check_payload "$TMP/p0" py
cat > "$TMP/p1" <<'OBD2_EOF_1'
#!/usr/bin/env python3
# ANONYMOUS OBD2 scanner home screen 1.4.8 (jiggle fix:
# tile border 6px in both states, was 3px/8px; clock/status
# fixed height so text changes cannot shift the grid) - auto-opened on boot
# and kept alive by anonymous-obd2-boot (Josh 2026-12-29 01:41:
# "not automatically throwing our app up on boot... locked so its
# auto open on boot"). DESKTOP/Esc iconifies and raises the desktop
# panel; the process stays alive so the supervisor leaves it be.
# (1.3.7: pid file only trusted
# if that pid really is the scanner - a stale/recycled pid used to make a
# fresh main menu exit instantly, leaving POWERHOUSE looking stuck) - original tile art, no brand logos.
# Arrow-key fix: buttons cannot take keyboard focus, no hover/focus selection
# sync, one deterministic key path (window handler + key snooper), and the
# desktop behind never grabs focus. Super / Ctrl+Alt+D / F9 / Esc = desktop.
import os, subprocess, signal, sys, time
import gi; gi.require_version('Gtk', '3.0')
from gi.repository import Gtk, Gdk, GLib

BIN = os.path.expanduser("~/.local/bin")
TILES = [("SCANNER", "OBD2 POWERHOUSE", [os.path.join(BIN, "evadn-obd2")]),
         ("VEHICLE SCAN", "Make / model / year", [os.path.join(BIN, "evadn-obd2"), "--vehicle"]),
         ("MY FIRMWARE", "Drop-in tools", None),
         ("UPDATE PORTAL", "Live update", [os.path.join(BIN, "anonymous-update-portal")]),
         ("REPORTS", "Saved scans", None),
         ("DESKTOP", "Fix-it screen (Super)", None)]
COLS = 3


class Nav:
    """Pure navigation logic (unit-tested without Gtk)."""
    def __init__(self, count, cols=COLS):
        self.count = count; self.cols = cols; self.idx = 0
        self.rows = (count + cols - 1) // cols

    def move(self, key):
        n, c, r, i = self.count, self.cols, self.rows, self.idx
        if key == "Right":
            self.idx = (i + 1) % n
        elif key == "Left":
            self.idx = (i - 1) % n
        elif key == "Down":
            self.idx = min(((i // c + 1) % r) * c + (i % c), n - 1)
        elif key == "Up":
            self.idx = min(((i // c - 1) % r) * c + (i % c), n - 1)
        elif key == "Tab":
            self.idx = (i + 1) % n
        elif key == "ISO_Left_Tab":
            self.idx = (i - 1) % n
        else:
            return False
        return True


KEY_ALIASES = {"KP_Left": "Left", "KP_Right": "Right", "KP_Up": "Up",
               "KP_Down": "Down", "KP_Enter": "Return", "KP_Space": "space"}


class Scanner(Gtk.Window):
    def __init__(s):
        super().__init__(title="ANONYMOUS OBD2 1.4.8")
        s.nav = Nav(len(TILES)); s.launched = False; s.iconified = False
        s.set_decorated(False); s.fullscreen(); s.set_keep_above(True)
        s.set_can_focus(True)
        css = Gtk.CssProvider(); css.load_from_data(b"""
        window{background:#040806} .title{color:#ffffff;font-size:44px;font-weight:bold}
        .sub{color:#19c37d;font-size:20px} .clock{color:#ffffff;font-size:22px}
        .status{color:#ffd60a;font-size:24px;font-weight:bold}
        button{background:#0d1f16;color:#ffffff;border:6px solid #19c37d;border-radius:22px;
        font-size:30px;font-weight:bold;padding:36px}
        button:hover{background:#17402a}
        button.sel{background:#7a1010;border:6px solid #ffd60a;color:#ffffff}
        button.sel label{color:#ffd60a}""")
        # USER priority (800): no theme can paint over the selection.
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css, 800)
        box = Gtk.Box(orientation=1, spacing=10); box.set_border_width(24); s.add(box)
        t = Gtk.Label(label="ANONYMOUS OBD2"); t.get_style_context().add_class("title")
        box.pack_start(t, False, False, 0)
        sub = Gtk.Label(label="1.4.8  \u2022  POWERHOUSE DIAGNOSTICS  \u2022  USB  \u2022  BLUETOOTH  \u2022  WI-FI")
        sub.get_style_context().add_class("sub"); box.pack_start(sub, False, False, 0)
        s.clock = Gtk.Label(); s.clock.get_style_context().add_class("clock")
        s.clock.set_size_request(-1, 30)
        box.pack_start(s.clock, False, False, 0)
        grid = Gtk.Grid(column_spacing=14, row_spacing=14,
                        column_homogeneous=True, row_homogeneous=True)
        box.pack_start(grid, True, True, 0)
        s.buttons = []
        for i, (name, desc, cmd) in enumerate(TILES):
            b = Gtk.Button(label=name + "\n" + desc)
            b.set_can_focus(False)  # focus stays on the window, always
            b.connect("clicked", s.tile, cmd, name)
            s.buttons.append(b); grid.attach(b, i % COLS, i // COLS, 1, 1)
        s.status = Gtk.Label(); s.status.get_style_context().add_class("status")
        s.status.set_size_request(-1, 34)
        box.pack_start(s.status, False, False, 0)
        hint = Gtk.Label(label="Arrows move  \u2022  Enter select  \u2022  Super = desktop")
        hint.get_style_context().add_class("sub"); box.pack_start(hint, False, False, 0)
        s.connect("key-press-event", s.key)
        s.connect("button-press-event", lambda w, e: (s.grab_focus(), False)[1])
        s.connect("window-state-event", s.state)
        s.connect("destroy", Gtk.main_quit)
        # Snooper sees keys for this app even if a tile somehow took focus.
        try:
            Gtk.key_snooper_install(lambda w, e, d: s.key(w, e), None)
        except Exception:
            pass
        try:
            GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, signal.SIGUSR1, s.show_main)
        except Exception:
            pass
        GLib.timeout_add(1000, s.tick); s.tick()
        s.show_all(); s.fullscreen(); s.present(); s.grab_focus(); s.paint("start")
        # Boot focus race: desktop may start around us. Reclaim focus a few
        # times in the first seconds, unless a tile was already launched.
        for ms in (400, 1200, 2500, 4000):
            GLib.timeout_add(ms, s.boot_grab)

    def go_desktop(s):
        s.set_keep_above(False); s.iconified = True; s.iconify()
        # Raise the desktop panel (single-instance: signals the
        # running panel to come forward, or starts it if missing).
        desk = os.path.join(BIN, "anonymous-obd2-desktop")
        if os.path.exists(desk):
            try:
                subprocess.Popen([desk], start_new_session=True)
            except Exception:
                pass

    def boot_grab(s):
        if not s.launched and not s.iconified:
            s.present(); s.grab_focus(); s.paint("boot")
        return False

    def tick(s):
        s.clock.set_text(time.strftime("%a %d %b  %I:%M %p")); return True

    def state(s, w, e):
        s.iconified = bool(e.new_window_state & Gdk.WindowState.ICONIFIED)
        return False

    def paint(s, why=""):
        for j, b in enumerate(s.buttons):
            ctx = b.get_style_context()
            if j == s.nav.idx:
                ctx.add_class("sel")
            else:
                ctx.remove_class("sel")
        s.status.set_text("Selected: %s   (key: %s)" % (TILES[s.nav.idx][0], why or "-"))

    def show_main(s, *_):
        s.launched = False; s.iconified = False
        s.deiconify(); s.fullscreen(); s.set_keep_above(True)
        s.present(); s.grab_focus(); s.paint("main menu"); return True

    def key(s, w, e):
        if s.iconified:
            return False
        name = Gdk.keyval_name(e.keyval) or ""
        name = KEY_ALIASES.get(name, name)
        # Window handler + snooper both see one press: handle it once.
        stamp = (e.time, e.keyval)
        if getattr(s, "_stamp", None) == stamp:
            return True
        s._stamp = stamp
        GLib.idle_add(lambda: setattr(s, "_stamp", None) or False)
        ctrl_alt = (e.state & Gdk.ModifierType.CONTROL_MASK) and \
                   (e.state & Gdk.ModifierType.MOD1_MASK)
        if name in ("Super_L", "Super_R", "Escape", "F9", "BackSpace") or \
                (ctrl_alt and name in ("d", "D")):
            s.go_desktop(); return True
        if s.nav.move(name):
            s.paint(name); return True
        if name in ("Return", "space"):
            s.buttons[s.nav.idx].emit("clicked"); return True
        return False

    def tile(s, b, cmd, name):
        if name == "DESKTOP":
            s.go_desktop(); return
        if name in ("MY FIRMWARE", "REPORTS"):
            d = os.path.expanduser("~/My Firmware (drop in here)" if name == "MY FIRMWARE"
                                   else "~/OBD2 Reports")
            os.makedirs(d, exist_ok=True); subprocess.Popen(["xdg-open", d]); return
        if cmd and os.path.exists(cmd[0]):
            s.launched = True; s.set_keep_above(False); subprocess.Popen(cmd)
            s.iconified = True; s.iconify()  # never hold keyboard focus over the app


if __name__ == "__main__":
    pf = "/tmp/anonymous-obd2-scanner.pid"
    try:
        old = int(open(pf).read()); os.kill(old, 0)
        cmd = open("/proc/%d/cmdline" % old, "rb").read().decode("utf-8", "ignore")
        if old != os.getpid() and "anonymous-obd2-scanner" in cmd:
            try: os.kill(old, signal.SIGUSR1)
            except Exception: pass
            sys.exit(0)
    except SystemExit:
        raise
    except Exception:
        pass
    open(pf, "w").write(str(os.getpid()))
    Scanner(); Gtk.main()
OBD2_EOF_1
check_payload "$TMP/p1" py
cat > "$TMP/p2" <<'OBD2_EOF_2'
#!/usr/bin/env python3
# ANONYMOUS OBD2 POWERHOUSE 1.4.8 - legal diagnostics only.
# 1.4.8 ELM SESSION: prompt-wait init (flush, ATZ, ATE0, ATL0, ATS1
# spaces kept, ATH0, ATAT1, ATST96, ATSPx, 0100 ECU probe up to 10s,
# SEARCHING handled, forced-protocol fail retries ATSP0 auto once,
# ATDP/ATDPN logged, working protocol remembered with dongle MAC).
# TX/RX raw logged. Parsers validate: banner/echo/prompt stripped,
# DTC only from 43/47/4A payloads ('none' only on real zero reply),
# VIN 0902 assembled + 17-char validated, never the ELM banner.
# Live/Codes/VIN reuse the session; vanished rfcomm rebinds the
# remembered dongle once. ANSI stripped from log/report.
# 1.4.7: POWERHOUSE is back in the upgrade payloads (it was missing
# since 1.3.7, so Josh's Vaio kept launching the stale 1.3.7 copy).
# App.connect() renamed connect_dongle - it shadowed Gtk.Widget.connect,
# so s.connect("key-press-event",...) ran a dongle connect (the phantom
# tcp://192.168.0.10 attempt) instead of registering the key handler.
# Bluetooth Pair: classic BR/EDR discovery rounds, every device logged
# (unnamed included), candidates ranked, pair/trust/rfcomm + ATZ probe
# per candidate, remembered MAC tried first. AUTO-DETECT: remembered/USB/
# Bluetooth before Wi-Fi, plain log of what was tried.
# 1.3.7 ESCAPE FIX: big red MAIN MENU button top-left (always visible),
# Esc/Backspace/Ctrl+Q caught by a key snooper even if focus is lost in a
# dropdown/entry, back_to_main always lands on the tile main menu (signals
# the running scanner + relaunches it, hard-exit fallback so it can never
# sit stuck on POWERHOUSE). Josh photo 2026-12-28 23:54 showed an old
# 1.1.4 POWERHOUSE with no MAIN MENU at all - upgrade replaces every copy.
# 1.3.3 DYNO RUN: virtual dyno power/torque vs RPM (estimate from speed
# change + mass, aero/rolling included), 0-60/0-100/80-120 timers,
# quarter-mile time + trap speed, MAF power cross-check, save run
# CSV+report. VY SS / TIIDA mass presets. Passenger operates it.
# 1.2.8 ADVANCED: live graphs (min/max/avg, CSV record), supported-PID
# discovery, decoded freeze frame, readiness monitors (0101/0141),
# Mode 06 on-board test results, Mode 05 O2 tests, expanded PID set.
# 1.2.6: vehicle make/model TYPING fix - letters are handled by the picker
# itself and inserted into the MAKE/MODEL box even if Gtk focus is lost to
# a window behind; picker is modal, reclaims focus, App forwards keys to it
# while open, and a status line shows what you typed. No keys/immobiliser/
# tuning/odometer.
# 1.2.0: arrows FIXED - manual red/yellow selection highlight on every screen
# (not Gtk :focus alone, which was invisible on the Vaio), keypad arrows too,
# dedupe cleared each idle so repeat arrow presses are never swallowed.
# Auto-detect: USB serial (CH340/CP210x/FTDI/PL2303/CDC-ACM), Bluetooth classic SPP (rfcomm),
# Bluetooth LE (bleak if present), Wi-Fi ELM327 (TCP 35000). No keys/immobiliser/tuning/odometer.
import os,sys,glob,time,threading,socket,subprocess,re,json,csv,collections
try:
    import termios,tty
except Exception:
    termios=None
import gi; gi.require_version('Gtk','3.0')
from gi.repository import Gtk,GLib,Gdk

PIDS={0x04:("Engine load %",lambda a,b:a*100/255),0x05:("Coolant C",lambda a,b:a-40),
0x06:("STFT B1 %",lambda a,b:(a-128)*100/128),0x07:("LTFT B1 %",lambda a,b:(a-128)*100/128),
0x0B:("MAP kPa",lambda a,b:a),0x0C:("RPM",lambda a,b:(a*256+b)/4),0x0D:("Speed km/h",lambda a,b:a),
0x0E:("Timing adv",lambda a,b:a/2-64),0x0F:("Intake C",lambda a,b:a-40),0x10:("MAF g/s",lambda a,b:(a*256+b)/100),
0x11:("Throttle %",lambda a,b:a*100/255),0x1F:("Run time s",lambda a,b:a*256+b),
0x2F:("Fuel %",lambda a,b:a*100/255),0x33:("Baro kPa",lambda a,b:a),0x42:("Module V",lambda a,b:(a*256+b)/1000),
0x46:("Ambient C",lambda a,b:a-40),0x5C:("Oil temp C",lambda a,b:a-40),
0x0A:("Fuel press kPa",lambda a,b:a*3),0x14:("O2 B1S1 V",lambda a,b:a/200),
0x15:("O2 B1S2 V",lambda a,b:a/200),0x16:("O2 B2S1 V",lambda a,b:a/200),
0x17:("O2 B2S2 V",lambda a,b:a/200),0x18:("O2 B3S1 V",lambda a,b:a/200),
0x19:("O2 B3S2 V",lambda a,b:a/200),0x1A:("O2 B4S1 V",lambda a,b:a/200),
0x1B:("O2 B4S2 V",lambda a,b:a/200),0x21:("Dist with MIL km",lambda a,b:a*256+b),
0x22:("Fuel rail kPa",lambda a,b:((a*256)+b)*0.079),0x23:("Fuel rail direct kPa",lambda a,b:((a*256)+b)*10),
0x24:("O2 wide B1S1 lambda",lambda a,b:((a*256)+b)*2/65535),
0x2C:("EGR commanded %",lambda a,b:a*100/255),0x2D:("EGR error %",lambda a,b:(a-128)*100/128),
0x2E:("EVAP purge %",lambda a,b:a*100/255),0x30:("Warm-ups cleared",lambda a,b:a),
0x31:("Dist since clear km",lambda a,b:a*256+b),0x32:("EVAP press Pa",lambda a,b:((a*256)+b)/4),
0x3C:("Cat temp B1S1 C",lambda a,b:((a*256)+b)/10-40),0x3D:("Cat temp B2S1 C",lambda a,b:((a*256)+b)/10-40),
0x3E:("Cat temp B1S2 C",lambda a,b:((a*256)+b)/10-40),0x3F:("Cat temp B2S2 C",lambda a,b:((a*256)+b)/10-40),
0x44:("Commanded lambda",lambda a,b:((a*256)+b)*2/65535),0x45:("Relative throttle %",lambda a,b:a*100/255),
0x47:("Throttle B %",lambda a,b:a*100/255),0x48:("Throttle C %",lambda a,b:a*100/255),
0x49:("Accel pedal D %",lambda a,b:a*100/255),0x4A:("Accel pedal E %",lambda a,b:a*100/255),
0x4B:("Accel pedal F %",lambda a,b:a*100/255),0x4C:("Commanded throttle %",lambda a,b:a*100/255),
0x4D:("Time with MIL min",lambda a,b:a*256+b),0x4E:("Time since clear min",lambda a,b:a*256+b),
0x5A:("Relative accel %",lambda a,b:a*100/255),0x5E:("Fuel rate L/h",lambda a,b:((a*256)+b)/20)}
DTC={"P0100":"MAF circuit","P0101":"MAF range","P0113":"IAT high","P0118":"ECT high","P0128":"Thermostat",
"P0133":"O2 slow B1","P0171":"System lean B1","P0172":"System rich B1","P0300":"Random misfire",
"P0325":"Knock sensor","P0335":"Crank sensor","P0340":"Cam sensor","P0401":"EGR flow","P0420":"Catalyst eff B1",
"P0442":"EVAP small leak","P0455":"EVAP large leak","P0500":"Speed sensor","P0562":"System voltage low",
"P0700":"Trans control","U0100":"Lost comms ECM","U0101":"Lost comms TCM","U0121":"Lost comms ABS",
"C0035":"ABS wheel LF","B0028":"Airbag circuit"}
PROTOS=["0 Auto","1 J1850 PWM","2 J1850 VPW","3 ISO 9141-2","4 KWP 5-baud","5 KWP fast",
"6 CAN 11/500","7 CAN 29/500","8 CAN 11/250","9 CAN 29/250","A SAE J1939"]
BAUDS=[38400,9600,115200,57600,19200,230400]
WIFI=[("192.168.0.10",35000),("192.168.1.10",35000),("192.168.0.1",35000),
("10.0.0.10",35000),("192.168.1.1",35000),("192.168.4.1",35000)]

# ---------- advanced diagnostics: pure parsers (unit-tested) ----------
# ---------- ELM reply cleaning / validation (unit-tested) ----------
ANSI_RE=re.compile(r"\x1b\[[0-9;]*[A-Za-z]|\x1b\][^\x07]*\x07")
def strip_ansi(t):
    return ANSI_RE.sub("",t or "")
def elm_clean_lines(r,cmd=None):
    """Reply lines minus ANSI, prompt, command echo, ELM banner, SEARCHING."""
    out=[]
    for raw in strip_ansi(r).replace("\r","\n").splitlines():
        ln=raw.strip().lstrip(">").strip()
        if not ln: continue
        up=ln.upper()
        if cmd and up.replace(" ","")==cmd.upper().replace(" ",""): continue
        if "ELM327" in up or up.startswith("ELM"): continue
        if up.rstrip(".")=="SEARCHING": continue
        out.append(ln)
    return out
def elm_error(r):
    """Plain-English ELM/ECU error kind, or None."""
    up=strip_ansi(r).upper()
    for k,msg in (("UNABLE TO CONNECT","unable to connect to ECU"),
                  ("BUS INIT","bus init error - ECU did not wake"),
                  ("NO DATA","no data from ECU"),
                  ("CAN ERROR","CAN bus error"),
                  ("BUFFER FULL","ELM buffer full"),
                  ("STOPPED","ELM stopped the request"),
                  ("DATA ERROR","data error from ECU"),
                  ("ERROR","ELM reported an error")):
        if k in up: return msg
    if any(ln.strip()=="?" for ln in strip_ansi(r).splitlines()):
        return "ELM did not understand the command"
    return None
def hex_bytes(r):
    """Hex bytes from clean reply lines only (banner/echo never parsed)."""
    out=[]
    for ln in elm_clean_lines(r):
        ln=re.sub(r"^[0-9A-Fa-f]:\s*","",ln)  # ELM multi-frame line index
        if not re.fullmatch(r"[0-9A-Fa-f ]+",ln): continue
        for tok in ln.split():
            if len(tok)==2:
                out.append(int(tok,16))
            elif len(tok)>2 and len(tok)%2==0:
                out+=[int(tok[i:i+2],16) for i in range(0,len(tok),2)]
            # 3-char token = CAN header id (headers off, but be safe): skip
    return out
def parse_dtcs_mode(r,mode):
    """(codes, ecu_replied, error). 'none' is only honest when the ECU
    actually replied 43/47/4A with zero codes."""
    err=elm_error(r); hx=hex_bytes(r); marker=0x40+mode; codes=[]; replied=False
    i=0
    while i<len(hx):
        if hx[i]!=marker: i+=1; continue
        replied=True; rest=[]
        j=i+1
        while j<len(hx) and hx[j]!=marker:
            rest.append(hx[j]); j+=1
        # CAN form: 43 <count> <pairs...>; count only when it fits exactly
        if rest and rest[0]<=32 and len(rest)-1==rest[0]*2:
            rest=rest[1:]
        for k in range(0,len(rest)-1,2):
            a,b=rest[k],rest[k+1]
            if a==0 and b==0: continue
            code="%s%d%X%02X"%("PCBU"[(a>>6)&3],(a>>4)&3,a&0xF,b)
            if code not in codes: codes.append(code)
        i=j
    return codes,replied,err
def _mode09_bytes(r,pid):
    hx=hex_bytes(r); out=[]; i=0
    while i<len(hx)-1:
        if hx[i]==0x49 and hx[i+1]==pid:
            j=i+2
            if j<len(hx) and hx[j]<=0x20: j+=1  # count / sequence byte
            while j<len(hx) and not (hx[j]==0x49 and j+1<len(hx) and hx[j+1]==pid):
                out.append(hx[j]); j+=1
            i=j
        else:
            i+=1
    return out
def parse_vin(r):
    """17-char VIN from 0902, or None. Never the ELM banner."""
    raw=bytes(_mode09_bytes(r,0x02)).decode("ascii","ignore")
    m=re.search(r"[A-HJ-NPR-Z0-9]{17}",raw.upper())
    if m and "ELM" not in m.group(0): return m.group(0)
    return None
def parse_mode09_text(r,pid):
    raw=bytes(_mode09_bytes(r,pid)).decode("ascii","ignore")
    txt=" ".join("".join(ch if 32<=ord(ch)<127 else " " for ch in raw).split())
    if len(txt)<2 or "ELM327" in txt.upper(): return None
    return txt
def vehicle_label(v):
    if not v: return "vehicle not set"
    parts=[str(v.get(k)).strip() for k in ("year","make","model")
           if v.get(k) not in (None,"","None")]
    return " ".join(parts) if parts else "vehicle not set"
def pid_bytes(r,mode,pid):
    """Data bytes after <mode+0x40> <pid> in an ELM reply, or None."""
    hx=hex_bytes(r)
    for i in range(len(hx)-1):
        if hx[i]==mode+0x40 and hx[i+1]==pid:
            d=hx[i+2:]
            if mode==2 and d: d=d[1:]  # freeze frame number byte
            return d
    return None
def pid_value(r,pid,mode=1):
    d=pid_bytes(r,mode,pid)
    if not d or pid not in PIDS: return None
    a=d[0]; b=d[1] if len(d)>1 else 0
    try: return PIDS[pid][1](a,b)
    except Exception: return None
def supported_from(r,base):
    """0100/0120/... bitmask -> set of supported PIDs."""
    d=pid_bytes(r,1,base); out=set()
    if not d or len(d)<4: return out
    for i in range(32):
        if d[i//8]>>(7-(i%8))&1: out.add(base+i+1)
    return out
SPARK_MON=["Catalyst","Heated catalyst","EVAP system","Secondary air","A/C refrigerant","O2 sensor","O2 sensor heater","EGR system"]
COMP_MON=["NMHC catalyst","NOx/SCR monitor","Boost pressure","Reserved","Reserved","Exhaust gas sensor","PM filter","EGR/VVT system"]
def decode_readiness(r,pid=0x01):
    d=pid_bytes(r,1,pid)
    if not d or len(d)<4: return None
    a,b,c,dd=d[:4]; lines=[]
    if pid==0x01:
        lines.append("MIL (check engine light): %s   Stored DTC count: %d"%("ON" if a&0x80 else "OFF",a&0x7F))
    else:
        lines.append("Monitor status THIS drive cycle:")
    comp=bool(b&0x08)
    lines.append("Ignition type: %s"%("Compression (diesel)" if comp else "Spark (petrol)"))
    for i,name in enumerate(("Misfire","Fuel system","Components")):
        if b>>i&1:
            lines.append("  %-22s %s"%(name,"NOT COMPLETE" if b>>(i+4)&1 else "COMPLETE"))
    names=COMP_MON if comp else SPARK_MON
    for i,name in enumerate(names):
        if c>>i&1:
            lines.append("  %-22s %s"%(name,"NOT COMPLETE" if dd>>i&1 else "COMPLETE"))
    if len(lines)<=2: lines.append("  (no monitors reported supported)")
    return lines
MID_NAMES={0x01:"O2 B1S1",0x02:"O2 B1S2",0x03:"O2 B1S3",0x04:"O2 B1S4",0x05:"O2 B2S1",0x06:"O2 B2S2",
0x07:"O2 B2S3",0x08:"O2 B2S4",0x21:"Catalyst B1",0x22:"Catalyst B2",0x23:"Catalyst B3",0x24:"Catalyst B4",
0x31:"EGR B1",0x32:"EGR B2",0x35:"VVT B1",0x36:"VVT B2",0x39:"MDH B1",0x3A:"MDH B2",
0x3B:"MDH B3",0x3C:"MDH B4",0x41:"EVAP cap off",0x42:"EVAP leak 0.090in",0x43:"EVAP leak 0.040in",
0x44:"EVAP leak 0.020in",0x45:"EVAP purge flow",0x71:"Secondary air 1",0x72:"Secondary air 2",
0x81:"Fuel system B1",0x82:"Fuel system B2",0x83:"Fuel system B3",0x84:"Fuel system B4",
0xA1:"Misfire general",0xA2:"Misfire cyl1",0xA3:"Misfire cyl2",0xA4:"Misfire cyl3",0xA5:"Misfire cyl4",
0xA6:"Misfire cyl5",0xA7:"Misfire cyl6",0xA8:"Misfire cyl7",0xA9:"Misfire cyl8",0xAA:"Misfire cyl9",
0xAB:"Misfire cyl10",0xAC:"Misfire cyl11",0xAD:"Misfire cyl12"}
def parse_mode06(r):
    """Mode 06 records. CAN: 46 MID TID UASID val16 min16 max16.
    Pre-CAN: 46 MID TID val8 min8 max8. Returns list of dicts."""
    hx=hex_bytes(r); out=[]; i=0
    while i<len(hx):
        if hx[i]!=0x46: i+=1; continue
        rest=hx[i+1:]
        # CAN record needs 9 bytes after 46; prefer it when the following
        # bytes line up (next record/end) or plenty of data remains.
        if len(rest)>=9 and (len(rest)==9 or (len(rest)>9 and rest[9]==0x46) or len(rest)>=18):
            mid,tid,uas=rest[0],rest[1],rest[2]
            val=(rest[3]<<8)|rest[4]; mn=(rest[5]<<8)|rest[6]; mx=(rest[7]<<8)|rest[8]
            out.append({"mid":mid,"tid":tid,"uas":uas,"value":val,"min":mn,"max":mx,"can":True})
            i+=10
        elif len(rest)>=5:
            mid,tid=rest[0],rest[1]
            out.append({"mid":mid,"tid":tid,"uas":None,"value":rest[2],"min":rest[3],"max":rest[4],"can":False})
            i+=6
        else: break
    return out
def mode06_line(rec):
    name=MID_NAMES.get(rec["mid"],"Monitor %02X"%rec["mid"])
    ok=rec["min"]<=rec["value"]<=rec["max"]
    return "%s (MID %02X TID %02X): value %s, limits %s..%s  -> %s"%(
        name,rec["mid"],rec["tid"],rec["value"],rec["min"],rec["max"],"PASS" if ok else "FAIL / out of limits")
def freeze_dtc(r):
    d=pid_bytes(r,2,0x02)
    if not d or len(d)<2 or (d[0]==0 and d[1]==0): return None
    return "%s%d%X%02X"%("PCBU"[(d[0]>>6)&3],(d[0]>>4)&3,d[0]&0xF,d[1])
def stats(vals):
    if not vals: return (0,0,0)
    return (min(vals),max(vals),sum(vals)/len(vals))

# ---------- dyno run tools: pure maths (unit-tested) ----------
# Virtual dyno from road speed: wheel power = rate of change of kinetic
# energy + aero drag + rolling resistance. It is an ESTIMATE (mass, wind,
# slope, speed-PID rate and integer km/h all move it), not a certified
# chassis dyno. Engine figure assumes drivetrain loss. Diagnostics only.
DYNO_PRESETS=[("VY SS",1650),("TIIDA",1160),("CUSTOM",1400)]
def kmh_ms(v): return v/3.6
def wheel_power_kw(mass_kg,v1_kmh,v2_kmh,dt,cda=0.65,crr=0.012,rho=1.225):
    """Wheel power (kW) accelerating mass from v1 to v2 km/h over dt s."""
    if dt<=0 or mass_kg<=0: return 0.0
    v1,v2=kmh_ms(v1_kmh),kmh_ms(v2_kmh); vavg=(v1+v2)/2.0
    ke=0.5*mass_kg*(v2*v2-v1*v1)/dt
    aero=0.5*rho*cda*vavg**3
    roll=crr*mass_kg*9.81*vavg
    return (ke+aero+roll)/1000.0
def engine_power_kw(wheel_kw,loss=0.15):
    return wheel_kw/(1.0-loss) if wheel_kw>0 else 0.0
def torque_nm(power_kw,rpm):
    if not rpm or rpm<200 or power_kw<=0: return 0.0
    return power_kw*9549.3/rpm
def maf_power_kw(maf_g_s):
    """Rough petrol engine power from airflow: ~0.84 kW per g/s MAF."""
    if not maf_g_s or maf_g_s<=0: return 0.0
    return maf_g_s*0.84
def crossing_time(samples,target_kmh):
    """Interpolated time (s, relative to first sample) speed first reaches
    target. samples: list of dicts with t (s) and speed (km/h)."""
    if not samples: return None
    t0=samples[0]["t"]
    if samples[0]["speed"]>=target_kmh: return 0.0
    for a,b in zip(samples,samples[1:]):
        if a["speed"]<target_kmh<=b["speed"]:
            span=b["speed"]-a["speed"]
            frac=(target_kmh-a["speed"])/span if span else 0.0
            return (a["t"]+frac*(b["t"]-a["t"]))-t0
    return None
def split_time(samples,lo_kmh,hi_kmh):
    a=crossing_time(samples,lo_kmh); b=crossing_time(samples,hi_kmh)
    if a is None or b is None or b<a: return None
    return b-a
def launch_time(samples,target_kmh):
    """0-target time measured from when the car actually starts moving
    (speed first exceeds 3 km/h), so reaction/arm delay does not count."""
    if not samples: return None
    start=None
    for i,s in enumerate(samples):
        if s["speed"]>3:
            # interpolate back to 0 between previous sample and this one
            if i==0: start=s["t"]
            else:
                p=samples[i-1]; span=s["speed"]-p["speed"]
                frac=(0-p["speed"])/span if span else 0.0
                start=p["t"]+max(0.0,min(1.0,frac))*(s["t"]-p["t"])
            break
    if start is None: return None
    end=crossing_time(samples,target_kmh)
    if end is None: return None
    return (samples[0]["t"]+end)-start
def distance_m(samples):
    d=0.0
    for a,b in zip(samples,samples[1:]):
        d+=(kmh_ms(a["speed"])+kmh_ms(b["speed"]))/2.0*max(0.0,b["t"]-a["t"])
    return d
def time_to_distance(samples,target_m):
    """Seconds from first movement to cover target_m, plus trap speed."""
    if not samples: return (None,None)
    # find movement start like launch_time
    start=None; si=0
    for i,s in enumerate(samples):
        if s["speed"]>3: start=s["t"]; si=i; break
    if start is None: return (None,None)
    d=0.0
    for a,b in zip(samples[si:],samples[si+1:]):
        seg=(kmh_ms(a["speed"])+kmh_ms(b["speed"]))/2.0*max(0.0,b["t"]-a["t"])
        if d+seg>=target_m:
            frac=(target_m-d)/seg if seg else 0.0
            t=a["t"]+frac*(b["t"]-a["t"])
            trap=a["speed"]+frac*(b["speed"]-a["speed"])
            return (t-start,trap)
        d+=seg
    return (None,None)
def dyno_curve(samples,bin_rpm=250):
    """Max wheel kW / engine Nm per RPM bin (full-throttle samples only)
    -> sorted [(rpm,kw_wheel,nm_engine), ...] classic dyno curve."""
    bins={}
    for s in samples:
        rpm=s.get("rpm") or 0; kw=s.get("kw") or 0
        thr=s.get("throttle")
        if rpm<1000 or kw<=0: continue
        if thr is not None and thr<70: continue
        key=int(rpm//bin_rpm)*bin_rpm+bin_rpm//2
        nm=s.get("nm") or 0
        if key not in bins or kw>bins[key][0]: bins[key]=(kw,max(nm,bins.get(key,(0,0))[1]))
        elif nm>bins[key][1]: bins[key]=(bins[key][0],nm)
    return [(r,bins[r][0],bins[r][1]) for r in sorted(bins)]
def dyno_summary(samples,mass_kg):
    """Peak power/torque + timers from recorded samples."""
    out={"mass":mass_kg,"samples":len(samples),
         "t_0_60":launch_time(samples,60),"t_0_100":launch_time(samples,100),
         "t_80_120":split_time(samples,80,120),
         "distance":distance_m(samples),
         "peak_kw_wheel":0.0,"peak_kw_engine":0.0,"peak_rpm":0,
         "peak_nm":0.0,"peak_nm_rpm":0,"peak_maf_kw":0.0,"top_speed":0.0}
    q,trap=time_to_distance(samples,402.336)  # quarter mile
    out["t_quarter"]=q; out["trap_kmh"]=trap
    for s in samples:
        out["top_speed"]=max(out["top_speed"],s.get("speed") or 0)
        thr=s.get("throttle")
        if thr is not None and thr<70: continue
        kw=s.get("kw") or 0
        if kw>out["peak_kw_wheel"]:
            out["peak_kw_wheel"]=kw; out["peak_rpm"]=s.get("rpm") or 0
        nm=s.get("nm") or 0
        if nm>out["peak_nm"]:
            out["peak_nm"]=nm; out["peak_nm_rpm"]=s.get("rpm") or 0
        out["peak_maf_kw"]=max(out["peak_maf_kw"],maf_power_kw(s.get("maf")))
    out["peak_kw_engine"]=engine_power_kw(out["peak_kw_wheel"])
    return out
def fmt_t(v):
    return "%.2f s"%v if v is not None else "--"

class DynoWindow(Gtk.Window):
    """DYNO RUN + 0-100 / quarter-mile timer. Polls RPM/speed/throttle/MAF
    fast (live table paused), virtual-dyno power/torque from speed change.
    Passenger operates it - driver watches the road. Estimate only."""
    def __init__(s,app,mode="dyno"):
        super().__init__(title="ANONYMOUS OBD2 DYNO RUN")
        s.app=app;s.mode=mode;s.closed=False;s.recording=False
        s.samples=[];s.live_buf=[];s.preset_i=0;s.mass=DYNO_PRESETS[0][1]
        s.cur={"rpm":0,"speed":0,"throttle":None,"maf":None,"kw":0.0,"nm":0.0}
        s.load_cfg()
        s.set_decorated(False);s.fullscreen();s.set_keep_above(True)
        box=Gtk.Box(orientation=1,spacing=6);s.add(box)
        title=Gtk.Label()
        title.set_markup("<span size='26000' weight='bold' color='#ffd60a'>DYNO RUN  •  POWER / TORQUE  •  0-100  •  1/4 MILE</span>")
        box.pack_start(title,False,False,4)
        s.status=Gtk.Label(label="Passenger works the laptop, driver watches the road. Private road / track, obey the limit. Power is an estimate from speed + mass.")
        s.status.set_line_wrap(True);box.pack_start(s.status,False,False,2)
        grid=Gtk.Grid();grid.set_column_spacing(10);grid.set_row_spacing(4)
        grid.set_column_homogeneous(True);box.pack_start(grid,False,False,2)
        s.read={}
        for i,(key,label) in enumerate([("speed","SPEED km/h"),("rpm","RPM"),
                ("kw","POWER wheel"),("eng","ENGINE est"),("nm","TORQUE est"),("thr","THROTTLE")]):
            cell=Gtk.Box(orientation=1,spacing=0)
            cap=Gtk.Label();cap.set_markup("<span size='12000' color='#19c37d'>%s</span>"%label)
            val=Gtk.Label();val.set_markup("<span size='32000' weight='bold'>--</span>")
            cell.pack_start(cap,False,False,0);cell.pack_start(val,False,False,0)
            grid.attach(cell,i,0,1,1);s.read[key]=val
        s.timers=Gtk.Label(label="0-60 --   0-100 --   80-120 --   1/4 mile --   distance 0 m   peak --")
        s.timers.set_line_wrap(True);box.pack_start(s.timers,False,False,2)
        s.graph=Gtk.DrawingArea();s.graph.set_size_request(640,300)
        s.graph.connect("draw",s.draw_curve);box.pack_start(s.graph,True,True,0)
        s.nav=[]
        rows=[[("ARM RUN",s.toggle_arm),("RESET",s.reset),("SAVE RUN",s.save_run),("CLOSE",s.close_win)],
              [("PRESET",s.cycle_preset),("MASS -50",lambda *_:s.bump_mass(-50)),
               ("MASS +50",lambda *_:s.bump_mass(50))]]
        for ri,row in enumerate(rows):
            hb=Gtk.Box(spacing=6);box.pack_start(hb,False,False,2)
            for ci,(label,fn) in enumerate(row):
                b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
                if label=="ARM RUN": s.arm_btn=b
                if label=="PRESET": s.preset_btn=b
                s.nav.append((b,ri,ci));hb.pack_start(b,True,True,0)
        s.update_preset_label()
        s.connect("key-press-event",s.key)
        for i,(wd,r,c) in enumerate(s.nav):
            wd.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        s.show_all();s.fullscreen();s.present();s.idx=0;s.select(0)
        if mode=="timer":
            s.set_status("0-100 TIMER: stop, tap ARM RUN, then launch. Timer starts when the car moves. Passenger only.")
        else:
            s.set_status("DYNO: tap ARM RUN, then a full-throttle pull in one gear (or launch for 0-100). STOP at the end, SAVE RUN keeps it.")
        if not app.elm:
            s.set_status("Not connected - CLOSE, connect the dongle first (AUTO-DETECT), then DYNO RUN. Mass/preset can still be set here.")
        threading.Thread(target=s._poll,daemon=True).start()
    # --- config / mass ---
    def cfg_path(s):
        return os.path.expanduser("~/.config/anonymous-obd2/dyno.json")
    def load_cfg(s):
        try:
            d=json.load(open(s.cfg_path()))
            s.mass=int(d.get("mass",s.mass));s.preset_i=int(d.get("preset",0))%len(DYNO_PRESETS)
        except Exception: pass
    def save_cfg(s):
        try:
            os.makedirs(os.path.dirname(s.cfg_path()),exist_ok=True)
            json.dump({"mass":s.mass,"preset":s.preset_i},open(s.cfg_path(),"w"))
        except Exception: pass
    def update_preset_label(s):
        s.preset_btn.set_label("PRESET: %s %d kg"%(DYNO_PRESETS[s.preset_i][0],s.mass))
    def cycle_preset(s,*_):
        s.preset_i=(s.preset_i+1)%len(DYNO_PRESETS)
        s.mass=DYNO_PRESETS[s.preset_i][1];s.update_preset_label();s.save_cfg()
        s.set_status("Mass %d kg (%s, car + driver + fuel). Heavier mass = higher power estimate."%(s.mass,DYNO_PRESETS[s.preset_i][0]))
    def bump_mass(s,delta):
        s.mass=max(600,min(3500,s.mass+delta));s.preset_i=2
        s.update_preset_label();s.save_cfg()
        s.set_status("Mass %d kg (car + driver + fuel)." % s.mass)
    def set_status(s,m):
        GLib.idle_add(lambda:(s.status.set_text(str(m)),False)[1])
    # --- nav / keys ---
    def select(s,i,focus=True):
        s.idx=i%len(s.nav)
        for j,(wd,r,c) in enumerate(s.nav):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
        if focus: s.nav[s.idx][0].grab_focus()
    def key(s,w,e):
        if getattr(s,"dyno",None) is not None:
            return True  # dyno window owns keys while open
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        if k in (Gdk.KEY_BackSpace,Gdk.KEY_Escape): s.close_win();return True
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9): s.iconify();return True
        if k in (Gdk.KEY_a,Gdk.KEY_A): s.toggle_arm();return True
        if k in (Gdk.KEY_r,Gdk.KEY_R): s.reset();return True
        if k in (Gdk.KEY_s,Gdk.KEY_S): s.save_run();return True
        if k in (Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            foc=s.get_focus()
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc: s.idx=i;break
            rows={}
            for i,(wd,r,c) in enumerate(s.nav): rows.setdefault(r,[]).append(i)
            for r in rows: rows[r].sort(key=lambda i:s.nav[i][2])
            r,c=s.nav[s.idx][1],s.nav[s.idx][2];row=rows[r];pos=row.index(s.idx)
            if k in (Gdk.KEY_Right,Gdk.KEY_Tab): nxt=row[(pos+1)%len(row)]
            elif k in (Gdk.KEY_Left,Gdk.KEY_ISO_Left_Tab): nxt=row[(pos-1)%len(row)]
            else:
                other=rows[sorted(rows)[(sorted(rows).index(r)+(1 if k==Gdk.KEY_Down else -1))%len(rows)]]
                nxt=min(other,key=lambda i:abs(s.nav[i][2]-c))
            s.select(nxt);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            foc=s.get_focus()
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc: s.idx=i;break
            s.nav[s.idx][0].emit("clicked");return True
        return False
    # --- run control ---
    def toggle_arm(s,*_):
        if not s.recording and not s.app.elm:
            s.set_status("Connect the dongle first - CLOSE, AUTO-DETECT, Connect, then DYNO RUN.");return
        s.recording=not s.recording
        s.arm_btn.set_label("STOP RUN" if s.recording else "ARM RUN")
        if s.recording:
            s.samples=[];s.live_buf=[]
            s.set_status("ARMED / RECORDING - launch for 0-100, or full-throttle pull in one gear for power. Tap STOP RUN at the end.")
            s.app.log("Dyno run armed, mass %d kg."%s.mass)
        else:
            summ=dyno_summary(s.samples,s.mass)
            s.set_status("STOPPED. Peak %.0f kW wheel / %.0f kW engine est, %.0f Nm, 0-100 %s, 1/4 mile %s. SAVE RUN keeps it."%(
                summ["peak_kw_wheel"],summ["peak_kw_engine"],summ["peak_nm"],
                fmt_t(summ["t_0_100"]),fmt_t(summ["t_quarter"])))
            s.app.log("Dyno stopped: peak %.0f kW wheel (%.0f hp), %.0f Nm @ %.0f rpm, 0-100 %s, 80-120 %s, 1/4 mile %s @ %s km/h."%(
                summ["peak_kw_wheel"],summ["peak_kw_wheel"]*1.341,summ["peak_nm"],summ["peak_nm_rpm"],
                fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"]),fmt_t(summ["t_quarter"]),
                ("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--"))
            s.refresh()
    def reset(s,*_):
        s.samples=[];s.live_buf=[];s.refresh()
        s.set_status("Reset. ARM RUN when ready.")
    def save_run(s,*_):
        if not s.samples:
            s.set_status("Nothing recorded yet - ARM RUN and do a pull / launch first.");return
        d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
        stamp=time.strftime("%Y%m%d-%H%M%S")
        csv_fn=os.path.join(d,"dyno-%s.csv"%stamp)
        txt_fn=os.path.join(d,"dyno-%s.txt"%stamp)
        summ=dyno_summary(s.samples,s.mass)
        try:
            with open(csv_fn,"w",newline="") as f:
                wr=csv.writer(f)
                wr.writerow(["t_s","rpm","speed_kmh","throttle_pct","maf_g_s","kw_wheel","kw_engine_est","nm_engine_est"])
                t0=s.samples[0]["t"]
                for sm in s.samples:
                    wr.writerow(["%.2f"%(sm["t"]-t0),sm.get("rpm") or "",sm.get("speed") or "",
                                 sm.get("throttle") if sm.get("throttle") is not None else "",
                                 sm.get("maf") if sm.get("maf") is not None else "",
                                 "%.1f"%(sm.get("kw") or 0),"%.1f"%engine_power_kw(sm.get("kw") or 0),
                                 "%.0f"%(sm.get("nm") or 0)])
            v=s.app.vehicle or {}
            lines=["ANONYMOUS OBD2 DYNO RUN (virtual dyno estimate, not a certified dyno)",
                   "Vehicle: %s"%vehicle_label(v),
                   "Mass used: %d kg (car + driver + fuel)"%s.mass,
                   "Peak wheel power: %.0f kW (%.0f hp) @ %.0f rpm"%(summ["peak_kw_wheel"],summ["peak_kw_wheel"]*1.341,summ["peak_rpm"]),
                   "Peak engine power est (15%% drivetrain loss): %.0f kW (%.0f hp)"%(summ["peak_kw_engine"],summ["peak_kw_engine"]*1.341),
                   "Peak torque est: %.0f Nm @ %.0f rpm"%(summ["peak_nm"],summ["peak_nm_rpm"]),
                   "MAF airflow power cross-check: %.0f kW engine est"%summ["peak_maf_kw"],
                   "0-60 km/h: %s   0-100 km/h: %s   80-120 km/h: %s"%(fmt_t(summ["t_0_60"]),fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"])),
                   "1/4 mile: %s @ %s km/h   Top speed in run: %.0f km/h   Distance: %.0f m"%(
                       fmt_t(summ["t_quarter"]),("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--",
                       summ["top_speed"],summ["distance"]),
                   "Curve (rpm: wheel kW / Nm): "+(", ".join("%d: %.0f/%.0f"%(r,kw,nm) for r,kw,nm in dyno_curve(s.samples)) or "none"),
                   "CSV: "+csv_fn]
            open(txt_fn,"w").write("\n".join(lines)+"\n")
            s.app.advanced["dyno"]="\n".join(lines)
            s.set_status("Saved "+txt_fn+" and CSV. Peak %.0f kW wheel, 0-100 %s."%(summ["peak_kw_wheel"],fmt_t(summ["t_0_100"])))
            s.app.log("Dyno run saved: "+txt_fn)
        except Exception as e:
            s.set_status("Save failed: %s"%e)
    def close_win(s,*_):
        s.closed=True;s.recording=False
        try: s.destroy()
        except Exception: pass
        try:
            s.app.dyno=None;s.app.present();s.app.select(s.app.idx)
        except Exception: pass
    # --- polling ---
    def _poll(s):
        cycle=0
        while not s.closed:
            elm=s.app.elm
            if not elm:
                time.sleep(0.4);continue
            elm.verbose=False
            try:
                rpm=pid_value(elm.cmd("010C",0.9),0x0C)
                speed=pid_value(elm.cmd("010D",0.9),0x0D)
                thr=pid_value(elm.cmd("0111",0.9),0x11)
                maf=None
                if cycle%2==0: maf=pid_value(elm.cmd("0110",0.9),0x10)
                cycle+=1
                if speed is None and rpm is None:
                    time.sleep(0.2);continue
                now=time.time()
                speed=float(speed or 0);rpm=float(rpm or 0)
                s.live_buf.append((now,speed))
                s.live_buf=[x for x in s.live_buf if now-x[0]<=2.5]
                # power from speed change over ~1 s window (integer km/h
                # PID is too coarse sample-to-sample)
                kw=0.0
                old=None
                for t0,v0 in s.live_buf:
                    if now-t0>=0.8: old=(t0,v0)
                if old and now-old[0]>=0.5:
                    kw=wheel_power_kw(s.mass,old[1],speed,now-old[0])
                    kw=max(0.0,min(700.0,kw))
                nm=torque_nm(engine_power_kw(kw),rpm)
                s.cur={"rpm":rpm,"speed":speed,"throttle":thr,"maf":maf,"kw":kw,"nm":nm}
                if s.recording:
                    s.samples.append({"t":now,"rpm":rpm,"speed":speed,
                                      "throttle":thr,"maf":maf,"kw":kw,"nm":nm})
                GLib.idle_add(s.refresh)
            except Exception:
                time.sleep(0.3)
    def refresh(s):
        c=s.cur
        def big(key,text):
            s.read[key].set_markup("<span size='32000' weight='bold'>%s</span>"%text)
        big("speed","%.0f"%c["speed"]);big("rpm","%.0f"%c["rpm"])
        big("kw","%.0f kW"%c["kw"]);big("eng","%.0f kW"%engine_power_kw(c["kw"]))
        big("nm","%.0f Nm"%c["nm"])
        big("thr",("%.0f%%"%c["throttle"]) if c["throttle"] is not None else "--")
        if s.samples:
            summ=dyno_summary(s.samples,s.mass)
            s.timers.set_text("0-60 %s   0-100 %s   80-120 %s   1/4 mile %s @ %s km/h   distance %.0f m   PEAK %.0f kW wheel / %.0f Nm"%(
                fmt_t(summ["t_0_60"]),fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"]),
                fmt_t(summ["t_quarter"]),("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--",
                summ["distance"],summ["peak_kw_wheel"],summ["peak_nm"]))
        s.graph.queue_draw()
        return False
    def draw_curve(s,widget,cr):
        w=widget.get_allocated_width();h=widget.get_allocated_height()
        cr.set_source_rgb(0.02,0.06,0.04);cr.paint()
        cr.set_source_rgb(0.1,0.76,0.49);cr.set_line_width(1)
        for i in range(1,4):
            cr.move_to(0,h*i/4);cr.line_to(w,h*i/4);cr.stroke()
            cr.move_to(w*i/4,0);cr.line_to(w*i/4,h);cr.stroke()
        cr.set_source_rgb(0.85,1,0.9);cr.select_font_face("Sans",0,1);cr.set_font_size(15)
        curve=dyno_curve(s.samples)
        if len(curve)<2:
            cr.move_to(12,24)
            cr.show_text("DYNO CURVE: power (yellow) + torque (green) vs RPM - ARM RUN, full-throttle pull")
            return False
        rmin=min(r for r,_,_ in curve);rmax=max(r for r,_,_ in curve)
        kmax=max(kw for _,kw,_ in curve)*1.15 or 1
        nmax=max(nm for _,_,nm in curve)*1.15 or 1
        def xy(rpm,val,vmax):
            x=50+(w-70)*(rpm-rmin)/max(1,(rmax-rmin))
            y=h-30-(h-60)*val/vmax
            return x,y
        for idx,vmax,rgb in ((1,kmax,(1,0.84,0.04)),(2,nmax,(0.1,0.9,0.5))):
            cr.set_source_rgb(*rgb);cr.set_line_width(3)
            for i,pt in enumerate(curve):
                x,y=xy(pt[0],pt[idx],vmax)
                if i==0: cr.move_to(x,y)
                else: cr.line_to(x,y)
            cr.stroke()
            for pt in curve:
                x,y=xy(pt[0],pt[idx],vmax)
                cr.arc(x,y,4,0,6.283);cr.fill()
        cr.set_source_rgb(0.85,1,0.9);cr.set_font_size(14)
        cr.move_to(10,18)
        cr.show_text("POWER kW wheel (yellow, max %.0f)   TORQUE Nm est (green, max %.0f)   RPM %d-%d"%(
            kmax/1.15,nmax/1.15,rmin,rmax))
        cr.move_to(50,h-8);cr.show_text("%d rpm"%rmin)
        cr.move_to(max(50,w-110),h-8);cr.show_text("%d rpm"%rmax)
        return False


def baud_const(b):
    return getattr(termios,"B%d"%b,termios.B38400) if termios else 0

class SerialT:
    def __init__(s,port,baud=38400):
        s.port=port;s.baud=baud
        s.fd=os.open(port,os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
        if termios:
            a=termios.tcgetattr(s.fd); tty.setraw(s.fd)
            sp=baud_const(baud); a[4]=sp;a[5]=sp
            a[2]=a[2]|termios.CLOCAL|termios.CREAD
            a[2]=a[2]&~termios.PARENB&~termios.CSTOPB&~termios.CSIZE|termios.CS8
            termios.tcsetattr(s.fd,termios.TCSANOW,a); termios.tcflush(s.fd,termios.TCIOFLUSH)
    def write(s,d): os.write(s.fd,d)
    def flush(s):
        try:
            if termios: termios.tcflush(s.fd,termios.TCIOFLUSH)
        except Exception: pass
    def read(s,t=2.0):
        end=time.time()+t;out=b""
        while time.time()<end:
            try:
                c=os.read(s.fd,4096)
                if c:
                    out+=c
                    if b">" in out: break
            except BlockingIOError: time.sleep(0.03)
            except OSError: break
        return out.decode(errors="ignore")
    def close(s):
        try: os.close(s.fd)
        except Exception: pass

class TcpT:
    def __init__(s,host,port):
        s.sock=socket.create_connection((host,port),timeout=3);s.sock.settimeout(0.2)
    def write(s,d): s.sock.sendall(d)
    def flush(s):
        try:
            s.sock.settimeout(0.05)
            while s.sock.recv(4096): pass
        except Exception: pass
        try: s.sock.settimeout(0.2)
        except Exception: pass
    def read(s,t=2.0):
        end=time.time()+t;out=b""
        while time.time()<end:
            try:
                c=s.sock.recv(4096)
                if c:
                    out+=c
                    if b">" in out: break
            except socket.timeout: pass
            except OSError: break
        return out.decode(errors="ignore")
    def close(s):
        try: s.sock.close()
        except Exception: pass

class BleT:
    """BLE ELM (FFF0/FFE0 style) via bleak when installed."""
    def __init__(s,addr):
        import asyncio
        from bleak import BleakClient
        s.asyncio=asyncio;s.loop=asyncio.new_event_loop();s.buf=b"";s.addr=addr
        async def setup():
            s.client=BleakClient(addr); await s.client.connect()
            s.wchar=None;s.rchar=None
            for svc in s.client.services:
                for ch in svc.characteristics:
                    u=ch.uuid.lower()
                    if "write" in ch.properties and s.wchar is None: s.wchar=ch.uuid
                    if ("notify" in ch.properties or "read" in ch.properties) and s.rchar is None: s.rchar=ch.uuid
                    if u.endswith("fff2") or u.endswith("ffe1"): s.wchar=ch.uuid
                    if u.endswith("fff1") or u.endswith("ffe1"): s.rchar=ch.uuid
            if s.rchar:
                try: await s.client.start_notify(s.rchar,lambda h,d: setattr(s,"buf",s.buf+bytes(d)))
                except Exception: pass
        s.loop.run_until_complete(setup())
        if not s.wchar: raise RuntimeError("BLE dongle found but no writable characteristic")
    def flush(s): s.buf=b""
    def write(s,d):
        s.loop.run_until_complete(s.client.write_gatt_char(s.wchar,d,response=False))
    def read(s,t=2.0):
        end=time.time()+t
        while time.time()<end and b">" not in s.buf:
            s.loop.run_until_complete(s.asyncio.sleep(0.05))
        out=s.buf.decode(errors="ignore");s.buf=b"";return out
    def close(s):
        try: s.loop.run_until_complete(s.client.disconnect())
        except Exception: pass

class Elm:
    """One ELM session: prompt-wait commands, TX/RX raw log, ECU probe."""
    def __init__(s,t,log=None):
        s.t=t;s.lock=threading.Lock();s.log=log;s.verbose=True
        s.banner="";s.proto=None;s.protocol_desc="";s.ecu_ok=False;s.last_error=None
    def _log(s,m):
        if s.log and s.verbose:
            try: s.log(m)
            except Exception: pass
    def flush(s):
        try: s.t.flush()
        except Exception:
            try: s.t.read(0.3)
            except Exception: pass
    def cmd(s,c,wait=2.0):
        with s.lock:
            start=time.time()
            s.t.write((c+"\r").encode()); r=s.t.read(wait)
            while ">" not in r and "SEARCHING" in strip_ansi(r).upper() \
                    and time.time()-start<max(wait,10.0):
                more=s.t.read(2.0)
                if not more: break
                r+=more
            raw=" ".join(strip_ansi(r).replace("\r"," ").split())
            s._log("TX %s  RX %s"%(c,raw[:220] if raw else "(no reply / timeout)"))
            s.last_error=elm_error(r)
            return r
    def probe_ecu(s,wait=10.0):
        r=s.cmd("0100",wait)
        s.ecu_ok=pid_bytes(r,1,0x00) is not None
        return s.ecu_ok,r
    def init(s,proto,fallback=True):
        s.flush(); time.sleep(0.2); s.flush()
        r=s.cmd("ATZ",4)
        for ln in strip_ansi(r).replace("\r","\n").splitlines():
            if "ELM" in ln.upper(): s.banner=ln.strip().lstrip(">").strip()
        for c in ("ATE0","ATL0","ATS1","ATH0","ATAT1","ATST96"):
            s.cmd(c,2)
        s.cmd("ATSP"+proto,3); s.proto=proto
        ok,resp=s.probe_ecu(10.0)
        if not ok and fallback and proto!="0":
            s._log("No ECU reply on protocol %s (%s) - retrying ATSP0 auto search..."
                   %(proto,elm_error(resp) or "timeout"))
            s.cmd("ATSP0",3); s.proto="0"
            ok,resp=s.probe_ecu(10.0)
        dp=elm_clean_lines(s.cmd("ATDP",2),"ATDP")
        s.protocol_desc=dp[0] if dp else ""
        dpn=elm_clean_lines(s.cmd("ATDPN",2),"ATDPN")
        if ok and dpn and dpn[0].strip()[:1].isdigit():
            s.proto=dpn[0].strip()[0]
        s._log("Protocol: %s (%s)  ECU 0100: %s"
               %(s.proto,s.protocol_desc or "?", "answered" if ok else "NO REPLY"))
        return {"banner":s.banner,"ecu_ok":ok,"proto":s.proto,
                "desc":s.protocol_desc,"error":elm_error(resp)}
    def close(s):
        try: s.t.close()
        except Exception: pass

def probe_serial(port):
    for b in BAUDS:
        try:
            t=SerialT(port,b); t.write(b"ATZ\r"); r=t.read(1.6)
            if any(k in r.upper() for k in ("ELM","OBD","V1.","V2.")):
                banner=[ln.strip() for ln in strip_ansi(r).replace("\r","\n").splitlines()
                        if "ELM" in ln.upper()]
                return (port,b,banner[0].lstrip(">").strip() if banner else "ELM")
            t.close()
        except Exception: continue
    return None

def usb_ports():
    ports=[]
    for pat in ("/dev/serial/by-id/*","/dev/ttyUSB*","/dev/ttyACM*","/dev/rfcomm*","/dev/ttyAMA*"):
        for p in sorted(glob.glob(pat)):
            rp=os.path.realpath(p)
            if rp not in ports and os.access(rp,os.R_OK|os.W_OK): ports.append(rp)
            elif rp not in ports: ports.append(rp)  # still list; connect error will explain perms
    return ports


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

BT_MAC_FILE=os.path.expanduser("~/.config/anonymous-obd2/bluetooth-dongle.txt")
def remembered_mac():
    try:
        m=open(BT_MAC_FILE).read().splitlines()[0].strip().upper()
        return m if re.fullmatch(r"[0-9A-F:]{17}",m) else None
    except Exception:
        return None
def remembered_proto():
    try:
        lines=open(BT_MAC_FILE).read().splitlines()
        if len(lines)>1 and lines[1].strip()[:1] in "0123456789A":
            return lines[1].strip()[0]
    except Exception:
        pass
    return None
def remember_mac(mac,proto=None):
    try:
        if proto is None: proto=remembered_proto()
        os.makedirs(os.path.dirname(BT_MAC_FILE),exist_ok=True)
        open(BT_MAC_FILE,"w").write(mac.upper()+"\n"+((proto+"\n") if proto else ""))
    except Exception:
        pass
def clean_bt_name(mac,name):
    name=(name or "").strip()
    if not name or name.upper()==mac.upper() or name.upper()==mac.upper().replace(":","-"):
        return "unnamed"
    return name
def parse_bt_lines(out,devs):
    for line in (out or "").splitlines():
        line=re.sub(r"\x1b\[[0-9;]*m","",line)
        m=re.search(r"Device\s+([0-9A-F:]{17})\s+(.*)",line.strip(),re.I) or \
          re.match(r"\s*([0-9A-F:]{17})\s+(.*)",line,re.I)
        if m:
            mac=m.group(1).upper(); name=clean_bt_name(mac,m.group(2))
            if mac not in devs or (devs[mac]=="unnamed" and name!="unnamed"):
                devs[mac]=name
    return devs
def bt_devices(scan=True, log=None, rounds=2, seconds=12):
    devs={}
    bt_wake()
    have, powered, info = bt_adapter_ok()
    if log:
        log("Bluetooth adapter: %s powered: %s" % ("found" if have else "NOT FOUND", "yes" if powered else "no"))
    if scan and have:
        for rnd in range(1,rounds+1):
            if log: log("Scanning classic Bluetooth (BR/EDR) round %d/%d, %ds - dongle light flashing, ignition ON, phone Bluetooth OFF..."%(rnd,rounds,seconds))
            # bredr transport first (classic ELM327); plain scan fallback.
            for args in (["bluetoothctl","--timeout",str(seconds),"scan","bredr"],
                         ["bluetoothctl","--timeout",str(seconds),"scan","on"]):
                try:
                    o=subprocess.run(args,timeout=seconds+8,capture_output=True,text=True)
                    parse_bt_lines(o.stdout+o.stderr,devs)
                    if "Invalid" not in (o.stdout+o.stderr) and "unknown" not in (o.stdout+o.stderr).lower():
                        break
                except Exception as e:
                    if log: log("scan error: %s"%e)
            try:
                o=subprocess.run(["bluetoothctl","devices"],timeout=5,capture_output=True,text=True)
                parse_bt_lines(o.stdout,devs)
            except Exception:
                pass
            if log: log("Round %d seen so far: %d device(s)"%(rnd,len(devs)))
            if any(looks_obd(n) for n in devs.values()):
                break
        try:
            o=subprocess.run(["hcitool","scan","--length","8"],timeout=20,capture_output=True,text=True)
            parse_bt_lines(o.stdout,devs)
        except Exception:
            pass
    else:
        try:
            o=subprocess.run(["bluetoothctl","devices"],timeout=5,capture_output=True,text=True)
            parse_bt_lines(o.stdout,devs)
        except Exception:
            pass
    out=sorted(devs.items())
    if log:
        if out:
            for mac,name in out: log("Seen: %s  %s"%(name,mac))
        else:
            log("Bluetooth devices seen: none")
    return out

def looks_obd(name):
    return any(k in (name or "").upper() for k in ("OBD","ELM","HH","V-LINK","VLINK","VGATE","ICAR","OBDLINK",
        "KONNWEI","SCAN","DIAG","CARISTA","FIXD","LELINK","VEEPEAK","BAFX","PANLONG","ANCEL","XTOOL","VIDENT","OBDII"))
def rank_candidates(devs,remembered=None):
    def score(d):
        mac,name=d
        if remembered and mac.upper()==remembered.upper(): return 0
        if looks_obd(name): return 1
        if name=="unnamed": return 2
        return 3
    return sorted(devs,key=lambda d:(score(d),d[1].upper(),d[0]))

# ---------- vehicle catalogue (legal generic, no proprietary maker data) ----------
def load_vehicles():
    paths=[os.path.expanduser("~/.local/share/anonymous-obd2/vehicles.json"),
           "/usr/share/anonymous-obd2/vehicles.json",
           os.path.join(os.path.dirname(os.path.abspath(__file__)),"vehicles-1.1.8.json")]
    for fp in paths:
        try:
            d=json.load(open(fp))
            if d.get("makes"): return d
        except Exception: pass
    return {"makes":{"Holden":{"protocol_hint":"Auto first.","models":[{"model":"Commodore","from":1978,"to":2020}]},
                     "Toyota":{"protocol_hint":"Auto first.","models":[{"model":"Corolla","from":1966,"to":2027}]}}}
VEHICLES=load_vehicles()
def proto_for(make,year):
    """Return (index into PROTOS, note). Auto is always safe; this is only a hint."""
    m=(make or "").lower()
    try: y=int(year)
    except Exception: y=0
    if y and y<1996: return 0,"Pre-1996: may not be OBD2 at all - maker connector/tool may be needed. Trying Auto."
    if any(x in m for x in ("hino","fuso","scania","volvo trucks","man","daf","iveco","kenworth","freightliner","peterbilt","mack","international","ud trucks")):
        return 10,"Heavy truck hint: SAE J1939. If no reply, switch protocol to 0 Auto and retry."
    if y and y<2004:
        if any(x in m for x in ("holden","chevrolet","gmc","cadillac","dodge","jeep","chrysler")):
            return 2,"Hint J1850 VPW (GM/Mopar era). Clone dongles often lack VPW - hardware limit. Auto also worth a try."
        if "ford" in m: return 1,"Hint J1850 PWM (Ford era). Auto also worth a try."
        if any(x in m for x in ("volkswagen","audi","skoda","seat","porsche","bmw","mercedes","peugeot","citroen","renault","fiat","alfa","volvo","opel","vauxhall")):
            return 5,"Hint KWP fast (Euro era). Auto also worth a try."
        return 3,"Hint ISO 9141-2 (Jap/Korean era). Auto also worth a try."
    if y and y<2008: return 0,"2004-2007 changeover years: Auto (CAN/KWP both possible)."
    return 6,"Hint CAN 11/500 (2008+ standard). Auto also works."

def apply_typing(text,pos,ch):
    pos=max(0,min(pos,len(text))); return text[:pos]+ch+text[pos:],pos+len(ch)
def apply_backspace(text,pos):
    pos=max(0,min(pos,len(text)))
    if pos==0: return text,0
    return text[:pos-1]+text[pos:],pos-1

class VehiclePicker(Gtk.Window):
    """Type make/model, pick year, system lists models for that make+year. Fullscreen, keys work."""
    def __init__(s,app):
        super().__init__(title="ANONYMOUS OBD2 - Pick Vehicle")
        s.app=app;app.picker=s;s.typing=0;s._setting=False;s.set_decorated(False);s.fullscreen();s.set_transient_for(app);s.set_modal(True);s.set_keep_above(True)
        box=Gtk.Box(orientation=1,spacing=8);box.set_border_width(16);s.add(box)
        total=sum(len(v.get("models",[])) for v in VEHICLES["makes"].values())
        box.pack_start(Gtk.Label(label="SCAN BY VEHICLE  -  type make / model, pick year  (%d makes, %d models in catalogue)"%(len(VEHICLES["makes"]),total)),False,False,2)
        row=Gtk.Box(spacing=8);box.pack_start(row,False,False,2)
        row.pack_start(Gtk.Label(label="MAKE:"),False,False,0)
        s.make_e=Gtk.Entry();s.make_e.set_placeholder_text("type make e.g. Holden / Toyota / Ford")
        s.make_e.connect("changed",lambda *_:None if s._setting else s.refresh());row.pack_start(s.make_e,True,True,0)
        row.pack_start(Gtk.Label(label="YEAR:"),False,False,0)
        s.year_c=Gtk.ComboBoxText();s.year_c.append_text("Any year")
        for y in range(2027,1979,-1): s.year_c.append_text(str(y))
        s.year_c.set_active(0);s.year_c.connect("changed",lambda *_:s.refresh());row.pack_start(s.year_c,False,False,0)
        row.pack_start(Gtk.Label(label="MODEL:"),False,False,0)
        s.model_e=Gtk.Entry();s.model_e.set_placeholder_text("type model e.g. Commodore / Tiida / Hilux")
        s.model_e.connect("changed",lambda *_:None if s._setting else s.refresh_models());row.pack_start(s.model_e,True,True,0)
        panes=Gtk.Box(spacing=8);box.pack_start(panes,True,True,0)
        s.make_store=Gtk.ListStore(str);s.make_tv=Gtk.TreeView(model=s.make_store)
        s.make_tv.append_column(Gtk.TreeViewColumn("Make",Gtk.CellRendererText(),text=0))
        s.make_tv.get_selection().connect("changed",s.on_make)
        sw=Gtk.ScrolledWindow();sw.add(s.make_tv);panes.pack_start(sw,True,True,0)
        s.model_store=Gtk.ListStore(str,str);s.model_tv=Gtk.TreeView(model=s.model_store)
        s.model_tv.append_column(Gtk.TreeViewColumn("Model",Gtk.CellRendererText(),text=0))
        s.model_tv.append_column(Gtk.TreeViewColumn("Years",Gtk.CellRendererText(),text=1))
        s.model_tv.get_selection().connect("changed",s.on_model)
        s.model_tv.connect("row-activated",lambda *_:s.scan())
        sw2=Gtk.ScrolledWindow();sw2.add(s.model_tv);panes.pack_start(sw2,True,True,0)
        s.detail=Gtk.Label(label="Pick a make, then a model. Not listed? Type it in and tap SCAN TYPED VEHICLE - it gets saved.")
        s.detail.set_line_wrap(True);box.pack_start(s.detail,False,False,2)
        brow=Gtk.Box(spacing=8);box.pack_start(brow,False,False,2)
        s.buttons=[]
        for label,fn in [("SCAN THIS VEHICLE",lambda *_:s.scan()),("SCAN TYPED VEHICLE",lambda *_:s.scan(typed=True)),
                         ("PREVIOUS VEHICLE",lambda *_:s.previous()),("BACK",lambda *_:s.close())]:
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.buttons.append(b);brow.pack_start(b,True,True,0)
        s.typeline=Gtk.Label(label="Typing in: MAKE");box.pack_start(s.typeline,False,False,0)
        box.pack_start(Gtk.Label(label="Type make/model  -  Arrows move  -  Enter select/scan  -  Backspace back (empty box)  -  Esc back  -  Super desktop"),False,False,0)
        s.focusables=[s.make_e,s.year_c,s.model_e,s.make_tv,s.model_tv]+s.buttons
        for i,wd in enumerate(s.focusables):
            wd.set_can_focus(True)
            for sub in [wd]+(wd.get_children() if isinstance(wd,Gtk.Container) else []):
                sub.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            if isinstance(wd,Gtk.Button):
                wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        for i,ent in ((0,s.make_e),(2,s.model_e)):
            ent.connect("button-press-event",lambda w,e,i=i:(s.select(i),False)[1])
        s.connect("key-press-event",s.key);s.refresh();s.show_all();s.fullscreen();s.present();s.idx=0;s.select(0)
        for ms in (300,900,1800):
            GLib.timeout_add(ms,lambda:(s.present(),s.select(s.idx),False)[2])
    def year(s):
        t=s.year_c.get_active_text() or "Any year"
        return None if t=="Any year" else int(t)
    def refresh(s):
        q=s.make_e.get_text().strip().lower();y=s.year()
        s.make_store.clear()
        for make in sorted(VEHICLES["makes"]):
            if q and q not in make.lower():
                # also keep makes that have a matching model typed in model box
                mq=s.model_e.get_text().strip().lower()
                if not mq or not any(mq in m["model"].lower() for m in VEHICLES["makes"][make]["models"]): continue
            s.make_store.append([make])
        s.refresh_models()
    def selected_make(s):
        model,it=s.make_tv.get_selection().get_selected()
        if it: return model[it][0]
        q=s.make_e.get_text().strip()
        for make in VEHICLES["makes"]:
            if make.lower()==q.lower(): return make
        return q or None
    def on_make(s,*_):
        make=s.selected_make()
        if make and s.make_e.get_text()!=make:
            s._setting=True;s.make_e.set_text(make);s.make_e.set_position(-1);s._setting=False
        s.refresh_models()
    def refresh_models(s):
        make=s.selected_make();y=s.year();mq=s.model_e.get_text().strip().lower()
        s.model_store.clear()
        if not make or make not in VEHICLES["makes"]:
            # search models across all makes when typing a model first
            if mq:
                for mk in sorted(VEHICLES["makes"]):
                    for m in VEHICLES["makes"][mk]["models"]:
                        if mq in m["model"].lower() and (not y or m["from"]<=y<=m["to"]):
                            s.model_store.append(["%s %s"%(mk,m["model"]),"%d-%d"%(m["from"],m["to"])])
            return
        for m in VEHICLES["makes"][make]["models"]:
            if y and not (m["from"]<=y<=m["to"]): continue
            if mq and mq not in m["model"].lower(): continue
            s.model_store.append([m["model"],"%d-%d"%(m["from"],m["to"])])
    def on_model(s,*_):
        model,it=s.model_tv.get_selection().get_selected()
        if not it: return
        make=s.selected_make();name=model[it][0];y=s.year() or ""
        hint=VEHICLES["makes"].get(make,{}).get("protocol_hint","Auto first.") if make in VEHICLES["makes"] else ""
        idx,note=proto_for(make,y or 0)
        s.detail.set_text("%s %s %s  -  %s  %s"%(y,make or "",name,hint,note))
    def chosen(s,typed=False):
        y=s.year()
        if typed:
            make=s.make_e.get_text().strip() or "Custom"
            model=s.model_e.get_text().strip() or "Vehicle"
            return make,model,y
        model,it=s.model_tv.get_selection().get_selected()
        if it:
            name=model[it][0];make=s.selected_make()
            if make not in VEHICLES["makes"] and " " in name:
                # cross-make search row "Make Model"
                for mk in VEHICLES["makes"]:
                    if name.startswith(mk+" "): return mk,name[len(mk)+1:],y
            return make,name,y
        return s.chosen(typed=True)
    def previous(s):
        try:
            prev=json.load(open(os.path.expanduser("~/.config/anonymous-obd2/previous-vehicles.json")))
            if prev:
                v=prev[-1];s.make_e.set_text(v.get("make",""));s.model_e.set_text(v.get("model",""))
                if v.get("year"):
                    vals=[r[0] for r in s.year_c.get_model()]
                    if str(v["year"]) in vals: s.year_c.set_active(vals.index(str(v["year"])))
                s.detail.set_text("Previous: %s %s %s - tap SCAN THIS VEHICLE"%(v.get("year",""),v.get("make",""),v.get("model","")))
                s.refresh();return
        except Exception: pass
        s.detail.set_text("No previous vehicle saved yet.")
    def scan(s,typed=False):
        make,model,y=s.chosen(typed)
        if not make or not model:
            s.detail.set_text("Type or pick a make and model first.");return
        s.app.set_vehicle(make,model,y);s.close();s.app.scan_vehicle()
    def select(s,i,focus=True):
        s.idx=i%len(s.focusables)
        if s.idx in (0,2): s.typing=s.idx
        s.show_typing()
        for j,wd in enumerate(s.focusables):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
            if isinstance(wd,Gtk.ComboBox):
                ch=wd.get_child()
                if ch:
                    cctx=ch.get_style_context()
                    if j==s.idx: cctx.add_class("sel")
                    else: cctx.remove_class("sel")
        if focus: s.focusables[s.idx].grab_focus()
    def entry(s): return s.make_e if s.typing==0 else s.model_e
    def show_typing(s):
        try:
            ent=s.entry();name="MAKE" if s.typing==0 else "MODEL"
            s.typeline.set_text("Typing in: %s   '%s'   (click a box or arrow to it, then type)"%(name,ent.get_text()))
        except Exception: pass
    def type_char(s,ch):
        ent=s.entry();text,pos=apply_typing(ent.get_text(),ent.get_position(),ch)
        s._setting=True;ent.set_text(text);ent.set_position(pos);s._setting=False
        if s.typing==0: s.refresh()
        else: s.refresh_models()
        s.show_typing()
    def back_char(s):
        ent=s.entry()
        if not ent.get_text(): return False
        text,pos=apply_backspace(ent.get_text(),ent.get_position())
        s._setting=True;ent.set_text(text);ent.set_position(pos);s._setting=False
        if s.typing==0: s.refresh()
        else: s.refresh_models()
        s.show_typing();return True
    def close(s):
        s.app.picker=None;s.destroy();s.app.present();s.app.fullscreen()
        GLib.timeout_add(150,lambda:(s.app.select(s.app.idx),False)[1])
    def key(s,w,e):
        # Vehicle picker open but this window got the key (focus race):
        # forward it so typing/arrows still land in the picker.
        if getattr(s,"picker",None) is not None:
            try: return s.picker.key(w,e)
            except Exception: s.picker=None
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        foc=s.get_focus()
        # sync with real focus, incl. combo child widgets
        for i,wd in enumerate(s.focusables):
            if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                s.idx=i;break
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9): s.iconify();return True
        if k==Gdk.KEY_Escape: s.close();return True
        if k==Gdk.KEY_BackSpace:
            if s.back_char(): return True  # delete a letter from make/model
            s.close();return True
        if k in (Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            cur_wd=s.focusables[s.idx]
            if isinstance(cur_wd,Gtk.TreeView) and k in (Gdk.KEY_Up,Gdk.KEY_Down):
                return False  # move in the list, highlight stays on the list
            if isinstance(foc,Gtk.Entry) and k in (Gdk.KEY_Left,Gdk.KEY_Right) and foc.get_text():
                pos=foc.get_position()
                if (k==Gdk.KEY_Left and pos>0) or (k==Gdk.KEY_Right and pos<len(foc.get_text())):
                    return False  # move cursor in typed text; at the edge, arrows move on
            step=1 if k in (Gdk.KEY_Down,Gdk.KEY_Right,Gdk.KEY_Tab) else -1
            s.select(s.idx+step);return True
        # TYPING: printable keys go into MAKE/MODEL even if Gtk focus is
        # lost (button/list/behind-window had it) - this was the bug.
        ch=getattr(e,"string","") or ""
        if len(ch)==1 and ord(ch)>=32 and not (e.state&(Gdk.ModifierType.CONTROL_MASK|Gdk.ModifierType.MOD1_MASK)):
            if ch==" " and s.idx not in (0,2):
                pass  # space activates a selected button below
            else:
                if s.idx not in (0,2): s.select(s.typing)
                s.type_char(ch);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            wd=s.focusables[s.idx]
            if isinstance(wd,Gtk.Button): wd.emit("clicked");return True
            if isinstance(wd,Gtk.ComboBox): wd.popup();return True
            if k!=Gdk.KEY_space: s.scan();return True
        return False

class App(Gtk.Window):
    def __init__(s):
        super().__init__(title="ANONYMOUS OBD2 POWERHOUSE 1.4.8")
        s.elm=None;s.elm_port=None;s.found=[];s.live=False;s.vehicle=None;s.pending_scan=False;s.picker=None
        s.history={};s.graph_pid='RPM';s.recording=False;s.record_file=None;s.supported=None;s.advanced={};s.dyno=None
        css=Gtk.CssProvider();css.load_from_data(b"""
        window{background:#050807} button{background:#102018;color:#eafff0;border:4px solid #19c37d;
        border-radius:14px;font-size:17px;padding:12px} button:hover{background:#17402a}
        entry,combobox{background:#0b1510;color:#eafff0;font-size:16px}
        label{color:#d8ffe6;font-size:16px} textview{background:#07100b;color:#b9ffd2;font-size:15px}
        treeview{background:#07100b;color:#eafff0;font-size:16px} button:focus,combobox:focus{background:#7a1010;border:4px solid #ffd60a}
        button.sel,combobox.sel,entry.sel{background:#7a1010;border:4px solid #ffd60a;color:#ffffff}
        button.sel label{color:#ffd60a} combobox.sel entry,combobox.sel button{background:#7a1010;color:#ffffff}
        treeview.sel{background:#7a1010;color:#ffffff}
        button.mainmenu{background:#8f1111;border:4px solid #ffd60a;color:#ffffff;font-size:20px;font-weight:bold}
        button.mainmenu label{color:#ffffff}
        button.mainmenu.sel{background:#c01616;border:4px solid #ffffff}""")
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(),css,600)
        s.set_decorated(False);s.fullscreen()
        box=Gtk.Box(orientation=1,spacing=6);s.add(box)
        title=Gtk.Label(label="ANONYMOUS OBD2 POWERHOUSE 1.4.8  —  MAIN MENU button / Esc / Backspace = back to main menu  •  Arrows move  •  Enter select  •  Super desktop")
        box.pack_start(title,False,False,4)
        s.nav=[]  # (widget,row,col)
        r1=Gtk.Box(spacing=6);box.pack_start(r1,False,False,2)
        mb=Gtk.Button(label="\u25c0 MAIN MENU");mb.connect("clicked",lambda *_:s.back_to_main())
        mb.set_can_focus(True);mb.get_style_context().add_class("mainmenu")
        mb.set_size_request(190,-1);s.nav.append((mb,0,0));r1.pack_start(mb,False,False,0)
        s.port=Gtk.ComboBoxText();s.port.set_entry_text_column(0)
        for p in usb_ports()+["tcp://192.168.0.10:35000"]: s.port.append_text(p)
        s.port.set_active(0);s.port.set_can_focus(True);s.nav.append((s.port,0,1));r1.pack_start(s.port,True,True,0)
        s.proto=Gtk.ComboBoxText()
        for p in PROTOS: s.proto.append_text(p)
        s.proto.set_active(0);s.proto.set_can_focus(True);s.nav.append((s.proto,0,2));r1.pack_start(s.proto,True,True,0)
        for ci,(label,fn) in enumerate([("AUTO-DETECT",s.autodetect),("Connect",s.connect_dongle),("Bluetooth Pair",s.bt_pair)]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,0,3+ci));r1.pack_start(b,True,True,0)
        r2=Gtk.Box(spacing=6);box.pack_start(r2,False,False,2)
        for ci,(label,fn) in enumerate([("MAIN MENU",lambda *_:s.back_to_main()),("VEHICLE",lambda *_:s.open_vehicle()),("Live Data",s.toggle_live),("Read Codes",lambda *_:s.codes()),
                         ("Freeze Frame",lambda *_:s.freeze()),("VIN / Info",lambda *_:s.vin()),
                         ("Clear Codes",s.clear),("Save Report",lambda *_:s.save())]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,1,ci));r2.pack_start(b,True,True,0)
        r3=Gtk.Box(spacing=6);box.pack_start(r3,False,False,2)
        s.graph_btn=None;s.record_btn=None
        for ci,(label,fn) in enumerate([("READINESS",lambda *_:s.advanced_run("readiness")),
                         ("MODE 06 TESTS",lambda *_:s.advanced_run("mode06")),
                         ("O2 TESTS",lambda *_:s.advanced_run("o2")),
                         ("GRAPH: RPM",s.cycle_graph),("RECORD CSV",s.toggle_record),
                         ("SUPPORTED PIDs",lambda *_:s.advanced_run("supported"))]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            if label.startswith("GRAPH"): s.graph_btn=b
            if label=="RECORD CSV": s.record_btn=b
            s.nav.append((b,2,ci));r3.pack_start(b,True,True,0)
        r4=Gtk.Box(spacing=6);box.pack_start(r4,False,False,2)
        for ci,(label,fn) in enumerate([("DYNO RUN",lambda *_:s.open_dyno("dyno")),
                         ("0-100 TIMER",lambda *_:s.open_dyno("timer")),
                         ("DYNO HELP",s.dyno_help)]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,3,ci));r4.pack_start(b,True,True,0)
        s.status=Gtk.Label(label="Plug USB cable in, or power Bluetooth/Wi-Fi dongle + ignition ON, then AUTO-DETECT.")
        s.status.set_line_wrap(True);box.pack_start(s.status,False,False,2)
        panes=Gtk.Box(spacing=6);box.pack_start(panes,True,True,0)
        s.store=Gtk.ListStore(str,str,str,str,str)
        tv=Gtk.TreeView(model=s.store);tv.set_can_focus(False)
        for i,t in enumerate(("Live PID","Value","Min","Max","Avg")):
            tv.append_column(Gtk.TreeViewColumn(t,Gtk.CellRendererText(),text=i))
        tv.get_selection().connect("changed",s.on_pid_row)
        sw=Gtk.ScrolledWindow();sw.add(tv);panes.pack_start(sw,True,True,0)
        gbox=Gtk.Box(orientation=1,spacing=2);panes.pack_start(gbox,True,True,0)
        s.graph_label=Gtk.Label(label="GRAPH: RPM  (tap a PID row, or GRAPH button to cycle)")
        s.graph_label.set_line_wrap(True);gbox.pack_start(s.graph_label,False,False,0)
        s.graph=Gtk.DrawingArea();s.graph.set_size_request(320,220)
        s.graph.connect("draw",s.draw_graph);gbox.pack_start(s.graph,True,True,0)
        s.logv=Gtk.TextView();s.logv.set_editable(False);s.logv.set_can_focus(False)
        sw2=Gtk.ScrolledWindow();sw2.set_size_request(-1,150);sw2.add(s.logv);box.pack_start(sw2,False,False,0)
        s.connect("key-press-event",s.key)
        for i,(wd,r,c) in enumerate(s.nav):
            # connect to the widget AND its children (combo entry/button) so
            # arrows are caught before GtkEntry/GtkButton defaults swallow them
            for sub in [wd]+(wd.get_children() if isinstance(wd,Gtk.Container) else []):
                sub.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            if isinstance(wd,Gtk.Button):
                wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        s.show_all();s.fullscreen();s.present();s.idx=3;s.select(3)
        try: Gtk.key_snooper_install(s._snoop,None)
        except Exception: pass
        GLib.timeout_add(300,lambda:(s.present(),s.select(s.idx),False)[2])
        GLib.timeout_add(1500,lambda:(s.select(s.idx,False),False)[1])
        GLib.timeout_add(2000,s._refocus)
        s.log("POWERHOUSE 1.4.8 ready - Bluetooth Pair for the HH dongle, or AUTO-DETECT.")
        if "--vehicle" in sys.argv: GLib.timeout_add(900,lambda:(s.open_vehicle(),False)[1])
    def select(s,i,focus=True):
        # Manual highlight: arrows move THIS, visible even if Gtk focus is lost.
        s.idx=i%len(s.nav)
        for j,(wd,r,c) in enumerate(s.nav):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
            if isinstance(wd,Gtk.ComboBox):
                ch=wd.get_child()
                if ch:
                    cctx=ch.get_style_context()
                    if j==s.idx: cctx.add_class("sel")
                    else: cctx.remove_class("sel")
        if focus: s.nav[s.idx][0].grab_focus()
    def _refocus(s):
        try:
            s.select(s.idx,False)  # repaint highlight
            if s.picker is None and s.is_active() and s.get_focus() is None: s.nav[s.idx][0].grab_focus()
        except Exception: pass
        return True
    def _snoop(s,widget,event,data=None):
        # Escape hatch: caught before any widget (dropdown entry, popup,
        # treeview) can swallow it. Only while POWERHOUSE is the active
        # window and no vehicle picker / dyno screen is on top.
        try:
            if getattr(s,"_leaving",False) or s.picker is not None or s.dyno is not None: return False
            if not s.is_active(): return False
            k=event.keyval
            if k in (Gdk.KEY_Escape,Gdk.KEY_BackSpace) or \
               ((event.state&Gdk.ModifierType.CONTROL_MASK) and k in (Gdk.KEY_q,Gdk.KEY_Q)):
                s.back_to_main();return True
        except Exception: pass
        return False
    def back_to_main(s,*_):
        if getattr(s,"_leaving",False): return
        s._leaving=True;s.live=False;s.recording=False
        def _close():
            try:
                if s.elm: s.elm.close()
            except Exception: pass
        threading.Thread(target=_close,daemon=True).start()
        launched=False
        for sc in (os.path.expanduser("~/.local/bin/anonymous-obd2-scanner"),
                   os.path.expanduser("~/bin/anonymous-obd2-scanner"),
                   "/usr/local/bin/anonymous-obd2-scanner"):
            if os.path.exists(sc):
                try:
                    subprocess.Popen([sc],start_new_session=True);launched=True;break
                except Exception: pass
        if not launched:
            try: s.set_keep_above(False);s.iconify()
            except Exception: pass
        # Guarantee exit even if the main loop is wedged: scanner is
        # already launched/signalled above.
        GLib.timeout_add(900,lambda:(os._exit(0),False)[1])
        Gtk.main_quit()
    def key(s,w,e):
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        foc=s.get_focus()
        # NOTE: arrows ALWAYS move the highlight here, even from the port
        # dropdown's text entry - that entry was swallowing Left/Right.
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9) or \
           ((e.state&Gdk.ModifierType.CONTROL_MASK) and (e.state&Gdk.ModifierType.MOD1_MASK) and k in (Gdk.KEY_d,Gdk.KEY_D)):
            s.iconify();return True
        if k in (Gdk.KEY_BackSpace,Gdk.KEY_Escape) or \
           ((e.state&Gdk.ModifierType.CONTROL_MASK) and k in (Gdk.KEY_q,Gdk.KEY_Q)):
            s.back_to_main();return True
        if k in (Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            # sync idx with whatever actually has focus (mouse/touch/autodetect),
            # incl. the entry/button child inside a dropdown
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                    s.idx=i;break
            rows={}
            for i,(wd,r,c) in enumerate(s.nav): rows.setdefault(r,[]).append(i)
            for r in rows: rows[r].sort(key=lambda i:s.nav[i][2])
            r,c=s.nav[s.idx][1],s.nav[s.idx][2];row=rows[r];pos=row.index(s.idx)
            if k in (Gdk.KEY_Right,Gdk.KEY_Tab): nxt=row[(pos+1)%len(row)]
            elif k in (Gdk.KEY_Left,Gdk.KEY_ISO_Left_Tab): nxt=row[(pos-1)%len(row)]
            else:
                other=rows[sorted(rows)[(sorted(rows).index(r)+(1 if k==Gdk.KEY_Down else -1))%len(rows)]]
                nxt=min(other,key=lambda i:abs(s.nav[i][2]-c))
            s.select(nxt);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                    s.idx=i;break
            wd=s.nav[s.idx][0]
            if isinstance(wd,Gtk.ComboBox): wd.popup()
            else: wd.emit("clicked")
            return True
        return False
    def log(s,m):
        m=strip_ansi(str(m))
        GLib.idle_add(lambda:(s.logv.get_buffer().insert(s.logv.get_buffer().get_end_iter(),m+"\n"),s.status.set_text(m))[0])
    def set_port(s,p):
        vals=[r[0] for r in s.port.get_model()]
        if p not in vals: s.port.append_text(p)
        s.port.set_active_id(p) if False else s.port.set_active(([r[0] for r in s.port.get_model()]).index(p))

    def open_vehicle(s):
        VehiclePicker(s)
    def open_dyno(s,mode="dyno"):
        if s.dyno is not None:
            try: s.dyno.present();return
            except Exception: s.dyno=None
        if s.live:
            s.live=False
            s.log("Live table paused while DYNO RUN polls RPM/speed fast.")
        s.dyno=DynoWindow(s,mode)
    def dyno_help(s,*_):
        s.log("DYNO RUN: connect dongle, set mass preset (VY SS 1650 kg / TIIDA 1160 kg incl driver), ARM RUN, full-throttle pull in one gear = power/torque curve vs RPM. 0-100 TIMER: arm at a standstill, launch, timer starts when car moves; also 0-60, 80-120, 1/4 mile + trap speed. SAVE RUN writes CSV+report to ~/OBD2 Reports. Estimate from speed+mass, not a certified dyno. Passenger operates, private road/track.")
    def set_vehicle(s,make,model,year):
        s.vehicle={"make":make,"model":model,"year":year}
        idx,note=proto_for(make,year or 0);s.proto.set_active(idx)
        s.log("Vehicle: %s - protocol set to %s. %s"%(vehicle_label(s.vehicle),PROTOS[idx],note))
        try:
            d=os.path.expanduser("~/.config/anonymous-obd2");os.makedirs(d,exist_ok=True)
            fp=os.path.join(d,"previous-vehicles.json")
            prev=json.load(open(fp)) if os.path.exists(fp) else []
            if s.vehicle not in prev: prev.append(s.vehicle)
            json.dump(prev[-50:],open(fp,"w"),indent=1)
        except Exception: pass
    def scan_vehicle(s):
        v=s.vehicle or {}
        s.log("Scanning %s: auto-detect dongle, connect, read codes + VIN..."%vehicle_label(s.vehicle))
        s.pending_scan=True
        if s.elm or remembered_mac():
            s.pending_scan=False;s.codes();s.vin()
        else:
            s.autodetect()
    def autodetect(s,*_):
        s.log("AUTO-DETECT: remembered dongle, USB cables, Bluetooth classic, Wi-Fi last...")
        threading.Thread(target=s._scan,daemon=True).start()
    def _scan(s):
        hits=[]
        mac=remembered_mac()
        if mac:
            s.log("Remembered Bluetooth dongle %s - trying it first..."%mac)
            if s._try_bt_candidate(mac,"remembered dongle"):
                return False
            s.log("Remembered dongle did not answer - full scan next.")
        for p in usb_ports():
            if "rfcomm" in p: continue
            s.log("Probing USB "+p+" ...")
            r=probe_serial(p)
            if r: hits.append((p,r[1],r[2]));s.log("FOUND USB: %s @%d %s"%(p,r[1],r[2]))
        if hits:
            s.found=hits;GLib.idle_add(s.set_port,hits[0][0])
            s.log("AUTO-DETECT done: USB dongle %s - tap Connect."%hits[0][0])
            if s.pending_scan: GLib.timeout_add(400,lambda:(s.connect_dongle(),False)[1])
            return False
        s.log("No USB dongle answered - Bluetooth Pair scan next (no Wi-Fi timeout first).")
        if s._bt_pair():
            return False
        s.log("Bluetooth did not answer - trying Wi-Fi ELM addresses (short timeout)...")
        for host,port in WIFI:
            try:
                t=TcpT(host,port);t.write(b"ATZ\r");r=t.read(1.2);t.close()
                if any(k in r.upper() for k in ("ELM","OBD",">")):
                    hits.append(("tcp://%s:%d"%(host,port),0,r.strip()));s.log("FOUND Wi-Fi ELM "+host);break
            except Exception: pass
        s.found=hits
        if hits:
            GLib.idle_add(s.set_port,hits[0][0])
            s.log("AUTO-DETECT done: Wi-Fi ELM %s - tap Connect."%hits[0][0])
            if s.pending_scan: GLib.timeout_add(400,lambda:(s.connect_dongle(),False)[1])
        else:
            s.pending_scan=False
            s.log("No dongle answered (tried remembered/USB/Bluetooth/Wi-Fi). Dongle light flashing? Ignition ON? Phone Bluetooth OFF? Then Bluetooth Pair again.")
        return False
    def bt_pair(s,*_):
        s.log("Bluetooth Pair: waking adapter, classic scan, pair + ATZ probe per candidate...")
        threading.Thread(target=s._bt_pair,daemon=True).start()
    def _pair_one(s,addr,name):
        # Legacy PIN 1234 then 0000. bt-agent (bluez-tools) if present,
        # else bluetoothctl agent script with PIN lines for its prompt.
        for pin in ("1234","0000"):
            agent=None
            try:
                if subprocess.run(["which","bt-agent"],capture_output=True).returncode==0:
                    pf="/tmp/anonymous-obd2-pin.txt";open(pf,"w").write(pin+"\n")
                    agent=subprocess.Popen(["bt-agent","-c","KeyboardDisplay","-p",pf],
                                           stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    time.sleep(0.5)
            except Exception:
                agent=None
            script=("agent KeyboardDisplay\ndefault-agent\npower on\npairable on\n"
                    "pair %s\n%s\ntrust %s\nconnect %s\nquit\n"%(addr,pin,addr,addr))
            try:
                o=subprocess.run(["bluetoothctl"],input=script,timeout=40,capture_output=True,text=True)
                tail=[ln.strip() for ln in (o.stdout+o.stderr).splitlines() if ln.strip()][-4:]
                for ln in tail: s.log(ln[:160])
                if any(k in (o.stdout+o.stderr) for k in ("Pairing successful","already paired","Connected: yes")):
                    return True
            except Exception as e:
                s.log("pair error (%s): %s"%(pin,e))
            finally:
                if agent:
                    try: agent.terminate()
                    except Exception: pass
            # Check paired state before trying next PIN.
            try:
                o=subprocess.run(["bluetoothctl","info",addr],timeout=5,capture_output=True,text=True)
                if "Paired: yes" in o.stdout:
                    subprocess.run(["bluetoothctl","trust",addr],timeout=5,capture_output=True)
                    return True
            except Exception:
                pass
        return False
    def _try_bt_candidate(s,addr,name,connect_now=False):
        s.log("Pairing %s %s (PIN 1234/0000)..."%(name,addr))
        paired=s._pair_one(addr,name)
        s.log("Pair result %s: %s"%(name,"paired/trusted" if paired else "not confirmed - still trying rfcomm"))
        for cmd in (["rfcomm","release","0"],["sudo","-n","rfcomm","release","0"]):
            try: subprocess.run(cmd,timeout=5,capture_output=True)
            except Exception: pass
        bound=False
        for cmd in (["sudo","-n","rfcomm","bind","0",addr,"1"],
                    ["rfcomm","bind","0",addr,"1"],
                    ["pkexec","rfcomm","bind","0",addr,"1"]):
            try:
                o=subprocess.run(cmd,timeout=20,capture_output=True,text=True)
                if os.path.exists("/dev/rfcomm0"):
                    bound=True;break
                if o.stderr.strip(): s.log(cmd[0]+" rfcomm: "+o.stderr.strip()[:160])
            except Exception as e:
                s.log(cmd[0]+" rfcomm error: %s"%e)
        if not bound and not os.path.exists("/dev/rfcomm0"):
            s.log("No rfcomm for %s %s - next candidate."%(name,addr));return False
        try: subprocess.run(["sudo","-n","chmod","666","/dev/rfcomm0"],timeout=5,capture_output=True)
        except Exception: pass
        s.log("Probing %s on /dev/rfcomm0 with ATZ..."%name)
        r=probe_serial("/dev/rfcomm0")
        if not r:
            s.log("%s paired but did not answer ATZ - not the ELM (or ignition off). Next candidate."%name)
            return False
        remember_mac(addr)
        s.found=[("/dev/rfcomm0",r[1],r[2])]
        s.log("ELM ANSWERED: %s %s - %s. Remembered for next time. Connecting..."%(name,addr,r[2]))
        GLib.idle_add(s.set_port,"/dev/rfcomm0")
        if connect_now:
            s._connect("/dev/rfcomm0")
        else:
            GLib.timeout_add(600,lambda:(s.connect_dongle(),False)[1])
        return True
    def _bt_pair(s):
        devs=bt_devices(True,log=s.log)
        if not devs:
            have,powered,info=bt_adapter_ok()
            if not have:
                s.log("No Bluetooth adapter seen. Desktop Bluetooth Check for the verdict; plug in the USB Bluetooth dongle.")
            elif not powered:
                s.log("Adapter found but NOT powered. Desktop Bluetooth Check, then retry Bluetooth Pair.")
            else:
                s.log("Adapter on, NOTHING seen in classic scan. Dongle light flashing? Ignition ON? Phone Bluetooth OFF? Move laptop closer, retry Bluetooth Pair.")
            return False
        cands=rank_candidates(devs,remembered_mac())
        s.log("Trying %d candidate(s) in order: %s"%(len(cands),", ".join("%s (%s)"%(n,a) for a,n in cands)))
        for addr,name in cands:
            if s._try_bt_candidate(addr,name):
                return True
        s.log("No candidate answered ATZ. Seen: %s. Dongle light flashing? Ignition ON? Phone Bluetooth OFF (unpair from phone if needed)? Retry Bluetooth Pair."%
              ", ".join("%s (%s)"%(n,a) for a,n in devs))
        return False
    def connect_dongle(s,*_):
        p=(s.port.get_active_text() or "").strip()
        if not p: s.log("No port selected - tap AUTO-DETECT.");return
        if s.elm and s.elm_port==p and (not p.startswith("/dev/rfcomm") or os.path.exists(p)):
            s.log("Already connected on %s (%s) - reusing session. Live Data / Read Codes / VIN ready."
                   %(p,s.elm.banner or "ELM"));return
        s.log("Connecting "+p+" ...")
        threading.Thread(target=s._connect,args=(p,),daemon=True).start()
    def _connect(s,p):
        try:
            if s.elm: s.elm.close(); s.elm=None
            if p.startswith("tcp://"):
                h,pt=p[6:].rsplit(":",1);t=TcpT(h,int(pt))
            elif p.startswith("ble://"):
                t=BleT(p[6:])
            else:
                baud=38400
                for h in s.found:
                    if h[0]==p and h[1]: baud=h[1]
                try: t=SerialT(p,baud)
                except PermissionError:
                    raise RuntimeError("Permission on %s - log out/in once (dialout group) or replug cable."%p)
            s.elm=Elm(t,log=s.log);s.elm_port=p
            proto=(s.proto.get_active_text() or "0")[0]
            if proto=="0" and p.startswith("/dev/rfcomm") and remembered_proto():
                proto=remembered_proto()
                s.log("Using remembered working protocol %s for this dongle."%proto)
            info=s.elm.init(proto)
            s.log("Connected: %s  Protocol %s (%s)"%(info["banner"] or p,info["proto"],info["desc"] or "?"))
            if info["ecu_ok"]:
                s.log("ECU answered 0100 - Live Data / Read Codes / VIN ready.")
                if p.startswith("/dev/rfcomm") and remembered_mac():
                    remember_mac(remembered_mac(),info["proto"])
            else:
                s.log("ELM connected but ECU did not reply (%s). Ignition/engine ON? Dongle seated in OBD port? Then tap Connect or Read Codes to retry."
                      %(info["error"] or "timeout"))
            if s.pending_scan:
                s.pending_scan=False
                if info["ecu_ok"]: s.codes();s.vin()
            return info["ecu_ok"]
        except Exception as e:
            s.elm=None;s.elm_port=None
            s.log("Connect failed: %s (dongle power, ignition ON, try AUTO-DETECT / Bluetooth Pair)"%e)
            return False
    def ensure_session(s):
        """Reuse live session; rebind remembered dongle once if rfcomm
        vanished. Runs in worker threads (may block on pairing)."""
        if s.elm and (not (s.elm_port or "").startswith("/dev/rfcomm")
                      or os.path.exists(s.elm_port)):
            return True
        if s.elm:
            s.log("Bluetooth serial %s vanished - rebinding remembered dongle once..."%s.elm_port)
            try: s.elm.close()
            except Exception: pass
            s.elm=None;s.elm_port=None
        mac=remembered_mac()
        if mac:
            s.log("Reconnecting remembered dongle %s..."%mac)
            if s._try_bt_candidate(mac,"remembered dongle",connect_now=True) and s.elm:
                return True
            s.log("Reconnect failed - Bluetooth Pair again (dongle flashing, ignition ON, phone Bluetooth OFF).")
            return False
        s.log("Connect first - AUTO-DETECT or Bluetooth Pair.")
        return False
    def need(s):
        if s.elm or remembered_mac(): return True
        s.log("Connect first - AUTO-DETECT or Bluetooth Pair.");return False
    def toggle_live(s,*_):
        if not s.need(): return
        s.live=not s.live
        s.log("Live data "+("ON - polling supported PIDs, graph + min/max/avg running." if s.live else "OFF."))
        if s.live: threading.Thread(target=s._live,daemon=True).start()
    def discover_supported(s):
        found=set()
        for base in (0x00,0x20,0x40,0x60,0x80,0xA0):
            if base and (base not in found): continue
            r=s.elm.cmd("01%02X"%base,10.0 if base==0 else 3.0); found|=supported_from(r,base)
        s.supported=found or None
        return found
    def _live(s):
        if not s.ensure_session(): s.live=False;return
        try: s.discover_supported()
        except Exception: s.supported=None
        if s.elm: s.elm.verbose=False  # TX/RX log would flood while polling
        poll=[pid for pid in sorted(PIDS) if not s.supported or pid in s.supported]
        if s.supported: s.log("Supported PIDs: %d reported, polling %d known live PIDs."%(len(s.supported),len(poll)))
        empty_cycles=0
        while s.live and s.elm:
            rows=[];snapshot={}
            for pid in poll:
                if not s.live: break
                name=PIDS[pid][0]
                v=pid_value(s.elm.cmd("01%02X"%pid,1.2),pid)
                if v is None: continue
                snapshot[name]=round(v,3)
                hist=s.history.setdefault(name,collections.deque(maxlen=180));hist.append(v)
                mn,mx,av=stats(list(hist))
                rows.append((name,"%.2f"%v,"%.2f"%mn,"%.2f"%mx,"%.2f"%av))
            if snapshot: empty_cycles=0
            else:
                empty_cycles+=1
                if empty_cycles==1:
                    s.log("Live Data: ECU not replying to PIDs (%s). Ignition/engine ON?"
                          %((s.elm.last_error if s.elm else None) or "no reply"))
            if s.recording and snapshot: s.write_record(snapshot)
            def upd(rows=rows):
                s.store.clear()
                for row in rows: s.store.append(list(row))
                s.graph.queue_draw()
                hist=list(s.history.get(s.graph_pid,[]))
                if hist:
                    mn,mx,av=stats(hist)
                    s.graph_label.set_text("GRAPH: %s  now %.2f  min %.2f  max %.2f  avg %.2f  (%d samples)"%(
                        s.graph_pid,hist[-1],mn,mx,av,len(hist)))
            GLib.idle_add(upd);time.sleep(0.3)
        if s.elm: s.elm.verbose=True
    def on_pid_row(s,sel):
        model,it=sel.get_selected()
        if it:
            s.graph_pid=model[it][0]
            if s.graph_btn: s.graph_btn.set_label("GRAPH: "+s.graph_pid)
            s.graph.queue_draw()
    def cycle_graph(s,*_):
        names=[PIDS[p][0] for p in sorted(PIDS) if s.history.get(PIDS[p][0])] or [PIDS[p][0] for p in sorted(PIDS)]
        i=names.index(s.graph_pid) if s.graph_pid in names else -1
        s.graph_pid=names[(i+1)%len(names)]
        if s.graph_btn: s.graph_btn.set_label("GRAPH: "+s.graph_pid)
        s.graph_label.set_text("GRAPH: "+s.graph_pid)
        s.graph.queue_draw()
    def draw_graph(s,widget,cr):
        w=widget.get_allocated_width();h=widget.get_allocated_height()
        cr.set_source_rgb(0.02,0.06,0.04);cr.paint()
        cr.set_source_rgb(0.1,0.76,0.49);cr.set_line_width(1)
        for i in range(1,4):
            cr.move_to(0,h*i/4);cr.line_to(w,h*i/4);cr.stroke()
            cr.move_to(w*i/4,0);cr.line_to(w*i/4,h);cr.stroke()
        vals=list(s.history.get(s.graph_pid,[]))
        cr.set_source_rgb(0.85,1,0.9);cr.select_font_face("Sans",0,1);cr.set_font_size(15)
        if len(vals)<2:
            cr.move_to(12,24);cr.show_text(s.graph_pid+" - start Live Data");return False
        mn,mx,av=stats(vals);span=(mx-mn) or 1.0;pad=span*0.15;lo,hi=mn-pad,mx+pad
        cr.set_source_rgb(1,0.84,0.04);cr.set_line_width(3)
        for i,v in enumerate(vals):
            x=8+(w-16)*i/(len(vals)-1);y=h-18-(h-44)*(v-lo)/(hi-lo)
            if i==0: cr.move_to(x,y)
            else: cr.line_to(x,y)
        cr.stroke()
        cr.set_source_rgb(0.85,1,0.9);cr.set_font_size(14)
        cr.move_to(10,18);cr.show_text("%s  %.2f  (min %.2f max %.2f avg %.2f)"%(s.graph_pid,vals[-1],mn,mx,av))
        return False
    def toggle_record(s,*_):
        s.recording=not s.recording
        if s.recording:
            d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
            s.record_file=os.path.join(d,time.strftime("live-%Y%m%d-%H%M%S.csv"))
            s.log("Recording live CSV: "+s.record_file+" (start Live Data if not running)")
        else:
            s.log("Recording stopped: "+str(s.record_file))
        if s.record_btn: s.record_btn.set_label("RECORDING..." if s.recording else "RECORD CSV")
    def write_record(s,snapshot):
        try:
            new=not os.path.exists(s.record_file)
            cols=["time"]+[PIDS[p][0] for p in sorted(PIDS)]
            with open(s.record_file,"a",newline="") as f:
                wr=csv.DictWriter(f,fieldnames=cols,extrasaction="ignore")
                if new: wr.writeheader()
                row={"time":time.strftime("%H:%M:%S")};row.update(snapshot);wr.writerow(row)
        except Exception as e: s.log("Record failed: %s"%e)
    def parse_dtcs(s,r):
        return parse_dtcs_mode(r,3)[0]
    def codes(s):
        if not s.need(): return
        threading.Thread(target=s._codes,daemon=True).start()
    def _codes(s):
        if not s.ensure_session(): return
        for label,mode in (("Stored",0x03),("Pending",0x07),("Permanent",0x0A)):
            r=s.elm.cmd("%02X"%mode,8)
            cs,replied,err=parse_dtcs_mode(r,mode)
            if cs:
                s.log(label+": "+", ".join("%s %s"%(c,DTC.get(c,"")) for c in cs))
            elif replied:
                s.log(label+": none - ECU replied, no codes")
            else:
                s.log(label+": no reply from ECU (%s) - ignition/engine ON?"
                      %(err or "timeout"))
    def freeze(s):
        if not s.need(): return
        threading.Thread(target=s._freeze,daemon=True).start()
    def _freeze(s):
        if not s.ensure_session(): return
        code=freeze_dtc(s.elm.cmd("020200",8))
        lines=["FREEZE FRAME (snapshot when the fault set):",
               "  Fault that set it: %s %s"%(code,DTC.get(code,"")) if code else "  No freeze-frame fault stored."]
        got=0
        for pid in sorted(PIDS):
            v=pid_value(s.elm.cmd("02%02X00"%pid,1.5),pid,mode=2)
            if v is not None:
                lines.append("  %-24s %.2f"%(PIDS[pid][0],v));got+=1
        if not got: lines.append("  (ECU returned no freeze-frame PID values)")
        s.advanced["freeze"]="\n".join(lines)
        for ln in lines: s.log(ln)
    def advanced_run(s,kind):
        if not s.need(): return
        threading.Thread(target=s._advanced,args=(kind,),daemon=True).start()
    def _advanced(s,kind):
        if not s.ensure_session(): return
        try:
            if kind=="readiness":
                lines=["READINESS MONITORS:"]
                got=decode_readiness(s.elm.cmd("0101",3),0x01)
                lines+=got or ["  No reply to 0101 (protocol/dongle may not support it)."]
                got2=decode_readiness(s.elm.cmd("0141",3),0x41)
                if got2: lines+=got2
                lines.append("  NOT COMPLETE = monitor has not run yet since codes were cleared / battery off. Drive cycle needed, not a fault by itself.")
            elif kind=="mode06":
                lines=["MODE 06 ON-BOARD TEST RESULTS (catalyst, O2, EGR, EVAP, misfire counters):"]
                recs=parse_mode06(s.elm.cmd("06",5))
                if not recs:
                    # some ECUs want a specific MID; try the common ones
                    for mid in (0x01,0x05,0x21,0x31,0x41,0x81,0xA1):
                        recs+=parse_mode06(s.elm.cmd("06%02X"%mid,3))
                if recs:
                    # dedupe identical records
                    seen=set();uniq=[]
                    for r in recs:
                        k=(r["mid"],r["tid"],r["value"],r["min"],r["max"])
                        if k not in seen: seen.add(k);uniq.append(r)
                    lines+=[ "  "+mode06_line(r) for r in uniq]
                    lines.append("  Values are raw test units (maker scaling varies) - PASS/FAIL vs the ECU's own limits is the useful bit.")
                else:
                    lines.append("  No Mode 06 reply - older/protocol-limited ECUs often do not support it. Try CAN protocol on 2008+ cars.")
            elif kind=="o2":
                lines=["MODE 05 O2 SENSOR TESTS:"]
                sup=hex_bytes(s.elm.cmd("0500",3))
                lines.append("  Supported test IDs reply: "+" ".join("%02X"%b for b in sup) if sup else "  No reply to 0500.")
                got=0
                for tid in range(0x01,0x0A):
                    r=s.elm.cmd("05%02X"%tid,2)
                    d=pid_bytes(r,5,tid)
                    if d:
                        lines.append("  TID %02X: %s"%(tid," ".join("%02X"%b for b in d)));got+=1
                if not got: lines.append("  No O2 test data - many CAN cars put O2 results in MODE 06 instead. Tap MODE 06 TESTS.")
            else:  # supported
                found=s.discover_supported()
                lines=["SUPPORTED PIDs: %d reported by ECU."%len(found)]
                known=[PIDS[p][0] for p in sorted(PIDS) if p in found]
                lines.append("  Live PIDs this car offers: "+(", ".join(known) if known else "none of our known set / no reply"))
                lines.append("  All supported: "+", ".join("%02X"%p for p in sorted(found)))
            s.advanced[kind]="\n".join(lines)
            for ln in lines: s.log(ln)
        except Exception as e:
            s.log("Advanced %s failed: %s"%(kind,e))
    def vin(s):
        if not s.need(): return
        threading.Thread(target=s._vin,daemon=True).start()
    def _vin(s):
        if not s.ensure_session(): return
        r=s.elm.cmd("0902",8); v=parse_vin(r)
        s.log("VIN: "+v if v else
              "VIN: no valid reply from ECU (%s) - ignition/engine ON? Some cars do not report VIN over generic OBD2."
              %(elm_error(r) or "timeout / not supported"))
        cal=parse_mode09_text(s.elm.cmd("0904",5),0x04)
        ecu=parse_mode09_text(s.elm.cmd("090A",5),0x0A)
        s.log("Calibration: %s   ECU: %s"%(cal or "no valid reply",ecu or "no valid reply"))
    def clear(s,*_):
        if not s.need(): return
        d=Gtk.MessageDialog(parent=s,flags=0,type=Gtk.MessageType.QUESTION,
            buttons=Gtk.ButtonsType.YES_NO,text="Clear fault codes? This turns the light off until faults return.")
        yes=d.run()==Gtk.ResponseType.YES
        d.destroy()
        if yes: threading.Thread(target=s._clear,daemon=True).start()
    def _clear(s):
        if not s.ensure_session(): return
        r=s.elm.cmd("04",8)
        if 0x44 in hex_bytes(r):
            s.log("Clear: ECU confirmed codes cleared (44).")
        else:
            s.log("Clear: no confirmation from ECU (%s) - ignition/engine ON?"
                  %(elm_error(r) or "timeout"))
    def save(s):
        d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
        fn=os.path.join(d,time.strftime("report-%Y%m%d-%H%M%S.txt"))
        buf=s.logv.get_buffer()
        head="Vehicle: %s\n"%vehicle_label(s.vehicle)
        adv="\n\n".join(s.advanced.values())
        open(fn,"w").write(strip_ansi(head+buf.get_text(buf.get_start_iter(),buf.get_end_iter(),True)+(("\n\n"+adv+"\n") if adv else "")))
        s.log("Saved "+fn)

if __name__=="__main__":
    App();Gtk.main()
OBD2_EOF_2
check_payload "$TMP/p2" py
cat > "$TMP/p3" <<'OBD2_EOF_3'
#!/usr/bin/env python3
# ANONYMOUS OBD2 POWERHOUSE 1.4.8 - legal diagnostics only.
# 1.4.8 ELM SESSION: prompt-wait init (flush, ATZ, ATE0, ATL0, ATS1
# spaces kept, ATH0, ATAT1, ATST96, ATSPx, 0100 ECU probe up to 10s,
# SEARCHING handled, forced-protocol fail retries ATSP0 auto once,
# ATDP/ATDPN logged, working protocol remembered with dongle MAC).
# TX/RX raw logged. Parsers validate: banner/echo/prompt stripped,
# DTC only from 43/47/4A payloads ('none' only on real zero reply),
# VIN 0902 assembled + 17-char validated, never the ELM banner.
# Live/Codes/VIN reuse the session; vanished rfcomm rebinds the
# remembered dongle once. ANSI stripped from log/report.
# 1.4.7: POWERHOUSE is back in the upgrade payloads (it was missing
# since 1.3.7, so Josh's Vaio kept launching the stale 1.3.7 copy).
# App.connect() renamed connect_dongle - it shadowed Gtk.Widget.connect,
# so s.connect("key-press-event",...) ran a dongle connect (the phantom
# tcp://192.168.0.10 attempt) instead of registering the key handler.
# Bluetooth Pair: classic BR/EDR discovery rounds, every device logged
# (unnamed included), candidates ranked, pair/trust/rfcomm + ATZ probe
# per candidate, remembered MAC tried first. AUTO-DETECT: remembered/USB/
# Bluetooth before Wi-Fi, plain log of what was tried.
# 1.3.7 ESCAPE FIX: big red MAIN MENU button top-left (always visible),
# Esc/Backspace/Ctrl+Q caught by a key snooper even if focus is lost in a
# dropdown/entry, back_to_main always lands on the tile main menu (signals
# the running scanner + relaunches it, hard-exit fallback so it can never
# sit stuck on POWERHOUSE). Josh photo 2026-12-28 23:54 showed an old
# 1.1.4 POWERHOUSE with no MAIN MENU at all - upgrade replaces every copy.
# 1.3.3 DYNO RUN: virtual dyno power/torque vs RPM (estimate from speed
# change + mass, aero/rolling included), 0-60/0-100/80-120 timers,
# quarter-mile time + trap speed, MAF power cross-check, save run
# CSV+report. VY SS / TIIDA mass presets. Passenger operates it.
# 1.2.8 ADVANCED: live graphs (min/max/avg, CSV record), supported-PID
# discovery, decoded freeze frame, readiness monitors (0101/0141),
# Mode 06 on-board test results, Mode 05 O2 tests, expanded PID set.
# 1.2.6: vehicle make/model TYPING fix - letters are handled by the picker
# itself and inserted into the MAKE/MODEL box even if Gtk focus is lost to
# a window behind; picker is modal, reclaims focus, App forwards keys to it
# while open, and a status line shows what you typed. No keys/immobiliser/
# tuning/odometer.
# 1.2.0: arrows FIXED - manual red/yellow selection highlight on every screen
# (not Gtk :focus alone, which was invisible on the Vaio), keypad arrows too,
# dedupe cleared each idle so repeat arrow presses are never swallowed.
# Auto-detect: USB serial (CH340/CP210x/FTDI/PL2303/CDC-ACM), Bluetooth classic SPP (rfcomm),
# Bluetooth LE (bleak if present), Wi-Fi ELM327 (TCP 35000). No keys/immobiliser/tuning/odometer.
import os,sys,glob,time,threading,socket,subprocess,re,json,csv,collections
try:
    import termios,tty
except Exception:
    termios=None
import gi; gi.require_version('Gtk','3.0')
from gi.repository import Gtk,GLib,Gdk

PIDS={0x04:("Engine load %",lambda a,b:a*100/255),0x05:("Coolant C",lambda a,b:a-40),
0x06:("STFT B1 %",lambda a,b:(a-128)*100/128),0x07:("LTFT B1 %",lambda a,b:(a-128)*100/128),
0x0B:("MAP kPa",lambda a,b:a),0x0C:("RPM",lambda a,b:(a*256+b)/4),0x0D:("Speed km/h",lambda a,b:a),
0x0E:("Timing adv",lambda a,b:a/2-64),0x0F:("Intake C",lambda a,b:a-40),0x10:("MAF g/s",lambda a,b:(a*256+b)/100),
0x11:("Throttle %",lambda a,b:a*100/255),0x1F:("Run time s",lambda a,b:a*256+b),
0x2F:("Fuel %",lambda a,b:a*100/255),0x33:("Baro kPa",lambda a,b:a),0x42:("Module V",lambda a,b:(a*256+b)/1000),
0x46:("Ambient C",lambda a,b:a-40),0x5C:("Oil temp C",lambda a,b:a-40),
0x0A:("Fuel press kPa",lambda a,b:a*3),0x14:("O2 B1S1 V",lambda a,b:a/200),
0x15:("O2 B1S2 V",lambda a,b:a/200),0x16:("O2 B2S1 V",lambda a,b:a/200),
0x17:("O2 B2S2 V",lambda a,b:a/200),0x18:("O2 B3S1 V",lambda a,b:a/200),
0x19:("O2 B3S2 V",lambda a,b:a/200),0x1A:("O2 B4S1 V",lambda a,b:a/200),
0x1B:("O2 B4S2 V",lambda a,b:a/200),0x21:("Dist with MIL km",lambda a,b:a*256+b),
0x22:("Fuel rail kPa",lambda a,b:((a*256)+b)*0.079),0x23:("Fuel rail direct kPa",lambda a,b:((a*256)+b)*10),
0x24:("O2 wide B1S1 lambda",lambda a,b:((a*256)+b)*2/65535),
0x2C:("EGR commanded %",lambda a,b:a*100/255),0x2D:("EGR error %",lambda a,b:(a-128)*100/128),
0x2E:("EVAP purge %",lambda a,b:a*100/255),0x30:("Warm-ups cleared",lambda a,b:a),
0x31:("Dist since clear km",lambda a,b:a*256+b),0x32:("EVAP press Pa",lambda a,b:((a*256)+b)/4),
0x3C:("Cat temp B1S1 C",lambda a,b:((a*256)+b)/10-40),0x3D:("Cat temp B2S1 C",lambda a,b:((a*256)+b)/10-40),
0x3E:("Cat temp B1S2 C",lambda a,b:((a*256)+b)/10-40),0x3F:("Cat temp B2S2 C",lambda a,b:((a*256)+b)/10-40),
0x44:("Commanded lambda",lambda a,b:((a*256)+b)*2/65535),0x45:("Relative throttle %",lambda a,b:a*100/255),
0x47:("Throttle B %",lambda a,b:a*100/255),0x48:("Throttle C %",lambda a,b:a*100/255),
0x49:("Accel pedal D %",lambda a,b:a*100/255),0x4A:("Accel pedal E %",lambda a,b:a*100/255),
0x4B:("Accel pedal F %",lambda a,b:a*100/255),0x4C:("Commanded throttle %",lambda a,b:a*100/255),
0x4D:("Time with MIL min",lambda a,b:a*256+b),0x4E:("Time since clear min",lambda a,b:a*256+b),
0x5A:("Relative accel %",lambda a,b:a*100/255),0x5E:("Fuel rate L/h",lambda a,b:((a*256)+b)/20)}
DTC={"P0100":"MAF circuit","P0101":"MAF range","P0113":"IAT high","P0118":"ECT high","P0128":"Thermostat",
"P0133":"O2 slow B1","P0171":"System lean B1","P0172":"System rich B1","P0300":"Random misfire",
"P0325":"Knock sensor","P0335":"Crank sensor","P0340":"Cam sensor","P0401":"EGR flow","P0420":"Catalyst eff B1",
"P0442":"EVAP small leak","P0455":"EVAP large leak","P0500":"Speed sensor","P0562":"System voltage low",
"P0700":"Trans control","U0100":"Lost comms ECM","U0101":"Lost comms TCM","U0121":"Lost comms ABS",
"C0035":"ABS wheel LF","B0028":"Airbag circuit"}
PROTOS=["0 Auto","1 J1850 PWM","2 J1850 VPW","3 ISO 9141-2","4 KWP 5-baud","5 KWP fast",
"6 CAN 11/500","7 CAN 29/500","8 CAN 11/250","9 CAN 29/250","A SAE J1939"]
BAUDS=[38400,9600,115200,57600,19200,230400]
WIFI=[("192.168.0.10",35000),("192.168.1.10",35000),("192.168.0.1",35000),
("10.0.0.10",35000),("192.168.1.1",35000),("192.168.4.1",35000)]

# ---------- advanced diagnostics: pure parsers (unit-tested) ----------
# ---------- ELM reply cleaning / validation (unit-tested) ----------
ANSI_RE=re.compile(r"\x1b\[[0-9;]*[A-Za-z]|\x1b\][^\x07]*\x07")
def strip_ansi(t):
    return ANSI_RE.sub("",t or "")
def elm_clean_lines(r,cmd=None):
    """Reply lines minus ANSI, prompt, command echo, ELM banner, SEARCHING."""
    out=[]
    for raw in strip_ansi(r).replace("\r","\n").splitlines():
        ln=raw.strip().lstrip(">").strip()
        if not ln: continue
        up=ln.upper()
        if cmd and up.replace(" ","")==cmd.upper().replace(" ",""): continue
        if "ELM327" in up or up.startswith("ELM"): continue
        if up.rstrip(".")=="SEARCHING": continue
        out.append(ln)
    return out
def elm_error(r):
    """Plain-English ELM/ECU error kind, or None."""
    up=strip_ansi(r).upper()
    for k,msg in (("UNABLE TO CONNECT","unable to connect to ECU"),
                  ("BUS INIT","bus init error - ECU did not wake"),
                  ("NO DATA","no data from ECU"),
                  ("CAN ERROR","CAN bus error"),
                  ("BUFFER FULL","ELM buffer full"),
                  ("STOPPED","ELM stopped the request"),
                  ("DATA ERROR","data error from ECU"),
                  ("ERROR","ELM reported an error")):
        if k in up: return msg
    if any(ln.strip()=="?" for ln in strip_ansi(r).splitlines()):
        return "ELM did not understand the command"
    return None
def hex_bytes(r):
    """Hex bytes from clean reply lines only (banner/echo never parsed)."""
    out=[]
    for ln in elm_clean_lines(r):
        ln=re.sub(r"^[0-9A-Fa-f]:\s*","",ln)  # ELM multi-frame line index
        if not re.fullmatch(r"[0-9A-Fa-f ]+",ln): continue
        for tok in ln.split():
            if len(tok)==2:
                out.append(int(tok,16))
            elif len(tok)>2 and len(tok)%2==0:
                out+=[int(tok[i:i+2],16) for i in range(0,len(tok),2)]
            # 3-char token = CAN header id (headers off, but be safe): skip
    return out
def parse_dtcs_mode(r,mode):
    """(codes, ecu_replied, error). 'none' is only honest when the ECU
    actually replied 43/47/4A with zero codes."""
    err=elm_error(r); hx=hex_bytes(r); marker=0x40+mode; codes=[]; replied=False
    i=0
    while i<len(hx):
        if hx[i]!=marker: i+=1; continue
        replied=True; rest=[]
        j=i+1
        while j<len(hx) and hx[j]!=marker:
            rest.append(hx[j]); j+=1
        # CAN form: 43 <count> <pairs...>; count only when it fits exactly
        if rest and rest[0]<=32 and len(rest)-1==rest[0]*2:
            rest=rest[1:]
        for k in range(0,len(rest)-1,2):
            a,b=rest[k],rest[k+1]
            if a==0 and b==0: continue
            code="%s%d%X%02X"%("PCBU"[(a>>6)&3],(a>>4)&3,a&0xF,b)
            if code not in codes: codes.append(code)
        i=j
    return codes,replied,err
def _mode09_bytes(r,pid):
    hx=hex_bytes(r); out=[]; i=0
    while i<len(hx)-1:
        if hx[i]==0x49 and hx[i+1]==pid:
            j=i+2
            if j<len(hx) and hx[j]<=0x20: j+=1  # count / sequence byte
            while j<len(hx) and not (hx[j]==0x49 and j+1<len(hx) and hx[j+1]==pid):
                out.append(hx[j]); j+=1
            i=j
        else:
            i+=1
    return out
def parse_vin(r):
    """17-char VIN from 0902, or None. Never the ELM banner."""
    raw=bytes(_mode09_bytes(r,0x02)).decode("ascii","ignore")
    m=re.search(r"[A-HJ-NPR-Z0-9]{17}",raw.upper())
    if m and "ELM" not in m.group(0): return m.group(0)
    return None
def parse_mode09_text(r,pid):
    raw=bytes(_mode09_bytes(r,pid)).decode("ascii","ignore")
    txt=" ".join("".join(ch if 32<=ord(ch)<127 else " " for ch in raw).split())
    if len(txt)<2 or "ELM327" in txt.upper(): return None
    return txt
def vehicle_label(v):
    if not v: return "vehicle not set"
    parts=[str(v.get(k)).strip() for k in ("year","make","model")
           if v.get(k) not in (None,"","None")]
    return " ".join(parts) if parts else "vehicle not set"
def pid_bytes(r,mode,pid):
    """Data bytes after <mode+0x40> <pid> in an ELM reply, or None."""
    hx=hex_bytes(r)
    for i in range(len(hx)-1):
        if hx[i]==mode+0x40 and hx[i+1]==pid:
            d=hx[i+2:]
            if mode==2 and d: d=d[1:]  # freeze frame number byte
            return d
    return None
def pid_value(r,pid,mode=1):
    d=pid_bytes(r,mode,pid)
    if not d or pid not in PIDS: return None
    a=d[0]; b=d[1] if len(d)>1 else 0
    try: return PIDS[pid][1](a,b)
    except Exception: return None
def supported_from(r,base):
    """0100/0120/... bitmask -> set of supported PIDs."""
    d=pid_bytes(r,1,base); out=set()
    if not d or len(d)<4: return out
    for i in range(32):
        if d[i//8]>>(7-(i%8))&1: out.add(base+i+1)
    return out
SPARK_MON=["Catalyst","Heated catalyst","EVAP system","Secondary air","A/C refrigerant","O2 sensor","O2 sensor heater","EGR system"]
COMP_MON=["NMHC catalyst","NOx/SCR monitor","Boost pressure","Reserved","Reserved","Exhaust gas sensor","PM filter","EGR/VVT system"]
def decode_readiness(r,pid=0x01):
    d=pid_bytes(r,1,pid)
    if not d or len(d)<4: return None
    a,b,c,dd=d[:4]; lines=[]
    if pid==0x01:
        lines.append("MIL (check engine light): %s   Stored DTC count: %d"%("ON" if a&0x80 else "OFF",a&0x7F))
    else:
        lines.append("Monitor status THIS drive cycle:")
    comp=bool(b&0x08)
    lines.append("Ignition type: %s"%("Compression (diesel)" if comp else "Spark (petrol)"))
    for i,name in enumerate(("Misfire","Fuel system","Components")):
        if b>>i&1:
            lines.append("  %-22s %s"%(name,"NOT COMPLETE" if b>>(i+4)&1 else "COMPLETE"))
    names=COMP_MON if comp else SPARK_MON
    for i,name in enumerate(names):
        if c>>i&1:
            lines.append("  %-22s %s"%(name,"NOT COMPLETE" if dd>>i&1 else "COMPLETE"))
    if len(lines)<=2: lines.append("  (no monitors reported supported)")
    return lines
MID_NAMES={0x01:"O2 B1S1",0x02:"O2 B1S2",0x03:"O2 B1S3",0x04:"O2 B1S4",0x05:"O2 B2S1",0x06:"O2 B2S2",
0x07:"O2 B2S3",0x08:"O2 B2S4",0x21:"Catalyst B1",0x22:"Catalyst B2",0x23:"Catalyst B3",0x24:"Catalyst B4",
0x31:"EGR B1",0x32:"EGR B2",0x35:"VVT B1",0x36:"VVT B2",0x39:"MDH B1",0x3A:"MDH B2",
0x3B:"MDH B3",0x3C:"MDH B4",0x41:"EVAP cap off",0x42:"EVAP leak 0.090in",0x43:"EVAP leak 0.040in",
0x44:"EVAP leak 0.020in",0x45:"EVAP purge flow",0x71:"Secondary air 1",0x72:"Secondary air 2",
0x81:"Fuel system B1",0x82:"Fuel system B2",0x83:"Fuel system B3",0x84:"Fuel system B4",
0xA1:"Misfire general",0xA2:"Misfire cyl1",0xA3:"Misfire cyl2",0xA4:"Misfire cyl3",0xA5:"Misfire cyl4",
0xA6:"Misfire cyl5",0xA7:"Misfire cyl6",0xA8:"Misfire cyl7",0xA9:"Misfire cyl8",0xAA:"Misfire cyl9",
0xAB:"Misfire cyl10",0xAC:"Misfire cyl11",0xAD:"Misfire cyl12"}
def parse_mode06(r):
    """Mode 06 records. CAN: 46 MID TID UASID val16 min16 max16.
    Pre-CAN: 46 MID TID val8 min8 max8. Returns list of dicts."""
    hx=hex_bytes(r); out=[]; i=0
    while i<len(hx):
        if hx[i]!=0x46: i+=1; continue
        rest=hx[i+1:]
        # CAN record needs 9 bytes after 46; prefer it when the following
        # bytes line up (next record/end) or plenty of data remains.
        if len(rest)>=9 and (len(rest)==9 or (len(rest)>9 and rest[9]==0x46) or len(rest)>=18):
            mid,tid,uas=rest[0],rest[1],rest[2]
            val=(rest[3]<<8)|rest[4]; mn=(rest[5]<<8)|rest[6]; mx=(rest[7]<<8)|rest[8]
            out.append({"mid":mid,"tid":tid,"uas":uas,"value":val,"min":mn,"max":mx,"can":True})
            i+=10
        elif len(rest)>=5:
            mid,tid=rest[0],rest[1]
            out.append({"mid":mid,"tid":tid,"uas":None,"value":rest[2],"min":rest[3],"max":rest[4],"can":False})
            i+=6
        else: break
    return out
def mode06_line(rec):
    name=MID_NAMES.get(rec["mid"],"Monitor %02X"%rec["mid"])
    ok=rec["min"]<=rec["value"]<=rec["max"]
    return "%s (MID %02X TID %02X): value %s, limits %s..%s  -> %s"%(
        name,rec["mid"],rec["tid"],rec["value"],rec["min"],rec["max"],"PASS" if ok else "FAIL / out of limits")
def freeze_dtc(r):
    d=pid_bytes(r,2,0x02)
    if not d or len(d)<2 or (d[0]==0 and d[1]==0): return None
    return "%s%d%X%02X"%("PCBU"[(d[0]>>6)&3],(d[0]>>4)&3,d[0]&0xF,d[1])
def stats(vals):
    if not vals: return (0,0,0)
    return (min(vals),max(vals),sum(vals)/len(vals))

# ---------- dyno run tools: pure maths (unit-tested) ----------
# Virtual dyno from road speed: wheel power = rate of change of kinetic
# energy + aero drag + rolling resistance. It is an ESTIMATE (mass, wind,
# slope, speed-PID rate and integer km/h all move it), not a certified
# chassis dyno. Engine figure assumes drivetrain loss. Diagnostics only.
DYNO_PRESETS=[("VY SS",1650),("TIIDA",1160),("CUSTOM",1400)]
def kmh_ms(v): return v/3.6
def wheel_power_kw(mass_kg,v1_kmh,v2_kmh,dt,cda=0.65,crr=0.012,rho=1.225):
    """Wheel power (kW) accelerating mass from v1 to v2 km/h over dt s."""
    if dt<=0 or mass_kg<=0: return 0.0
    v1,v2=kmh_ms(v1_kmh),kmh_ms(v2_kmh); vavg=(v1+v2)/2.0
    ke=0.5*mass_kg*(v2*v2-v1*v1)/dt
    aero=0.5*rho*cda*vavg**3
    roll=crr*mass_kg*9.81*vavg
    return (ke+aero+roll)/1000.0
def engine_power_kw(wheel_kw,loss=0.15):
    return wheel_kw/(1.0-loss) if wheel_kw>0 else 0.0
def torque_nm(power_kw,rpm):
    if not rpm or rpm<200 or power_kw<=0: return 0.0
    return power_kw*9549.3/rpm
def maf_power_kw(maf_g_s):
    """Rough petrol engine power from airflow: ~0.84 kW per g/s MAF."""
    if not maf_g_s or maf_g_s<=0: return 0.0
    return maf_g_s*0.84
def crossing_time(samples,target_kmh):
    """Interpolated time (s, relative to first sample) speed first reaches
    target. samples: list of dicts with t (s) and speed (km/h)."""
    if not samples: return None
    t0=samples[0]["t"]
    if samples[0]["speed"]>=target_kmh: return 0.0
    for a,b in zip(samples,samples[1:]):
        if a["speed"]<target_kmh<=b["speed"]:
            span=b["speed"]-a["speed"]
            frac=(target_kmh-a["speed"])/span if span else 0.0
            return (a["t"]+frac*(b["t"]-a["t"]))-t0
    return None
def split_time(samples,lo_kmh,hi_kmh):
    a=crossing_time(samples,lo_kmh); b=crossing_time(samples,hi_kmh)
    if a is None or b is None or b<a: return None
    return b-a
def launch_time(samples,target_kmh):
    """0-target time measured from when the car actually starts moving
    (speed first exceeds 3 km/h), so reaction/arm delay does not count."""
    if not samples: return None
    start=None
    for i,s in enumerate(samples):
        if s["speed"]>3:
            # interpolate back to 0 between previous sample and this one
            if i==0: start=s["t"]
            else:
                p=samples[i-1]; span=s["speed"]-p["speed"]
                frac=(0-p["speed"])/span if span else 0.0
                start=p["t"]+max(0.0,min(1.0,frac))*(s["t"]-p["t"])
            break
    if start is None: return None
    end=crossing_time(samples,target_kmh)
    if end is None: return None
    return (samples[0]["t"]+end)-start
def distance_m(samples):
    d=0.0
    for a,b in zip(samples,samples[1:]):
        d+=(kmh_ms(a["speed"])+kmh_ms(b["speed"]))/2.0*max(0.0,b["t"]-a["t"])
    return d
def time_to_distance(samples,target_m):
    """Seconds from first movement to cover target_m, plus trap speed."""
    if not samples: return (None,None)
    # find movement start like launch_time
    start=None; si=0
    for i,s in enumerate(samples):
        if s["speed"]>3: start=s["t"]; si=i; break
    if start is None: return (None,None)
    d=0.0
    for a,b in zip(samples[si:],samples[si+1:]):
        seg=(kmh_ms(a["speed"])+kmh_ms(b["speed"]))/2.0*max(0.0,b["t"]-a["t"])
        if d+seg>=target_m:
            frac=(target_m-d)/seg if seg else 0.0
            t=a["t"]+frac*(b["t"]-a["t"])
            trap=a["speed"]+frac*(b["speed"]-a["speed"])
            return (t-start,trap)
        d+=seg
    return (None,None)
def dyno_curve(samples,bin_rpm=250):
    """Max wheel kW / engine Nm per RPM bin (full-throttle samples only)
    -> sorted [(rpm,kw_wheel,nm_engine), ...] classic dyno curve."""
    bins={}
    for s in samples:
        rpm=s.get("rpm") or 0; kw=s.get("kw") or 0
        thr=s.get("throttle")
        if rpm<1000 or kw<=0: continue
        if thr is not None and thr<70: continue
        key=int(rpm//bin_rpm)*bin_rpm+bin_rpm//2
        nm=s.get("nm") or 0
        if key not in bins or kw>bins[key][0]: bins[key]=(kw,max(nm,bins.get(key,(0,0))[1]))
        elif nm>bins[key][1]: bins[key]=(bins[key][0],nm)
    return [(r,bins[r][0],bins[r][1]) for r in sorted(bins)]
def dyno_summary(samples,mass_kg):
    """Peak power/torque + timers from recorded samples."""
    out={"mass":mass_kg,"samples":len(samples),
         "t_0_60":launch_time(samples,60),"t_0_100":launch_time(samples,100),
         "t_80_120":split_time(samples,80,120),
         "distance":distance_m(samples),
         "peak_kw_wheel":0.0,"peak_kw_engine":0.0,"peak_rpm":0,
         "peak_nm":0.0,"peak_nm_rpm":0,"peak_maf_kw":0.0,"top_speed":0.0}
    q,trap=time_to_distance(samples,402.336)  # quarter mile
    out["t_quarter"]=q; out["trap_kmh"]=trap
    for s in samples:
        out["top_speed"]=max(out["top_speed"],s.get("speed") or 0)
        thr=s.get("throttle")
        if thr is not None and thr<70: continue
        kw=s.get("kw") or 0
        if kw>out["peak_kw_wheel"]:
            out["peak_kw_wheel"]=kw; out["peak_rpm"]=s.get("rpm") or 0
        nm=s.get("nm") or 0
        if nm>out["peak_nm"]:
            out["peak_nm"]=nm; out["peak_nm_rpm"]=s.get("rpm") or 0
        out["peak_maf_kw"]=max(out["peak_maf_kw"],maf_power_kw(s.get("maf")))
    out["peak_kw_engine"]=engine_power_kw(out["peak_kw_wheel"])
    return out
def fmt_t(v):
    return "%.2f s"%v if v is not None else "--"

class DynoWindow(Gtk.Window):
    """DYNO RUN + 0-100 / quarter-mile timer. Polls RPM/speed/throttle/MAF
    fast (live table paused), virtual-dyno power/torque from speed change.
    Passenger operates it - driver watches the road. Estimate only."""
    def __init__(s,app,mode="dyno"):
        super().__init__(title="ANONYMOUS OBD2 DYNO RUN")
        s.app=app;s.mode=mode;s.closed=False;s.recording=False
        s.samples=[];s.live_buf=[];s.preset_i=0;s.mass=DYNO_PRESETS[0][1]
        s.cur={"rpm":0,"speed":0,"throttle":None,"maf":None,"kw":0.0,"nm":0.0}
        s.load_cfg()
        s.set_decorated(False);s.fullscreen();s.set_keep_above(True)
        box=Gtk.Box(orientation=1,spacing=6);s.add(box)
        title=Gtk.Label()
        title.set_markup("<span size='26000' weight='bold' color='#ffd60a'>DYNO RUN  •  POWER / TORQUE  •  0-100  •  1/4 MILE</span>")
        box.pack_start(title,False,False,4)
        s.status=Gtk.Label(label="Passenger works the laptop, driver watches the road. Private road / track, obey the limit. Power is an estimate from speed + mass.")
        s.status.set_line_wrap(True);box.pack_start(s.status,False,False,2)
        grid=Gtk.Grid();grid.set_column_spacing(10);grid.set_row_spacing(4)
        grid.set_column_homogeneous(True);box.pack_start(grid,False,False,2)
        s.read={}
        for i,(key,label) in enumerate([("speed","SPEED km/h"),("rpm","RPM"),
                ("kw","POWER wheel"),("eng","ENGINE est"),("nm","TORQUE est"),("thr","THROTTLE")]):
            cell=Gtk.Box(orientation=1,spacing=0)
            cap=Gtk.Label();cap.set_markup("<span size='12000' color='#19c37d'>%s</span>"%label)
            val=Gtk.Label();val.set_markup("<span size='32000' weight='bold'>--</span>")
            cell.pack_start(cap,False,False,0);cell.pack_start(val,False,False,0)
            grid.attach(cell,i,0,1,1);s.read[key]=val
        s.timers=Gtk.Label(label="0-60 --   0-100 --   80-120 --   1/4 mile --   distance 0 m   peak --")
        s.timers.set_line_wrap(True);box.pack_start(s.timers,False,False,2)
        s.graph=Gtk.DrawingArea();s.graph.set_size_request(640,300)
        s.graph.connect("draw",s.draw_curve);box.pack_start(s.graph,True,True,0)
        s.nav=[]
        rows=[[("ARM RUN",s.toggle_arm),("RESET",s.reset),("SAVE RUN",s.save_run),("CLOSE",s.close_win)],
              [("PRESET",s.cycle_preset),("MASS -50",lambda *_:s.bump_mass(-50)),
               ("MASS +50",lambda *_:s.bump_mass(50))]]
        for ri,row in enumerate(rows):
            hb=Gtk.Box(spacing=6);box.pack_start(hb,False,False,2)
            for ci,(label,fn) in enumerate(row):
                b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
                if label=="ARM RUN": s.arm_btn=b
                if label=="PRESET": s.preset_btn=b
                s.nav.append((b,ri,ci));hb.pack_start(b,True,True,0)
        s.update_preset_label()
        s.connect("key-press-event",s.key)
        for i,(wd,r,c) in enumerate(s.nav):
            wd.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        s.show_all();s.fullscreen();s.present();s.idx=0;s.select(0)
        if mode=="timer":
            s.set_status("0-100 TIMER: stop, tap ARM RUN, then launch. Timer starts when the car moves. Passenger only.")
        else:
            s.set_status("DYNO: tap ARM RUN, then a full-throttle pull in one gear (or launch for 0-100). STOP at the end, SAVE RUN keeps it.")
        if not app.elm:
            s.set_status("Not connected - CLOSE, connect the dongle first (AUTO-DETECT), then DYNO RUN. Mass/preset can still be set here.")
        threading.Thread(target=s._poll,daemon=True).start()
    # --- config / mass ---
    def cfg_path(s):
        return os.path.expanduser("~/.config/anonymous-obd2/dyno.json")
    def load_cfg(s):
        try:
            d=json.load(open(s.cfg_path()))
            s.mass=int(d.get("mass",s.mass));s.preset_i=int(d.get("preset",0))%len(DYNO_PRESETS)
        except Exception: pass
    def save_cfg(s):
        try:
            os.makedirs(os.path.dirname(s.cfg_path()),exist_ok=True)
            json.dump({"mass":s.mass,"preset":s.preset_i},open(s.cfg_path(),"w"))
        except Exception: pass
    def update_preset_label(s):
        s.preset_btn.set_label("PRESET: %s %d kg"%(DYNO_PRESETS[s.preset_i][0],s.mass))
    def cycle_preset(s,*_):
        s.preset_i=(s.preset_i+1)%len(DYNO_PRESETS)
        s.mass=DYNO_PRESETS[s.preset_i][1];s.update_preset_label();s.save_cfg()
        s.set_status("Mass %d kg (%s, car + driver + fuel). Heavier mass = higher power estimate."%(s.mass,DYNO_PRESETS[s.preset_i][0]))
    def bump_mass(s,delta):
        s.mass=max(600,min(3500,s.mass+delta));s.preset_i=2
        s.update_preset_label();s.save_cfg()
        s.set_status("Mass %d kg (car + driver + fuel)." % s.mass)
    def set_status(s,m):
        GLib.idle_add(lambda:(s.status.set_text(str(m)),False)[1])
    # --- nav / keys ---
    def select(s,i,focus=True):
        s.idx=i%len(s.nav)
        for j,(wd,r,c) in enumerate(s.nav):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
        if focus: s.nav[s.idx][0].grab_focus()
    def key(s,w,e):
        if getattr(s,"dyno",None) is not None:
            return True  # dyno window owns keys while open
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        if k in (Gdk.KEY_BackSpace,Gdk.KEY_Escape): s.close_win();return True
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9): s.iconify();return True
        if k in (Gdk.KEY_a,Gdk.KEY_A): s.toggle_arm();return True
        if k in (Gdk.KEY_r,Gdk.KEY_R): s.reset();return True
        if k in (Gdk.KEY_s,Gdk.KEY_S): s.save_run();return True
        if k in (Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            foc=s.get_focus()
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc: s.idx=i;break
            rows={}
            for i,(wd,r,c) in enumerate(s.nav): rows.setdefault(r,[]).append(i)
            for r in rows: rows[r].sort(key=lambda i:s.nav[i][2])
            r,c=s.nav[s.idx][1],s.nav[s.idx][2];row=rows[r];pos=row.index(s.idx)
            if k in (Gdk.KEY_Right,Gdk.KEY_Tab): nxt=row[(pos+1)%len(row)]
            elif k in (Gdk.KEY_Left,Gdk.KEY_ISO_Left_Tab): nxt=row[(pos-1)%len(row)]
            else:
                other=rows[sorted(rows)[(sorted(rows).index(r)+(1 if k==Gdk.KEY_Down else -1))%len(rows)]]
                nxt=min(other,key=lambda i:abs(s.nav[i][2]-c))
            s.select(nxt);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            foc=s.get_focus()
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc: s.idx=i;break
            s.nav[s.idx][0].emit("clicked");return True
        return False
    # --- run control ---
    def toggle_arm(s,*_):
        if not s.recording and not s.app.elm:
            s.set_status("Connect the dongle first - CLOSE, AUTO-DETECT, Connect, then DYNO RUN.");return
        s.recording=not s.recording
        s.arm_btn.set_label("STOP RUN" if s.recording else "ARM RUN")
        if s.recording:
            s.samples=[];s.live_buf=[]
            s.set_status("ARMED / RECORDING - launch for 0-100, or full-throttle pull in one gear for power. Tap STOP RUN at the end.")
            s.app.log("Dyno run armed, mass %d kg."%s.mass)
        else:
            summ=dyno_summary(s.samples,s.mass)
            s.set_status("STOPPED. Peak %.0f kW wheel / %.0f kW engine est, %.0f Nm, 0-100 %s, 1/4 mile %s. SAVE RUN keeps it."%(
                summ["peak_kw_wheel"],summ["peak_kw_engine"],summ["peak_nm"],
                fmt_t(summ["t_0_100"]),fmt_t(summ["t_quarter"])))
            s.app.log("Dyno stopped: peak %.0f kW wheel (%.0f hp), %.0f Nm @ %.0f rpm, 0-100 %s, 80-120 %s, 1/4 mile %s @ %s km/h."%(
                summ["peak_kw_wheel"],summ["peak_kw_wheel"]*1.341,summ["peak_nm"],summ["peak_nm_rpm"],
                fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"]),fmt_t(summ["t_quarter"]),
                ("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--"))
            s.refresh()
    def reset(s,*_):
        s.samples=[];s.live_buf=[];s.refresh()
        s.set_status("Reset. ARM RUN when ready.")
    def save_run(s,*_):
        if not s.samples:
            s.set_status("Nothing recorded yet - ARM RUN and do a pull / launch first.");return
        d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
        stamp=time.strftime("%Y%m%d-%H%M%S")
        csv_fn=os.path.join(d,"dyno-%s.csv"%stamp)
        txt_fn=os.path.join(d,"dyno-%s.txt"%stamp)
        summ=dyno_summary(s.samples,s.mass)
        try:
            with open(csv_fn,"w",newline="") as f:
                wr=csv.writer(f)
                wr.writerow(["t_s","rpm","speed_kmh","throttle_pct","maf_g_s","kw_wheel","kw_engine_est","nm_engine_est"])
                t0=s.samples[0]["t"]
                for sm in s.samples:
                    wr.writerow(["%.2f"%(sm["t"]-t0),sm.get("rpm") or "",sm.get("speed") or "",
                                 sm.get("throttle") if sm.get("throttle") is not None else "",
                                 sm.get("maf") if sm.get("maf") is not None else "",
                                 "%.1f"%(sm.get("kw") or 0),"%.1f"%engine_power_kw(sm.get("kw") or 0),
                                 "%.0f"%(sm.get("nm") or 0)])
            v=s.app.vehicle or {}
            lines=["ANONYMOUS OBD2 DYNO RUN (virtual dyno estimate, not a certified dyno)",
                   "Vehicle: %s"%vehicle_label(v),
                   "Mass used: %d kg (car + driver + fuel)"%s.mass,
                   "Peak wheel power: %.0f kW (%.0f hp) @ %.0f rpm"%(summ["peak_kw_wheel"],summ["peak_kw_wheel"]*1.341,summ["peak_rpm"]),
                   "Peak engine power est (15%% drivetrain loss): %.0f kW (%.0f hp)"%(summ["peak_kw_engine"],summ["peak_kw_engine"]*1.341),
                   "Peak torque est: %.0f Nm @ %.0f rpm"%(summ["peak_nm"],summ["peak_nm_rpm"]),
                   "MAF airflow power cross-check: %.0f kW engine est"%summ["peak_maf_kw"],
                   "0-60 km/h: %s   0-100 km/h: %s   80-120 km/h: %s"%(fmt_t(summ["t_0_60"]),fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"])),
                   "1/4 mile: %s @ %s km/h   Top speed in run: %.0f km/h   Distance: %.0f m"%(
                       fmt_t(summ["t_quarter"]),("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--",
                       summ["top_speed"],summ["distance"]),
                   "Curve (rpm: wheel kW / Nm): "+(", ".join("%d: %.0f/%.0f"%(r,kw,nm) for r,kw,nm in dyno_curve(s.samples)) or "none"),
                   "CSV: "+csv_fn]
            open(txt_fn,"w").write("\n".join(lines)+"\n")
            s.app.advanced["dyno"]="\n".join(lines)
            s.set_status("Saved "+txt_fn+" and CSV. Peak %.0f kW wheel, 0-100 %s."%(summ["peak_kw_wheel"],fmt_t(summ["t_0_100"])))
            s.app.log("Dyno run saved: "+txt_fn)
        except Exception as e:
            s.set_status("Save failed: %s"%e)
    def close_win(s,*_):
        s.closed=True;s.recording=False
        try: s.destroy()
        except Exception: pass
        try:
            s.app.dyno=None;s.app.present();s.app.select(s.app.idx)
        except Exception: pass
    # --- polling ---
    def _poll(s):
        cycle=0
        while not s.closed:
            elm=s.app.elm
            if not elm:
                time.sleep(0.4);continue
            elm.verbose=False
            try:
                rpm=pid_value(elm.cmd("010C",0.9),0x0C)
                speed=pid_value(elm.cmd("010D",0.9),0x0D)
                thr=pid_value(elm.cmd("0111",0.9),0x11)
                maf=None
                if cycle%2==0: maf=pid_value(elm.cmd("0110",0.9),0x10)
                cycle+=1
                if speed is None and rpm is None:
                    time.sleep(0.2);continue
                now=time.time()
                speed=float(speed or 0);rpm=float(rpm or 0)
                s.live_buf.append((now,speed))
                s.live_buf=[x for x in s.live_buf if now-x[0]<=2.5]
                # power from speed change over ~1 s window (integer km/h
                # PID is too coarse sample-to-sample)
                kw=0.0
                old=None
                for t0,v0 in s.live_buf:
                    if now-t0>=0.8: old=(t0,v0)
                if old and now-old[0]>=0.5:
                    kw=wheel_power_kw(s.mass,old[1],speed,now-old[0])
                    kw=max(0.0,min(700.0,kw))
                nm=torque_nm(engine_power_kw(kw),rpm)
                s.cur={"rpm":rpm,"speed":speed,"throttle":thr,"maf":maf,"kw":kw,"nm":nm}
                if s.recording:
                    s.samples.append({"t":now,"rpm":rpm,"speed":speed,
                                      "throttle":thr,"maf":maf,"kw":kw,"nm":nm})
                GLib.idle_add(s.refresh)
            except Exception:
                time.sleep(0.3)
    def refresh(s):
        c=s.cur
        def big(key,text):
            s.read[key].set_markup("<span size='32000' weight='bold'>%s</span>"%text)
        big("speed","%.0f"%c["speed"]);big("rpm","%.0f"%c["rpm"])
        big("kw","%.0f kW"%c["kw"]);big("eng","%.0f kW"%engine_power_kw(c["kw"]))
        big("nm","%.0f Nm"%c["nm"])
        big("thr",("%.0f%%"%c["throttle"]) if c["throttle"] is not None else "--")
        if s.samples:
            summ=dyno_summary(s.samples,s.mass)
            s.timers.set_text("0-60 %s   0-100 %s   80-120 %s   1/4 mile %s @ %s km/h   distance %.0f m   PEAK %.0f kW wheel / %.0f Nm"%(
                fmt_t(summ["t_0_60"]),fmt_t(summ["t_0_100"]),fmt_t(summ["t_80_120"]),
                fmt_t(summ["t_quarter"]),("%.0f"%summ["trap_kmh"]) if summ["trap_kmh"] else "--",
                summ["distance"],summ["peak_kw_wheel"],summ["peak_nm"]))
        s.graph.queue_draw()
        return False
    def draw_curve(s,widget,cr):
        w=widget.get_allocated_width();h=widget.get_allocated_height()
        cr.set_source_rgb(0.02,0.06,0.04);cr.paint()
        cr.set_source_rgb(0.1,0.76,0.49);cr.set_line_width(1)
        for i in range(1,4):
            cr.move_to(0,h*i/4);cr.line_to(w,h*i/4);cr.stroke()
            cr.move_to(w*i/4,0);cr.line_to(w*i/4,h);cr.stroke()
        cr.set_source_rgb(0.85,1,0.9);cr.select_font_face("Sans",0,1);cr.set_font_size(15)
        curve=dyno_curve(s.samples)
        if len(curve)<2:
            cr.move_to(12,24)
            cr.show_text("DYNO CURVE: power (yellow) + torque (green) vs RPM - ARM RUN, full-throttle pull")
            return False
        rmin=min(r for r,_,_ in curve);rmax=max(r for r,_,_ in curve)
        kmax=max(kw for _,kw,_ in curve)*1.15 or 1
        nmax=max(nm for _,_,nm in curve)*1.15 or 1
        def xy(rpm,val,vmax):
            x=50+(w-70)*(rpm-rmin)/max(1,(rmax-rmin))
            y=h-30-(h-60)*val/vmax
            return x,y
        for idx,vmax,rgb in ((1,kmax,(1,0.84,0.04)),(2,nmax,(0.1,0.9,0.5))):
            cr.set_source_rgb(*rgb);cr.set_line_width(3)
            for i,pt in enumerate(curve):
                x,y=xy(pt[0],pt[idx],vmax)
                if i==0: cr.move_to(x,y)
                else: cr.line_to(x,y)
            cr.stroke()
            for pt in curve:
                x,y=xy(pt[0],pt[idx],vmax)
                cr.arc(x,y,4,0,6.283);cr.fill()
        cr.set_source_rgb(0.85,1,0.9);cr.set_font_size(14)
        cr.move_to(10,18)
        cr.show_text("POWER kW wheel (yellow, max %.0f)   TORQUE Nm est (green, max %.0f)   RPM %d-%d"%(
            kmax/1.15,nmax/1.15,rmin,rmax))
        cr.move_to(50,h-8);cr.show_text("%d rpm"%rmin)
        cr.move_to(max(50,w-110),h-8);cr.show_text("%d rpm"%rmax)
        return False


def baud_const(b):
    return getattr(termios,"B%d"%b,termios.B38400) if termios else 0

class SerialT:
    def __init__(s,port,baud=38400):
        s.port=port;s.baud=baud
        s.fd=os.open(port,os.O_RDWR|os.O_NOCTTY|os.O_NONBLOCK)
        if termios:
            a=termios.tcgetattr(s.fd); tty.setraw(s.fd)
            sp=baud_const(baud); a[4]=sp;a[5]=sp
            a[2]=a[2]|termios.CLOCAL|termios.CREAD
            a[2]=a[2]&~termios.PARENB&~termios.CSTOPB&~termios.CSIZE|termios.CS8
            termios.tcsetattr(s.fd,termios.TCSANOW,a); termios.tcflush(s.fd,termios.TCIOFLUSH)
    def write(s,d): os.write(s.fd,d)
    def flush(s):
        try:
            if termios: termios.tcflush(s.fd,termios.TCIOFLUSH)
        except Exception: pass
    def read(s,t=2.0):
        end=time.time()+t;out=b""
        while time.time()<end:
            try:
                c=os.read(s.fd,4096)
                if c:
                    out+=c
                    if b">" in out: break
            except BlockingIOError: time.sleep(0.03)
            except OSError: break
        return out.decode(errors="ignore")
    def close(s):
        try: os.close(s.fd)
        except Exception: pass

class TcpT:
    def __init__(s,host,port):
        s.sock=socket.create_connection((host,port),timeout=3);s.sock.settimeout(0.2)
    def write(s,d): s.sock.sendall(d)
    def flush(s):
        try:
            s.sock.settimeout(0.05)
            while s.sock.recv(4096): pass
        except Exception: pass
        try: s.sock.settimeout(0.2)
        except Exception: pass
    def read(s,t=2.0):
        end=time.time()+t;out=b""
        while time.time()<end:
            try:
                c=s.sock.recv(4096)
                if c:
                    out+=c
                    if b">" in out: break
            except socket.timeout: pass
            except OSError: break
        return out.decode(errors="ignore")
    def close(s):
        try: s.sock.close()
        except Exception: pass

class BleT:
    """BLE ELM (FFF0/FFE0 style) via bleak when installed."""
    def __init__(s,addr):
        import asyncio
        from bleak import BleakClient
        s.asyncio=asyncio;s.loop=asyncio.new_event_loop();s.buf=b"";s.addr=addr
        async def setup():
            s.client=BleakClient(addr); await s.client.connect()
            s.wchar=None;s.rchar=None
            for svc in s.client.services:
                for ch in svc.characteristics:
                    u=ch.uuid.lower()
                    if "write" in ch.properties and s.wchar is None: s.wchar=ch.uuid
                    if ("notify" in ch.properties or "read" in ch.properties) and s.rchar is None: s.rchar=ch.uuid
                    if u.endswith("fff2") or u.endswith("ffe1"): s.wchar=ch.uuid
                    if u.endswith("fff1") or u.endswith("ffe1"): s.rchar=ch.uuid
            if s.rchar:
                try: await s.client.start_notify(s.rchar,lambda h,d: setattr(s,"buf",s.buf+bytes(d)))
                except Exception: pass
        s.loop.run_until_complete(setup())
        if not s.wchar: raise RuntimeError("BLE dongle found but no writable characteristic")
    def flush(s): s.buf=b""
    def write(s,d):
        s.loop.run_until_complete(s.client.write_gatt_char(s.wchar,d,response=False))
    def read(s,t=2.0):
        end=time.time()+t
        while time.time()<end and b">" not in s.buf:
            s.loop.run_until_complete(s.asyncio.sleep(0.05))
        out=s.buf.decode(errors="ignore");s.buf=b"";return out
    def close(s):
        try: s.loop.run_until_complete(s.client.disconnect())
        except Exception: pass

class Elm:
    """One ELM session: prompt-wait commands, TX/RX raw log, ECU probe."""
    def __init__(s,t,log=None):
        s.t=t;s.lock=threading.Lock();s.log=log;s.verbose=True
        s.banner="";s.proto=None;s.protocol_desc="";s.ecu_ok=False;s.last_error=None
    def _log(s,m):
        if s.log and s.verbose:
            try: s.log(m)
            except Exception: pass
    def flush(s):
        try: s.t.flush()
        except Exception:
            try: s.t.read(0.3)
            except Exception: pass
    def cmd(s,c,wait=2.0):
        with s.lock:
            start=time.time()
            s.t.write((c+"\r").encode()); r=s.t.read(wait)
            while ">" not in r and "SEARCHING" in strip_ansi(r).upper() \
                    and time.time()-start<max(wait,10.0):
                more=s.t.read(2.0)
                if not more: break
                r+=more
            raw=" ".join(strip_ansi(r).replace("\r"," ").split())
            s._log("TX %s  RX %s"%(c,raw[:220] if raw else "(no reply / timeout)"))
            s.last_error=elm_error(r)
            return r
    def probe_ecu(s,wait=10.0):
        r=s.cmd("0100",wait)
        s.ecu_ok=pid_bytes(r,1,0x00) is not None
        return s.ecu_ok,r
    def init(s,proto,fallback=True):
        s.flush(); time.sleep(0.2); s.flush()
        r=s.cmd("ATZ",4)
        for ln in strip_ansi(r).replace("\r","\n").splitlines():
            if "ELM" in ln.upper(): s.banner=ln.strip().lstrip(">").strip()
        for c in ("ATE0","ATL0","ATS1","ATH0","ATAT1","ATST96"):
            s.cmd(c,2)
        s.cmd("ATSP"+proto,3); s.proto=proto
        ok,resp=s.probe_ecu(10.0)
        if not ok and fallback and proto!="0":
            s._log("No ECU reply on protocol %s (%s) - retrying ATSP0 auto search..."
                   %(proto,elm_error(resp) or "timeout"))
            s.cmd("ATSP0",3); s.proto="0"
            ok,resp=s.probe_ecu(10.0)
        dp=elm_clean_lines(s.cmd("ATDP",2),"ATDP")
        s.protocol_desc=dp[0] if dp else ""
        dpn=elm_clean_lines(s.cmd("ATDPN",2),"ATDPN")
        if ok and dpn and dpn[0].strip()[:1].isdigit():
            s.proto=dpn[0].strip()[0]
        s._log("Protocol: %s (%s)  ECU 0100: %s"
               %(s.proto,s.protocol_desc or "?", "answered" if ok else "NO REPLY"))
        return {"banner":s.banner,"ecu_ok":ok,"proto":s.proto,
                "desc":s.protocol_desc,"error":elm_error(resp)}
    def close(s):
        try: s.t.close()
        except Exception: pass

def probe_serial(port):
    for b in BAUDS:
        try:
            t=SerialT(port,b); t.write(b"ATZ\r"); r=t.read(1.6)
            if any(k in r.upper() for k in ("ELM","OBD","V1.","V2.")):
                banner=[ln.strip() for ln in strip_ansi(r).replace("\r","\n").splitlines()
                        if "ELM" in ln.upper()]
                return (port,b,banner[0].lstrip(">").strip() if banner else "ELM")
            t.close()
        except Exception: continue
    return None

def usb_ports():
    ports=[]
    for pat in ("/dev/serial/by-id/*","/dev/ttyUSB*","/dev/ttyACM*","/dev/rfcomm*","/dev/ttyAMA*"):
        for p in sorted(glob.glob(pat)):
            rp=os.path.realpath(p)
            if rp not in ports and os.access(rp,os.R_OK|os.W_OK): ports.append(rp)
            elif rp not in ports: ports.append(rp)  # still list; connect error will explain perms
    return ports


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

BT_MAC_FILE=os.path.expanduser("~/.config/anonymous-obd2/bluetooth-dongle.txt")
def remembered_mac():
    try:
        m=open(BT_MAC_FILE).read().splitlines()[0].strip().upper()
        return m if re.fullmatch(r"[0-9A-F:]{17}",m) else None
    except Exception:
        return None
def remembered_proto():
    try:
        lines=open(BT_MAC_FILE).read().splitlines()
        if len(lines)>1 and lines[1].strip()[:1] in "0123456789A":
            return lines[1].strip()[0]
    except Exception:
        pass
    return None
def remember_mac(mac,proto=None):
    try:
        if proto is None: proto=remembered_proto()
        os.makedirs(os.path.dirname(BT_MAC_FILE),exist_ok=True)
        open(BT_MAC_FILE,"w").write(mac.upper()+"\n"+((proto+"\n") if proto else ""))
    except Exception:
        pass
def clean_bt_name(mac,name):
    name=(name or "").strip()
    if not name or name.upper()==mac.upper() or name.upper()==mac.upper().replace(":","-"):
        return "unnamed"
    return name
def parse_bt_lines(out,devs):
    for line in (out or "").splitlines():
        line=re.sub(r"\x1b\[[0-9;]*m","",line)
        m=re.search(r"Device\s+([0-9A-F:]{17})\s+(.*)",line.strip(),re.I) or \
          re.match(r"\s*([0-9A-F:]{17})\s+(.*)",line,re.I)
        if m:
            mac=m.group(1).upper(); name=clean_bt_name(mac,m.group(2))
            if mac not in devs or (devs[mac]=="unnamed" and name!="unnamed"):
                devs[mac]=name
    return devs
def bt_devices(scan=True, log=None, rounds=2, seconds=12):
    devs={}
    bt_wake()
    have, powered, info = bt_adapter_ok()
    if log:
        log("Bluetooth adapter: %s powered: %s" % ("found" if have else "NOT FOUND", "yes" if powered else "no"))
    if scan and have:
        for rnd in range(1,rounds+1):
            if log: log("Scanning classic Bluetooth (BR/EDR) round %d/%d, %ds - dongle light flashing, ignition ON, phone Bluetooth OFF..."%(rnd,rounds,seconds))
            # bredr transport first (classic ELM327); plain scan fallback.
            for args in (["bluetoothctl","--timeout",str(seconds),"scan","bredr"],
                         ["bluetoothctl","--timeout",str(seconds),"scan","on"]):
                try:
                    o=subprocess.run(args,timeout=seconds+8,capture_output=True,text=True)
                    parse_bt_lines(o.stdout+o.stderr,devs)
                    if "Invalid" not in (o.stdout+o.stderr) and "unknown" not in (o.stdout+o.stderr).lower():
                        break
                except Exception as e:
                    if log: log("scan error: %s"%e)
            try:
                o=subprocess.run(["bluetoothctl","devices"],timeout=5,capture_output=True,text=True)
                parse_bt_lines(o.stdout,devs)
            except Exception:
                pass
            if log: log("Round %d seen so far: %d device(s)"%(rnd,len(devs)))
            if any(looks_obd(n) for n in devs.values()):
                break
        try:
            o=subprocess.run(["hcitool","scan","--length","8"],timeout=20,capture_output=True,text=True)
            parse_bt_lines(o.stdout,devs)
        except Exception:
            pass
    else:
        try:
            o=subprocess.run(["bluetoothctl","devices"],timeout=5,capture_output=True,text=True)
            parse_bt_lines(o.stdout,devs)
        except Exception:
            pass
    out=sorted(devs.items())
    if log:
        if out:
            for mac,name in out: log("Seen: %s  %s"%(name,mac))
        else:
            log("Bluetooth devices seen: none")
    return out

def looks_obd(name):
    return any(k in (name or "").upper() for k in ("OBD","ELM","HH","V-LINK","VLINK","VGATE","ICAR","OBDLINK",
        "KONNWEI","SCAN","DIAG","CARISTA","FIXD","LELINK","VEEPEAK","BAFX","PANLONG","ANCEL","XTOOL","VIDENT","OBDII"))
def rank_candidates(devs,remembered=None):
    def score(d):
        mac,name=d
        if remembered and mac.upper()==remembered.upper(): return 0
        if looks_obd(name): return 1
        if name=="unnamed": return 2
        return 3
    return sorted(devs,key=lambda d:(score(d),d[1].upper(),d[0]))

# ---------- vehicle catalogue (legal generic, no proprietary maker data) ----------
def load_vehicles():
    paths=[os.path.expanduser("~/.local/share/anonymous-obd2/vehicles.json"),
           "/usr/share/anonymous-obd2/vehicles.json",
           os.path.join(os.path.dirname(os.path.abspath(__file__)),"vehicles-1.1.8.json")]
    for fp in paths:
        try:
            d=json.load(open(fp))
            if d.get("makes"): return d
        except Exception: pass
    return {"makes":{"Holden":{"protocol_hint":"Auto first.","models":[{"model":"Commodore","from":1978,"to":2020}]},
                     "Toyota":{"protocol_hint":"Auto first.","models":[{"model":"Corolla","from":1966,"to":2027}]}}}
VEHICLES=load_vehicles()
def proto_for(make,year):
    """Return (index into PROTOS, note). Auto is always safe; this is only a hint."""
    m=(make or "").lower()
    try: y=int(year)
    except Exception: y=0
    if y and y<1996: return 0,"Pre-1996: may not be OBD2 at all - maker connector/tool may be needed. Trying Auto."
    if any(x in m for x in ("hino","fuso","scania","volvo trucks","man","daf","iveco","kenworth","freightliner","peterbilt","mack","international","ud trucks")):
        return 10,"Heavy truck hint: SAE J1939. If no reply, switch protocol to 0 Auto and retry."
    if y and y<2004:
        if any(x in m for x in ("holden","chevrolet","gmc","cadillac","dodge","jeep","chrysler")):
            return 2,"Hint J1850 VPW (GM/Mopar era). Clone dongles often lack VPW - hardware limit. Auto also worth a try."
        if "ford" in m: return 1,"Hint J1850 PWM (Ford era). Auto also worth a try."
        if any(x in m for x in ("volkswagen","audi","skoda","seat","porsche","bmw","mercedes","peugeot","citroen","renault","fiat","alfa","volvo","opel","vauxhall")):
            return 5,"Hint KWP fast (Euro era). Auto also worth a try."
        return 3,"Hint ISO 9141-2 (Jap/Korean era). Auto also worth a try."
    if y and y<2008: return 0,"2004-2007 changeover years: Auto (CAN/KWP both possible)."
    return 6,"Hint CAN 11/500 (2008+ standard). Auto also works."

def apply_typing(text,pos,ch):
    pos=max(0,min(pos,len(text))); return text[:pos]+ch+text[pos:],pos+len(ch)
def apply_backspace(text,pos):
    pos=max(0,min(pos,len(text)))
    if pos==0: return text,0
    return text[:pos-1]+text[pos:],pos-1

class VehiclePicker(Gtk.Window):
    """Type make/model, pick year, system lists models for that make+year. Fullscreen, keys work."""
    def __init__(s,app):
        super().__init__(title="ANONYMOUS OBD2 - Pick Vehicle")
        s.app=app;app.picker=s;s.typing=0;s._setting=False;s.set_decorated(False);s.fullscreen();s.set_transient_for(app);s.set_modal(True);s.set_keep_above(True)
        box=Gtk.Box(orientation=1,spacing=8);box.set_border_width(16);s.add(box)
        total=sum(len(v.get("models",[])) for v in VEHICLES["makes"].values())
        box.pack_start(Gtk.Label(label="SCAN BY VEHICLE  -  type make / model, pick year  (%d makes, %d models in catalogue)"%(len(VEHICLES["makes"]),total)),False,False,2)
        row=Gtk.Box(spacing=8);box.pack_start(row,False,False,2)
        row.pack_start(Gtk.Label(label="MAKE:"),False,False,0)
        s.make_e=Gtk.Entry();s.make_e.set_placeholder_text("type make e.g. Holden / Toyota / Ford")
        s.make_e.connect("changed",lambda *_:None if s._setting else s.refresh());row.pack_start(s.make_e,True,True,0)
        row.pack_start(Gtk.Label(label="YEAR:"),False,False,0)
        s.year_c=Gtk.ComboBoxText();s.year_c.append_text("Any year")
        for y in range(2027,1979,-1): s.year_c.append_text(str(y))
        s.year_c.set_active(0);s.year_c.connect("changed",lambda *_:s.refresh());row.pack_start(s.year_c,False,False,0)
        row.pack_start(Gtk.Label(label="MODEL:"),False,False,0)
        s.model_e=Gtk.Entry();s.model_e.set_placeholder_text("type model e.g. Commodore / Tiida / Hilux")
        s.model_e.connect("changed",lambda *_:None if s._setting else s.refresh_models());row.pack_start(s.model_e,True,True,0)
        panes=Gtk.Box(spacing=8);box.pack_start(panes,True,True,0)
        s.make_store=Gtk.ListStore(str);s.make_tv=Gtk.TreeView(model=s.make_store)
        s.make_tv.append_column(Gtk.TreeViewColumn("Make",Gtk.CellRendererText(),text=0))
        s.make_tv.get_selection().connect("changed",s.on_make)
        sw=Gtk.ScrolledWindow();sw.add(s.make_tv);panes.pack_start(sw,True,True,0)
        s.model_store=Gtk.ListStore(str,str);s.model_tv=Gtk.TreeView(model=s.model_store)
        s.model_tv.append_column(Gtk.TreeViewColumn("Model",Gtk.CellRendererText(),text=0))
        s.model_tv.append_column(Gtk.TreeViewColumn("Years",Gtk.CellRendererText(),text=1))
        s.model_tv.get_selection().connect("changed",s.on_model)
        s.model_tv.connect("row-activated",lambda *_:s.scan())
        sw2=Gtk.ScrolledWindow();sw2.add(s.model_tv);panes.pack_start(sw2,True,True,0)
        s.detail=Gtk.Label(label="Pick a make, then a model. Not listed? Type it in and tap SCAN TYPED VEHICLE - it gets saved.")
        s.detail.set_line_wrap(True);box.pack_start(s.detail,False,False,2)
        brow=Gtk.Box(spacing=8);box.pack_start(brow,False,False,2)
        s.buttons=[]
        for label,fn in [("SCAN THIS VEHICLE",lambda *_:s.scan()),("SCAN TYPED VEHICLE",lambda *_:s.scan(typed=True)),
                         ("PREVIOUS VEHICLE",lambda *_:s.previous()),("BACK",lambda *_:s.close())]:
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.buttons.append(b);brow.pack_start(b,True,True,0)
        s.typeline=Gtk.Label(label="Typing in: MAKE");box.pack_start(s.typeline,False,False,0)
        box.pack_start(Gtk.Label(label="Type make/model  -  Arrows move  -  Enter select/scan  -  Backspace back (empty box)  -  Esc back  -  Super desktop"),False,False,0)
        s.focusables=[s.make_e,s.year_c,s.model_e,s.make_tv,s.model_tv]+s.buttons
        for i,wd in enumerate(s.focusables):
            wd.set_can_focus(True)
            for sub in [wd]+(wd.get_children() if isinstance(wd,Gtk.Container) else []):
                sub.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            if isinstance(wd,Gtk.Button):
                wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        for i,ent in ((0,s.make_e),(2,s.model_e)):
            ent.connect("button-press-event",lambda w,e,i=i:(s.select(i),False)[1])
        s.connect("key-press-event",s.key);s.refresh();s.show_all();s.fullscreen();s.present();s.idx=0;s.select(0)
        for ms in (300,900,1800):
            GLib.timeout_add(ms,lambda:(s.present(),s.select(s.idx),False)[2])
    def year(s):
        t=s.year_c.get_active_text() or "Any year"
        return None if t=="Any year" else int(t)
    def refresh(s):
        q=s.make_e.get_text().strip().lower();y=s.year()
        s.make_store.clear()
        for make in sorted(VEHICLES["makes"]):
            if q and q not in make.lower():
                # also keep makes that have a matching model typed in model box
                mq=s.model_e.get_text().strip().lower()
                if not mq or not any(mq in m["model"].lower() for m in VEHICLES["makes"][make]["models"]): continue
            s.make_store.append([make])
        s.refresh_models()
    def selected_make(s):
        model,it=s.make_tv.get_selection().get_selected()
        if it: return model[it][0]
        q=s.make_e.get_text().strip()
        for make in VEHICLES["makes"]:
            if make.lower()==q.lower(): return make
        return q or None
    def on_make(s,*_):
        make=s.selected_make()
        if make and s.make_e.get_text()!=make:
            s._setting=True;s.make_e.set_text(make);s.make_e.set_position(-1);s._setting=False
        s.refresh_models()
    def refresh_models(s):
        make=s.selected_make();y=s.year();mq=s.model_e.get_text().strip().lower()
        s.model_store.clear()
        if not make or make not in VEHICLES["makes"]:
            # search models across all makes when typing a model first
            if mq:
                for mk in sorted(VEHICLES["makes"]):
                    for m in VEHICLES["makes"][mk]["models"]:
                        if mq in m["model"].lower() and (not y or m["from"]<=y<=m["to"]):
                            s.model_store.append(["%s %s"%(mk,m["model"]),"%d-%d"%(m["from"],m["to"])])
            return
        for m in VEHICLES["makes"][make]["models"]:
            if y and not (m["from"]<=y<=m["to"]): continue
            if mq and mq not in m["model"].lower(): continue
            s.model_store.append([m["model"],"%d-%d"%(m["from"],m["to"])])
    def on_model(s,*_):
        model,it=s.model_tv.get_selection().get_selected()
        if not it: return
        make=s.selected_make();name=model[it][0];y=s.year() or ""
        hint=VEHICLES["makes"].get(make,{}).get("protocol_hint","Auto first.") if make in VEHICLES["makes"] else ""
        idx,note=proto_for(make,y or 0)
        s.detail.set_text("%s %s %s  -  %s  %s"%(y,make or "",name,hint,note))
    def chosen(s,typed=False):
        y=s.year()
        if typed:
            make=s.make_e.get_text().strip() or "Custom"
            model=s.model_e.get_text().strip() or "Vehicle"
            return make,model,y
        model,it=s.model_tv.get_selection().get_selected()
        if it:
            name=model[it][0];make=s.selected_make()
            if make not in VEHICLES["makes"] and " " in name:
                # cross-make search row "Make Model"
                for mk in VEHICLES["makes"]:
                    if name.startswith(mk+" "): return mk,name[len(mk)+1:],y
            return make,name,y
        return s.chosen(typed=True)
    def previous(s):
        try:
            prev=json.load(open(os.path.expanduser("~/.config/anonymous-obd2/previous-vehicles.json")))
            if prev:
                v=prev[-1];s.make_e.set_text(v.get("make",""));s.model_e.set_text(v.get("model",""))
                if v.get("year"):
                    vals=[r[0] for r in s.year_c.get_model()]
                    if str(v["year"]) in vals: s.year_c.set_active(vals.index(str(v["year"])))
                s.detail.set_text("Previous: %s %s %s - tap SCAN THIS VEHICLE"%(v.get("year",""),v.get("make",""),v.get("model","")))
                s.refresh();return
        except Exception: pass
        s.detail.set_text("No previous vehicle saved yet.")
    def scan(s,typed=False):
        make,model,y=s.chosen(typed)
        if not make or not model:
            s.detail.set_text("Type or pick a make and model first.");return
        s.app.set_vehicle(make,model,y);s.close();s.app.scan_vehicle()
    def select(s,i,focus=True):
        s.idx=i%len(s.focusables)
        if s.idx in (0,2): s.typing=s.idx
        s.show_typing()
        for j,wd in enumerate(s.focusables):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
            if isinstance(wd,Gtk.ComboBox):
                ch=wd.get_child()
                if ch:
                    cctx=ch.get_style_context()
                    if j==s.idx: cctx.add_class("sel")
                    else: cctx.remove_class("sel")
        if focus: s.focusables[s.idx].grab_focus()
    def entry(s): return s.make_e if s.typing==0 else s.model_e
    def show_typing(s):
        try:
            ent=s.entry();name="MAKE" if s.typing==0 else "MODEL"
            s.typeline.set_text("Typing in: %s   '%s'   (click a box or arrow to it, then type)"%(name,ent.get_text()))
        except Exception: pass
    def type_char(s,ch):
        ent=s.entry();text,pos=apply_typing(ent.get_text(),ent.get_position(),ch)
        s._setting=True;ent.set_text(text);ent.set_position(pos);s._setting=False
        if s.typing==0: s.refresh()
        else: s.refresh_models()
        s.show_typing()
    def back_char(s):
        ent=s.entry()
        if not ent.get_text(): return False
        text,pos=apply_backspace(ent.get_text(),ent.get_position())
        s._setting=True;ent.set_text(text);ent.set_position(pos);s._setting=False
        if s.typing==0: s.refresh()
        else: s.refresh_models()
        s.show_typing();return True
    def close(s):
        s.app.picker=None;s.destroy();s.app.present();s.app.fullscreen()
        GLib.timeout_add(150,lambda:(s.app.select(s.app.idx),False)[1])
    def key(s,w,e):
        # Vehicle picker open but this window got the key (focus race):
        # forward it so typing/arrows still land in the picker.
        if getattr(s,"picker",None) is not None:
            try: return s.picker.key(w,e)
            except Exception: s.picker=None
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        foc=s.get_focus()
        # sync with real focus, incl. combo child widgets
        for i,wd in enumerate(s.focusables):
            if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                s.idx=i;break
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9): s.iconify();return True
        if k==Gdk.KEY_Escape: s.close();return True
        if k==Gdk.KEY_BackSpace:
            if s.back_char(): return True  # delete a letter from make/model
            s.close();return True
        if k in (Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            cur_wd=s.focusables[s.idx]
            if isinstance(cur_wd,Gtk.TreeView) and k in (Gdk.KEY_Up,Gdk.KEY_Down):
                return False  # move in the list, highlight stays on the list
            if isinstance(foc,Gtk.Entry) and k in (Gdk.KEY_Left,Gdk.KEY_Right) and foc.get_text():
                pos=foc.get_position()
                if (k==Gdk.KEY_Left and pos>0) or (k==Gdk.KEY_Right and pos<len(foc.get_text())):
                    return False  # move cursor in typed text; at the edge, arrows move on
            step=1 if k in (Gdk.KEY_Down,Gdk.KEY_Right,Gdk.KEY_Tab) else -1
            s.select(s.idx+step);return True
        # TYPING: printable keys go into MAKE/MODEL even if Gtk focus is
        # lost (button/list/behind-window had it) - this was the bug.
        ch=getattr(e,"string","") or ""
        if len(ch)==1 and ord(ch)>=32 and not (e.state&(Gdk.ModifierType.CONTROL_MASK|Gdk.ModifierType.MOD1_MASK)):
            if ch==" " and s.idx not in (0,2):
                pass  # space activates a selected button below
            else:
                if s.idx not in (0,2): s.select(s.typing)
                s.type_char(ch);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            wd=s.focusables[s.idx]
            if isinstance(wd,Gtk.Button): wd.emit("clicked");return True
            if isinstance(wd,Gtk.ComboBox): wd.popup();return True
            if k!=Gdk.KEY_space: s.scan();return True
        return False

class App(Gtk.Window):
    def __init__(s):
        super().__init__(title="ANONYMOUS OBD2 POWERHOUSE 1.4.8")
        s.elm=None;s.elm_port=None;s.found=[];s.live=False;s.vehicle=None;s.pending_scan=False;s.picker=None
        s.history={};s.graph_pid='RPM';s.recording=False;s.record_file=None;s.supported=None;s.advanced={};s.dyno=None
        css=Gtk.CssProvider();css.load_from_data(b"""
        window{background:#050807} button{background:#102018;color:#eafff0;border:4px solid #19c37d;
        border-radius:14px;font-size:17px;padding:12px} button:hover{background:#17402a}
        entry,combobox{background:#0b1510;color:#eafff0;font-size:16px}
        label{color:#d8ffe6;font-size:16px} textview{background:#07100b;color:#b9ffd2;font-size:15px}
        treeview{background:#07100b;color:#eafff0;font-size:16px} button:focus,combobox:focus{background:#7a1010;border:4px solid #ffd60a}
        button.sel,combobox.sel,entry.sel{background:#7a1010;border:4px solid #ffd60a;color:#ffffff}
        button.sel label{color:#ffd60a} combobox.sel entry,combobox.sel button{background:#7a1010;color:#ffffff}
        treeview.sel{background:#7a1010;color:#ffffff}
        button.mainmenu{background:#8f1111;border:4px solid #ffd60a;color:#ffffff;font-size:20px;font-weight:bold}
        button.mainmenu label{color:#ffffff}
        button.mainmenu.sel{background:#c01616;border:4px solid #ffffff}""")
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(),css,600)
        s.set_decorated(False);s.fullscreen()
        box=Gtk.Box(orientation=1,spacing=6);s.add(box)
        title=Gtk.Label(label="ANONYMOUS OBD2 POWERHOUSE 1.4.8  —  MAIN MENU button / Esc / Backspace = back to main menu  •  Arrows move  •  Enter select  •  Super desktop")
        box.pack_start(title,False,False,4)
        s.nav=[]  # (widget,row,col)
        r1=Gtk.Box(spacing=6);box.pack_start(r1,False,False,2)
        mb=Gtk.Button(label="\u25c0 MAIN MENU");mb.connect("clicked",lambda *_:s.back_to_main())
        mb.set_can_focus(True);mb.get_style_context().add_class("mainmenu")
        mb.set_size_request(190,-1);s.nav.append((mb,0,0));r1.pack_start(mb,False,False,0)
        s.port=Gtk.ComboBoxText();s.port.set_entry_text_column(0)
        for p in usb_ports()+["tcp://192.168.0.10:35000"]: s.port.append_text(p)
        s.port.set_active(0);s.port.set_can_focus(True);s.nav.append((s.port,0,1));r1.pack_start(s.port,True,True,0)
        s.proto=Gtk.ComboBoxText()
        for p in PROTOS: s.proto.append_text(p)
        s.proto.set_active(0);s.proto.set_can_focus(True);s.nav.append((s.proto,0,2));r1.pack_start(s.proto,True,True,0)
        for ci,(label,fn) in enumerate([("AUTO-DETECT",s.autodetect),("Connect",s.connect_dongle),("Bluetooth Pair",s.bt_pair)]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,0,3+ci));r1.pack_start(b,True,True,0)
        r2=Gtk.Box(spacing=6);box.pack_start(r2,False,False,2)
        for ci,(label,fn) in enumerate([("MAIN MENU",lambda *_:s.back_to_main()),("VEHICLE",lambda *_:s.open_vehicle()),("Live Data",s.toggle_live),("Read Codes",lambda *_:s.codes()),
                         ("Freeze Frame",lambda *_:s.freeze()),("VIN / Info",lambda *_:s.vin()),
                         ("Clear Codes",s.clear),("Save Report",lambda *_:s.save())]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,1,ci));r2.pack_start(b,True,True,0)
        r3=Gtk.Box(spacing=6);box.pack_start(r3,False,False,2)
        s.graph_btn=None;s.record_btn=None
        for ci,(label,fn) in enumerate([("READINESS",lambda *_:s.advanced_run("readiness")),
                         ("MODE 06 TESTS",lambda *_:s.advanced_run("mode06")),
                         ("O2 TESTS",lambda *_:s.advanced_run("o2")),
                         ("GRAPH: RPM",s.cycle_graph),("RECORD CSV",s.toggle_record),
                         ("SUPPORTED PIDs",lambda *_:s.advanced_run("supported"))]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            if label.startswith("GRAPH"): s.graph_btn=b
            if label=="RECORD CSV": s.record_btn=b
            s.nav.append((b,2,ci));r3.pack_start(b,True,True,0)
        r4=Gtk.Box(spacing=6);box.pack_start(r4,False,False,2)
        for ci,(label,fn) in enumerate([("DYNO RUN",lambda *_:s.open_dyno("dyno")),
                         ("0-100 TIMER",lambda *_:s.open_dyno("timer")),
                         ("DYNO HELP",s.dyno_help)]):
            b=Gtk.Button(label=label);b.connect("clicked",fn);b.set_can_focus(True)
            s.nav.append((b,3,ci));r4.pack_start(b,True,True,0)
        s.status=Gtk.Label(label="Plug USB cable in, or power Bluetooth/Wi-Fi dongle + ignition ON, then AUTO-DETECT.")
        s.status.set_line_wrap(True);box.pack_start(s.status,False,False,2)
        panes=Gtk.Box(spacing=6);box.pack_start(panes,True,True,0)
        s.store=Gtk.ListStore(str,str,str,str,str)
        tv=Gtk.TreeView(model=s.store);tv.set_can_focus(False)
        for i,t in enumerate(("Live PID","Value","Min","Max","Avg")):
            tv.append_column(Gtk.TreeViewColumn(t,Gtk.CellRendererText(),text=i))
        tv.get_selection().connect("changed",s.on_pid_row)
        sw=Gtk.ScrolledWindow();sw.add(tv);panes.pack_start(sw,True,True,0)
        gbox=Gtk.Box(orientation=1,spacing=2);panes.pack_start(gbox,True,True,0)
        s.graph_label=Gtk.Label(label="GRAPH: RPM  (tap a PID row, or GRAPH button to cycle)")
        s.graph_label.set_line_wrap(True);gbox.pack_start(s.graph_label,False,False,0)
        s.graph=Gtk.DrawingArea();s.graph.set_size_request(320,220)
        s.graph.connect("draw",s.draw_graph);gbox.pack_start(s.graph,True,True,0)
        s.logv=Gtk.TextView();s.logv.set_editable(False);s.logv.set_can_focus(False)
        sw2=Gtk.ScrolledWindow();sw2.set_size_request(-1,150);sw2.add(s.logv);box.pack_start(sw2,False,False,0)
        s.connect("key-press-event",s.key)
        for i,(wd,r,c) in enumerate(s.nav):
            # connect to the widget AND its children (combo entry/button) so
            # arrows are caught before GtkEntry/GtkButton defaults swallow them
            for sub in [wd]+(wd.get_children() if isinstance(wd,Gtk.Container) else []):
                sub.connect("key-press-event",s.key)
            wd.connect("focus-in-event",lambda w,e,i=i:s.select(i,False))
            if isinstance(wd,Gtk.Button):
                wd.connect("enter-notify-event",lambda w,e,i=i:s.select(i,False))
        s.show_all();s.fullscreen();s.present();s.idx=3;s.select(3)
        try: Gtk.key_snooper_install(s._snoop,None)
        except Exception: pass
        GLib.timeout_add(300,lambda:(s.present(),s.select(s.idx),False)[2])
        GLib.timeout_add(1500,lambda:(s.select(s.idx,False),False)[1])
        GLib.timeout_add(2000,s._refocus)
        s.log("POWERHOUSE 1.4.8 ready - Bluetooth Pair for the HH dongle, or AUTO-DETECT.")
        if "--vehicle" in sys.argv: GLib.timeout_add(900,lambda:(s.open_vehicle(),False)[1])
    def select(s,i,focus=True):
        # Manual highlight: arrows move THIS, visible even if Gtk focus is lost.
        s.idx=i%len(s.nav)
        for j,(wd,r,c) in enumerate(s.nav):
            ctx=wd.get_style_context()
            if j==s.idx: ctx.add_class("sel")
            else: ctx.remove_class("sel")
            if isinstance(wd,Gtk.ComboBox):
                ch=wd.get_child()
                if ch:
                    cctx=ch.get_style_context()
                    if j==s.idx: cctx.add_class("sel")
                    else: cctx.remove_class("sel")
        if focus: s.nav[s.idx][0].grab_focus()
    def _refocus(s):
        try:
            s.select(s.idx,False)  # repaint highlight
            if s.picker is None and s.is_active() and s.get_focus() is None: s.nav[s.idx][0].grab_focus()
        except Exception: pass
        return True
    def _snoop(s,widget,event,data=None):
        # Escape hatch: caught before any widget (dropdown entry, popup,
        # treeview) can swallow it. Only while POWERHOUSE is the active
        # window and no vehicle picker / dyno screen is on top.
        try:
            if getattr(s,"_leaving",False) or s.picker is not None or s.dyno is not None: return False
            if not s.is_active(): return False
            k=event.keyval
            if k in (Gdk.KEY_Escape,Gdk.KEY_BackSpace) or \
               ((event.state&Gdk.ModifierType.CONTROL_MASK) and k in (Gdk.KEY_q,Gdk.KEY_Q)):
                s.back_to_main();return True
        except Exception: pass
        return False
    def back_to_main(s,*_):
        if getattr(s,"_leaving",False): return
        s._leaving=True;s.live=False;s.recording=False
        def _close():
            try:
                if s.elm: s.elm.close()
            except Exception: pass
        threading.Thread(target=_close,daemon=True).start()
        launched=False
        for sc in (os.path.expanduser("~/.local/bin/anonymous-obd2-scanner"),
                   os.path.expanduser("~/bin/anonymous-obd2-scanner"),
                   "/usr/local/bin/anonymous-obd2-scanner"):
            if os.path.exists(sc):
                try:
                    subprocess.Popen([sc],start_new_session=True);launched=True;break
                except Exception: pass
        if not launched:
            try: s.set_keep_above(False);s.iconify()
            except Exception: pass
        # Guarantee exit even if the main loop is wedged: scanner is
        # already launched/signalled above.
        GLib.timeout_add(900,lambda:(os._exit(0),False)[1])
        Gtk.main_quit()
    def key(s,w,e):
        k={Gdk.KEY_KP_Left:Gdk.KEY_Left,Gdk.KEY_KP_Right:Gdk.KEY_Right,
           Gdk.KEY_KP_Up:Gdk.KEY_Up,Gdk.KEY_KP_Down:Gdk.KEY_Down,
           Gdk.KEY_KP_Enter:Gdk.KEY_Return}.get(e.keyval,e.keyval)
        if getattr(s,"_kevt",None)==(e.time,k): return True
        s._kevt=(e.time,k);GLib.idle_add(lambda:setattr(s,"_kevt",None) or False)
        foc=s.get_focus()
        # NOTE: arrows ALWAYS move the highlight here, even from the port
        # dropdown's text entry - that entry was swallowing Left/Right.
        if k in (Gdk.KEY_Super_L,Gdk.KEY_Super_R,Gdk.KEY_F9) or \
           ((e.state&Gdk.ModifierType.CONTROL_MASK) and (e.state&Gdk.ModifierType.MOD1_MASK) and k in (Gdk.KEY_d,Gdk.KEY_D)):
            s.iconify();return True
        if k in (Gdk.KEY_BackSpace,Gdk.KEY_Escape) or \
           ((e.state&Gdk.ModifierType.CONTROL_MASK) and k in (Gdk.KEY_q,Gdk.KEY_Q)):
            s.back_to_main();return True
        if k in (Gdk.KEY_Left,Gdk.KEY_Right,Gdk.KEY_Up,Gdk.KEY_Down,Gdk.KEY_Tab,Gdk.KEY_ISO_Left_Tab):
            # sync idx with whatever actually has focus (mouse/touch/autodetect),
            # incl. the entry/button child inside a dropdown
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                    s.idx=i;break
            rows={}
            for i,(wd,r,c) in enumerate(s.nav): rows.setdefault(r,[]).append(i)
            for r in rows: rows[r].sort(key=lambda i:s.nav[i][2])
            r,c=s.nav[s.idx][1],s.nav[s.idx][2];row=rows[r];pos=row.index(s.idx)
            if k in (Gdk.KEY_Right,Gdk.KEY_Tab): nxt=row[(pos+1)%len(row)]
            elif k in (Gdk.KEY_Left,Gdk.KEY_ISO_Left_Tab): nxt=row[(pos-1)%len(row)]
            else:
                other=rows[sorted(rows)[(sorted(rows).index(r)+(1 if k==Gdk.KEY_Down else -1))%len(rows)]]
                nxt=min(other,key=lambda i:abs(s.nav[i][2]-c))
            s.select(nxt);return True
        if k in (Gdk.KEY_Return,Gdk.KEY_KP_Enter,Gdk.KEY_space):
            for i,(wd,r,c) in enumerate(s.nav):
                if wd is foc or (isinstance(wd,Gtk.Container) and foc in wd.get_children()):
                    s.idx=i;break
            wd=s.nav[s.idx][0]
            if isinstance(wd,Gtk.ComboBox): wd.popup()
            else: wd.emit("clicked")
            return True
        return False
    def log(s,m):
        m=strip_ansi(str(m))
        GLib.idle_add(lambda:(s.logv.get_buffer().insert(s.logv.get_buffer().get_end_iter(),m+"\n"),s.status.set_text(m))[0])
    def set_port(s,p):
        vals=[r[0] for r in s.port.get_model()]
        if p not in vals: s.port.append_text(p)
        s.port.set_active_id(p) if False else s.port.set_active(([r[0] for r in s.port.get_model()]).index(p))

    def open_vehicle(s):
        VehiclePicker(s)
    def open_dyno(s,mode="dyno"):
        if s.dyno is not None:
            try: s.dyno.present();return
            except Exception: s.dyno=None
        if s.live:
            s.live=False
            s.log("Live table paused while DYNO RUN polls RPM/speed fast.")
        s.dyno=DynoWindow(s,mode)
    def dyno_help(s,*_):
        s.log("DYNO RUN: connect dongle, set mass preset (VY SS 1650 kg / TIIDA 1160 kg incl driver), ARM RUN, full-throttle pull in one gear = power/torque curve vs RPM. 0-100 TIMER: arm at a standstill, launch, timer starts when car moves; also 0-60, 80-120, 1/4 mile + trap speed. SAVE RUN writes CSV+report to ~/OBD2 Reports. Estimate from speed+mass, not a certified dyno. Passenger operates, private road/track.")
    def set_vehicle(s,make,model,year):
        s.vehicle={"make":make,"model":model,"year":year}
        idx,note=proto_for(make,year or 0);s.proto.set_active(idx)
        s.log("Vehicle: %s - protocol set to %s. %s"%(vehicle_label(s.vehicle),PROTOS[idx],note))
        try:
            d=os.path.expanduser("~/.config/anonymous-obd2");os.makedirs(d,exist_ok=True)
            fp=os.path.join(d,"previous-vehicles.json")
            prev=json.load(open(fp)) if os.path.exists(fp) else []
            if s.vehicle not in prev: prev.append(s.vehicle)
            json.dump(prev[-50:],open(fp,"w"),indent=1)
        except Exception: pass
    def scan_vehicle(s):
        v=s.vehicle or {}
        s.log("Scanning %s: auto-detect dongle, connect, read codes + VIN..."%vehicle_label(s.vehicle))
        s.pending_scan=True
        if s.elm or remembered_mac():
            s.pending_scan=False;s.codes();s.vin()
        else:
            s.autodetect()
    def autodetect(s,*_):
        s.log("AUTO-DETECT: remembered dongle, USB cables, Bluetooth classic, Wi-Fi last...")
        threading.Thread(target=s._scan,daemon=True).start()
    def _scan(s):
        hits=[]
        mac=remembered_mac()
        if mac:
            s.log("Remembered Bluetooth dongle %s - trying it first..."%mac)
            if s._try_bt_candidate(mac,"remembered dongle"):
                return False
            s.log("Remembered dongle did not answer - full scan next.")
        for p in usb_ports():
            if "rfcomm" in p: continue
            s.log("Probing USB "+p+" ...")
            r=probe_serial(p)
            if r: hits.append((p,r[1],r[2]));s.log("FOUND USB: %s @%d %s"%(p,r[1],r[2]))
        if hits:
            s.found=hits;GLib.idle_add(s.set_port,hits[0][0])
            s.log("AUTO-DETECT done: USB dongle %s - tap Connect."%hits[0][0])
            if s.pending_scan: GLib.timeout_add(400,lambda:(s.connect_dongle(),False)[1])
            return False
        s.log("No USB dongle answered - Bluetooth Pair scan next (no Wi-Fi timeout first).")
        if s._bt_pair():
            return False
        s.log("Bluetooth did not answer - trying Wi-Fi ELM addresses (short timeout)...")
        for host,port in WIFI:
            try:
                t=TcpT(host,port);t.write(b"ATZ\r");r=t.read(1.2);t.close()
                if any(k in r.upper() for k in ("ELM","OBD",">")):
                    hits.append(("tcp://%s:%d"%(host,port),0,r.strip()));s.log("FOUND Wi-Fi ELM "+host);break
            except Exception: pass
        s.found=hits
        if hits:
            GLib.idle_add(s.set_port,hits[0][0])
            s.log("AUTO-DETECT done: Wi-Fi ELM %s - tap Connect."%hits[0][0])
            if s.pending_scan: GLib.timeout_add(400,lambda:(s.connect_dongle(),False)[1])
        else:
            s.pending_scan=False
            s.log("No dongle answered (tried remembered/USB/Bluetooth/Wi-Fi). Dongle light flashing? Ignition ON? Phone Bluetooth OFF? Then Bluetooth Pair again.")
        return False
    def bt_pair(s,*_):
        s.log("Bluetooth Pair: waking adapter, classic scan, pair + ATZ probe per candidate...")
        threading.Thread(target=s._bt_pair,daemon=True).start()
    def _pair_one(s,addr,name):
        # Legacy PIN 1234 then 0000. bt-agent (bluez-tools) if present,
        # else bluetoothctl agent script with PIN lines for its prompt.
        for pin in ("1234","0000"):
            agent=None
            try:
                if subprocess.run(["which","bt-agent"],capture_output=True).returncode==0:
                    pf="/tmp/anonymous-obd2-pin.txt";open(pf,"w").write(pin+"\n")
                    agent=subprocess.Popen(["bt-agent","-c","KeyboardDisplay","-p",pf],
                                           stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                    time.sleep(0.5)
            except Exception:
                agent=None
            script=("agent KeyboardDisplay\ndefault-agent\npower on\npairable on\n"
                    "pair %s\n%s\ntrust %s\nconnect %s\nquit\n"%(addr,pin,addr,addr))
            try:
                o=subprocess.run(["bluetoothctl"],input=script,timeout=40,capture_output=True,text=True)
                tail=[ln.strip() for ln in (o.stdout+o.stderr).splitlines() if ln.strip()][-4:]
                for ln in tail: s.log(ln[:160])
                if any(k in (o.stdout+o.stderr) for k in ("Pairing successful","already paired","Connected: yes")):
                    return True
            except Exception as e:
                s.log("pair error (%s): %s"%(pin,e))
            finally:
                if agent:
                    try: agent.terminate()
                    except Exception: pass
            # Check paired state before trying next PIN.
            try:
                o=subprocess.run(["bluetoothctl","info",addr],timeout=5,capture_output=True,text=True)
                if "Paired: yes" in o.stdout:
                    subprocess.run(["bluetoothctl","trust",addr],timeout=5,capture_output=True)
                    return True
            except Exception:
                pass
        return False
    def _try_bt_candidate(s,addr,name,connect_now=False):
        s.log("Pairing %s %s (PIN 1234/0000)..."%(name,addr))
        paired=s._pair_one(addr,name)
        s.log("Pair result %s: %s"%(name,"paired/trusted" if paired else "not confirmed - still trying rfcomm"))
        for cmd in (["rfcomm","release","0"],["sudo","-n","rfcomm","release","0"]):
            try: subprocess.run(cmd,timeout=5,capture_output=True)
            except Exception: pass
        bound=False
        for cmd in (["sudo","-n","rfcomm","bind","0",addr,"1"],
                    ["rfcomm","bind","0",addr,"1"],
                    ["pkexec","rfcomm","bind","0",addr,"1"]):
            try:
                o=subprocess.run(cmd,timeout=20,capture_output=True,text=True)
                if os.path.exists("/dev/rfcomm0"):
                    bound=True;break
                if o.stderr.strip(): s.log(cmd[0]+" rfcomm: "+o.stderr.strip()[:160])
            except Exception as e:
                s.log(cmd[0]+" rfcomm error: %s"%e)
        if not bound and not os.path.exists("/dev/rfcomm0"):
            s.log("No rfcomm for %s %s - next candidate."%(name,addr));return False
        try: subprocess.run(["sudo","-n","chmod","666","/dev/rfcomm0"],timeout=5,capture_output=True)
        except Exception: pass
        s.log("Probing %s on /dev/rfcomm0 with ATZ..."%name)
        r=probe_serial("/dev/rfcomm0")
        if not r:
            s.log("%s paired but did not answer ATZ - not the ELM (or ignition off). Next candidate."%name)
            return False
        remember_mac(addr)
        s.found=[("/dev/rfcomm0",r[1],r[2])]
        s.log("ELM ANSWERED: %s %s - %s. Remembered for next time. Connecting..."%(name,addr,r[2]))
        GLib.idle_add(s.set_port,"/dev/rfcomm0")
        if connect_now:
            s._connect("/dev/rfcomm0")
        else:
            GLib.timeout_add(600,lambda:(s.connect_dongle(),False)[1])
        return True
    def _bt_pair(s):
        devs=bt_devices(True,log=s.log)
        if not devs:
            have,powered,info=bt_adapter_ok()
            if not have:
                s.log("No Bluetooth adapter seen. Desktop Bluetooth Check for the verdict; plug in the USB Bluetooth dongle.")
            elif not powered:
                s.log("Adapter found but NOT powered. Desktop Bluetooth Check, then retry Bluetooth Pair.")
            else:
                s.log("Adapter on, NOTHING seen in classic scan. Dongle light flashing? Ignition ON? Phone Bluetooth OFF? Move laptop closer, retry Bluetooth Pair.")
            return False
        cands=rank_candidates(devs,remembered_mac())
        s.log("Trying %d candidate(s) in order: %s"%(len(cands),", ".join("%s (%s)"%(n,a) for a,n in cands)))
        for addr,name in cands:
            if s._try_bt_candidate(addr,name):
                return True
        s.log("No candidate answered ATZ. Seen: %s. Dongle light flashing? Ignition ON? Phone Bluetooth OFF (unpair from phone if needed)? Retry Bluetooth Pair."%
              ", ".join("%s (%s)"%(n,a) for a,n in devs))
        return False
    def connect_dongle(s,*_):
        p=(s.port.get_active_text() or "").strip()
        if not p: s.log("No port selected - tap AUTO-DETECT.");return
        if s.elm and s.elm_port==p and (not p.startswith("/dev/rfcomm") or os.path.exists(p)):
            s.log("Already connected on %s (%s) - reusing session. Live Data / Read Codes / VIN ready."
                   %(p,s.elm.banner or "ELM"));return
        s.log("Connecting "+p+" ...")
        threading.Thread(target=s._connect,args=(p,),daemon=True).start()
    def _connect(s,p):
        try:
            if s.elm: s.elm.close(); s.elm=None
            if p.startswith("tcp://"):
                h,pt=p[6:].rsplit(":",1);t=TcpT(h,int(pt))
            elif p.startswith("ble://"):
                t=BleT(p[6:])
            else:
                baud=38400
                for h in s.found:
                    if h[0]==p and h[1]: baud=h[1]
                try: t=SerialT(p,baud)
                except PermissionError:
                    raise RuntimeError("Permission on %s - log out/in once (dialout group) or replug cable."%p)
            s.elm=Elm(t,log=s.log);s.elm_port=p
            proto=(s.proto.get_active_text() or "0")[0]
            if proto=="0" and p.startswith("/dev/rfcomm") and remembered_proto():
                proto=remembered_proto()
                s.log("Using remembered working protocol %s for this dongle."%proto)
            info=s.elm.init(proto)
            s.log("Connected: %s  Protocol %s (%s)"%(info["banner"] or p,info["proto"],info["desc"] or "?"))
            if info["ecu_ok"]:
                s.log("ECU answered 0100 - Live Data / Read Codes / VIN ready.")
                if p.startswith("/dev/rfcomm") and remembered_mac():
                    remember_mac(remembered_mac(),info["proto"])
            else:
                s.log("ELM connected but ECU did not reply (%s). Ignition/engine ON? Dongle seated in OBD port? Then tap Connect or Read Codes to retry."
                      %(info["error"] or "timeout"))
            if s.pending_scan:
                s.pending_scan=False
                if info["ecu_ok"]: s.codes();s.vin()
            return info["ecu_ok"]
        except Exception as e:
            s.elm=None;s.elm_port=None
            s.log("Connect failed: %s (dongle power, ignition ON, try AUTO-DETECT / Bluetooth Pair)"%e)
            return False
    def ensure_session(s):
        """Reuse live session; rebind remembered dongle once if rfcomm
        vanished. Runs in worker threads (may block on pairing)."""
        if s.elm and (not (s.elm_port or "").startswith("/dev/rfcomm")
                      or os.path.exists(s.elm_port)):
            return True
        if s.elm:
            s.log("Bluetooth serial %s vanished - rebinding remembered dongle once..."%s.elm_port)
            try: s.elm.close()
            except Exception: pass
            s.elm=None;s.elm_port=None
        mac=remembered_mac()
        if mac:
            s.log("Reconnecting remembered dongle %s..."%mac)
            if s._try_bt_candidate(mac,"remembered dongle",connect_now=True) and s.elm:
                return True
            s.log("Reconnect failed - Bluetooth Pair again (dongle flashing, ignition ON, phone Bluetooth OFF).")
            return False
        s.log("Connect first - AUTO-DETECT or Bluetooth Pair.")
        return False
    def need(s):
        if s.elm or remembered_mac(): return True
        s.log("Connect first - AUTO-DETECT or Bluetooth Pair.");return False
    def toggle_live(s,*_):
        if not s.need(): return
        s.live=not s.live
        s.log("Live data "+("ON - polling supported PIDs, graph + min/max/avg running." if s.live else "OFF."))
        if s.live: threading.Thread(target=s._live,daemon=True).start()
    def discover_supported(s):
        found=set()
        for base in (0x00,0x20,0x40,0x60,0x80,0xA0):
            if base and (base not in found): continue
            r=s.elm.cmd("01%02X"%base,10.0 if base==0 else 3.0); found|=supported_from(r,base)
        s.supported=found or None
        return found
    def _live(s):
        if not s.ensure_session(): s.live=False;return
        try: s.discover_supported()
        except Exception: s.supported=None
        if s.elm: s.elm.verbose=False  # TX/RX log would flood while polling
        poll=[pid for pid in sorted(PIDS) if not s.supported or pid in s.supported]
        if s.supported: s.log("Supported PIDs: %d reported, polling %d known live PIDs."%(len(s.supported),len(poll)))
        empty_cycles=0
        while s.live and s.elm:
            rows=[];snapshot={}
            for pid in poll:
                if not s.live: break
                name=PIDS[pid][0]
                v=pid_value(s.elm.cmd("01%02X"%pid,1.2),pid)
                if v is None: continue
                snapshot[name]=round(v,3)
                hist=s.history.setdefault(name,collections.deque(maxlen=180));hist.append(v)
                mn,mx,av=stats(list(hist))
                rows.append((name,"%.2f"%v,"%.2f"%mn,"%.2f"%mx,"%.2f"%av))
            if snapshot: empty_cycles=0
            else:
                empty_cycles+=1
                if empty_cycles==1:
                    s.log("Live Data: ECU not replying to PIDs (%s). Ignition/engine ON?"
                          %((s.elm.last_error if s.elm else None) or "no reply"))
            if s.recording and snapshot: s.write_record(snapshot)
            def upd(rows=rows):
                s.store.clear()
                for row in rows: s.store.append(list(row))
                s.graph.queue_draw()
                hist=list(s.history.get(s.graph_pid,[]))
                if hist:
                    mn,mx,av=stats(hist)
                    s.graph_label.set_text("GRAPH: %s  now %.2f  min %.2f  max %.2f  avg %.2f  (%d samples)"%(
                        s.graph_pid,hist[-1],mn,mx,av,len(hist)))
            GLib.idle_add(upd);time.sleep(0.3)
        if s.elm: s.elm.verbose=True
    def on_pid_row(s,sel):
        model,it=sel.get_selected()
        if it:
            s.graph_pid=model[it][0]
            if s.graph_btn: s.graph_btn.set_label("GRAPH: "+s.graph_pid)
            s.graph.queue_draw()
    def cycle_graph(s,*_):
        names=[PIDS[p][0] for p in sorted(PIDS) if s.history.get(PIDS[p][0])] or [PIDS[p][0] for p in sorted(PIDS)]
        i=names.index(s.graph_pid) if s.graph_pid in names else -1
        s.graph_pid=names[(i+1)%len(names)]
        if s.graph_btn: s.graph_btn.set_label("GRAPH: "+s.graph_pid)
        s.graph_label.set_text("GRAPH: "+s.graph_pid)
        s.graph.queue_draw()
    def draw_graph(s,widget,cr):
        w=widget.get_allocated_width();h=widget.get_allocated_height()
        cr.set_source_rgb(0.02,0.06,0.04);cr.paint()
        cr.set_source_rgb(0.1,0.76,0.49);cr.set_line_width(1)
        for i in range(1,4):
            cr.move_to(0,h*i/4);cr.line_to(w,h*i/4);cr.stroke()
            cr.move_to(w*i/4,0);cr.line_to(w*i/4,h);cr.stroke()
        vals=list(s.history.get(s.graph_pid,[]))
        cr.set_source_rgb(0.85,1,0.9);cr.select_font_face("Sans",0,1);cr.set_font_size(15)
        if len(vals)<2:
            cr.move_to(12,24);cr.show_text(s.graph_pid+" - start Live Data");return False
        mn,mx,av=stats(vals);span=(mx-mn) or 1.0;pad=span*0.15;lo,hi=mn-pad,mx+pad
        cr.set_source_rgb(1,0.84,0.04);cr.set_line_width(3)
        for i,v in enumerate(vals):
            x=8+(w-16)*i/(len(vals)-1);y=h-18-(h-44)*(v-lo)/(hi-lo)
            if i==0: cr.move_to(x,y)
            else: cr.line_to(x,y)
        cr.stroke()
        cr.set_source_rgb(0.85,1,0.9);cr.set_font_size(14)
        cr.move_to(10,18);cr.show_text("%s  %.2f  (min %.2f max %.2f avg %.2f)"%(s.graph_pid,vals[-1],mn,mx,av))
        return False
    def toggle_record(s,*_):
        s.recording=not s.recording
        if s.recording:
            d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
            s.record_file=os.path.join(d,time.strftime("live-%Y%m%d-%H%M%S.csv"))
            s.log("Recording live CSV: "+s.record_file+" (start Live Data if not running)")
        else:
            s.log("Recording stopped: "+str(s.record_file))
        if s.record_btn: s.record_btn.set_label("RECORDING..." if s.recording else "RECORD CSV")
    def write_record(s,snapshot):
        try:
            new=not os.path.exists(s.record_file)
            cols=["time"]+[PIDS[p][0] for p in sorted(PIDS)]
            with open(s.record_file,"a",newline="") as f:
                wr=csv.DictWriter(f,fieldnames=cols,extrasaction="ignore")
                if new: wr.writeheader()
                row={"time":time.strftime("%H:%M:%S")};row.update(snapshot);wr.writerow(row)
        except Exception as e: s.log("Record failed: %s"%e)
    def parse_dtcs(s,r):
        return parse_dtcs_mode(r,3)[0]
    def codes(s):
        if not s.need(): return
        threading.Thread(target=s._codes,daemon=True).start()
    def _codes(s):
        if not s.ensure_session(): return
        for label,mode in (("Stored",0x03),("Pending",0x07),("Permanent",0x0A)):
            r=s.elm.cmd("%02X"%mode,8)
            cs,replied,err=parse_dtcs_mode(r,mode)
            if cs:
                s.log(label+": "+", ".join("%s %s"%(c,DTC.get(c,"")) for c in cs))
            elif replied:
                s.log(label+": none - ECU replied, no codes")
            else:
                s.log(label+": no reply from ECU (%s) - ignition/engine ON?"
                      %(err or "timeout"))
    def freeze(s):
        if not s.need(): return
        threading.Thread(target=s._freeze,daemon=True).start()
    def _freeze(s):
        if not s.ensure_session(): return
        code=freeze_dtc(s.elm.cmd("020200",8))
        lines=["FREEZE FRAME (snapshot when the fault set):",
               "  Fault that set it: %s %s"%(code,DTC.get(code,"")) if code else "  No freeze-frame fault stored."]
        got=0
        for pid in sorted(PIDS):
            v=pid_value(s.elm.cmd("02%02X00"%pid,1.5),pid,mode=2)
            if v is not None:
                lines.append("  %-24s %.2f"%(PIDS[pid][0],v));got+=1
        if not got: lines.append("  (ECU returned no freeze-frame PID values)")
        s.advanced["freeze"]="\n".join(lines)
        for ln in lines: s.log(ln)
    def advanced_run(s,kind):
        if not s.need(): return
        threading.Thread(target=s._advanced,args=(kind,),daemon=True).start()
    def _advanced(s,kind):
        if not s.ensure_session(): return
        try:
            if kind=="readiness":
                lines=["READINESS MONITORS:"]
                got=decode_readiness(s.elm.cmd("0101",3),0x01)
                lines+=got or ["  No reply to 0101 (protocol/dongle may not support it)."]
                got2=decode_readiness(s.elm.cmd("0141",3),0x41)
                if got2: lines+=got2
                lines.append("  NOT COMPLETE = monitor has not run yet since codes were cleared / battery off. Drive cycle needed, not a fault by itself.")
            elif kind=="mode06":
                lines=["MODE 06 ON-BOARD TEST RESULTS (catalyst, O2, EGR, EVAP, misfire counters):"]
                recs=parse_mode06(s.elm.cmd("06",5))
                if not recs:
                    # some ECUs want a specific MID; try the common ones
                    for mid in (0x01,0x05,0x21,0x31,0x41,0x81,0xA1):
                        recs+=parse_mode06(s.elm.cmd("06%02X"%mid,3))
                if recs:
                    # dedupe identical records
                    seen=set();uniq=[]
                    for r in recs:
                        k=(r["mid"],r["tid"],r["value"],r["min"],r["max"])
                        if k not in seen: seen.add(k);uniq.append(r)
                    lines+=[ "  "+mode06_line(r) for r in uniq]
                    lines.append("  Values are raw test units (maker scaling varies) - PASS/FAIL vs the ECU's own limits is the useful bit.")
                else:
                    lines.append("  No Mode 06 reply - older/protocol-limited ECUs often do not support it. Try CAN protocol on 2008+ cars.")
            elif kind=="o2":
                lines=["MODE 05 O2 SENSOR TESTS:"]
                sup=hex_bytes(s.elm.cmd("0500",3))
                lines.append("  Supported test IDs reply: "+" ".join("%02X"%b for b in sup) if sup else "  No reply to 0500.")
                got=0
                for tid in range(0x01,0x0A):
                    r=s.elm.cmd("05%02X"%tid,2)
                    d=pid_bytes(r,5,tid)
                    if d:
                        lines.append("  TID %02X: %s"%(tid," ".join("%02X"%b for b in d)));got+=1
                if not got: lines.append("  No O2 test data - many CAN cars put O2 results in MODE 06 instead. Tap MODE 06 TESTS.")
            else:  # supported
                found=s.discover_supported()
                lines=["SUPPORTED PIDs: %d reported by ECU."%len(found)]
                known=[PIDS[p][0] for p in sorted(PIDS) if p in found]
                lines.append("  Live PIDs this car offers: "+(", ".join(known) if known else "none of our known set / no reply"))
                lines.append("  All supported: "+", ".join("%02X"%p for p in sorted(found)))
            s.advanced[kind]="\n".join(lines)
            for ln in lines: s.log(ln)
        except Exception as e:
            s.log("Advanced %s failed: %s"%(kind,e))
    def vin(s):
        if not s.need(): return
        threading.Thread(target=s._vin,daemon=True).start()
    def _vin(s):
        if not s.ensure_session(): return
        r=s.elm.cmd("0902",8); v=parse_vin(r)
        s.log("VIN: "+v if v else
              "VIN: no valid reply from ECU (%s) - ignition/engine ON? Some cars do not report VIN over generic OBD2."
              %(elm_error(r) or "timeout / not supported"))
        cal=parse_mode09_text(s.elm.cmd("0904",5),0x04)
        ecu=parse_mode09_text(s.elm.cmd("090A",5),0x0A)
        s.log("Calibration: %s   ECU: %s"%(cal or "no valid reply",ecu or "no valid reply"))
    def clear(s,*_):
        if not s.need(): return
        d=Gtk.MessageDialog(parent=s,flags=0,type=Gtk.MessageType.QUESTION,
            buttons=Gtk.ButtonsType.YES_NO,text="Clear fault codes? This turns the light off until faults return.")
        yes=d.run()==Gtk.ResponseType.YES
        d.destroy()
        if yes: threading.Thread(target=s._clear,daemon=True).start()
    def _clear(s):
        if not s.ensure_session(): return
        r=s.elm.cmd("04",8)
        if 0x44 in hex_bytes(r):
            s.log("Clear: ECU confirmed codes cleared (44).")
        else:
            s.log("Clear: no confirmation from ECU (%s) - ignition/engine ON?"
                  %(elm_error(r) or "timeout"))
    def save(s):
        d=os.path.expanduser("~/OBD2 Reports");os.makedirs(d,exist_ok=True)
        fn=os.path.join(d,time.strftime("report-%Y%m%d-%H%M%S.txt"))
        buf=s.logv.get_buffer()
        head="Vehicle: %s\n"%vehicle_label(s.vehicle)
        adv="\n\n".join(s.advanced.values())
        open(fn,"w").write(strip_ansi(head+buf.get_text(buf.get_start_iter(),buf.get_end_iter(),True)+(("\n\n"+adv+"\n") if adv else "")))
        s.log("Saved "+fn)

if __name__=="__main__":
    App();Gtk.main()
OBD2_EOF_3
check_payload "$TMP/p3" py
cat > "$TMP/p4" <<'OBD2_EOF_4'
#!/usr/bin/env python3
# ANONYMOUS DYNO 1.4.8 - separate dyno app for ANONYMOUS OBD2 OS.
# 1.4.8 ROOT CAUSE FOUND (keys dead through 1.4.2 + 1.4.5):
# this class defined its own connect() method for the dongle,
# which SHADOWED Gtk.Widget.connect - so every
# self.connect("key-press-event", ...) in __init__ ran the
# dongle search instead of registering the handler. Key,
# button-press, map, focus-in/out, window-state and destroy
# handlers were NEVER registered (Focus proof stuck on "?",
# status showed "No dongle found" without CONNECT being
# pressed). Track Times/scanner/menu have no connect() method,
# which is why only Dyno was dead. Fix: dongle method renamed
# connect_dongle; signal connects now really register. Belt:
# Gdk seat keyboard grab (released on close/iconify), focus
# state polled so proof never sticks on "?", click re-grabs.
# Own connection (USB cable / Bluetooth rfcomm / Wi-Fi ELM327), virtual
# dyno power+torque curve, 0-100 + quarter-mile timers, run save.
# Estimate from road speed + mass, not a certified dyno. Diagnostics only.
import os, sys, time, json, csv, glob, socket, threading
from datetime import datetime

CFG_DIR = os.path.expanduser("~/.config/anonymous-obd2")
REPORT_DIR = os.path.expanduser("~/OBD2 Reports")
PRESETS = [("VY SS", 1650), ("TIIDA", 1160), ("CUSTOM", 1400)]

# ---------- pure maths (unit-tested) ----------
def wheel_power_kw(mass_kg, v1_kmh, v2_kmh, dt, cda=0.65, crr=0.012, rho=1.225):
    if dt <= 0:
        return 0.0
    v1, v2 = v1_kmh / 3.6, v2_kmh / 3.6
    vm = (v1 + v2) / 2.0
    ke = 0.5 * mass_kg * (v2 * v2 - v1 * v1) / dt
    aero = 0.5 * rho * cda * vm ** 3
    roll = crr * mass_kg * 9.81 * vm
    return (ke + aero + roll) / 1000.0

def engine_power_kw(wheel_kw, loss=0.15):
    return wheel_kw / (1.0 - loss) if wheel_kw > 0 else wheel_kw

def torque_nm(power_kw, rpm):
    if rpm <= 0:
        return 0.0
    return power_kw * 1000.0 / (rpm * 2 * 3.14159265 / 60.0)

def maf_power_kw(maf_g_s):
    return maf_g_s * 0.84 if maf_g_s else 0.0

def sample_powers(samples, mass_kg):
    """samples: dicts t,rpm,speed,throttle,maf -> adds kw/nm (smoothed ~1s)."""
    out = []
    for i, s in enumerate(samples):
        kw = 0.0
        j = i
        while j > 0 and s["t"] - samples[j - 1]["t"] < 1.0:
            j -= 1
        if j < i and s["t"] > samples[j]["t"]:
            kw = wheel_power_kw(mass_kg, samples[j]["speed"], s["speed"],
                                s["t"] - samples[j]["t"])
        d = dict(s)
        d["kw"] = kw
        d["nm"] = torque_nm(engine_power_kw(kw), s["rpm"]) if kw > 0 else 0.0
        out.append(d)
    return out

def crossing(samples, target):
    for a, b in zip(samples, samples[1:]):
        if a["speed"] < target <= b["speed"] and b["speed"] > a["speed"]:
            f = (target - a["speed"]) / (b["speed"] - a["speed"])
            return a["t"] + f * (b["t"] - a["t"])
    return None

def launch_time(samples, target):
    start = None
    for a, b in zip(samples, samples[1:]):
        if a["speed"] == 0 and b["speed"] > 0:
            start = a["t"]
            break
    end = crossing(samples, target)
    if start is None or end is None or end <= start:
        return None
    return end - start

def split_time(samples, lo, hi):
    a, b = crossing(samples, lo), crossing(samples, hi)
    if a is None or b is None or b <= a:
        return None
    return b - a

def distance_m(samples):
    d = 0.0
    for a, b in zip(samples, samples[1:]):
        d += (a["speed"] + b["speed"]) / 2 / 3.6 * (b["t"] - a["t"])
    return d

def time_to_distance(samples, target_m):
    d = 0.0
    for a, b in zip(samples, samples[1:]):
        seg = (a["speed"] + b["speed"]) / 2 / 3.6 * (b["t"] - a["t"])
        if d + seg >= target_m and seg > 0:
            f = (target_m - d) / seg
            return (a["t"] + f * (b["t"] - a["t"]),
                    a["speed"] + f * (b["speed"] - a["speed"]))
        d += seg
    return None

def dyno_curve(samples, mass_kg, bin_rpm=250):
    bins = {}
    for s in sample_powers(samples, mass_kg):
        if s["throttle"] >= 70 and s["kw"] > 0 and s["rpm"] > 0:
            b = int(s["rpm"] // bin_rpm) * bin_rpm
            if b not in bins or s["kw"] > bins[b][1]:
                bins[b] = (b, s["kw"], s["nm"])
    return [bins[b] for b in sorted(bins)]

def dyno_summary(samples, mass_kg):
    pw = sample_powers(samples, mass_kg)
    full = [s for s in pw if s["throttle"] >= 70 and s["kw"] > 0]
    peak = max(full, key=lambda s: s["kw"]) if full else None
    peak_nm = max(full, key=lambda s: s["nm"]) if full else None
    q = time_to_distance(samples, 402.336)
    start = None
    for a, b in zip(samples, samples[1:]):
        if a["speed"] == 0 and b["speed"] > 0:
            start = a["t"]; break
    return {
        "peak_kw": peak["kw"] if peak else 0.0,
        "peak_kw_rpm": peak["rpm"] if peak else 0,
        "peak_nm": peak_nm["nm"] if peak_nm else 0.0,
        "peak_nm_rpm": peak_nm["rpm"] if peak_nm else 0,
        "top_speed": max([s["speed"] for s in samples], default=0),
        "t_0_60": launch_time(samples, 60),
        "t_0_100": launch_time(samples, 100),
        "t_80_120": split_time(samples, 80, 120),
        "quarter": (q[0] - start) if q and start is not None else None,
        "trap": q[1] if q else None,
        "distance": distance_m(samples),
        "maf_kw": maf_power_kw(max([s["maf"] for s in samples], default=0)),
    }

def fmt_t(v):
    return "--" if v is None else "%.2fs" % v

# ---------- ELM327 connection ----------
def parse_pid(resp, pid):
    """Find 41 <pid> data bytes in an ELM reply, return list of ints."""
    toks = []
    for line in resp.replace(">", " ").splitlines():
        line = line.strip().upper().replace(" ", "")
        if not line or "SEARCHING" in line or "NO DATA" in line:
            continue
        try:
            toks += [int(line[i:i + 2], 16) for i in range(0, len(line) - 1, 2)]
        except ValueError:
            continue
    for i in range(len(toks) - 2):
        if toks[i] == 0x41 and toks[i + 1] == pid:
            return toks[i + 2:]
    return None

def pid_value(resp, pid):
    d = parse_pid(resp, pid)
    if not d:
        return None
    if pid == 0x0C and len(d) >= 2:
        return (d[0] * 256 + d[1]) / 4.0
    if pid == 0x0D:
        return float(d[0])
    if pid == 0x11:
        return d[0] * 100.0 / 255.0
    if pid == 0x10 and len(d) >= 2:
        return (d[0] * 256 + d[1]) / 100.0
    return None

class Elm:
    def __init__(self, kind, target):
        self.kind, self.target = kind, target
        self.lock = threading.Lock()
        self.sock = None
        self.fd = None
        if kind == "tcp":
            host, port = target
            self.sock = socket.create_connection((host, port), timeout=4)
            self.sock.settimeout(2)
        else:
            self.fd = os.open(target, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
            try:
                import termios
                a = termios.tcgetattr(self.fd)
                a[4] = a[5] = termios.B38400
                a[2] |= termios.CREAD | termios.CLOCAL
                a[3] = 0
                termios.tcsetattr(self.fd, termios.TCSANOW, a)
            except Exception:
                pass
    def _write(self, data):
        if self.sock:
            self.sock.sendall(data)
        else:
            os.write(self.fd, data)
    def _read(self, wait=2.0):
        end = time.time() + wait
        buf = b""
        while time.time() < end:
            try:
                if self.sock:
                    chunk = self.sock.recv(512)
                else:
                    chunk = os.read(self.fd, 512)
            except (BlockingIOError, socket.timeout):
                chunk = b""
            except OSError:
                break
            if chunk:
                buf += chunk
                if b">" in buf:
                    break
            else:
                time.sleep(0.02)
        return buf.decode("ascii", "ignore")
    def cmd(self, c, wait=2.0):
        with self.lock:
            start = time.time()
            self._write((c + "\r").encode())
            r = self._read(wait)
            while ">" not in r and "SEARCHING" in r.upper() \
                    and time.time() - start < max(wait, 10.0):
                more = self._read(2.0)
                if not more:
                    break
                r += more
            return r
    def init(self):
        # 1.4.8: same prompt-wait session as POWERHOUSE - flush, banner,
        # echo/linefeeds off, spaces on, headers off, adaptive timing,
        # auto protocol, then 0100 ECU probe (SEARCHING can take ~10s).
        try:
            self._read(0.3)
        except Exception:
            pass
        self.cmd("ATZ", 4)
        for c in ("ATE0", "ATL0", "ATS1", "ATH0", "ATAT1", "ATST96", "ATSP0"):
            self.cmd(c)
        self.ecu_ok = parse_pid(self.cmd("0100", 10), 0x00) is not None
        return self.cmd("ATRV").strip()
    def close(self):
        try:
            if self.sock:
                self.sock.close()
            if self.fd is not None:
                os.close(self.fd)
        except Exception:
            pass

def candidates():
    out = []
    for pat in ("/dev/rfcomm*", "/dev/ttyUSB*", "/dev/ttyACM*"):
        for p in sorted(glob.glob(pat)):
            out.append(("serial", p))
    out.append(("tcp", ("192.168.0.10", 35000)))
    out.append(("tcp", ("192.168.4.1", 35000)))
    return out

# ---------- Gtk app ----------
def main():
    import gi
    gi.require_version('Gtk', '3.0')
    from gi.repository import Gtk, Gdk, GLib, Pango

    class Dyno(Gtk.Window):
        def __init__(self):
            super().__init__(title="ANONYMOUS DYNO 1.4.8")
            # Must accept + grab focus or arrows/Enter/Backspace
            # never arrive (same bug the desktop menu had).
            self.set_accept_focus(True)
            self.set_can_focus(True)
            self.set_decorated(False)
            self.set_keep_above(True)
            self.fullscreen()
            self._last_key = "-"
            self._focus = "NO"
            self._seat_grabbed = False
            self._stamp = None
            self._iconified = False
            self.elm = None
            self.samples = []
            self.armed = False
            self.t0 = None
            self.preset_i, self.mass = 0, PRESETS[0][1]
            self.load_cfg()
            scr = Gdk.Screen.get_default()
            css = Gtk.CssProvider()
            css.load_from_data(b"""
            window{background:#04120b}
            button{background:#0a2e1c;color:#fff;border:4px solid #19c37d;
              border-radius:12px;font-size:17px;font-weight:bold;padding:10px 8px}
            button.sel{background:#7a1010;border:4px solid #ffd60a;color:#ffd60a}
            .title{color:#ffd60a;font-size:28px;font-weight:bold}
            .big{color:#19c37d;font-size:30px;font-weight:bold}
            .stat{color:#fff;font-size:19px;font-weight:bold}
            .status{color:#bff5d8;font-size:16px}""")
            Gtk.StyleContext.add_provider_for_screen(scr, css, 800)
            box = Gtk.Box(orientation=1, spacing=8)
            box.set_margin_start(18); box.set_margin_end(18)
            box.set_margin_top(12); box.set_margin_bottom(12)
            self.add(box)
            t = Gtk.Label(label="DYNO  •  POWER / TORQUE  •  0-100  •  1/4 MILE")
            t.get_style_context().add_class("title")
            box.pack_start(t, False, False, 0)
            self.big = Gtk.Label(label="-- kW   -- Nm   -- rpm   -- km/h")
            self.big.get_style_context().add_class("big")
            box.pack_start(self.big, False, False, 0)
            self.stats = Gtk.Label(label="Peak --  •  0-100 --  •  80-120 --  •  1/4 mile --")
            self.stats.get_style_context().add_class("stat")
            self.stats.set_line_wrap(True)
            box.pack_start(self.stats, False, False, 0)
            self.area = Gtk.DrawingArea()
            self.area.set_size_request(-1, 240)
            self.area.connect("draw", self.draw_curve)
            box.pack_start(self.area, True, True, 0)
            grid = Gtk.Grid()
            grid.set_column_spacing(8); grid.set_row_spacing(8)
            grid.set_column_homogeneous(True)
            self.buttons = []
            defs = [("CONNECT", self.connect_dongle), ("ARM RUN", self.toggle_arm),
                    ("RESET", self.reset), ("SAVE RUN", self.save_run),
                    ("PRESET", self.cycle_preset), ("MASS -50", lambda *_: self.bump(-50)),
                    ("MASS +50", lambda *_: self.bump(50)), ("CLOSE", self.close_app)]
            for i, (label, fn) in enumerate(defs):
                b = Gtk.Button(label=label)
                b.set_can_focus(False)
                b.connect("clicked", fn)
                b.connect("enter-notify-event",
                          lambda _w, _e, i=i: self.select(i))
                grid.attach(b, i % 4, i // 4, 1, 1)
                self.buttons.append(b)
            self.arm_btn = self.buttons[1]
            self.preset_btn = self.buttons[4]
            box.pack_start(grid, False, False, 0)
            self.status = Gtk.Label(label="")
            self.status.get_style_context().add_class("status")
            self.status.set_line_wrap(True)
            box.pack_start(self.status, False, False, 0)
            self.hint = Gtk.Label(label="")
            self.hint.get_style_context().add_class("status")
            self.hint.set_size_request(-1, 22)
            self.hint.set_ellipsize(Pango.EllipsizeMode.END)
            box.pack_start(self.hint, False, False, 0)
            self.update_hint()
            self.update_preset()
            self.set_status("CONNECT first (USB cable / paired Bluetooth dongle / Wi-Fi ELM). "
                            "Then ARM RUN and do a full-throttle pull in one gear, or launch for 0-100. "
                            "Passenger operates it, private road or track. Estimate, not a certified dyno.")
            self.connect("key-press-event", self.key)
            try:
                Gtk.key_snooper_install(self.snoop, None)
            except Exception:
                pass
            self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
            self.connect("button-press-event",
                         lambda _w, _e: self.grab_keys())
            self.connect("map-event", self.on_map)
            self.connect("focus-in-event", self.on_focus_in)
            self.connect("focus-out-event", self.on_focus_out)
            self.connect("window-state-event", self.on_window_state)
            try:
                import signal as _signal
                GLib.unix_signal_add(GLib.PRIORITY_DEFAULT,
                                     _signal.SIGUSR1, self.raise_self)
            except Exception:
                pass
            self.connect("destroy", Gtk.main_quit)
            self.idx = 0
            self.show_all()
            self.select(0)
            self.present()
            # Focus race with the panel/IceWM: keep asking for a
            # couple of seconds, not just once at startup.
            for ms in (50, 250, 600, 1200, 2500):
                GLib.timeout_add(ms, self.grab_keys)
            GLib.timeout_add(120, self.poll)
            GLib.timeout_add(500, self.focus_poll)
        # config
        def cfg_path(self):
            return os.path.join(CFG_DIR, "dyno.json")
        def load_cfg(self):
            try:
                d = json.load(open(self.cfg_path()))
                self.mass = int(d.get("mass", self.mass))
                self.preset_i = int(d.get("preset", 0)) % len(PRESETS)
            except Exception:
                pass
        def save_cfg(self):
            try:
                os.makedirs(CFG_DIR, exist_ok=True)
                json.dump({"mass": self.mass, "preset": self.preset_i},
                          open(self.cfg_path(), "w"))
            except Exception:
                pass
        def update_preset(self):
            self.preset_btn.set_label("PRESET: %s %dkg" % (PRESETS[self.preset_i][0], self.mass))
        def cycle_preset(self, *_):
            self.preset_i = (self.preset_i + 1) % len(PRESETS)
            self.mass = PRESETS[self.preset_i][1]
            self.update_preset(); self.save_cfg()
            self.set_status("Mass %d kg (%s, car + driver + fuel)." % (self.mass, PRESETS[self.preset_i][0]))
        def bump(self, d):
            self.mass = max(500, min(4000, self.mass + d))
            self.update_preset(); self.save_cfg()
        def set_status(self, m):
            self.status.set_label(m)
        def select(self, i):
            self.idx = i % len(self.buttons)
            for j, b in enumerate(self.buttons):
                ctx = b.get_style_context()
                if j == self.idx:
                    ctx.add_class("sel")
                else:
                    ctx.remove_class("sel")
        def update_hint(self):
            self.hint.set_label(
                "Arrows move \u2022 Enter opens \u2022 Backspace = close"
                "  \u2022  Key: %s  \u2022  Focus: %s"
                % (self._last_key, self._focus))
        def grab_keys(self):
            try:
                self.set_keep_above(True)
                self.present()
                self.grab_focus()
                win = self.get_window()
                if win:
                    win.raise_()
                    win.focus(Gdk.CURRENT_TIME)
            except Exception:
                pass
            self.grab_seat()
            return False
        def grab_seat(self):
            # Keyboard-only seat grab: keys come to Dyno even if
            # IceWM focus is elsewhere. Mouse untouched, released
            # on close/iconify. Best-effort, never fatal.
            if self._seat_grabbed:
                return
            try:
                seat = Gdk.Display.get_default().get_default_seat()
                win = self.get_window()
                if seat is not None and win is not None:
                    status = seat.grab(
                        win, Gdk.SeatCapabilities.KEYBOARD,
                        False, None, None, None)
                    self._seat_grabbed = (
                        status == Gdk.GrabStatus.SUCCESS)
            except Exception:
                self._seat_grabbed = False
        def ungrab_seat(self):
            if not self._seat_grabbed:
                return
            self._seat_grabbed = False
            try:
                seat = Gdk.Display.get_default().get_default_seat()
                if seat is not None:
                    seat.ungrab()
            except Exception:
                pass
        def focus_poll(self):
            # Proof line must never stick: YES if seat-grabbed,
            # active, or holding toplevel focus, else NO.
            try:
                yes = bool(self._seat_grabbed or self.is_active()
                           or self.has_toplevel_focus())
            except Exception:
                yes = bool(self._seat_grabbed)
            val = "YES" if yes else "NO"
            if val != self._focus:
                self._focus = val
                self.update_hint()
            return True
        def raise_self(self, *_args):
            # Relaunched from the panel while already open.
            self._iconified = False
            self.deiconify()
            self.fullscreen()
            for ms in (50, 300, 800):
                GLib.timeout_add(ms, self.grab_keys)
            return True
        def on_map(self, _w, _e):
            self._iconified = False
            for ms in (50, 300, 800):
                GLib.timeout_add(ms, self.grab_keys)
            return False
        def on_focus_in(self, _w, _e):
            self._focus = "YES"
            self.update_hint()
            return False
        def on_focus_out(self, _w, _e):
            self._focus = "NO"
            self.update_hint()
            return False
        def on_window_state(self, _w, e):
            try:
                self._iconified = bool(
                    e.new_window_state & Gdk.WindowState.ICONIFIED)
                if self._iconified:
                    self.ungrab_seat()
            except Exception:
                pass
            return False
        def snoop(self, grab_widget, event, _data=None):
            # A key snooper only ever sees keys X delivers to
            # THIS process, so no active-toplevel guard: that
            # guard was why 1.4.2 keys died when IceWM never made
            # Dyno the active window. Only stay quiet while
            # iconified/hidden; when Dyno closes the process
            # exits, so scanner/menu keys are never stolen.
            try:
                if event.type != Gdk.EventType.KEY_PRESS:
                    return False
                if self._iconified or not self.get_mapped():
                    return False
            except Exception:
                pass
            return self.key(None, event)
        def key(self, w, e):
            # Window handler + snooper both see one press: once.
            stamp = (getattr(e, "time", 0), e.keyval)
            if stamp[0] and stamp == self._stamp:
                return True
            self._stamp = stamp
            k = {Gdk.KEY_KP_Up: Gdk.KEY_Up, Gdk.KEY_KP_Down: Gdk.KEY_Down,
                 Gdk.KEY_KP_Left: Gdk.KEY_Left, Gdk.KEY_KP_Right: Gdk.KEY_Right,
                 Gdk.KEY_KP_Enter: Gdk.KEY_Return}.get(e.keyval, e.keyval)
            self._last_key = Gdk.keyval_name(k) or str(k)
            self.update_hint()
            if k in (Gdk.KEY_Right, Gdk.KEY_Tab):
                self.select(self.idx + 1)
            elif k in (Gdk.KEY_Left, Gdk.KEY_ISO_Left_Tab):
                self.select(self.idx - 1)
            elif k == Gdk.KEY_Down:
                self.select(self.idx + 4)
            elif k == Gdk.KEY_Up:
                self.select(self.idx - 4)
            elif k == Gdk.KEY_Home:
                self.select(0)
            elif k == Gdk.KEY_End:
                self.select(len(self.buttons) - 1)
            elif k == Gdk.KEY_Page_Down:
                self.select(self.idx + 4)
            elif k == Gdk.KEY_Page_Up:
                self.select(self.idx - 4)
            elif k in (Gdk.KEY_Return, Gdk.KEY_space):
                self.buttons[self.idx].emit("clicked")
            elif k in (Gdk.KEY_a, Gdk.KEY_A):
                self.toggle_arm()
            elif k in (Gdk.KEY_r, Gdk.KEY_R):
                self.reset()
            elif k in (Gdk.KEY_s, Gdk.KEY_S):
                self.save_run()
            elif k in (Gdk.KEY_BackSpace, Gdk.KEY_Escape):
                self.close_app()
            else:
                return False
            return True
        def connect_dongle(self, *_):
            if self.elm:
                self.set_status("Already connected. RESET clears a run, CLOSE exits.")
                return
            self.set_status("Looking for dongle (USB / Bluetooth / Wi-Fi)...")
            def work():
                for kind, target in candidates():
                    try:
                        elm = Elm(kind, target)
                        volts = elm.init()
                        rpm = pid_value(elm.cmd("010C"), 0x0C)
                        if rpm is not None or "V" in volts:
                            self.elm = elm
                            GLib.idle_add(self.set_status,
                                          "CONNECTED via %s %s  %s. ARM RUN when ready."
                                          % (kind, target, volts.replace("\r", " ")))
                            return
                        elm.close()
                    except Exception:
                        continue
                GLib.idle_add(self.set_status,
                              "No dongle found. Plug in USB OBD2 cable, or pair the Bluetooth "
                              "dongle first (Bluetooth Check), ignition ON, then CONNECT again.")
            threading.Thread(target=work, daemon=True).start()
        def toggle_arm(self, *_):
            if self.armed:
                self.armed = False
                self.arm_btn.set_label("ARM RUN")
                s = dyno_summary(self.samples, self.mass)
                self.set_status("Stopped: peak %.0f kW wheel (%.0f hp), %.0f Nm @ %.0f rpm, "
                                "0-100 %s, 80-120 %s, 1/4 mile %s @ %s km/h. SAVE RUN keeps it."
                                % (s["peak_kw"], s["peak_kw"] * 1.341, s["peak_nm"],
                                   s["peak_nm_rpm"], fmt_t(s["t_0_100"]), fmt_t(s["t_80_120"]),
                                   fmt_t(s["quarter"]),
                                   "--" if s["trap"] is None else "%.0f" % s["trap"]))
                self.refresh()
                return
            if not self.elm:
                self.set_status("CONNECT the dongle first, ignition ON.")
                return
            self.samples = []
            self.t0 = time.monotonic()
            self.armed = True
            self.arm_btn.set_label("STOP")
            self.set_status("ARMED - full-throttle pull in one gear (or launch). Tap STOP at the end.")
        def reset(self, *_):
            self.samples = []
            self.armed = False
            self.arm_btn.set_label("ARM RUN")
            self.refresh()
            self.set_status("Cleared. ARM RUN for a new pull.")
        def save_run(self, *_):
            if not self.samples:
                self.set_status("Nothing to save yet - ARM RUN and do a pull first.")
                return
            os.makedirs(REPORT_DIR, exist_ok=True)
            stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
            csv_fn = os.path.join(REPORT_DIR, "dyno-%s.csv" % stamp)
            txt_fn = os.path.join(REPORT_DIR, "dyno-%s.txt" % stamp)
            pw = sample_powers(self.samples, self.mass)
            with open(csv_fn, "w", newline="") as f:
                w = csv.writer(f)
                w.writerow(["t_s", "rpm", "speed_kmh", "throttle_pct", "maf_g_s", "wheel_kw", "engine_nm"])
                for s in pw:
                    w.writerow(["%.2f" % s["t"], "%.0f" % s["rpm"], "%.0f" % s["speed"],
                                "%.0f" % s["throttle"], "%.1f" % s["maf"],
                                "%.1f" % s["kw"], "%.0f" % s["nm"]])
            s = dyno_summary(self.samples, self.mass)
            lines = ["ANONYMOUS DYNO (virtual dyno estimate, not a certified dyno)",
                     "Mass: %d kg (%s)" % (self.mass, PRESETS[self.preset_i][0]),
                     "Peak wheel power: %.0f kW (%.0f hp) @ %.0f rpm" % (s["peak_kw"], s["peak_kw"] * 1.341, s["peak_kw_rpm"]),
                     "Peak torque: %.0f Nm @ %.0f rpm" % (s["peak_nm"], s["peak_nm_rpm"]),
                     "0-60 %s  0-100 %s  80-120 %s" % (fmt_t(s["t_0_60"]), fmt_t(s["t_0_100"]), fmt_t(s["t_80_120"])),
                     "1/4 mile %s @ %s km/h  top speed %.0f km/h  distance %.0f m"
                     % (fmt_t(s["quarter"]), "--" if s["trap"] is None else "%.0f" % s["trap"],
                        s["top_speed"], s["distance"]),
                     "MAF airflow power cross-check: %.0f kW" % s["maf_kw"],
                     "Curve (rpm: wheel kW / Nm): " +
                     (", ".join("%d: %.0f/%.0f" % c for c in dyno_curve(self.samples, self.mass)) or "none")]
            open(txt_fn, "w").write("\n".join(lines) + "\n")
            self.set_status("Saved: " + txt_fn)
        def close_app(self, *_):
            self.ungrab_seat()
            if self.elm:
                self.elm.close()
            try:
                self.set_keep_above(False)
            except Exception:
                pass
            Gtk.main_quit()
        def poll(self):
            if self.elm and self.armed:
                try:
                    rpm = pid_value(self.elm.cmd("010C", 1), 0x0C) or 0
                    spd = pid_value(self.elm.cmd("010D", 1), 0x0D) or 0
                    thr = pid_value(self.elm.cmd("0111", 1), 0x11) or 0
                    maf = pid_value(self.elm.cmd("0110", 1), 0x10) or 0
                    self.samples.append({"t": time.monotonic() - self.t0, "rpm": rpm,
                                         "speed": spd, "throttle": thr, "maf": maf})
                    self.refresh()
                except Exception as e:
                    self.set_status("Dongle stopped answering (%s). STOP, check cable/ignition." % e)
            return True
        def refresh(self):
            if self.samples:
                pw = sample_powers(self.samples, self.mass)
                last = pw[-1]
                self.big.set_label("%.0f kW   %.0f Nm   %.0f rpm   %.0f km/h"
                                   % (max(0, last["kw"]), max(0, last["nm"]),
                                      last["rpm"], last["speed"]))
                s = dyno_summary(self.samples, self.mass)
                self.stats.set_label(
                    "Peak %.0f kW @ %.0f rpm  •  %.0f Nm  •  0-100 %s  •  80-120 %s  •  1/4 mile %s"
                    % (s["peak_kw"], s["peak_kw_rpm"], s["peak_nm"],
                       fmt_t(s["t_0_100"]), fmt_t(s["t_80_120"]), fmt_t(s["quarter"])))
            else:
                self.big.set_label("-- kW   -- Nm   -- rpm   -- km/h")
                self.stats.set_label("Peak --  •  0-100 --  •  80-120 --  •  1/4 mile --")
            self.area.queue_draw()
        def draw_curve(self, widget, cr):
            a = widget.get_allocation()
            cr.set_source_rgb(0.01, 0.04, 0.02)
            cr.paint()
            curve = dyno_curve(self.samples, self.mass)
            cr.set_source_rgb(0.75, 0.96, 0.85)
            cr.set_font_size(15)
            if len(curve) < 2:
                cr.move_to(14, 26)
                cr.show_text("DYNO CURVE: power (yellow) + torque (green) vs RPM - ARM RUN, full-throttle pull")
                return False
            rmax = max(c[0] for c in curve) * 1.1 or 1
            kmax = max(c[1] for c in curve) * 1.15 or 1
            nmax = max(c[2] for c in curve) * 1.15 or 1
            def xy(rpm, val, vmax):
                return (50 + (a.width - 80) * rpm / rmax,
                        a.height - 34 - (a.height - 70) * val / vmax)
            cr.set_source_rgb(0.35, 0.5, 0.42)
            cr.set_line_width(1)
            cr.move_to(50, 18); cr.line_to(50, a.height - 34)
            cr.line_to(a.width - 30, a.height - 34); cr.stroke()
            for idx, vmax, col in ((1, kmax, (1, 0.84, 0.04)), (2, nmax, (0.1, 0.76, 0.49))):
                cr.set_source_rgb(*col)
                cr.set_line_width(3)
                for i, c in enumerate(curve):
                    x, y = xy(c[0], c[idx], vmax)
                    if i == 0:
                        cr.move_to(x, y)
                    else:
                        cr.line_to(x, y)
                cr.stroke()
            cr.set_source_rgb(1, 0.84, 0.04)
            cr.move_to(56, 24); cr.show_text("kW %.0f" % (kmax / 1.15))
            cr.set_source_rgb(0.1, 0.76, 0.49)
            cr.move_to(150, 24); cr.show_text("Nm %.0f" % (nmax / 1.15))
            cr.set_source_rgb(0.75, 0.96, 0.85)
            cr.move_to(50, a.height - 12); cr.show_text("rpm")
            return False

    # Single instance: relaunching raises the open Dyno (and
    # re-grabs keys) instead of stacking a second fullscreen.
    pid_file = "/tmp/anonymous-dyno.pid"
    try:
        import signal as _signal
        old = int(open(pid_file).read())
        if old != os.getpid():
            os.kill(old, 0)
            with open("/proc/%d/cmdline" % old, "rb") as fh:
                cmd = fh.read().decode("utf-8", "ignore")
            if "anonymous-dyno" in cmd:
                os.kill(old, _signal.SIGUSR1)
                return
    except Exception:
        pass
    try:
        with open(pid_file, "w") as fh:
            fh.write(str(os.getpid()))
    except Exception:
        pass
    Dyno()
    Gtk.main()

if __name__ == "__main__":
    main()
OBD2_EOF_4
check_payload "$TMP/p4" py
cat > "$TMP/p5" <<'OBD2_EOF_5'
#!/usr/bin/env python3
# ANONYMOUS TRACK TIMES 1.4.8 - separate lap timer app for ANONYMOUS OBD2 OS.
# Manual lap timing (passenger presses LAP), session save, best-lap history.
# No OBD connection needed, so it runs alongside anything. Timing only.
import os, sys, time, json, csv
from datetime import datetime

TRACKS = ["Manfeild", "Hampton Downs", "Taupo", "Ruapuna", "Teretonga",
          "Highlands", "Pukekohe", "Custom Track"]
CFG_DIR = os.path.expanduser("~/.config/anonymous-obd2")
BEST_FILE = os.path.join(CFG_DIR, "track-best.json")
REPORT_DIR = os.path.expanduser("~/OBD2 Reports")

def fmt(t):
    """Seconds -> m:ss.mmm (or --:--.---)."""
    if t is None:
        return "--:--.---"
    m = int(t // 60); s = t - m * 60
    return "%d:%06.3f" % (m, s)

def fmt_delta(d):
    if d is None:
        return "--.---"
    return "%+.3f" % d

class LapTimer:
    """Pure timing logic, unit-testable without Gtk."""
    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.running = False
        self.session_start = None   # clock time session started
        self.lap_start = None       # clock time current lap started
        self.laps = []              # list of lap seconds
        self.finished_total = None

    def start(self):
        if self.running:
            return False
        now = self.clock()
        if self.session_start is None:
            self.session_start = now
            self.lap_start = now
        else:  # resume after stop: shift starts so paused time doesn't count
            paused = now - self._stopped_at
            self.session_start += paused
            self.lap_start += paused
        self.running = True
        return True

    def stop(self):
        if not self.running:
            return False
        self._stopped_at = self.clock()
        self.running = False
        return True

    def lap(self):
        """Record a lap. Returns lap seconds or None."""
        if not self.running:
            return None
        now = self.clock()
        t = now - self.lap_start
        if t < 5.0:      # ignore double-taps / accidental presses
            return None
        self.laps.append(t)
        self.lap_start = now
        return t

    def reset(self):
        self.running = False
        self.session_start = None
        self.lap_start = None
        self.laps = []

    def current(self):
        if self.lap_start is None:
            return None
        if self.running:
            return self.clock() - self.lap_start
        return self._stopped_at - self.lap_start

    def total(self):
        if self.session_start is None:
            return 0.0
        end = self.clock() if self.running else self._stopped_at
        return end - self.session_start

    def best(self):
        return min(self.laps) if self.laps else None

    def last(self):
        return self.laps[-1] if self.laps else None

    def average(self):
        return sum(self.laps) / len(self.laps) if self.laps else None

    def delta_last(self):
        """Last lap vs best lap before it (negative = faster)."""
        if len(self.laps) < 2:
            return None
        return self.laps[-1] - min(self.laps[:-1])

def load_best():
    try:
        with open(BEST_FILE) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except Exception:
        return {}

def save_best(track, lap):
    """Record lap if it's the track's all-time best. Returns True if new PB."""
    best = load_best()
    old = best.get(track)
    if old is None or lap < old:
        best[track] = lap
        try:
            os.makedirs(CFG_DIR, exist_ok=True)
            with open(BEST_FILE, "w") as f:
                json.dump(best, f, indent=1)
        except Exception:
            pass
        return True
    return False

def save_session(track, timer):
    os.makedirs(REPORT_DIR, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    base = os.path.join(REPORT_DIR, "track-%s" % stamp)
    best = timer.best()
    with open(base + ".csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["track", track])
        w.writerow(["lap", "time_s", "time", "delta_to_best_s"])
        for i, t in enumerate(timer.laps, 1):
            w.writerow([i, "%.3f" % t, fmt(t), "%.3f" % (t - best)])
    with open(base + ".txt", "w") as f:
        f.write("ANONYMOUS TRACK TIMES - %s\n" % track)
        f.write("Date: %s\nLaps: %d  Total: %s\n" %
                (datetime.now().strftime("%Y-%m-%d %H:%M"),
                 len(timer.laps), fmt(timer.total())))
        f.write("Best: %s  Average: %s\n\n" % (fmt(best), fmt(timer.average())))
        for i, t in enumerate(timer.laps, 1):
            f.write("Lap %-3d %s  (%s)%s\n" %
                    (i, fmt(t), fmt_delta(t - best),
                     "  BEST" if t == best else ""))
    return base + ".txt"

# ---------------- Gtk UI ----------------
def run_gui():
    import gi
    gi.require_version('Gtk', '3.0')
    from gi.repository import Gtk, Gdk, GLib

    class TrackApp(Gtk.Window):
        def __init__(self):
            super().__init__(title="ANONYMOUS TRACK TIMES 1.4.8")
            self.timer = LapTimer()
            self.track_idx = 0
            self.pb_flash = False
            self.set_decorated(False)
            try:
                self.fullscreen()
            except Exception:
                pass
            scr = Gdk.Screen.get_default()
            css = Gtk.CssProvider()
            css.load_from_data(b"""
            window{background:#04120b}
            label{color:#ffffff}
            .title{font-size:30px;font-weight:bold;color:#19c37d}
            .big{font-size:84px;font-weight:bold;color:#ffffff}
            .mid{font-size:26px;font-weight:bold}
            .small{font-size:16px;color:#bff5d8}
            .best{color:#ffd60a}
            .pb{color:#19c37d}
            button{background:#0a2e1c;color:#ffffff;border:4px solid #19c37d;
              border-radius:12px;font-size:20px;font-weight:bold;padding:14px 8px}
            button.sel{background:#7a1010;border:4px solid #ffd60a;color:#ffd60a}
            entry{background:#0a2e1c;color:#ffffff;font-size:20px;
              border:2px solid #19c37d;border-radius:8px;padding:8px}
            """)
            Gtk.StyleContext.add_provider_for_screen(scr, css, 800)

            root = Gtk.Box(orientation=1, spacing=8)
            root.set_margin_start(24); root.set_margin_end(24)
            root.set_margin_top(16); root.set_margin_bottom(16)
            self.add(root)

            self.title = Gtk.Label(label="ANONYMOUS TRACK TIMES")
            self.title.get_style_context().add_class("title")
            root.pack_start(self.title, False, False, 0)

            # Track picker row
            trow = Gtk.Box(orientation=0, spacing=10)
            self.track_btn = Gtk.Button(label="TRACK: " + TRACKS[0])
            self.track_btn.connect("clicked", self.cycle_track)
            self.custom = Gtk.Entry()
            self.custom.set_placeholder_text("Custom track name (type here)")
            self.pb_label = Gtk.Label(label="")
            self.pb_label.get_style_context().add_class("mid")
            self.pb_label.get_style_context().add_class("best")
            trow.pack_start(self.track_btn, True, True, 0)
            trow.pack_start(self.custom, True, True, 0)
            trow.pack_start(self.pb_label, True, True, 0)
            root.pack_start(trow, False, False, 0)

            # Big current lap
            self.current_label = Gtk.Label(label="0:00.000")
            self.current_label.get_style_context().add_class("big")
            root.pack_start(self.current_label, False, False, 0)

            # Stats row: LAST / BEST / DELTA / AVG / LAPS / TOTAL
            self.stats = Gtk.Label(label="")
            self.stats.get_style_context().add_class("mid")
            root.pack_start(self.stats, False, False, 0)

            # Lap list
            scroll = Gtk.ScrolledWindow()
            scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
            self.lap_label = Gtk.Label(label="No laps yet. START, then LAP each time you cross the line.")
            self.lap_label.get_style_context().add_class("mid")
            self.lap_label.set_halign(Gtk.Align.START)
            self.lap_label.set_valign(Gtk.Align.START)
            scroll.add(self.lap_label)
            root.pack_start(scroll, True, True, 0)

            self.status = Gtk.Label(label="Passenger presses LAP. Space/L = lap, S = start/stop, Backspace = close.")
            self.status.get_style_context().add_class("small")
            root.pack_start(self.status, False, False, 0)

            # Buttons
            brow = Gtk.Box(orientation=0, spacing=10)
            self.buttons = []
            for name, fn in [("START", self.toggle), ("LAP", self.do_lap),
                             ("RESET", self.do_reset), ("SAVE SESSION", self.do_save),
                             ("CLOSE", lambda *_: Gtk.main_quit())]:
                b = Gtk.Button(label=name)
                b.set_can_focus(False)
                b.connect("clicked", fn)
                self.buttons.append(b)
                brow.pack_start(b, True, True, 0)
            root.pack_start(brow, False, False, 0)

            self.sel = 0
            self.select(0)
            self.connect("key-press-event", self.key)
            self.connect("destroy", Gtk.main_quit)
            GLib.timeout_add(47, self.tick)
            self.refresh_pb()
            self.show_all()

        # -- helpers
        def track_name(self):
            name = TRACKS[self.track_idx]
            if name == "Custom Track":
                typed = self.custom.get_text().strip()
                return typed if typed else "Custom Track"
            return name

        def refresh_pb(self):
            pb = load_best().get(self.track_name())
            self.pb_label.set_text("PB: " + fmt(pb))

        def cycle_track(self, *_):
            if self.timer.laps or self.timer.running:
                self.status.set_text("Reset the session before changing track.")
                return
            self.track_idx = (self.track_idx + 1) % len(TRACKS)
            self.track_btn.set_label("TRACK: " + TRACKS[self.track_idx])
            self.refresh_pb()

        def select(self, i):
            self.sel = i % len(self.buttons)
            for j, b in enumerate(self.buttons):
                ctx = b.get_style_context()
                if j == self.sel:
                    ctx.add_class("sel")
                else:
                    ctx.remove_class("sel")

        def toggle(self, *_):
            if self.timer.running:
                self.timer.stop()
                self.buttons[0].set_label("START")
                self.status.set_text("Stopped. START resumes, SAVE SESSION writes the report.")
            else:
                self.timer.start()
                self.buttons[0].set_label("STOP")
                self.status.set_text("Timing - press LAP crossing the line.")

        def do_lap(self, *_):
            t = self.timer.lap()
            if t is None:
                if not self.timer.running:
                    self.status.set_text("Press START first.")
                return
            is_pb = save_best(self.track_name(), t)
            self.refresh_pb()
            self.status.set_text("Lap %d: %s%s" %
                                 (len(self.timer.laps), fmt(t),
                                  "  NEW PERSONAL BEST!" if is_pb else ""))
            self.refresh_laps()

        def do_reset(self, *_):
            if self.timer.laps and not getattr(self, "_reset_armed", False):
                self._reset_armed = True
                self.status.set_text("Press RESET again to clear %d laps (SAVE first if you want them)."
                                     % len(self.timer.laps))
                return
            self._reset_armed = False
            self.timer.reset()
            self.buttons[0].set_label("START")
            self.status.set_text("Cleared. START when ready.")
            self.refresh_laps()

        def do_save(self, *_):
            if not self.timer.laps:
                self.status.set_text("No laps to save yet.")
                return
            try:
                fn = save_session(self.track_name(), self.timer)
                self.status.set_text("Saved " + fn)
            except Exception as e:
                self.status.set_text("Save failed: %s" % e)

        def refresh_laps(self):
            laps = self.timer.laps
            if not laps:
                self.lap_label.set_text("No laps yet. START, then LAP each time you cross the line.")
                return
            best = min(laps)
            lines = []
            for i, t in enumerate(laps, 1):
                mark = "  <-- BEST" if t == best else ""
                lines.append("Lap %-3d %s   %s%s" % (i, fmt(t), fmt_delta(t - best), mark))
            self.lap_label.set_text("\n".join(reversed(lines)))  # newest on top

        def tick(self):
            cur = self.timer.current()
            self.current_label.set_text(fmt(cur if cur is not None else 0.0))
            t = self.timer
            self.stats.set_text(
                "LAST %s    BEST %s    DELTA %s    AVG %s    LAPS %d    TOTAL %s" %
                (fmt(t.last()), fmt(t.best()), fmt_delta(t.delta_last()),
                 fmt(t.average()), len(t.laps), fmt(t.total())))
            return True

        def key(self, w, e):
            # Typing in the custom-name entry wins over shortcuts.
            if self.custom.has_focus() and e.keyval not in (
                    Gdk.KEY_Escape, Gdk.KEY_Return, Gdk.KEY_Tab):
                return False
            k = {Gdk.KEY_KP_Up: Gdk.KEY_Up, Gdk.KEY_KP_Down: Gdk.KEY_Down,
                 Gdk.KEY_KP_Left: Gdk.KEY_Left, Gdk.KEY_KP_Right: Gdk.KEY_Right,
                 Gdk.KEY_KP_Enter: Gdk.KEY_Return}.get(e.keyval, e.keyval)
            if k in (Gdk.KEY_Right, Gdk.KEY_Down, Gdk.KEY_Tab):
                self.select(self.sel + 1)
            elif k in (Gdk.KEY_Left, Gdk.KEY_Up, Gdk.KEY_ISO_Left_Tab):
                self.select(self.sel - 1)
            elif k == Gdk.KEY_Return:
                self.buttons[self.sel].emit("clicked")
            elif k in (Gdk.KEY_space, Gdk.KEY_l, Gdk.KEY_L):
                self.do_lap()
            elif k in (Gdk.KEY_s, Gdk.KEY_S):
                self.toggle()
            elif k in (Gdk.KEY_BackSpace, Gdk.KEY_Escape):
                Gtk.main_quit()
            else:
                return False
            return True

    TrackApp()
    Gtk.main()

if __name__ == "__main__":
    run_gui()
OBD2_EOF_5
check_payload "$TMP/p5" py
cat > "$TMP/p6" <<'OBD2_EOF_6'
#!/usr/bin/env python3
# ANONYMOUS OBD2 Update Portal 1.4.8 (jiggle fix: button
# border 6px in both states, was 3px/7px) - progress, proof, no fake "finished".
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
        button{background:#102018;color:#eafff0;border:6px solid #19c37d;
        border-radius:16px;font-size:26px;font-weight:bold;padding:24px}
        button.sel{background:#7a1010;border:6px solid #ffd60a;color:#ffffff}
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
OBD2_EOF_6
check_payload "$TMP/p6" py
cat > "$TMP/p7" <<'OBD2_EOF_7'
#!/bin/sh
# ANONYMOUS OBD2 Bluetooth wake/power-on helper 1.4.8
# Installed as ~/.local/bin/anonymous-obd2-bluetooth and shared by
# Bluetooth Check (--interactive) and the scanner POWERHOUSE
# Bluetooth Pair / AUTO-DETECT path (no args, never prompts).
#
# Josh 2026-12-29: USB CSR dongle (0a12:0001) detected, controller
# present, but powered: 0 and rfkill MISSING. The old wake-up ran
# silently and evidently never powered the adapter - likely
# bluetoothctl power on refused without permission/polkit,
# hciconfig up needs root, rfkill was absent, and BlueZ
# AutoEnable was not set. This helper tries each step in order,
# logs every step, re-reads the powered state after each one,
# escalates to admin (passwordless sudo, or pkexec password box
# when --interactive) for hciconfig/service restart/AutoEnable,
# and never hangs waiting for a password.
# Exit: 0 = powered on, 2 = still off / no controller.
# Final line: BT-RESULT: powered=N admin=STATE fails=LIST
SELF=$(readlink -f "$0" 2>/dev/null || echo "$0")
INTERACTIVE=0
[ "${1:-}" = "--interactive" ] && INTERACTIVE=1
MAIN_CONF="${ANON_BT_MAIN_CONF:-/etc/bluetooth/main.conf}"
BT_USER="${ANON_BT_USER:-${SUDO_USER:-$USER}}"
FAILS=""
ADMIN_STATE="not-needed"

log() { echo "BT: $*"; }
nap() { [ "${ANON_BT_NO_SLEEP:-}" = "1" ] || sleep "$1"; }
note_fail() { FAILS="${FAILS:+$FAILS,}$1"; }

powered() {
  if command -v bluetoothctl >/dev/null 2>&1; then
    timeout 5 bluetoothctl show 2>/dev/null | grep -q "Powered: yes" && return 0
  fi
  if command -v hciconfig >/dev/null 2>&1; then
    timeout 5 hciconfig hci0 2>/dev/null | grep -q "UP RUNNING" && return 0
  fi
  return 1
}

controller() {
  command -v bluetoothctl >/dev/null 2>&1 && \
    timeout 5 bluetoothctl show 2>/dev/null | grep -q "^Controller" && return 0
  [ -d /sys/class/bluetooth ] && [ -n "$(ls /sys/class/bluetooth 2>/dev/null)" ] && return 0
  return 1
}

try_power() {
  # User-level power on; returns 0 if powered afterwards.
  label="$1"
  if command -v bluetoothctl >/dev/null 2>&1; then
    out=$(timeout 10 bluetoothctl power on 2>&1)
    log "$label: bluetoothctl power on -> $(echo "$out" | tail -1)"
    timeout 5 bluetoothctl pairable on >/dev/null 2>&1
    timeout 5 bluetoothctl discoverable off >/dev/null 2>&1
  else
    log "$label: bluetoothctl missing"
  fi
  nap 1
  powered
}

# ---- admin block: run as root (direct, sudo -n, or pkexec) ----
root_steps() {
  log "admin: rfkill unblock"
  if command -v rfkill >/dev/null 2>&1; then
    rfkill unblock bluetooth 2>&1 | sed 's/^/BT:   /'
    rfkill unblock all 2>&1 | sed 's/^/BT:   /'
  else
    log "admin: rfkill still missing"
  fi
  log "admin: modprobe btusb"
  modprobe btusb 2>&1 | sed 's/^/BT:   /' || log "admin: modprobe btusb failed"
  if ! pgrep -x bluetoothd >/dev/null 2>&1; then
    log "admin: starting bluetooth service"
    service bluetooth start 2>&1 | sed 's/^/BT:   /' || \
      invoke-rc.d bluetooth start 2>&1 | sed 's/^/BT:   /' || \
      systemctl start bluetooth 2>&1 | sed 's/^/BT:   /' || \
      /usr/sbin/bluetoothd 2>&1 | sed 's/^/BT:   /'
    nap 2
  fi
  # AutoEnable so BlueZ powers the adapter at boot / plug-in.
  log "admin: setting AutoEnable=true in $MAIN_CONF"
  if [ -f "$MAIN_CONF" ]; then
    cp -a "$MAIN_CONF" "$MAIN_CONF.anonymous-obd2-backup" 2>/dev/null || true
    if grep -q "^AutoEnable" "$MAIN_CONF"; then
      sed -i "s/^AutoEnable.*/AutoEnable=true/" "$MAIN_CONF" && \
        log "admin: AutoEnable updated" || log "admin: AutoEnable edit failed"
    elif grep -q "^\[Policy\]" "$MAIN_CONF"; then
      sed -i "/^\[Policy\]/a AutoEnable=true" "$MAIN_CONF" && \
        log "admin: AutoEnable added under [Policy]" || \
        log "admin: AutoEnable edit failed"
    else
      printf '\n[Policy]\nAutoEnable=true\n' >> "$MAIN_CONF" && \
        log "admin: [Policy] AutoEnable appended" || \
        log "admin: AutoEnable edit failed"
    fi
  else
    mkdir -p "$(dirname "$MAIN_CONF")" 2>/dev/null
    printf '[Policy]\nAutoEnable=true\n' > "$MAIN_CONF" 2>/dev/null && \
      log "admin: created $MAIN_CONF with AutoEnable" || \
      log "admin: could not create $MAIN_CONF"
  fi

  # bluetooth group membership (takes effect next login).
  if getent group bluetooth >/dev/null 2>&1 && [ -n "$BT_USER" ]; then
    if id -nG "$BT_USER" 2>/dev/null | grep -qw bluetooth; then
      log "admin: $BT_USER already in bluetooth group"
    elif usermod -aG bluetooth "$BT_USER" >/dev/null 2>&1; then
      log "admin: added $BT_USER to bluetooth group (applies next login/reboot)"
    else
      log "admin: could not add $BT_USER to bluetooth group"
    fi
  fi

  log "admin: hciconfig hci0 up"
  hciconfig hci0 up 2>&1 | sed 's/^/BT:   /' || log "admin: hciconfig up failed"
  try_power "admin" && { log "admin: powered ON"; return 0; }

  log "admin: restarting bluetooth service, then power on again"
  service bluetooth restart 2>&1 | sed 's/^/BT:   /' || \
    invoke-rc.d bluetooth restart 2>&1 | sed 's/^/BT:   /' || \
    systemctl restart bluetooth 2>&1 | sed 's/^/BT:   /' || \
    log "admin: service restart failed"
  nap 2
  hciconfig hci0 up 2>&1 | sed 's/^/BT:   /' || true
  try_power "admin-after-restart" && { log "admin: powered ON after restart"; return 0; }
  log "admin: still not powered after hciconfig + restart"
  return 2
}

if [ "${1:-}" = "--root-steps" ]; then
  root_steps
  exit $?
fi

# ---- main flow ----
if powered; then
  log "adapter already powered ON"
  timeout 5 bluetoothctl pairable on >/dev/null 2>&1
  echo "BT-RESULT: powered=1 admin=not-needed fails=none"
  exit 0
fi

# 1) rfkill unblock (user, then note if missing)
if command -v rfkill >/dev/null 2>&1; then
  log "rfkill unblock bluetooth/all"
  rfkill unblock bluetooth 2>&1 | sed 's/^/BT:   /' || note_fail "rfkill-unblock"
  rfkill unblock all 2>&1 | sed 's/^/BT:   /' || true
else
  log "rfkill MISSING - Bluetooth Check installs it; continuing"
  note_fail "rfkill-missing"
fi

# 2) user-level power on, a few retries
attempt=1
while [ "$attempt" -le 3 ]; do
  if try_power "try $attempt"; then
    log "powered ON (user level, try $attempt)"
    echo "BT-RESULT: powered=1 admin=not-needed fails=${FAILS:-none}"
    exit 0
  fi
  log "try $attempt: still powered off"
  attempt=$((attempt + 1))
  nap 1
done
note_fail "user-power-on"

# 3) admin escalation: root / passwordless sudo / pkexec box
ADMIN_STATE="unavailable"
if [ "$(id -u)" = "0" ]; then
  ADMIN_STATE="root"
  root_steps && ADMIN_STATE="root-ok" || ADMIN_STATE="root-failed"
elif timeout 10 sudo -n true 2>/dev/null; then
  log "admin: passwordless sudo available, running admin steps"
  if timeout 120 sudo -n sh "$SELF" --root-steps; then
    ADMIN_STATE="sudo-ok"
  else
    ADMIN_STATE="sudo-failed"
  fi
elif [ "$INTERACTIVE" = "1" ] && [ -n "${DISPLAY:-}" ] && \
     command -v pkexec >/dev/null 2>&1; then
  log "admin: password box (pkexec) - enter the laptop password"
  if timeout 300 pkexec "$SELF" --root-steps; then
    ADMIN_STATE="pkexec-ok"
  else
    ADMIN_STATE="pkexec-failed-or-cancelled"
    note_fail "admin-password"
  fi
else
  log "admin: no passwordless sudo and no password prompt available"
  note_fail "admin-unavailable"
fi
case "$ADMIN_STATE" in *-failed*) note_fail "admin-steps" ;; esac

nap 1
if powered; then
  timeout 5 bluetoothctl pairable on >/dev/null 2>&1
  log "powered ON after admin steps"
  echo "BT-RESULT: powered=1 admin=$ADMIN_STATE fails=${FAILS:-none}"
  exit 0
fi

# 4) last user-level retries after admin changes
attempt=1
while [ "$attempt" -le 2 ]; do
  if try_power "final try $attempt"; then
    log "powered ON (final try $attempt)"
    echo "BT-RESULT: powered=1 admin=$ADMIN_STATE fails=${FAILS:-none}"
    exit 0
  fi
  attempt=$((attempt + 1))
  nap 1
done

controller || note_fail "no-controller"
log "STILL NOT POWERED (admin=$ADMIN_STATE fails=$FAILS)"
echo "BT-RESULT: powered=0 admin=$ADMIN_STATE fails=${FAILS:-unknown}"
exit 2
OBD2_EOF_7
check_payload "$TMP/p7" sh
cat > "$TMP/p8" <<'OBD2_EOF_8'
#!/bin/sh
# ANONYMOUS OBD2 1.4.8 Bluetooth check.
# Josh 2026-12-29 photo: USB CSR dongle (0a12:0001) detected,
# controller present, powered: 0, rfkill MISSING, bluetoothd
# running. 1.4.8 actually powers the adapter on: installs rfkill
# if missing, then runs the shared wake helper
# (anonymous-obd2-bluetooth --interactive) which logs every step,
# escalates to admin (sudo -n / pkexec password box) for
# hciconfig up, service restart and BlueZ AutoEnable=true, and
# re-reads the powered state after each step. Only then does it
# scan ~10s for nearby OBD dongles. No silent failures, no
# password hang. Report: ~/anonymous-obd2-bluetooth-report.txt
# Usage: anonymous-obd2-bluetooth-check [--show|--run]
BIN="$HOME/.local/bin"
REPORT="$HOME/anonymous-obd2-bluetooth-report.txt"
HELPER="$BIN/anonymous-obd2-bluetooth-install"
WAKE="$BIN/anonymous-obd2-bluetooth"
UI="$BIN/anonymous-obd2-bluetooth-check-ui"
MODE="${1:---run}"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

if [ "$MODE" = "--show" ] && [ -n "${DISPLAY:-}" ] && [ -x "$UI" ]; then
  exec "$UI"
fi

say() { echo "$*" >> "$LOG"; }

# ---------- package install (rfkill / bluez), no hang ----------
apt_install() {
  # $1 = package. Passwordless sudo, else pkexec box, else
  # terminal sudo. Returns 0 if the command exists afterwards.
  pkg="$1"; cmd="$2"
  if [ "$(id -u)" = "0" ]; then
    timeout 600 apt-get install -y "$pkg" >> "$LOG" 2>&1 || {
      timeout 600 apt-get update >> "$LOG" 2>&1
      timeout 600 apt-get install -y "$pkg" >> "$LOG" 2>&1
    }
  elif timeout 10 sudo -n true 2>/dev/null; then
    say "Installing $pkg (passwordless sudo)..."
    timeout 600 sudo -n apt-get install -y "$pkg" >> "$LOG" 2>&1 || {
      timeout 600 sudo -n apt-get update >> "$LOG" 2>&1
      timeout 600 sudo -n apt-get install -y "$pkg" >> "$LOG" 2>&1
    }
  elif [ -n "${DISPLAY:-}" ] && command -v pkexec >/dev/null 2>&1; then
    say "Password box (pkexec) to install $pkg - enter the laptop password..."
    timeout 600 pkexec sh -c \
      'apt-get install -y "$1" || { apt-get update && apt-get install -y "$1"; }' \
      sh "$pkg" >> "$LOG" 2>&1 || say "pkexec install of $pkg did not complete."
  elif [ -n "${DISPLAY:-}" ]; then
    for term in roxterm lxterminal xfce4-terminal sakura qterminal \
                x-terminal-emulator xterm; do
      if command -v "$term" >/dev/null 2>&1; then
        say "Opening terminal to install $pkg - type your laptop password there..."
        timeout 600 "$term" -e sh -c \
          'sudo apt-get install -y "$1" || { sudo apt-get update && sudo apt-get install -y "$1"; }; echo; echo Finished - press Enter to close; read x' \
          sh "$pkg" >> "$LOG" 2>&1
        break
      fi
    done
  else
    say "No way to get admin rights to install $pkg (sudo needs a password, no prompt available)."
  fi
  command -v "$cmd" >/dev/null 2>&1
}

install_bluez() {
  [ -x "$HELPER" ] || return 1
  if [ "$(id -u)" = "0" ]; then timeout 900 "$HELPER" "$USER" >> "$LOG" 2>&1; return $?; fi
  if timeout 10 sudo -n true 2>/dev/null; then
    timeout 900 sudo -n "$HELPER" "$USER" >> "$LOG" 2>&1; return $?
  fi
  if [ -n "${DISPLAY:-}" ] && command -v pkexec >/dev/null 2>&1; then
    say "Password box (pkexec) for Bluetooth install..."
    timeout 900 pkexec "$HELPER" "$USER" >> "$LOG" 2>&1 && return 0
    say "pkexec did not complete."
  fi
  say "No admin route for BlueZ install."
  return 1
}

# ---------- run the check ----------
if ! command -v bluetoothctl >/dev/null 2>&1; then
  say "bluetoothctl missing - installing BlueZ + firmware..."
  install_bluez || say "BlueZ install did not complete."
fi

if ! command -v rfkill >/dev/null 2>&1; then
  say "rfkill missing - installing it (needed to unblock Bluetooth)..."
  if apt_install rfkill rfkill; then
    say "rfkill installed."
  else
    say "rfkill install FAILED - continuing without it (admin/password may be needed)."
  fi
fi

# Power the adapter on via the shared wake helper (interactive:
# pkexec password box allowed). Full step log goes in the report.
WAKE_RESULT=""
if [ -x "$WAKE" ]; then
  say "-- power-on steps --"
  timeout 420 "$WAKE" --interactive >> "$LOG" 2>&1
  WAKE_RESULT=$(grep '^BT-RESULT:' "$LOG" | tail -1)
else
  say "Wake helper $WAKE missing - trying bluetoothctl power on directly."
  timeout 10 bluetoothctl power on >> "$LOG" 2>&1
fi
ADMIN_STATE=$(echo "$WAKE_RESULT" | sed -n 's/.*admin=\([^ ]*\).*/\1/p')
FAILS=$(echo "$WAKE_RESULT" | sed -n 's/.*fails=\([^ ]*\).*/\1/p')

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
USB_BT=$(printf '%s\n' "$LSUSB" | grep -i bluetooth | head -3)
CTRL_NAME=$(printf '%s\n' "$CTL_SHOW" | sed -n 's/^[[:space:]]*Name:[[:space:]]*//p' | head -1)
CTRL_ADDR=$(printf '%s\n' "$CTL_SHOW" | sed -n 's/^Controller[[:space:]]*\([0-9A-Fa-f:]*\).*/\1/p' | head -1)

# Scan for nearby OBD dongles only once the adapter is powered.
DEVICES=""
OBD_FOUND=""
if [ "$CONTROLLER" = "1" ] && [ "$POWERED" = "1" ] && [ "$TOOLS_OK" = "1" ]; then
  say "Adapter powered - scanning ~10s for nearby OBD dongles..."
  timeout 12 bluetoothctl --timeout 10 scan on >/dev/null 2>&1
  DEVICES=$(timeout 5 bluetoothctl devices 2>&1)
  OBD_FOUND=$(printf '%s\n' "$DEVICES" | \
    grep -i -E 'obd|elm|hh|vgate|viecar|icar|konnwei' | head -5)
fi

if [ "$TOOLS_OK" = "0" ]; then
  VERDICT="BLUEZ STILL MISSING - install failed. Check Wi-Fi, tap Bluetooth Check again and enter the laptop password if asked. Photo this window."
elif [ "$CONTROLLER" = "1" ] && [ "$POWERED" = "1" ]; then
  VERDICT="BLUETOOTH DONGLE FOUND AND POWERED ON${CTRL_NAME:+ ($CTRL_NAME)} - Bluetooth Pair should work now. Ignition ON, red OBD dongle light flashing, phone Bluetooth OFF."
  [ -n "$OBD_FOUND" ] && \
    VERDICT="$VERDICT OBD dongle seen nearby: $(printf '%s' "$OBD_FOUND" | head -1 | sed 's/^Device [0-9A-Fa-f:]* //')."
elif [ "$CONTROLLER" = "1" ]; then
  VERDICT="BLUETOOTH ADAPTER FOUND BUT STILL NOT POWERED - power-on steps failed: ${FAILS:-unknown} (admin: ${ADMIN_STATE:-unknown})."
  case "$ADMIN_STATE" in
    unavailable|pkexec-failed-or-cancelled)
      VERDICT="$VERDICT Admin/password is needed: tap CHECK AGAIN and enter the laptop password in the box if it pops up." ;;
    *)
      VERDICT="$VERDICT Unplug the USB dongle, plug it back in, tap CHECK AGAIN. If it stays off, reboot with the dongle plugged in, then CHECK AGAIN." ;;
  esac
  VERDICT="$VERDICT Photo this window if it stays off."
elif [ -n "$HW_HINT" ]; then
  VERDICT="BLUETOOTH HARDWARE SEEN BUT NO CONTROLLER - driver/firmware not loading for that dongle. Reboot once with it plugged in, then CHECK AGAIN. Photo this window if it stays like this."
else
  VERDICT="NO BLUETOOTH DONGLE SEEN - plug the USB Bluetooth dongle into the Vaio, wait 5 seconds, tap CHECK AGAIN. (This Vaio has no built-in Bluetooth.)"
fi

{
  echo "ANONYMOUS OBD2 Bluetooth report - $(date)"
  echo "VERDICT: $VERDICT"
  echo
  echo "-- adapter --"
  echo "controller: ${CTRL_ADDR:-none}  name: ${CTRL_NAME:-none}  powered: $POWERED"
  echo "-- usb bluetooth --"; printf '%s\n' "${USB_BT:-none in lsusb}"
  echo "-- nearby devices --"; printf '%s\n' "${DEVICES:-not scanned}"
  echo "-- obd-looking devices --"; printf '%s\n' "${OBD_FOUND:-none seen}"
  echo "-- power-on log --"; cat "$LOG"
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

# Verdict FIRST on stdout - the UI window reads it from there.
echo "$VERDICT"
echo "Full report: $REPORT"

if [ "$MODE" = "--show" ]; then
  if [ -n "${DISPLAY:-}" ] && command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$REPORT" >/dev/null 2>&1 &
  else
    cat "$REPORT"
  fi
fi
[ "$CONTROLLER" = "1" ] && [ "$POWERED" = "1" ] && exit 0
exit 2
OBD2_EOF_8
check_payload "$TMP/p8" sh
cat > "$TMP/p9" <<'OBD2_EOF_9'
#!/usr/bin/env python3
# ANONYMOUS OBD2 Bluetooth Check window 1.4.8
# Opens straight away (the old button ran silently), runs the
# check in the background, shows one big plain verdict plus the
# full report. Arrows/Tab move, Enter opens, Esc/Backspace close.
import os
import subprocess
import threading

import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GLib, Gtk

HOME = os.path.expanduser("~")
BIN = os.path.join(HOME, ".local", "bin")
CHECK = os.path.join(BIN, "anonymous-obd2-bluetooth-check")
REPORT = os.path.join(HOME, "anonymous-obd2-bluetooth-report.txt")


class CheckWindow(Gtk.Window):
    def __init__(self):
        super().__init__(title="ANONYMOUS OBD2 Bluetooth Check 1.4.8")
        self.set_default_size(900, 620)
        self.set_position(Gtk.WindowPosition.CENTER)
        self.running = False

        css = Gtk.CssProvider()
        css.load_from_data((
            "window{background:#04140c}"
            "label{color:#ffffff}"
            ".title{font-size:26px;font-weight:bold;color:#19c37d}"
            ".verdict{font-size:19px;font-weight:bold;color:#ffd60a}"
            ".ok{font-size:19px;font-weight:bold;color:#19c37d}"
            "button{background:rgba(3,18,12,0.95);color:#ffffff;"
            "border:3px solid #19c37d;border-radius:12px;"
            "font-size:16px;font-weight:bold;padding:8px 14px}"
            "button:focus,button:hover{background:#7a1010;"
            "border:3px solid #ffd60a;color:#ffd60a}"
            "textview{background:#02100a;color:#bff5d8;"
            "font-family:monospace;font-size:13px}"
        ).encode())
        Gtk.StyleContext.add_provider_for_screen(
            Gdk.Screen.get_default(), css, 800)

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        box.set_border_width(16)
        self.add(box)

        title = Gtk.Label(label="BLUETOOTH CHECK")
        title.get_style_context().add_class("title")
        title.set_halign(Gtk.Align.START)
        box.pack_start(title, False, False, 0)

        self.verdict = Gtk.Label(
            label="Checking... plug the USB Bluetooth dongle in.")
        self.verdict.get_style_context().add_class("verdict")
        self.verdict.set_line_wrap(True)
        self.verdict.set_halign(Gtk.Align.START)
        self.verdict.set_xalign(0)
        box.pack_start(self.verdict, False, False, 0)

        scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.AUTOMATIC,
                          Gtk.PolicyType.AUTOMATIC)
        self.text = Gtk.TextView()
        self.text.set_editable(False)
        self.text.set_cursor_visible(False)
        self.text.set_wrap_mode(Gtk.WrapMode.WORD_CHAR)
        scroll.add(self.text)
        box.pack_start(scroll, True, True, 0)

        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
        self.buttons = []
        for label, action in (
                ("CHECK AGAIN", self.run_check),
                ("OPEN SCANNER", self.open_scanner),
                ("CLOSE", self.close)):
            btn = Gtk.Button(label=label)
            btn.connect("clicked", lambda _w, a=action: a())
            self.buttons.append(btn)
            row.pack_start(btn, True, True, 0)
        box.pack_start(row, False, False, 0)

        self.connect("key-press-event", self.on_key)
        self.connect("destroy", Gtk.main_quit)
        self.show_all()
        self.buttons[0].grab_focus()
        self.run_check()

    def set_verdict(self, text, ok):
        self.verdict.set_text(text)
        ctx = self.verdict.get_style_context()
        ctx.remove_class("ok" if not ok else "verdict")
        ctx.add_class("ok" if ok else "verdict")

    def run_check(self):
        if self.running:
            return
        self.running = True
        self.set_verdict(
            "Checking... powering the USB dongle ON (password box may pop up), then scanning for "
            "the OBD dongle (about 20 seconds).", ok=False)
        threading.Thread(target=self._worker, daemon=True).start()

    def _worker(self):
        verdict, ok = "Check did not run - photo this window.", False
        try:
            proc = subprocess.run(
                [CHECK, "--run"], capture_output=True, text=True,
                timeout=900)
            lines = [ln for ln in proc.stdout.splitlines() if ln.strip()]
            for ln in lines:
                if ln.startswith(("BLUETOOTH", "NO BLUETOOTH", "BLUEZ")):
                    verdict = ln
                    break
            else:
                if lines:
                    verdict = lines[0]
            ok = proc.returncode == 0
        except Exception as exc:
            verdict = "Check failed (%s) - photo this window." % exc
        report = ""
        try:
            with open(REPORT) as fh:
                report = fh.read()
        except Exception:
            pass
        GLib.idle_add(self._done, verdict, ok, report)

    def _done(self, verdict, ok, report):
        self.running = False
        self.set_verdict(verdict, ok)
        self.text.get_buffer().set_text(report or verdict)
        return False

    def open_scanner(self):
        path = os.path.join(BIN, "anonymous-obd2-scanner")
        if os.path.exists(path):
            subprocess.Popen([path], start_new_session=True)
        self.close()

    def close(self):
        Gtk.main_quit()

    def on_key(self, _widget, event):
        if event.keyval in (Gdk.KEY_Escape, Gdk.KEY_BackSpace):
            self.close()
            return True
        return False


if __name__ == "__main__":
    CheckWindow()
    Gtk.main()
OBD2_EOF_9
check_payload "$TMP/p9" py
if [ "$FAIL" != 0 ]; then echo "Payload check FAILED - nothing installed."; exit 1; fi
echo "All 10 payloads syntax+marker checked OK."
install_payload "$TMP/p0" "anonymous-obd2-desktop"
install_payload "$TMP/p1" "anonymous-obd2-scanner"
install_payload "$TMP/p2" "evadn-obd2"
install_payload "$TMP/p3" "anonymous-obd2-powerhouse"
install_payload "$TMP/p4" "anonymous-dyno"
install_payload "$TMP/p5" "anonymous-track-times"
install_payload "$TMP/p6" "anonymous-update-portal"
install_payload "$TMP/p7" "anonymous-obd2-bluetooth"
install_payload "$TMP/p8" "anonymous-obd2-bluetooth-check"
install_payload "$TMP/p9" "anonymous-obd2-bluetooth-check-ui"
if [ "$FAIL" != 0 ]; then echo "Install FAILED - see above."; exit 1; fi
# Terminal ensure (1.4.0): desktop Terminal button needs a real terminal.
if ! command -v roxterm lxterminal xfce4-terminal sakura terminator qterminal mate-terminal gnome-terminal konsole tilix alacritty kitty foot wezterm terminology pterm urxvt rxvt aterm Eterm mlterm tilda guake yakuake st xterm uxterm x-terminal-emulator sensible-terminal >/dev/null 2>&1; then
  echo "No terminal found - trying lxterminal install (best effort, no hang)..."
  sudo -n apt-get install -y lxterminal >/dev/null 2>&1 \
    || sudo -n sh -c 'apt-get update && apt-get install -y lxterminal' >/dev/null 2>&1 \
    || echo "NOTE terminal install needs admin - Bluetooth Check / Update Portal can prompt."
fi
# Close old app copies ancestor-safe (never the portal, never our parents).
python3 - <<'PYEOF'
import os, signal
me = os.getpid(); keep = {me}
pid = me
for _ in range(32):
    try:
        stat = open("/proc/%d/stat" % pid).read().rsplit(")", 1)[1].split()
        pid = int(stat[1])
    except Exception:
        break
    if pid <= 1: break
    keep.add(pid)
names = ("anonymous-obd2-desktop", "anonymous-obd2-scanner", "evadn-obd2",
         "anonymous-obd2-powerhouse", "anonymous-dyno",
         "anonymous-track-times", "anonymous-obd2-bluetooth-check-ui")
for entry in os.listdir("/proc"):
    if not entry.isdigit() or int(entry) in keep:
        continue
    try:
        cmd = open("/proc/%s/cmdline" % entry, "rb").read().decode("utf-8", "ignore")
    except Exception:
        continue
    if "anonymous-update-portal" in cmd or "obd2-upgrade" in cmd:
        continue
    if any(n in cmd for n in names):
        try:
            os.kill(int(entry), signal.SIGTERM)
            print("Closed old app pid", entry)
        except Exception:
            pass
PYEOF
printf '%s\n' "$VERSION" > "$CFG/version"
printf '%s\n' "$VERSION" > "$CFG/version.txt"
printf '%s\n' "$VERSION" | sudo -n tee /etc/evadn-release >/dev/null 2>&1 || true
echo "Markers set: $VERSION"
if [ -n "${DISPLAY:-}" ]; then
  nohup "$BIN/anonymous-obd2-desktop" >/dev/null 2>&1 &
  sleep 1
  nohup "$BIN/anonymous-obd2-scanner" >/dev/null 2>&1 &
  echo "Relaunched desktop panel + scanner."
fi
echo "ANONYMOUS OBD2 1.4.8 installed OK."
