#!/bin/bash
# Builds NetOS, a 32-bit installable USB image for Lenovo S10 netbooks.
# Run on Debian 12:  sudo bash build-netos.sh
set -e
apt-get update
apt-get install -y live-build
mkdir -p netos && cd netos

lb config \
  --distribution bookworm \
  --architectures i386 \
  --linux-flavours 686-pae \
  --archive-areas "main contrib non-free non-free-firmware" \
  --binary-images iso-hybrid \
  --iso-volume NetOS

mkdir -p config/package-lists config/includes.chroot/etc/mpv config/includes.chroot/etc/xdg/openbox

cat > config/package-lists/netos.list.chroot <<'EOF'
xorg xserver-xorg-video-intel lightdm openbox
pcmanfm lxterminal mpv ffmpeg gvfs gvfs-backends gvfs-fuse smbclient udisks2
python3-gi gir1.2-gtk-3.0
network-manager
pulseaudio pavucontrol xfce4-power-manager
firmware-linux firmware-brcm80211 firmware-atheros firmware-realtek
firmware-b43-installer b43-fwcutter
calamares calamares-settings-debian sudo
EOF

# Video settings tuned for the Atom processor
cat > config/includes.chroot/etc/mpv/mpv.conf <<'EOF'
profile=fast
framedrop=vo
vd-lavc-skiploopfilter=all
vd-lavc-threads=2
ytdl-format=bestvideo[height<=480]+bestaudio/best[height<=480]
EOF

# The NetOS video library
mkdir -p config/includes.chroot/usr/local/bin

cat > config/includes.chroot/usr/local/bin/netos-videos <<'EOF'
#!/usr/bin/env python3
import json, os, subprocess
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gtk

SAVE = os.path.expanduser("~/.config/netos-videos.json")
TYPES = (".mp4", ".mkv", ".avi", ".mov", ".wmv", ".flv", ".webm", ".mpg", ".mpeg", ".m4v", ".3gp", ".ts", ".vob")

class Library(Gtk.Window):
    def __init__(self):
        super().__init__(title="My Videos")
        self.set_decorated(False)
        self.fullscreen()
        try:
            with open(SAVE) as f:
                self.videos = json.load(f)
        except (OSError, ValueError):
            self.videos = []

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6, margin=6)
        bar = Gtk.Box(spacing=6)
        for label, action in (("Play", self.play), ("Add video", self.add_files),
                              ("Add folder", self.add_folder), ("Remove", self.remove),
                              ("Files", self.files), ("Wi-Fi", self.wifi), ("Shut down", self.off)):
            button = Gtk.Button(label=label)
            button.connect("clicked", action)
            bar.pack_start(button, True, True, 0)

        if os.path.exists("/run/live/medium"):
            button = Gtk.Button(label="Install")
            button.connect("clicked", lambda *a: subprocess.Popen(["install-debian"]))
            bar.pack_start(button, True, True, 0)

        self.search = Gtk.SearchEntry(placeholder_text="Search")
        self.search.connect("search-changed", lambda *a: self.show_list())
        self.list = Gtk.ListBox()
        self.list.set_activate_on_single_click(False)
        self.list.connect("row-activated", self.play)
        scroll = Gtk.ScrolledWindow()
        scroll.add(self.list)

        box.pack_start(bar, False, False, 0)
        box.pack_start(self.search, False, False, 0)
        box.pack_start(scroll, True, True, 0)
        self.add(box)
        self.show_list()

    def show_list(self):
        for row in self.list.get_children():
            self.list.remove(row)
        word = self.search.get_text().lower()
        for path in sorted(self.videos, key=lambda p: os.path.basename(p).lower()):
            name = os.path.basename(path)
            if word in name.lower():
                row = Gtk.ListBoxRow()
                row.path = path
                row.add(Gtk.Label(label=name, xalign=0, margin=8))
                self.list.add(row)
        self.list.show_all()

    def save(self, paths):
        self.videos = sorted(set(paths))
        os.makedirs(os.path.dirname(SAVE), exist_ok=True)
        with open(SAVE, "w") as f:
            json.dump(self.videos, f)
        self.show_list()

    def choose(self, title, action):
        d = Gtk.FileChooserDialog(title=title, parent=self, action=action)
        d.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Add", Gtk.ResponseType.OK)
        d.set_select_multiple(True)
        picked = d.get_filenames() if d.run() == Gtk.ResponseType.OK else []
        d.destroy()
        return picked

    def add_files(self, *a):
        self.save(self.videos + self.choose("Add video", Gtk.FileChooserAction.OPEN))

    def add_folder(self, *a):
        found = []
        for folder in self.choose("Add folder", Gtk.FileChooserAction.SELECT_FOLDER):
            for root, _, names in os.walk(folder):
                found += [os.path.join(root, n) for n in names if n.lower().endswith(TYPES)]
        self.save(self.videos + found)

    def remove(self, *a):
        row = self.list.get_selected_row()
        if row:
            self.save([v for v in self.videos if v != row.path])

    def play(self, *a):
        row = self.list.get_selected_row()
        if row:
            subprocess.Popen(["mpv", "--fs", "--force-window=yes", "--", row.path])

    def off(self, *a):
        subprocess.Popen(["systemctl", "poweroff"])

    def wifi(self, *a):
        subprocess.Popen(["lxterminal", "-e", "nmtui"])

    def files(self, *a):
        subprocess.Popen(["pcmanfm", os.path.expanduser("~")])

w = Library()
w.connect("destroy", Gtk.main_quit)
w.show_all()
Gtk.main()
EOF
chmod +x config/includes.chroot/usr/local/bin/netos-videos

# Empty the right-click menu so there is nothing behind the app
cat > config/includes.chroot/etc/xdg/openbox/menu.xml <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<openbox_menu xmlns="http://openbox.org/3.4/menu">
  <menu id="root-menu" label="NetOS"/>
</openbox_menu>
EOF

# What starts after login
cat > config/includes.chroot/etc/xdg/openbox/autostart <<'EOF'
xfce4-power-manager &
(while true; do netos-videos; sleep 1; done) &
EOF

lb build
echo "Done. Your USB image is in: $(pwd)"
ls -lh ./*.iso
