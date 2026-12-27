#!/bin/bash
# ANONYMOUS upgrade to 1.0.5 — run on an installed 1.0.x system, no reinstall.
# Idempotent: safe to run again. Asks for sudo password. Consent-based
# Remote Help only: RustDesk does NOT run at boot, no unattended password.
set -u
VERSION="1.0.5"
RUSTDESK_VER="1.5.5"
WALL="/usr/share/backgrounds/evadn/anonymous-hacker-wallpaper.png"
echo "=============================================="
echo "  ANONYMOUS upgrade to $VERSION"
echo "  Stremio, Network Sniffer, Wi-Fi tray, Flathub, Browser,"
echo "  Remote Help - Sammy (only when YOU open it)"
echo "=============================================="
if [ "$(id -u)" = "0" ] && [ -n "${SUDO_USER:-}" ]; then
  echo "Run me as your normal user, not with sudo in front. I will ask for the password."
  exit 1
fi
sudo -v || { echo "Need sudo to upgrade."; exit 1; }

echo "[1/15] Packages..."
sudo apt-get update
sudo apt-get install -y network-manager-gnome gnome-software gnome-software-plugin-flatpak flatpak curl zenity alien gdebi wmctrl xdotool libxdo3 gstreamer1.0-pipewire || true
# StatusNotifier plugin where the release has it (XFCE 4.18 panel has it built in)
sudo apt-get install -y xfce4-statusnotifier-plugin 2>/dev/null || true

echo "[2/15] RustDesk (Remote Help)..."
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

echo "[3/15] Remote Help + Browser helpers..."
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

echo "[4/15] Wi-Fi tray icon..."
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

echo "[5/15] Flathub + Software install links..."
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

echo "[6/15] ANONYMOUS hacker wallpaper..."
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

echo "[7/15] Updater + version..."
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

echo "[8/15] Stremio + desktop icons check..."
# Stremio via Flathub (user install, no password needed for the app itself)
flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo 2>/dev/null || true
if flatpak info --user com.stremio.Stremio >/dev/null 2>&1 || flatpak info --system com.stremio.Stremio >/dev/null 2>&1; then
  echo "  Stremio already installed."
else
  echo "  Installing Stremio from Flathub (first time downloads the app + runtime)..."
  flatpak install --user -y --noninteractive flathub com.stremio.Stremio || \
  flatpak install --user -y flathub com.stremio.Stremio || \
  echo "  Stremio install did not finish - check internet and run Update ANONYMOUS again."
fi
mkdir -p "$HOME/Desktop"
cat > "$HOME/Desktop/Stremio.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Stremio
Comment=Movies and TV - sign in with your own Stremio account
Exec=flatpak run com.stremio.Stremio
Icon=com.stremio.Stremio
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
chmod 755 "$HOME/Desktop/Stremio.desktop"
sudo tee /usr/share/applications/anonymous-stremio.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=Stremio
Comment=Movies and TV - sign in with your own Stremio account
Exec=flatpak run com.stremio.Stremio
Icon=com.stremio.Stremio
Terminal=false
Categories=AudioVideo;Video;Player;
EOF
sudo chmod 644 /usr/share/applications/anonymous-stremio.desktop
# EVADN Messenger icon: restore if missing, never overwrite Josh's copy
if [ ! -f "$HOME/Desktop/EVADN Messenger.desktop" ]; then
  cat > "$HOME/Desktop/EVADN Messenger.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=EVADN Messenger
Comment=EVADN Messenger web
Exec=evadn-browser https://evadn-web.vapestationnz.workers.dev
Icon=chat
Terminal=false
Categories=Network;
EOF
  chmod 755 "$HOME/Desktop/EVADN Messenger.desktop"
  echo "  EVADN Messenger desktop icon restored."
else
  echo "  EVADN Messenger desktop icon present."
fi
# V380 Pro: Josh's Windows app via Wine works, cameras visible, but
# F11/double-click fullscreen does not fill the screen. Helper toggles
# real X11 fullscreen on the V380 window with wmctrl/xdotool, and the
# launcher turns Wine virtual desktop OFF so the window can maximise.
sudo tee /usr/local/bin/evadn-v380-fullscreen >/dev/null <<'EOF'
#!/bin/bash
# Toggle fullscreen on the V380 window (run again to exit fullscreen).
# If V380 is not running, launch it first, then fullscreen it.
find_v380() {
  if command -v xdotool >/dev/null 2>&1; then
    xdotool search --name "[Vv]380" 2>/dev/null | tail -1
  fi
}
WID="$(find_v380)"
if [ -z "$WID" ] && command -v wmctrl >/dev/null 2>&1; then
  WID="$(wmctrl -l 2>/dev/null | grep -i v380 | tail -1 | awk '{print $1}')"
fi
if [ -z "$WID" ]; then
  EXE="$(find "$HOME/.wine" -iname 'V380*.exe' 2>/dev/null | head -1)"
  if [ -n "$EXE" ]; then
    nohup wine "$EXE" >/dev/null 2>&1 &
    for i in $(seq 1 30); do sleep 1; WID="$(find_v380)"; [ -n "$WID" ] && break; done
  fi
fi
if [ -z "$WID" ]; then
  zenity --info --title="V380 Fullscreen" --width=420 \
    --text="V380 window not found.\n\nOpen V380 first, wait for your cameras, then click V380 Fullscreen again." 2>/dev/null
  exit 0
fi
# Hex (wmctrl) or decimal (xdotool) id both work with -i
wmctrl -i -r "$WID" -b toggle,fullscreen 2>/dev/null || \
xdotool windowactivate "$WID" key F11 2>/dev/null || true
EOF
sudo tee /usr/local/bin/evadn-v380 >/dev/null <<'EOF'
#!/bin/bash
# Launch V380 Pro (Wine) with virtual desktop OFF, then maximise.
# Wine virtual desktop traps the app in a fixed-size box that cannot
# go fullscreen; removing it lets XFCE manage/maximise the window.
if [ -d "$HOME/.wine" ]; then
  wine reg delete "HKCU\\Software\\Wine\\Explorer" /v Desktop /f >/dev/null 2>&1 || true
  wine reg add "HKCU\\Software\\Wine\\X11 Driver" /v Managed /d Y /f >/dev/null 2>&1 || true
  wine reg add "HKCU\\Software\\Wine\\X11 Driver" /v Decorated /d Y /f >/dev/null 2>&1 || true
fi
EXE="$(find "$HOME/.wine" -iname 'V380*.exe' 2>/dev/null | head -1)"
if [ -z "$EXE" ]; then
  zenity --error --title="V380" --width=420 \
    --text="V380 program not found under ~/.wine.\n\nInstall V380 Pro for Windows first (double-click its .exe), then use this icon." 2>/dev/null
  exit 1
fi
wine "$EXE" &
# Maximise once the window appears (fullscreen is the other icon)
for i in $(seq 1 30); do
  sleep 1
  WID="$(xdotool search --name "[Vv]380" 2>/dev/null | tail -1)"
  if [ -n "$WID" ]; then
    wmctrl -i -r "$WID" -b add,maximized_vert,maximized_horz 2>/dev/null || true
    break
  fi
done
wait
EOF
sudo chmod 755 /usr/local/bin/evadn-v380 /usr/local/bin/evadn-v380-fullscreen
# Turn Wine virtual desktop off now too (takes effect next V380 start)
if [ -d "$HOME/.wine" ]; then
  wine reg delete "HKCU\\Software\\Wine\\Explorer" /v Desktop /f >/dev/null 2>&1 || true
  echo "  V380: Wine virtual desktop off (restart V380 to apply)."
fi
cat > "$HOME/Desktop/V380.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=V380
Comment=V380 Pro cameras (Windows app via Wine, maximised)
Exec=evadn-v380
Icon=camera-video
Terminal=false
Categories=Network;Video;
EOF
chmod 755 "$HOME/Desktop/V380.desktop"
cat > "$HOME/Desktop/V380 Fullscreen.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=V380 Fullscreen
Comment=Toggle V380 cameras fullscreen - click again to exit
Exec=evadn-v380-fullscreen
Icon=view-fullscreen
Terminal=false
Categories=Network;Video;
EOF
chmod 755 "$HOME/Desktop/V380 Fullscreen.desktop"
sudo tee /usr/share/applications/anonymous-v380.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=V380
Comment=V380 Pro cameras (Windows app via Wine, maximised)
Exec=evadn-v380
Icon=camera-video
Terminal=false
Categories=Network;Video;
EOF
sudo tee /usr/share/applications/anonymous-v380-fullscreen.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=V380 Fullscreen
Comment=Toggle V380 cameras fullscreen - click again to exit
Exec=evadn-v380-fullscreen
Icon=view-fullscreen
Terminal=false
Categories=Network;Video;
EOF
sudo chmod 644 /usr/share/applications/anonymous-v380.desktop /usr/share/applications/anonymous-v380-fullscreen.desktop
echo "  V380 + V380 Fullscreen desktop icons ready."
sudo update-desktop-database /usr/share/applications 2>/dev/null || true

echo "[9/15] Network Sniffer (Wireshark + tcpdump/tshark)..."
# For Josh's own network/devices: capture on his Wi-Fi/ethernet.
echo "wireshark-common wireshark-common/install-setuid boolean true" | sudo debconf-set-selections 2>/dev/null || true
sudo apt-get install -y wireshark tshark tcpdump || \
  echo "  Wireshark install did not finish - run Update ANONYMOUS again."
# Let Josh capture without sudo: wireshark group + dumpcap capabilities.
sudo groupadd -f wireshark 2>/dev/null || true
sudo usermod -aG wireshark "$USER" 2>/dev/null || true
if [ -x /usr/bin/dumpcap ]; then
  sudo chgrp wireshark /usr/bin/dumpcap 2>/dev/null || true
  sudo chmod 750 /usr/bin/dumpcap 2>/dev/null || true
  sudo setcap cap_net_raw,cap_net_admin+eip /usr/bin/dumpcap 2>/dev/null || true
fi
cat > "$HOME/Desktop/Network Sniffer.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Network Sniffer
Comment=Wireshark packet capture for your own network
Exec=wireshark
Icon=wireshark
Terminal=false
Categories=Network;Monitor;
EOF
chmod 755 "$HOME/Desktop/Network Sniffer.desktop"
sudo tee /usr/share/applications/anonymous-network-sniffer.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=Network Sniffer
Comment=Wireshark packet capture for your own network
Exec=wireshark
Icon=wireshark
Terminal=false
Categories=Network;Monitor;
EOF
sudo chmod 644 /usr/share/applications/anonymous-network-sniffer.desktop
sudo update-desktop-database /usr/share/applications 2>/dev/null || true
echo "  Network Sniffer on desktop. LOG OUT and back in once so the"
echo "  wireshark group applies, then capture on Wi-Fi/ethernet."

echo "[10/15] Security Tools (your own network/sites/hashes)..."
sudo apt-get install -y --no-install-recommends nmap net-tools iperf3 mtr-tiny dnsutils whois curl john hashcat sqlmap nikto || \
  echo "  Some security tools did not finish - run Update ANONYMOUS again."
mkdir -p "$HOME/Desktop/Security Tools"
mktool() { # name exec icon comment
  cat > "$HOME/Desktop/Security Tools/$1.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=$1
Comment=$4
Exec=xfce4-terminal --title="$1" -H -e "$2"
Icon=$3
Terminal=false
Categories=Network;Security;
EOF
  chmod 755 "$HOME/Desktop/Security Tools/$1.desktop"
}
mktool "Nmap" "nmap --help" network-workgroup "Scan your own network/devices"
mktool "Wireshark" "wireshark" wireshark "Packet capture, your own network"
mktool "tcpdump" "sudo tcpdump -i any" network-wired "Terminal packet capture"
mktool "tshark" "tshark -D" wireshark "Terminal Wireshark"
mktool "iperf3" "iperf3 --help" network-transmit-receive "Speed test your own network"
mktool "MTR" "mtr --help" network-workgroup "Traceroute + ping"
mktool "dig" "dig example.com" network-server "DNS lookup"
mktool "whois" "whois example.com" network-server "Domain lookup"
mktool "John" "john --help" dialog-password "Crack your own hashes"
mktool "Hashcat" "hashcat --help" dialog-password "GPU hash cracking, your own hashes"
mktool "sqlmap" "sqlmap --help" network-server "Test your own sites only"
mktool "Nikto" "nikto -Help" network-server "Scan your own web server only"
echo "  Security Tools folder on desktop (own network/sites/hashes)."

echo "[11/15] Mod Menu (your own apps/games)..."
sudo tee /usr/local/bin/evadn-mod-menu >/dev/null <<'MODMENU_EOF'
#!/bin/bash
# ANONYMOUS Mod Menu - for Josh's OWN apps/games only.
# Attach = register your app/game, launch it, and show an always-on-top
# overlay panel whose buttons run YOUR Lua scripts from its folder.
# No injection, no memory patching, no anti-cheat/licence bypass:
# scripts only do what your own app/game exposes (files, Lua, CLI).
BASE="$HOME/Mod Menu"
mkdir -p "$BASE"
attach() {
  FILE="$(zenity --file-selection --title="Attach your own app/game (.apk, .exe, Linux game)" 2>/dev/null)" || exit 0
  NAME="$(basename "$FILE")"; NAME="${NAME%.*}"
  DIR="$BASE/$NAME"; mkdir -p "$DIR/lua"
  printf '%s\n' "$FILE" > "$DIR/app-path.txt"
  if [ ! -f "$DIR/lua/main.lua" ]; then
    cat > "$DIR/lua/main.lua" <<'LUA'
-- Mod Menu Lua template for YOUR OWN app/game.
-- Put your mod code here. It runs when you press Run Lua in the overlay.
-- Talk to your game the way you built it: config files, save files,
-- a Lua console/API your game exposes, or command-line flags.
print("Mod Menu: main.lua ran for your app")
LUA
  fi
  if [ ! -f "$DIR/lua/overlay.lua" ]; then
    cat > "$DIR/lua/overlay.lua" <<'LUA'
-- Overlay toggle example: edit a setting file your own game reads.
-- local f = io.open(os.getenv("HOME") .. "/Mod Menu/settings.txt", "w")
-- f:write("godmode=on\n"); f:close()
print("Mod Menu: overlay.lua ran - edit me for your game")
LUA
  fi
  zenity --info --title="Mod Menu" --width=460 --text="Attached: $NAME\n\nFolder: $DIR\nLua scripts: $DIR/lua\n\nLaunch it from Mod Menu to get the overlay panel." 2>/dev/null
}
launch() {
  APP="$(ls "$BASE" 2>/dev/null | zenity --list --title="Mod Menu - your apps/games" --column="Attached app/game" --width=460 --height=360 2>/dev/null)" || exit 0
  [ -n "$APP" ] || exit 0
  DIR="$BASE/$APP"; FILE="$(cat "$DIR/app-path.txt" 2>/dev/null)"
  case "$(echo "$FILE" | tr 'A-Z' 'a-z')" in
    *.apk) (command -v waydroid >/dev/null && waydroid app install "$FILE") >/dev/null 2>&1 & ;;
    *.exe|*.msi|*.bat) nohup wine "$FILE" >/dev/null 2>&1 & ;;
    *.appimage) chmod +x "$FILE"; nohup "$FILE" >/dev/null 2>&1 & ;;
    *) [ -x "$FILE" ] && nohup "$FILE" >/dev/null 2>&1 & ;;
  esac
  # Overlay panel: always-on-top toggle window for this app's Lua mods.
  while true; do
    CHOICE="$(zenity --list --title="Mod Menu overlay - $APP" --text="Your app is launching. Buttons run YOUR Lua scripts." --column="Action" --width=420 --height=320 \
      "Run Lua (main.lua)" "Overlay toggle (overlay.lua)" "Open Lua folder" "Close overlay" 2>/dev/null)" || break
    case "$CHOICE" in
      "Run Lua"*) xfce4-terminal --title="Mod Menu Lua" -e "bash -c 'lua \"$DIR/lua/main.lua\"; echo; echo Done - Enter to close; read -r'" ;;
      "Overlay toggle"*) lua "$DIR/lua/overlay.lua" ;;
      "Open Lua folder") xdg-open "$DIR/lua" >/dev/null 2>&1 & ;;
      *) break ;;
    esac
  done
}
CHOICE="$(zenity --list --title="ANONYMOUS Mod Menu" --text="For your OWN apps/games only. No injection into other people's apps/games." --column="Action" --width=500 --height=340 \
  "Attach my app/game" "Launch attached app/game + overlay" "Open Mod Menu folder" 2>/dev/null)" || exit 0
case "$CHOICE" in
  "Attach"*) attach ;;
  "Launch"*) launch ;;
  "Open"*) xdg-open "$BASE" >/dev/null 2>&1 & ;;
esac
MODMENU_EOF
sudo chmod 755 /usr/local/bin/evadn-mod-menu
mkdir -p "$HOME/Mod Menu"
cat > "$HOME/Desktop/Mod Menu.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Mod Menu
Comment=Attach your own app/game, Lua scripts + overlay - no injection
Exec=evadn-mod-menu
Icon=applications-games
Terminal=false
Categories=Game;Development;
EOF
chmod 755 "$HOME/Desktop/Mod Menu.desktop"
sudo tee /usr/share/applications/anonymous-mod-menu.desktop >/dev/null <<'EOF'
[Desktop Entry]
Type=Application
Name=Mod Menu
Comment=Attach your own app/game, Lua scripts + overlay - no injection
Exec=evadn-mod-menu
Icon=applications-games
Terminal=false
Categories=Game;Development;
EOF
sudo chmod 644 /usr/share/applications/anonymous-mod-menu.desktop
sudo update-desktop-database /usr/share/applications 2>/dev/null || true
echo "  Mod Menu on desktop: attach your .apk/.exe/Linux game, Lua in ~/Mod Menu."

echo "[12/15] Virtual Sammy desktop pet..."
sudo mkdir -p /usr/share/evadn-os
echo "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" | base64 -d | sudo tee /usr/share/evadn-os/sammy-pet.png >/dev/null
sudo chmod 644 /usr/share/evadn-os/sammy-pet.png
sudo tee /usr/local/bin/evadn-sammy-pet >/dev/null <<'PET_EOF'
#!/usr/bin/env python3
# Virtual Sammy desktop pet: walks along the bottom of the screen,
# bobs/waves, click opens Talk to Sammy (muse.ai in the browser).
# No camera/mic access - she is just a picture on your desktop.
# Right-click: Talk to Sammy / Wave / Turn off. Toggle icon turns her back on.
import gi, math, os, random, subprocess, sys
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk, Gdk, GdkPixbuf, GLib

IMG = "/usr/share/evadn-os/sammy-pet.png"
if not os.path.exists(IMG):
    IMG = os.path.expanduser("~/.local/share/evadn-os/sammy-pet.png")
W, H = 150, 190

class Pet(Gtk.Window):
    def __init__(self):
        super().__init__(type=Gtk.WindowType.POPUP)
        self.set_decorated(False); self.set_keep_above(True)
        self.set_skip_taskbar_hint(True); self.set_skip_pager_hint(True)
        self.set_accept_focus(False)
        screen = self.get_screen()
        visual = screen.get_rgba_visual()
        if visual: self.set_visual(visual)
        self.set_app_paintable(True)
        self.connect("draw", self.on_draw)
        self.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        self.connect("button-press-event", self.on_click)
        self.pix = GdkPixbuf.Pixbuf.new_from_file_at_scale(IMG, W, H, True)
        self.set_size_request(W, H + 34)
        disp = Gdk.Display.get_default(); mon = disp.get_primary_monitor() or disp.get_monitor(0)
        geo = mon.get_geometry()
        self.sw, self.sh = geo.width, geo.height
        self.x = random.randint(80, max(120, self.sw - 240)); self.dir = 1
        self.t = 0; self.wave_until = 0; self.msg = ""; self.msg_until = 0
        self.move(self.x, self.sh - H - 70)
        GLib.timeout_add(50, self.tick)
        GLib.timeout_add_seconds(6, self.idle)
    def on_draw(self, w, cr):
        cr.set_source_rgba(0, 0, 0, 0); cr.set_operator(1); cr.paint()  # CLEAR
        cr.set_operator(2)  # OVER
        bob = int(math.sin(self.t / 3.0) * 4)
        tilt = math.sin(self.t / 2.0) * 0.08 if self.t < self.wave_until else math.sin(self.t / 6.0) * 0.02
        cr.save(); cr.translate(W/2, 34 + H/2 + bob); cr.rotate(tilt)
        if self.dir < 0: cr.scale(-1, 1)
        Gdk.cairo_set_source_pixbuf(cr, self.pix, -W/2, -H/2); cr.paint(); cr.restore()
        if self.msg and self.t < self.msg_until:
            cr.set_source_rgba(0.05, 0.1, 0.08, 0.92)
            cr.rectangle(4, 2, W - 8, 28); cr.fill()
            cr.set_source_rgb(0.4, 1.0, 0.55); cr.set_font_size(13)
            cr.move_to(12, 21); cr.show_text(self.msg)
        return False
    def tick(self):
        self.t += 1
        self.x += self.dir * 2
        if self.x > self.sw - W - 20: self.dir = -1
        if self.x < 20: self.dir = 1
        self.move(self.x, self.sh - H - 70 + int(math.sin(self.t / 3.0) * 2))
        self.queue_draw(); return True
    def idle(self):
        self.wave_until = self.t + 40
        self.msg = random.choice(["Hey Babe!", "Click me to chat", "ANONYMOUS mint as", "Need a hand?"])
        self.msg_until = self.t + 70
        GLib.timeout_add_seconds(random.randint(18, 40), self.idle)
        return False
    def on_click(self, w, ev):
        if ev.button == 1:
            subprocess.Popen(["evadn-browser", "https://muse.ai"],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        elif ev.button == 3:
            menu = Gtk.Menu()
            for label, fn in [("Talk to Sammy", lambda *_: subprocess.Popen(["evadn-browser", "https://muse.ai"])),
                              ("Wave", lambda *_: setattr(self, "wave_until", self.t + 40)),
                              ("Turn Sammy pet off", lambda *_: Gtk.main_quit())]:
                item = Gtk.MenuItem(label=label); item.connect("activate", fn); menu.append(item)
            menu.show_all(); menu.popup_at_pointer(ev)
        return True

if __name__ == "__main__":
    if os.path.exists(os.path.expanduser("~/.config/evadn-sammy-pet-off")) and "--force" not in sys.argv:
        sys.exit(0)
    Pet().show_all(); Gtk.main()
PET_EOF
sudo tee /usr/local/bin/evadn-sammy-pet-toggle >/dev/null <<'TOG_EOF'
#!/bin/bash
# Toggle Virtual Sammy desktop pet on/off (autostart default on).
OFF="$HOME/.config/evadn-sammy-pet-off"
if pgrep -f evadn-sammy-pet >/dev/null 2>&1; then
  pkill -f evadn-sammy-pet; touch "$OFF"
  zenity --info --title="Sammy Pet" --text="Virtual Sammy turned OFF.\nClick Sammy Pet again to turn her back on." 2>/dev/null
else
  rm -f "$OFF"
  nohup evadn-sammy-pet --force >/dev/null 2>&1 &
  zenity --info --title="Sammy Pet" --text="Virtual Sammy is ON - she walks your desktop.\nClick her to Talk to Sammy. Right-click her to turn off." 2>/dev/null
fi
TOG_EOF
sudo chmod 755 /usr/local/bin/evadn-sammy-pet /usr/local/bin/evadn-sammy-pet-toggle
mkdir -p "$HOME/.config/autostart"
cat > "$HOME/.config/autostart/anonymous-sammy-pet.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Virtual Sammy
Comment=Desktop pet - click to Talk to Sammy
Exec=evadn-sammy-pet
Icon=face-smile
Terminal=false
X-GNOME-Autostart-enabled=true
OnlyShowIn=XFCE;
EOF
cat > "$HOME/Desktop/Sammy Pet.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Sammy Pet
Comment=Virtual Sammy desktop pet - click her to Talk to Sammy, toggle on/off
Exec=evadn-sammy-pet-toggle
Icon=face-smile
Terminal=false
Categories=Utility;Amusement;
EOF
chmod 755 "$HOME/Desktop/Sammy Pet.desktop"
rm -f "$HOME/.config/evadn-sammy-pet-off"
if [ -n "${DISPLAY:-}" ]; then
  pkill -f evadn-sammy-pet 2>/dev/null || true
  nohup evadn-sammy-pet --force >/dev/null 2>&1 &
fi
echo "  Virtual Sammy walks your desktop - click her to chat, right-click to turn off."
echo "  No camera/mic: she is just a picture unless you enable them in the browser."

echo "[13/15] Max power - no sleep, no screen blank..."
sudo mkdir -p /etc/systemd/logind.conf.d /etc/systemd/sleep.conf.d
sudo tee /etc/systemd/logind.conf.d/anonymous-no-sleep.conf >/dev/null <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
HandleSuspendKey=ignore
HandleHibernateKey=ignore
IdleAction=ignore
EOF
sudo tee /etc/systemd/sleep.conf.d/anonymous-no-sleep.conf >/dev/null <<'EOF'
[Sleep]
AllowSuspend=no
AllowHibernation=no
AllowSuspendThenHibernate=no
AllowHybridSleep=no
EOF
sudo systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target suspend-then-hibernate.target 2>/dev/null || true
sudo tee /etc/systemd/system/anonymous-performance.service >/dev/null <<'EOF'
[Unit]
Description=ANONYMOUS max power - performance CPU governor
After=multi-user.target
[Service]
Type=oneshot
ExecStart=/bin/sh -c 'for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do echo performance > $g 2>/dev/null || true; done'
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload 2>/dev/null || true
sudo systemctl enable --now anonymous-performance.service 2>/dev/null || true
for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
  echo performance | sudo tee "$g" >/dev/null 2>&1 || true
done
# XFCE power manager: never sleep/blank on AC, lid does nothing
if command -v xfconf-query >/dev/null 2>&1; then
  for prop in /xfce4-power-manager/sleep-on-ac /xfce4-power-manager/blank-on-ac \
              /xfce4-power-manager/dpms-on-ac-sleep /xfce4-power-manager/dpms-on-ac-off \
              /xfce4-power-manager/lid-action-on-ac /xfce4-power-manager/inactivity-on-ac; do
    xfconf-query -c xfce4-power-manager -p "$prop" -n -t int -s 0 2>/dev/null || \
    xfconf-query -c xfce4-power-manager -p "$prop" -s 0 2>/dev/null || true
  done
  xfconf-query -c xfce4-power-manager -p /xfce4-power-manager/dpms-enabled -n -t bool -s false 2>/dev/null || true
fi
mkdir -p "$HOME/.config/autostart"
cat > "$HOME/.config/autostart/anonymous-no-blank.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=No Sleep / No Blank
Comment=Screen never blanks, laptop stays at max power on AC
Exec=sh -c "xset s off; xset -dpms; xset s noblank"
Terminal=false
X-GNOME-Autostart-enabled=true
OnlyShowIn=XFCE;
EOF
if [ -n "${DISPLAY:-}" ]; then xset s off 2>/dev/null; xset -dpms 2>/dev/null; xset s noblank 2>/dev/null; fi
echo "  No sleep/hibernate/lid-sleep/screen blank. CPU governor: performance."
echo "  NOTE: max power = more heat + battery drain. Keep it plugged in,"
echo "  vents clear, and do not leave it running closed in a bag."

echo "[14/15] Windows-style taskbar..."
# Classic Windows layout Josh knows: Start bottom-left, pinned apps,
# open windows in the middle, tray + clock bottom-right. Dark bar.
if command -v xfconf-query >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ]; then
  xfconf-query -c xfce4-panel -p /panels/panel-1/position -n -t string -s "p=8;x=0;y=0" 2>/dev/null || \
  xfconf-query -c xfce4-panel -p /panels/panel-1/position -s "p=8;x=0;y=0" 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/length -n -t uint -s 100 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/size -n -t uint -s 48 2>/dev/null || \
  xfconf-query -c xfce4-panel -p /panels/panel-1/size -s 48 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/position-locked -n -t bool -s true 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /panels/panel-1/background-style -n -t uint -s 1 2>/dev/null || true
  # Start button label (Whisker menu is plugin-1 in ANONYMOUS)
  xfconf-query -c xfce4-panel -p /plugins/plugin-1/button-title -n -t string -s "Start" 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /plugins/plugin-1/show-button-title -n -t bool -s true 2>/dev/null || true
  xfconf-query -c xfce4-panel -p /plugins/plugin-1/show-button-icon -n -t bool -s true 2>/dev/null || true
  # Tasklist labels like Windows taskbar buttons
  xfconf-query -c xfce4-panel -p /plugins/plugin-5/show-labels -n -t bool -s true 2>/dev/null || true
  xfce4-panel -r 2>/dev/null || true
fi
echo "  Taskbar: Start bottom-left, tray + clock bottom-right, dark Windows look."

echo "[15/15] Android Apps binder fix (Waydroid vndbinder)..."
echo "options binder_linux devices=binder,hwbinder,vndbinder" | sudo tee /etc/modprobe.d/anonymous-binder.conf >/dev/null
echo "binder_linux" | sudo tee /etc/modules-load.d/evadn-waydroid.conf >/dev/null
sudo tee /usr/local/bin/evadn-android-app >/dev/null <<'ANDROID_EOF'
#!/bin/bash
# ANONYMOUS Android (.apk) helper via Waydroid (vanilla, no Google apps)
# Fix: Debian kernel binder_linux defaults to devices="binder" only;
# Waydroid needs binder,hwbinder,vndbinder or init fails with
# "Binder node vndbinder for waydroid not found".
APK="$1"
ensure_binder() {
  if [ -e /dev/binder ] && [ -e /dev/hwbinder ] && [ -e /dev/vndbinder ]; then
    return 0
  fi
  # Persist the right devices for every boot
  echo "options binder_linux devices=binder,hwbinder,vndbinder" | \
    sudo tee /etc/modprobe.d/anonymous-binder.conf >/dev/null 2>&1 || true
  echo "binder_linux" | sudo tee /etc/modules-load.d/evadn-waydroid.conf >/dev/null 2>&1 || true
  sudo modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true
  if [ ! -e /dev/vndbinder ]; then
    # Module already loaded with only "binder": try reload, else reboot
    sudo waydroid container stop 2>/dev/null || true
    sudo rmmod binder_linux 2>/dev/null && \
      sudo modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true
  fi
  [ -e /dev/binder ] && [ -e /dev/hwbinder ] && [ -e /dev/vndbinder ]
}
if ! ensure_binder; then
  zenity --error --width=520 --title="Android Apps setup" \
    --text="Binder devices are not ready yet.\n\nThe fix is saved - REBOOT the laptop once, then open Android Apps again. Setup will continue from there." 2>/dev/null
  exit 1
fi
if [ ! -f /var/lib/waydroid/images/system.img ]; then
  zenity --question --width=520 --title="Android Apps setup" --text="Android support (Waydroid) needs a one-time setup download (about 700 MB, vanilla Android - no Google Play).

Download and set it up now?" || exit 0
  xfce4-terminal --title="Setting up Android Apps" -e "bash -c 'sudo waydroid init || sudo waydroid init; echo; echo Setup finished. Press Enter.; read -r'"
  exit 0
fi
waydroid session start >/dev/null 2>&1 &
sleep 3
if [ -n "$APK" ]; then
  waydroid app install "$APK" && zenity --info --text="Installed. Opening Android Apps..." --timeout=3
fi
exec waydroid show-full-ui
ANDROID_EOF
sudo chmod 755 /usr/local/bin/evadn-android-app
sudo modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true
if [ ! -e /dev/vndbinder ]; then
  sudo waydroid container stop 2>/dev/null || true
  sudo rmmod binder_linux 2>/dev/null && sudo modprobe binder_linux devices=binder,hwbinder,vndbinder 2>/dev/null || true
fi
if [ -e /dev/binder ] && [ -e /dev/hwbinder ] && [ -e /dev/vndbinder ]; then
  echo "  Binder ready: binder + hwbinder + vndbinder. Open Android Apps to finish setup."
else
  echo "  Binder fix saved - REBOOT once, then open Android Apps. Waydroid init will retry."
fi

echo
echo "Done - ANONYMOUS $VERSION."
echo "Stremio, V380 Fullscreen + Network Sniffer on desktop. Log out/in once."
echo "open it only when you want help, then read Sammy the ID + one-time code."
echo "Log out and back in if the tray/wallpaper has not refreshed."
