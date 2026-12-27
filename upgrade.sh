#!/bin/bash
# ANONYMOUS upgrade to 1.0.4 — run on an installed 1.0.x system, no reinstall.
# Idempotent: safe to run again. Asks for sudo password. Consent-based
# Remote Help only: RustDesk does NOT run at boot, no unattended password.
set -u
VERSION="1.0.4"
RUSTDESK_VER="1.5.5"
WALL="/usr/share/backgrounds/evadn/anonymous-hacker-wallpaper.png"
echo "=============================================="
echo "  ANONYMOUS upgrade to $VERSION"
echo "  Wi-Fi tray, Flathub, Browser, hacker wallpaper,"
echo "  Remote Help - Sammy (only when YOU open it)"
echo "=============================================="
if [ "$(id -u)" = "0" ] && [ -n "${SUDO_USER:-}" ]; then
  echo "Run me as your normal user, not with sudo in front. I will ask for the password."
  exit 1
fi
sudo -v || { echo "Need sudo to upgrade."; exit 1; }

echo "[1/7] Packages..."
sudo apt-get update
sudo apt-get install -y network-manager-gnome gnome-software gnome-software-plugin-flatpak flatpak curl zenity alien gdebi libxdo3 gstreamer1.0-pipewire || true
# StatusNotifier plugin where the release has it (XFCE 4.18 panel has it built in)
sudo apt-get install -y xfce4-statusnotifier-plugin 2>/dev/null || true

echo "[2/7] RustDesk (Remote Help)..."
if ! command -v rustdesk >/dev/null 2>&1; then
  TMPD="$(mktemp -d)"
  if curl -fsSL -o "$TMPD/rustdesk.deb" "https://github.com/rustdesk/rustdesk/releases/download/${RUSTDESK_VER}/rustdesk-${RUSTDESK_VER}-x86_64.deb"; then
    sudo apt-get install -y "$TMPD/rustdesk.deb" || sudo dpkg -i "$TMPD/rustdesk.deb" || true
    sudo apt-get install -f -y || true
  else
    echo "  Could not download RustDesk - check internet and run me again."
  fi
  rm -rf "$TMPD"
fi
# Consent only: never autostart, no unattended access service.
sudo systemctl disable --now rustdesk.service 2>/dev/null || true
sudo rm -f /etc/xdg/autostart/rustdesk.desktop
rm -f "$HOME/.config/autostart/rustdesk.desktop"

echo "[3/7] Remote Help + Browser helpers..."
sudo tee /usr/local/bin/evadn-remote-help >/dev/null <<'EOF'
#!/bin/bash
# Consent-based remote help: only runs when Josh opens it, he reads the
# ID + one-time code to Sammy each time. No unattended access.
if command -v zenity >/dev/null 2>&1; then
  zenity --info --title="Remote Help - Sammy" --width=420 \
    --text="Remote Help is about to open.\n\nRead Sammy the ID and the one-time code it shows.\nSammy can only connect while this is open and only with that code.\nClose it and access ends. Nothing runs in the background." 2>/dev/null || true
fi
exec rustdesk "$@"
EOF
sudo tee /usr/local/bin/evadn-browser >/dev/null <<'EOF'
#!/bin/bash
# ANONYMOUS Browser (Chromium) with Firefox fallback if it dies on start.
START=$(date +%s)
chromium --no-first-run --disable-dev-shm-usage --homepage="file:///usr/share/evadn-os/homepage.html" "$@"
RC=$?
END=$(date +%s)
if [ $RC -ne 0 ] && [ $((END-START)) -lt 5 ]; then
  exec firefox-esr "file:///usr/share/evadn-os/homepage.html" "$@"
fi
exit $RC
EOF
sudo chmod 755 /usr/local/bin/evadn-remote-help /usr/local/bin/evadn-browser
mkdir -p "$HOME/Desktop"
cat > "$HOME/Desktop/Remote Help - Sammy.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Remote Help - Sammy
Comment=Open only when you want Sammy to help - read her the ID and code
Exec=evadn-remote-help
Icon=rustdesk
Terminal=false
Categories=Network;RemoteAccess;
EOF
chmod 755 "$HOME/Desktop/Remote Help - Sammy.desktop"
sudo tee /usr/share/applications/anonymous-remote-help.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=Remote Help - Sammy
Comment=Open only when you want Sammy to help - read her the ID and code
Exec=evadn-remote-help
Icon=rustdesk
Terminal=false
Categories=Network;RemoteAccess;
EOF
sudo chmod 644 /usr/share/applications/anonymous-remote-help.desktop

echo "[4/7] Wi-Fi tray icon..."
mkdir -p "$HOME/.config/autostart"
# Stop the duplicate system autostart racing ours
cat > "$HOME/.config/autostart/nm-applet.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Network
Hidden=true
EOF
cat > "$HOME/.config/autostart/anonymous-nm-applet.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Network (Wi-Fi)
Comment=Wi-Fi / ethernet tray icon
Exec=sh -c "sleep 2; exec nm-applet"
Icon=nm-device-wireless
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
chmod 644 "$HOME/.config/autostart/"*.desktop
if [ -n "${DISPLAY:-}" ]; then
  pkill -x nm-applet 2>/dev/null || true
  sleep 1
  nohup nm-applet >/dev/null 2>&1 &
fi

echo "[5/7] Flathub + Software install links..."
sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
mkdir -p "$HOME/.config"
touch "$HOME/.config/mimeapps.list"
python3 - <<'PY' 2>/dev/null || true
import configparser, os
p = os.path.expanduser("~/.config/mimeapps.list")
c = configparser.ConfigParser(interpolation=None)
c.optionxform = str
c.read(p)
if not c.has_section("Default Applications"):
    c.add_section("Default Applications")
for mime in ["application/vnd.flatpak.ref","application/vnd.flatpak.repo",
             "application/vnd.flatpak","application/vnd.debian.binary-package",
             "application/x-deb","application/vnd.appimage",
             "application/x-iso9660-appimage","application/x-shellscript",
             "text/x-shellscript","application/x-rpm",
             "application/x-redhat-package-manager"]:
    c.set("Default Applications", mime, "anonymous-install-linux.desktop")
c.set("Default Applications", "x-scheme-handler/appstream", "org.gnome.Software.desktop")
c.set("Default Applications", "x-scheme-handler/flatpak", "org.gnome.Software.desktop")
with open(p, "w") as f:
    c.write(f, space_around_delimiters=False)
PY

# Double-click Linux installers: .deb .flatpakref .flatpak .AppImage .run/.sh .rpm
sudo tee /usr/local/bin/evadn-install-linux >/dev/null <<'HELPER_EOF'
#!/bin/bash
# Double-click Linux installer handler: .deb .flatpakref .flatpak
# .AppImage .run .sh .rpm — confirm first, no typing commands.
F="$1"
[ -n "$F" ] && [ -f "$F" ] || { zenity --error --text="No installer file given." 2>/dev/null; exit 1; }
NAME="$(basename "$F")"
confirm() { zenity --question --title="Install $NAME?" --width=420 --text="$1" 2>/dev/null; }
run_term() { xfce4-terminal --title="Installing $NAME" -e "bash -c '$1; echo; echo Done - press Enter to close.; read -r'"; }
case "$(echo "$NAME" | tr 'A-Z' 'a-z')" in
  *.deb)
    confirm "Install this Debian package?\n\n$NAME\n\nYou may be asked for your password." || exit 0
    if command -v gdebi-gtk >/dev/null 2>&1; then exec gdebi-gtk "$F"; fi
    run_term "sudo apt-get install -y \"\$1\"" _ "$F" ;;
  *.flatpakref)
    confirm "Install this Flatpak app from its software source?\n\n$NAME" || exit 0
    run_term "flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo; flatpak install --user -y \"\$1\"" _ "$F" ;;
  *.flatpak)
    confirm "Install this Flatpak bundle?\n\n$NAME" || exit 0
    run_term "flatpak install --user -y --bundle \"\$1\"" _ "$F" ;;
  *.appimage)
    chmod +x "$F"
    exec "$F" ;;
  *.run|*.sh)
    confirm "Run this installer script?\n\n$NAME\n\nOnly run scripts from places you trust. It can change your system and may ask for your password." || exit 0
    chmod +x "$F"
    run_term "\"\$1\"" _ "$F" ;;
  *.rpm)
    confirm "This is a Fedora/Red Hat package (.rpm), not native to ANONYMOUS.\n\nTry converting and installing it with alien? It may not work cleanly." || exit 0
    if command -v alien >/dev/null 2>&1; then
      run_term "sudo alien -i --scripts \"\$1\"" _ "$F"
    else
      zenity --error --width=420 --text="alien is not installed. Run Update ANONYMOUS, or ask Sammy - a .deb or Flatpak version is better." 2>/dev/null
    fi ;;
  *)
    zenity --error --width=420 --text="ANONYMOUS does not know how to install $NAME.\n\nSupported: .deb, .flatpakref, .flatpak, .AppImage, .run, .sh, .rpm, plus Windows .exe and Android .apk." 2>/dev/null ;;
esac
HELPER_EOF
sudo chmod 755 /usr/local/bin/evadn-install-linux
sudo tee /usr/share/applications/anonymous-install-linux.desktop >/dev/null <<'DESK_EOF'
[Desktop Entry]
Type=Application
Name=Install Linux App
Comment=Double-click installer for .deb, Flatpak, AppImage, .run/.sh and .rpm files
Exec=evadn-install-linux %f
Icon=system-software-install
Terminal=false
Categories=System;PackageManager;
MimeType=application/vnd.debian.binary-package;application/x-deb;application/vnd.flatpak.ref;application/vnd.flatpak.repo;application/vnd.flatpak;application/vnd.appimage;application/x-iso9660-appimage;application/x-shellscript;text/x-shellscript;application/x-rpm;application/x-redhat-package-manager;
DESK_EOF
sudo chmod 644 /usr/share/applications/anonymous-install-linux.desktop
sudo update-desktop-database /usr/share/applications 2>/dev/null || true

echo "[6/7] ANONYMOUS hacker wallpaper..."
sudo mkdir -p /usr/share/backgrounds/evadn
# Wallpaper ships in the ISO; on 1.0.3 the same art is evadn-wallpaper.png
if [ ! -f "$WALL" ] && [ -f /usr/share/backgrounds/evadn/evadn-wallpaper.png ]; then
  sudo cp /usr/share/backgrounds/evadn/evadn-wallpaper.png "$WALL"
fi
sudo chmod 644 "$WALL" 2>/dev/null || true
# Login screen
if [ -f /etc/lightdm/lightdm-gtk-greeter.conf ]; then
  sudo sed -i "s|^background = .*|background = $WALL|" /etc/lightdm/lightdm-gtk-greeter.conf || true
fi
# Desktop: set every existing backdrop + common monitor names (the old
# monitor0-only config is why the blue default showed on the HP).
if [ -n "${DISPLAY:-}" ] && command -v xfconf-query >/dev/null 2>&1; then
  for prop in $(xfconf-query -c xfce4-desktop -l 2>/dev/null | grep -E 'last-image$'); do
    xfconf-query -c xfce4-desktop -p "$prop" -s "$WALL" 2>/dev/null || true
  done
  for mon in monitor0 monitoreDP-1 monitorLVDS-1 monitorHDMI-1 monitorVGA-1 monitorDP-1; do
    for ws in workspace0 workspace1 workspace2 workspace3; do
      xfconf-query -c xfce4-desktop -p "/backdrop/screen0/$mon/$ws/last-image" -n -t string -s "$WALL" 2>/dev/null || \
      xfconf-query -c xfce4-desktop -p "/backdrop/screen0/$mon/$ws/last-image" -s "$WALL" 2>/dev/null || true
      xfconf-query -c xfce4-desktop -p "/backdrop/screen0/$mon/$ws/image-style" -n -t int -s 5 2>/dev/null || true
    done
  done
  xfdesktop --reload 2>/dev/null || true
fi

echo "[7/7] Updater + version..."
sudo tee /usr/local/bin/evadn-update >/dev/null <<'EOF'
#!/bin/bash
# ANONYMOUS one-click updater: offers in-OS upgrade script for new
# ANONYMOUS releases (with confirm), then apt + Flatpak updates.
exec xfce4-terminal --title="Update ANONYMOUS" -e "bash -c '
echo \"==============================================\"
echo \"  ANONYMOUS Updater\"
echo \"  Installed: \$(cat /etc/evadn-release 2>/dev/null || echo ANONYMOUS)\"
echo \"==============================================\"
echo
echo \"Checking for a newer ANONYMOUS release...\"
LATEST=\$(curl -fsSL --max-time 8 https://joshhutton13.github.io/anonymous-os/version.txt 2>/dev/null | head -1 | tr -d \"[:space:]\")
CURRENT=\$(awk \"{print \\\$2}\" /etc/evadn-release 2>/dev/null)
if [ -n \"\$LATEST\" ] && [ \"\$LATEST\" != \"\$CURRENT\" ]; then
  echo \"  NEW ANONYMOUS \$LATEST IS AVAILABLE (you have \$CURRENT).\"
  printf \"  Upgrade in place now (no reinstall)? [y/N] \"
  read -r ANS
  case \"\$ANS\" in
    y|Y)
      if curl -fsSL https://joshhutton13.github.io/anonymous-os/upgrade.sh -o /tmp/anonymous-upgrade.sh; then
        bash /tmp/anonymous-upgrade.sh
      else
        echo \"  Could not download upgrade script.\"
      fi
      ;;
    *) echo \"  Skipped. Package updates below still run.\" ;;
  esac
elif [ -n \"\$LATEST\" ]; then
  echo \"  You are on the latest ANONYMOUS release (\$CURRENT).\"
else
  echo \"  (could not check for a new release - offline or none published)\"
fi
echo
command -v timeshift >/dev/null && sudo timeshift --create --comments \"Before ANONYMOUS update\" 2>/dev/null || echo \"(no snapshot - Timeshift not set up yet)\"
sudo apt-get update && sudo apt-get -y full-upgrade
echo
echo \"Flatpak apps...\"
flatpak update -y 2>/dev/null || true
echo
echo \"All done. Press Enter to close.\"
read -r
'"
EOF
sudo chmod 755 /usr/local/bin/evadn-update
echo "ANONYMOUS $VERSION" | sudo tee /etc/evadn-release >/dev/null
sudo sed -i "s/^PRETTY_NAME=.*/PRETTY_NAME=\"ANONYMOUS $VERSION (Debian 12)\"/" /etc/os-release 2>/dev/null || true

echo
echo "Done - ANONYMOUS $VERSION."
echo "Wi-Fi icon should be bottom-right. Remote Help - Sammy is on the desktop:"
echo "open it only when you want help, then read Sammy the ID + one-time code."
echo "Log out and back in if the tray/wallpaper has not refreshed."
