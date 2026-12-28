#!/bin/bash
# ANONYMOUS OBD2 1.4.6 - Dyno keys root-cause fix.
# Josh 2026-12-29: Dyno arrows dead on 1.4.5 (Key: -, Focus: ?),
# every other section fine. Cause: Dyno's own connect() method
# shadowed Gtk.Widget.connect, so its key/focus/map/destroy
# handlers were never registered - each self.connect(...) ran
# the dongle search instead. Renamed to connect_dongle, plus
# seat keyboard grab + focus polling. Carries all of 1.4.5
# (panel yields focus, Bluetooth power-on, Terminal, jiggle).
# Diagnostics only - no flashing/tuning/keys/odometer.
VERSION="ANONYMOUS OBD2 1.4.6 32-bit"
HOME_DIR="${HOME:-/home/josh}"
BIN="$HOME_DIR/.local/bin"
CFG="$HOME_DIR/.config/anonymous-obd2"
BACKUP="$CFG/backup-1.4.6"
LOCK="$CFG/upgrading"
mkdir -p "$BIN" "$CFG" "$BACKUP"
if [ -e "$LOCK" ]; then
  echo "Another OBD2 update is already running - wait for it."
  # Stale lock from a crashed update must not brick updates.
  if [ -n "$(find "$LOCK" -mmin +30 2>/dev/null)" ]; then
    echo "Lock is stale (>30 min), clearing it."
    rm -f "$LOCK"
  else
    exit 1
  fi
fi
touch "$LOCK"
STAGE="$(mktemp -d)"
cleanup() { rm -f "$LOCK"; rm -rf "$STAGE"; }
trap cleanup EXIT
echo "Installing $VERSION ..."
FAIL=0

install_payload() {
  # $1 = installed name, payload on stdin
  name="$1"
  tmp="$STAGE/$name"
  cat > "$tmp"
  case "$name" in
    anonymous-obd2-bluetooth|anonymous-obd2-bluetooth-check)
      sh -n "$tmp" || { echo "FAIL syntax: $name"; FAIL=1; return; } ;;
    *)
      python3 -m py_compile "$tmp" 2>/dev/null || { echo "FAIL syntax: $name"; FAIL=1; return; } ;;
  esac
  if ! grep -q "1.4.6" "$tmp"; then
    echo "FAIL marker: $name does not name 1.4.6"; FAIL=1; return
  fi
  for dir in "$BIN" "$HOME_DIR/bin" /usr/local/bin /usr/bin; do
    dest="$dir/$name"
    if [ "$dir" = "$BIN" ] || [ -e "$dest" ]; then
      if [ -e "$dest" ]; then
        cp -f "$dest" "$BACKUP/$(echo "$dir" | tr / _)-$name.bak" 2>/dev/null || true
      fi
      if cp -f "$tmp" "$dest" 2>/dev/null; then
        chmod +x "$dest" 2>/dev/null || true
        echo "OK $dest"
      elif sudo -n cp -f "$tmp" "$dest" 2>/dev/null; then
        sudo -n chmod +x "$dest" 2>/dev/null || true
        echo "OK $dest (sudo)"
      else
        echo "WARN could not replace $dest (no permission)"
        [ "$dir" = "$BIN" ] && FAIL=1
      fi
    fi
  done
}

install_payload anonymous-obd2-desktop <<'PAYLOAD_ANONYMOUS_OBD2_DESKTOP'
#!/usr/bin/env python3
# ANONYMOUS OBD2 desktop panel 1.4.6
# 1.4.6 Dyno keys: this panel is a fullscreen-size window and
# used to stay mapped holding keyboard focus when it launched
# Dyno, so arrows went to the panel behind Dyno and Dyno saw
# nothing (menu keys worked, Dyno keys dead). Now launching
# any app yields: panel iconifies, its key snooper goes quiet
# while the app is open, and watched apps (Dyno/Track/Portal/
# Bluetooth Check) bring the panel back when they close.
# Super / DESKTOP tile raises it any time.
# 1.4.6 jiggle fix: selected border was 4px vs 2px unselected,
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
        super().__init__(title="ANONYMOUS OBD2 Desktop 1.4.6")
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
PAYLOAD_ANONYMOUS_OBD2_DESKTOP

install_payload anonymous-obd2-scanner <<'PAYLOAD_ANONYMOUS_OBD2_SCANNER'
#!/usr/bin/env python3
# ANONYMOUS OBD2 scanner home screen 1.4.6 (jiggle fix:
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
        super().__init__(title="ANONYMOUS OBD2 1.4.6")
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
        sub = Gtk.Label(label="1.4.6  \u2022  POWERHOUSE DIAGNOSTICS  \u2022  USB  \u2022  BLUETOOTH  \u2022  WI-FI")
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
PAYLOAD_ANONYMOUS_OBD2_SCANNER

install_payload anonymous-dyno <<'PAYLOAD_ANONYMOUS_DYNO'
#!/usr/bin/env python3
# ANONYMOUS DYNO 1.4.6 - separate dyno app for ANONYMOUS OBD2 OS.
# 1.4.6 ROOT CAUSE FOUND (keys dead through 1.4.2 + 1.4.5):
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
            self._write((c + "\r").encode())
            return self._read(wait)
    def init(self):
        self.cmd("ATZ", 3)
        for c in ("ATE0", "ATL0", "ATS0", "ATH0", "ATSP0"):
            self.cmd(c)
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
            super().__init__(title="ANONYMOUS DYNO 1.4.6")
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
PAYLOAD_ANONYMOUS_DYNO

install_payload anonymous-track-times <<'PAYLOAD_ANONYMOUS_TRACK_TIMES'
#!/usr/bin/env python3
# ANONYMOUS TRACK TIMES 1.4.6 - separate lap timer app for ANONYMOUS OBD2 OS.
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
            super().__init__(title="ANONYMOUS TRACK TIMES 1.4.6")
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
PAYLOAD_ANONYMOUS_TRACK_TIMES

install_payload anonymous-update-portal <<'PAYLOAD_ANONYMOUS_UPDATE_PORTAL'
#!/usr/bin/env python3
# ANONYMOUS OBD2 Update Portal 1.4.6 (jiggle fix: button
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
PAYLOAD_ANONYMOUS_UPDATE_PORTAL

install_payload anonymous-obd2-bluetooth <<'PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH'
#!/bin/sh
# ANONYMOUS OBD2 Bluetooth wake/power-on helper 1.4.6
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
PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH

install_payload anonymous-obd2-bluetooth-check <<'PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH_CHECK'
#!/bin/sh
# ANONYMOUS OBD2 1.4.6 Bluetooth check.
# Josh 2026-12-29 photo: USB CSR dongle (0a12:0001) detected,
# controller present, powered: 0, rfkill MISSING, bluetoothd
# running. 1.4.6 actually powers the adapter on: installs rfkill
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
PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH_CHECK

install_payload anonymous-obd2-bluetooth-check-ui <<'PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH_CHECK_UI'
#!/usr/bin/env python3
# ANONYMOUS OBD2 Bluetooth Check window 1.4.6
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
        super().__init__(title="ANONYMOUS OBD2 Bluetooth Check 1.4.6")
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
PAYLOAD_ANONYMOUS_OBD2_BLUETOOTH_CHECK_UI

# Terminal ensure (carried from 1.4.0/1.4.4): panel Terminal
# button needs a real terminal; install lxterminal if none.
TERM_FOUND=""
for t in roxterm lxterminal xfce4-terminal sakura terminator qterminal mate-terminal gnome-terminal konsole tilix alacritty kitty foot wezterm terminology pterm urxvt rxvt aterm Eterm mlterm tilda guake yakuake st xterm uxterm x-terminal-emulator sensible-terminal; do
  if command -v "$t" >/dev/null 2>&1; then TERM_FOUND="$t"; break; fi
done
if [ -n "$TERM_FOUND" ]; then
  echo "Terminal found: $TERM_FOUND"
elif [ -n "${ANONYMOUS_OBD2_SKIP_APT:-}" ]; then
  echo "WARN no terminal found, apt skipped by env"
else
  echo "No terminal found - installing lxterminal ..."
  if sudo -n true 2>/dev/null; then
    timeout 180 sudo -n apt-get install -y lxterminal >/dev/null 2>&1 || \
      { timeout 180 sudo -n apt-get update >/dev/null 2>&1; timeout 180 sudo -n apt-get install -y lxterminal >/dev/null 2>&1; }
  elif command -v pkexec >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
    timeout 240 pkexec apt-get install -y lxterminal >/dev/null 2>&1 || true
  fi
  if command -v lxterminal >/dev/null 2>&1; then
    echo "Terminal installed: lxterminal"
  else
    echo "WARN terminal install did not land - Terminal button will say so"
  fi
fi

if [ "$FAIL" != "0" ]; then
  echo "FAILED: $VERSION payload problem, markers NOT updated."
  exit 1
fi

# Close old panel/menus ancestor-safe (never the portal running
# this update, never our own ancestors).
python3 - <<'PYEOF'
import os, signal
anc = set()
pid = os.getpid()
while pid > 1:
    anc.add(pid)
    try:
        with open("/proc/%d/stat" % pid) as fh:
            pid = int(fh.read().rsplit(") ", 1)[1].split()[1])
    except Exception:
        break
targets = ("anonymous-obd2-desktop", "anonymous-dyno",
           "anonymous-track-times", "anonymous-obd2-scanner",
           "anonymous-obd2-bluetooth-check-ui")
for entry in os.listdir("/proc"):
    if not entry.isdigit():
        continue
    p = int(entry)
    if p in anc:
        continue
    try:
        with open("/proc/%d/cmdline" % p, "rb") as fh:
            cmd = fh.read().decode("utf-8", "ignore")
    except Exception:
        continue
    if "anonymous-update-portal" in cmd:
        continue
    if any(t in cmd for t in targets):
        try:
            os.kill(p, signal.SIGTERM)
            print("Closed old:", cmd.split("\0")[0])
        except Exception:
            pass
PYEOF
sleep 1

# Both version markers.
printf '%s\n' "$VERSION" > "$CFG/version"
printf '%s\n' "$VERSION" > "$CFG/version.txt"
echo "Markers: $VERSION"

# Relaunch panel + scanner (supervisor also keeps them alive).
if [ -n "${DISPLAY:-}" ] && [ -z "${ANONYMOUS_OBD2_NO_RELAUNCH:-}" ]; then
  nohup "$BIN/anonymous-obd2-desktop" >/dev/null 2>&1 &
  ( sleep 1; nohup "$BIN/anonymous-obd2-scanner" >/dev/null 2>&1 & ) >/dev/null 2>&1 &
  echo "Panel + scanner relaunched."
else
  echo "Relaunch skipped (no DISPLAY or env) - supervisor/boot will start them."
fi
echo "DONE $VERSION"
