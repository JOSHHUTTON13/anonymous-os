#!/bin/bash
# ANONYMOUS OBD2 1.2.7 - deliver Josh's own firmware bundle (encrypted)
VERSION="ANONYMOUS OBD2 1.2.7 32-bit"
echo "Installing $VERSION ..."
mkdir -p "$HOME/.local/bin" "$HOME/Desktop" "$HOME/.config/anonymous-obd2" \
         "$HOME/My Firmware (drop in here)" "$HOME/Firmware Library"
cat > "$HOME/.local/bin/anonymous-firmware-fetch" <<'PYEOF'
#!/usr/bin/env python3
"""ANONYMOUS OBD2 1.2.7 - fetch Josh's own firmware bundle.

The bundle is AES-256 encrypted; the password is given to Josh
privately and typed here. Nothing is downloaded or unpacked until
the password decrypts it and every zip hash matches.
"""
import hashlib, os, shutil, subprocess, sys, tarfile, tempfile
import threading, urllib.request, zipfile

URL = os.environ.get(
    "FW_URL",
    "https://muse.ai/files/624139017459141/4565692916986673/"
    "fcp6c5hg60jwab4a9rtfive3/firmware-1.2.7.enc")
ENC_SHA = "6f0499bac46f187be6194df99281f65d654e1aa50aa5ff635af36eac591164d2"
ZIP_SHA = {
    "Holden.zip":
        "deb8d058a3ba69913aa6b05ff67caa8fde4af1cb4006e5df7e557565a930e153",
    "Maintenance_TOYOTA.zip":
        "c51a06c2a5bc5f0d9ce0e686bad42f71cffaef607f1b7edc573c6a2f6009e172",
    "Maintenance_CHRYSLER.zip":
        "09e85f3d8b811f086236dba6fe963d6fd79514ea30f3f0849991b5eed8223944",
}
HOME = os.path.expanduser("~")
DROP = os.path.join(HOME, "My Firmware (drop in here)")
LIB = os.path.join(HOME, "Firmware Library")
DESKTOP = os.path.join(HOME, "Desktop")
CACHE = os.path.join(HOME, ".cache", "anonymous-obd2")
ENC = os.path.join(CACHE, "firmware-1.2.7.enc")
LOG = os.path.join(HOME, "anonymous-firmware-fetch.log")


def log(msg):
    try:
        with open(LOG, "a") as f:
            f.write(str(msg) + "\n")
    except Exception:
        pass


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def download(status):
    os.makedirs(CACHE, exist_ok=True)
    if os.path.exists(ENC) and sha256(ENC) == ENC_SHA:
        status("Firmware bundle already downloaded.")
        return
    status("Downloading your firmware bundle (92 MB)...")
    part = ENC + ".part"
    req = urllib.request.Request(URL, headers={"User-Agent": "ANONYMOUS-OBD2"})
    with urllib.request.urlopen(req, timeout=60) as r, open(part, "wb") as f:
        total = int(r.headers.get("Content-Length") or 0)
        done = 0
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            f.write(chunk)
            done += len(chunk)
            if total:
                status("Downloading... %d%%" % (done * 100 // total))
    if sha256(part) != ENC_SHA:
        os.remove(part)
        raise RuntimeError("Download did not match its checksum - try again.")
    os.replace(part, ENC)
    status("Download complete and verified.")


def decrypt(password, status):
    status("Unlocking bundle...")
    os.makedirs(CACHE, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="fw127-", dir=CACHE)
    tar_path = os.path.join(tmp, "bundle.tar")
    env = dict(os.environ, FW_PW=password)
    p = subprocess.run(
        ["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-iter",
         "200000", "-in", ENC, "-out", tar_path, "-pass", "env:FW_PW"],
        env=env, capture_output=True, text=True)
    if p.returncode != 0:
        shutil.rmtree(tmp, ignore_errors=True)
        raise RuntimeError("Wrong password - check it and try again.")
    out = os.path.join(tmp, "zips")
    os.makedirs(out)
    with tarfile.open(tar_path) as tf:
        for m in tf.getmembers():
            name = os.path.basename(m.name)
            if name not in ZIP_SHA or not m.isfile():
                continue
            src = tf.extractfile(m)
            with open(os.path.join(out, name), "wb") as f:
                shutil.copyfileobj(src, f)
    for name, want in ZIP_SHA.items():
        got = os.path.join(out, name)
        if not os.path.exists(got) or sha256(got) != want:
            shutil.rmtree(tmp, ignore_errors=True)
            raise RuntimeError(name + " did not verify - nothing installed.")
    return tmp, out


def safe_unpack(zip_path, dest, status):
    os.makedirs(dest, exist_ok=True)
    count = 0
    with zipfile.ZipFile(zip_path) as zf:
        for info in zf.infolist():
            name = info.filename.replace("\\", "/")
            if name.startswith("/") or ".." in name.split("/"):
                continue
            target = os.path.join(dest, name)
            if info.is_dir():
                os.makedirs(target, exist_ok=True)
                continue
            os.makedirs(os.path.dirname(target), exist_ok=True)
            with zf.open(info) as src, open(target, "wb") as f:
                shutil.copyfileobj(src, f)
            count += 1
    return count


def make_launcher(name, exec_cmd, comment):
    os.makedirs(DESKTOP, exist_ok=True)
    safe = "".join(c if c.isalnum() or c in " -_" else "-" for c in name)
    path = os.path.join(DESKTOP, safe + ".desktop")
    with open(path, "w") as f:
        f.write("[Desktop Entry]\nType=Application\nName=%s\n"
                "Comment=%s\nExec=%s\nTerminal=false\n"
                "Categories=Utility;\n" % (name, comment, exec_cmd))
    os.chmod(path, 0o755)
    return path


def install(password, status):
    download(status)
    tmp, zips_dir = decrypt(password, status)
    try:
        os.makedirs(DROP, exist_ok=True)
        os.makedirs(LIB, exist_ok=True)
        launchers = []
        for name in sorted(ZIP_SHA):
            src = os.path.join(zips_dir, name)
            stem = name[:-4]
            dest = os.path.join(LIB, stem)
            try:
                part = os.path.join(DROP, name + ".part")
                shutil.copy2(src, part)
                os.replace(part, os.path.join(DROP, name))
                status("Unpacking %s..." % name)
                n = safe_unpack(src, dest, status)
                status("%s: %d files unpacked." % (stem, n))
            except Exception as e:
                status("%s kept as zip (install: %s)." % (stem, e))
                continue
            for root, _dirs, files in os.walk(dest):
                for fn in sorted(files):
                    low = fn.lower()
                    full = os.path.join(root, fn)
                    label = os.path.splitext(fn)[0] + " (Firmware)"
                    if low.endswith(".exe"):
                        launchers.append(make_launcher(
                            label, 'wine "%s"' % full, "Josh firmware tool"))
                    elif low.endswith(".msi"):
                        launchers.append(make_launcher(
                            label, 'wine msiexec /i "%s"' % full,
                            "Josh firmware tool"))
                    elif low.endswith(".apk"):
                        launchers.append(make_launcher(
                            label,
                            'sh -c \'waydroid app install "$1"\' _ "%s"' % full,
                            "Josh firmware app"))
                    if len(launchers) >= 12:
                        break
        make_launcher("Firmware Library", 'xdg-open "%s"' % LIB,
                      "Holden / Toyota / Chrysler firmware")
        cfg = os.path.join(HOME, ".config", "anonymous-obd2")
        os.makedirs(cfg, exist_ok=True)
        with open(os.path.join(cfg, "firmware-1.2.7.done"), "w") as f:
            for name in sorted(ZIP_SHA):
                f.write("%s %s\n" % (ZIP_SHA[name], name))
        msg = ("Done. Zips are in 'My Firmware (drop in here)', unpacked "
               "in 'Firmware Library' on the desktop.")
        if launchers:
            msg += " %d tool launcher(s) added." % len(launchers)
        else:
            msg += (" No PC/Android app inside - these are tool firmware "
                    "packages, ready in the library for your Vident.")
        status(msg)
        log(msg)
        return msg
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def gui():
    import gi
    gi.require_version("Gtk", "3.0")
    from gi.repository import Gtk, Gdk, GLib
    win = Gtk.Window(title="ANONYMOUS OBD2 - MY FIRMWARE")
    win.fullscreen()
    css = Gtk.CssProvider()
    css.load_from_data(b"""
      window{background:#06110a;}
      label{color:#d8ffe2;font-size:20px;}
      .title{color:#7dff9a;font-size:34px;font-weight:bold;}
      entry{font-size:24px;min-height:56px;background:#0d2417;color:#fff;}
      button{font-size:24px;min-height:64px;background:#14532d;color:#fff;
             border:3px solid #7dff9a;border-radius:12px;}
    """)
    Gtk.StyleContext.add_provider_for_screen(
        Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=18)
    box.set_margin_top(60); box.set_margin_start(80); box.set_margin_end(80)
    title = Gtk.Label(label="MY FIRMWARE")
    title.get_style_context().add_class("title")
    sub = Gtk.Label(label="Holden + Toyota + Chrysler packages.\n"
                          "Type the password Sammy gave you, then FETCH.")
    sub.set_justify(Gtk.Justification.CENTER)
    entry = Gtk.Entry()
    entry.set_visibility(False)
    entry.set_placeholder_text("password")
    btn = Gtk.Button(label="FETCH MY FIRMWARE")
    status = Gtk.Label(label="Ready.")
    status.set_line_wrap(True)
    status.set_justify(Gtk.Justification.CENTER)
    for w in (title, sub, entry, btn, status):
        box.pack_start(w, False, False, 0)
    win.add(box)
    busy = [False]

    def set_status(m):
        GLib.idle_add(status.set_text, str(m))
        log(m)

    def run():
        try:
            install(entry.get_text().strip(), set_status)
        except Exception as e:
            set_status(str(e))
        finally:
            busy[0] = False
            GLib.idle_add(btn.set_sensitive, True)

    def start(*_):
        if busy[0] or not entry.get_text().strip():
            return
        busy[0] = True
        btn.set_sensitive(False)
        threading.Thread(target=run, daemon=True).start()

    btn.connect("clicked", start)
    entry.connect("activate", start)

    def keys(_w, ev):
        if ev.keyval == Gdk.KEY_Escape and not busy[0]:
            Gtk.main_quit()
            return True
        return False
    win.connect("key-press-event", keys)
    win.connect("destroy", Gtk.main_quit)
    win.show_all()
    entry.grab_focus()
    Gtk.main()


if __name__ == "__main__":
    if "--cli" in sys.argv or os.environ.get("FW_NO_GUI"):
        pw = os.environ.get("FW_PASSWORD", "")
        if not pw:
            print("FW_PASSWORD not set"); sys.exit(2)
        try:
            print(install(pw, print))
        except Exception as e:
            print("ERROR:", e); sys.exit(1)
    else:
        gui()
PYEOF
chmod +x "$HOME/.local/bin/anonymous-firmware-fetch"
cat > "$HOME/Desktop/Get My Firmware.desktop" <<DESKEOF
[Desktop Entry]
Type=Application
Name=Get My Firmware
Comment=Holden / Toyota / Chrysler firmware packages
Exec=$HOME/.local/bin/anonymous-firmware-fetch
Terminal=false
Categories=Utility;
DESKEOF
chmod +x "$HOME/Desktop/Get My Firmware.desktop"
echo "$VERSION" > "$HOME/.config/anonymous-obd2/version"
echo "$VERSION installed. Opening MY FIRMWARE - type the password Sammy gave you."
if [ -n "${DISPLAY:-}" ] && [ -z "${FW_NO_LAUNCH:-}" ]; then
  (setsid "$HOME/.local/bin/anonymous-firmware-fetch" >/dev/null 2>&1 &) || true
fi
