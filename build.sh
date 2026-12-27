#!/bin/sh
# Build the Basalt Server 1.0 installation image.
# Sibling checkouts required next to this repository:
#   basalt-base-settings, basalt-plymouth-theme,
#   basalt-rootskel-gtk, basalt-grub-theme
set -eu
cd "$(dirname "$0")"
export DEBIAN_FRONTEND=noninteractive

if ! command -v build-simple-cdd >/dev/null 2>&1; then
    apt-get update
    apt-get install -y --no-install-recommends \
        debian-cd xorriso cpio gzip dpkg-dev debhelper build-essential \
        distro-info ca-certificates file python3 curl mtools dosfstools \
        isolinux syslinux-common grub-efi-amd64-bin grub-pc-bin \
        librsvg2-bin
    # The trixie simple-cdd (0.6.9) requests the removed i386
    # installer for amd64 builds and fails. Install the fixed
    # 0.6.10 packages from the Debian pool instead.
    curl -fLO https://deb.debian.org/debian/pool/main/s/simple-cdd/simple-cdd_0.6.10_all.deb
    curl -fLO https://deb.debian.org/debian/pool/main/s/simple-cdd/python3-simple-cdd_0.6.10_all.deb
    apt-get install -y --no-install-recommends \
        ./simple-cdd_0.6.10_all.deb ./python3-simple-cdd_0.6.10_all.deb
    rm -f simple-cdd_0.6.10_all.deb python3-simple-cdd_0.6.10_all.deb
fi
build-simple-cdd --version || true

# Server package pool becomes the basalt profile package list.
cp basalt-config/installer-default/packages simple-cdd/profiles/basalt.packages
chmod +x simple-cdd/profiles/basalt.postinst simple-cdd/disc-end-hook

# Verify every package name exists in trixie before the long build.
# Our own packages are built locally below.
grep -v '^basalt-' simple-cdd/profiles/basalt.packages > /tmp/pkg-check.txt
# The build container only enables main by default. Firmware
# packages live in non-free-firmware, so enable every component
# the image uses before verifying the package list.
sed -i 's/^Components:.*/Components: main contrib non-free non-free-firmware/' \
    /etc/apt/sources.list.d/debian.sources 2>/dev/null || true
sed -i 's/ main$/ main contrib non-free non-free-firmware/' \
    /etc/apt/sources.list 2>/dev/null || true
apt-get update
# shellcheck disable=SC2046
apt-get install --simulate -y $(cat /tmp/pkg-check.txt) > /tmp/pkg-simulate.log 2>&1 \
    || { cat /tmp/pkg-simulate.log; exit 1; }
echo "Package list verified in trixie"

# Build our own packages into the local package pool.
mkdir -p simple-cdd/local_packages output
for repo in basalt-base-settings basalt-plymouth-theme basalt-grub-theme; do
    (cd "../$repo" && dpkg-buildpackage -us -uc -b)
    cp ../${repo}_*.deb simple-cdd/local_packages/
done
(cd ../basalt-rootskel-gtk && dpkg-buildpackage -us -uc -b)
cp ../rootskel-gtk_*.udeb simple-cdd/local_packages/

# Profiles come from simple-cdd.conf (default, basalt, offline).
# Do not override them here, or the offline profile never applies.
# build-simple-cdd must run from the parent directory of the
# profiles directory, otherwise the profile files are silently
# ignored and their packages never reach the image pool.
(cd simple-cdd && build-simple-cdd --force-root --verbose --debug \
    --require-optional-packages \
    --conf simple-cdd.conf \
    --dist trixie)

ISO=$(find simple-cdd/images -maxdepth 1 -name "*.iso" | head -n 1)
echo "Built: $ISO"
cp "$ISO" output/basalt-linux-1.0-server-amd64.iso
ISO=output/basalt-linux-1.0-server-amd64.iso

# Apply the installer banner and colours from our rootskel-gtk
# package, and name the system in the boot menus. Boot menu
# entries stay exactly as upstream ships them; the graphical
# entry is the default.
mkdir -p work/rootskel
dpkg-deb -x simple-cdd/local_packages/rootskel-gtk_*.udeb work/rootskel
BANNER=$(find work/rootskel -name 'logo_installer.png' | head -n 1)
DARK_BANNER=$(find work/rootskel -name 'logo_debian_dark.png' | head -n 1)
GTKRC=$(find work/rootskel -path '*themes/Clearlooks/gtk-2.0/gtkrc' | head -n 1)
DARK_GTKRC=$(find work/rootskel -path '*themes/dark/gtk-2.0/gtkrc' | head -n 1)
echo "Banner: $BANNER"
echo "Dark banner: $DARK_BANNER"
echo "Theme: $GTKRC"
echo "Dark theme: $DARK_GTKRC"

extract() {
    xorriso -osirrox on -indev "$ISO" -extract "$1" "$2" 2>/dev/null || true
}
extract /boot/grub/grub.cfg work/grub.cfg
extract /isolinux/txt.cfg work/txt.cfg
extract /isolinux/menu.cfg work/menu.cfg
extract /install.amd/gtk/initrd.gz work/gtk-initrd.gz
extract /install.amd/initrd.gz work/initrd.gz

python3 - <<'PYEOF'
import os, re
p = "work/grub.cfg"
if os.path.exists(p):
    s = open(p, errors="ignore").read()
    s = s.replace("Debian GNU/Linux", "Basalt Server")
    # Our background picture in the boot menu, entries unchanged.
    # Remove the whole upstream background-image if/elif/else
    # block: its else branch sets menu_color_normal=cyan/blue,
    # which is the blue menu. Deleting only the background_image
    # lines left that branch in place and broke the if syntax.
    s = re.sub(r"if background_image.*?\nfi\n", "", s, flags=re.S)
    s = re.sub(r"^.*background_image.*\n", "", s, flags=re.M)
    s = re.sub(r"^set theme=.*\n", "", s, flags=re.M)
    s = re.sub(r"^set (menu_)?color_(normal|highlight)=.*\n", "", s, flags=re.M)
    s = re.sub(r"^set background_color=.*\n", "", s, flags=re.M)
    # Load our theme, which only sets the background picture and
    # puts the default menu inside its transparent box. Placed
    # after every header block, before the first entry.
    plain = ("insmod png\ninsmod gfxmenu\n"
             "set theme=$prefix/themes/basalt/theme.txt\n"
             "export theme\n")
    m = re.search(r"^(menuentry|submenu)\b", s, flags=re.M)
    if m:
        s = s[:m.start()] + plain + s[m.start():]
    else:
        s = plain + s
    entries = re.findall(r"menuentry\s+'([^']+)'", s)
    for i, name in enumerate(entries):
        if "graphical" in name.lower():
            s = re.sub(r"set default=\"?\d+\"?", 'set default="%d"' % i, s, count=1)
            if "set default" not in s:
                s = 'set default="%d"\n' % i + s
            break
    open(p, "w").write(s)
for p in ("work/txt.cfg", "work/menu.cfg"):
    if os.path.exists(p):
        s = open(p, errors="ignore").read()
        s = s.replace("Debian GNU/Linux", "Basalt Server")
        s = s.replace("Debian", "Basalt")
        if "label installgui" in s:
            s = re.sub(r"default\s+\S+", "default installgui", s, count=1)
        open(p, "w").write(s)
PYEOF

replace_banner() {
    initrd="$1"
    require_theme="${2:-0}"
    [ -f "$initrd" ] || return 0
    rm -rf work/initrd-tree
    mkdir -p work/initrd-tree
    (cd work/initrd-tree && gzip -dc "../../$initrd" | cpio -idm --quiet 2>/dev/null) || return 0
    found=0
    # Normal banner, and the dark banner for the accessible
    # dark contrast entry, customised the same way.
    find work/initrd-tree \( -name 'logo_installer.png' -o -name 'logo_debian.png' \) \
        -exec cp "$BANNER" {} \;
    if [ -n "$DARK_BANNER" ]; then
        find work/initrd-tree \
            \( -name 'logo_installer_dark.png' -o -name 'logo_debian_dark.png' \) \
            -exec cp "$DARK_BANNER" {} \;
    fi
    # Our note/warning icons too, otherwise the finish and error
    # screens keep the upstream icons.
    for icon in note_icon.png warning_icon.png; do
        src_icon=$(find work/rootskel -name "$icon" | head -n 1)
        if [ -n "$src_icon" ]; then
            find work/initrd-tree -name "$icon" -exec cp "$src_icon" {} \;
        fi
    done
    if find work/initrd-tree \( -name 'logo_installer.png' -o -name 'logo_debian.png' \) \
        | grep -q .; then
        found=1
    fi
    patched=0
    # Normal theme, and the dark theme for the accessible
    # dark contrast entry, customised the same way. The
    # text installer stays exactly as upstream ships it.
    find work/initrd-tree -path '*themes/Clearlooks/gtk-2.0/gtkrc' \
        -exec cp "$GTKRC" {} \;
    if [ -n "$DARK_GTKRC" ]; then
        find work/initrd-tree -path '*themes/dark/gtk-2.0/gtkrc' \
            -exec cp "$DARK_GTKRC" {} \;
    fi
    if find work/initrd-tree -path '*themes/Clearlooks/gtk-2.0/gtkrc' | grep -q .; then
        patched=1
        echo "Installer theme applied"
    fi
    if find work/initrd-tree -path '*themes/dark/gtk-2.0/gtkrc' | grep -q .; then
        echo "Dark installer theme applied"
    elif [ "$require_theme" = "1" ]; then
        echo "ERROR: no dark installer gtkrc theme found"
        exit 1
    fi
    if [ "$patched" = "0" ] && [ "$require_theme" = "1" ]; then
        echo "ERROR: no installer gtkrc theme found"
        exit 1
    fi
    if [ "$found" = "1" ]; then
        (cd work/initrd-tree && find . | cpio -o -H newc --quiet | gzip -9 > "../../$initrd.new")
        mv "$initrd.new" "$initrd"
        echo "Banner applied to $initrd"
    else
        echo "No installer logo found in $initrd"
    fi
}
replace_banner work/gtk-initrd.gz 1
replace_banner work/initrd.gz

MAPS=""
[ -f work/grub.cfg ] && MAPS="$MAPS -map work/grub.cfg /boot/grub/grub.cfg"
# Our background picture over the coloured one in the boot menu.
# The whole theme folder must be inside the ISO, or the boot
# menu points at a theme file that is not there. The theme
# lives in its own repository, shared with the installed
# system package.
THEME=../basalt-grub-theme/usr/share/grub/themes/basalt
MAPS="$MAPS -map $THEME/grub-4x3.png /boot/grub/splash.png"
MAPS="$MAPS -map $THEME/theme.txt /boot/grub/themes/basalt/theme.txt"
MAPS="$MAPS -map $THEME/grub-16x9.png /boot/grub/themes/basalt/grub-16x9.png"
MAPS="$MAPS -map $THEME/grub-4x3.png /boot/grub/themes/basalt/grub-4x3.png"
MAPS="$MAPS -map $THEME/select_c.png /boot/grub/themes/basalt/select_c.png"
MAPS="$MAPS -map $THEME/select_e.png /boot/grub/themes/basalt/select_e.png"
MAPS="$MAPS -map $THEME/select_w.png /boot/grub/themes/basalt/select_w.png"
[ -f work/txt.cfg ] && MAPS="$MAPS -map work/txt.cfg /isolinux/txt.cfg"
[ -f work/menu.cfg ] && MAPS="$MAPS -map work/menu.cfg /isolinux/menu.cfg"
[ -f work/gtk-initrd.gz ] && MAPS="$MAPS -map work/gtk-initrd.gz /install.amd/gtk/initrd.gz"
[ -f work/initrd.gz ] && MAPS="$MAPS -map work/initrd.gz /install.amd/initrd.gz"
if [ -n "$MAPS" ]; then
    # shellcheck disable=SC2086
    xorriso -indev "$ISO" -outdev output/basalt-final.iso \
        -boot_image any replay $MAPS -commit
    mv output/basalt-final.iso "$ISO"
fi

# Verify the packages the installer needs at install time are
# really inside the ISO pool, not just in the package list.
for pkg in zstd grub-pc grub-efi debootstrap usr-is-merged busybox \
    lvm2 mdadm cryptsetup cryptsetup-initramfs openssh-server \
    docker.io eatmydata; do
    found=$(xorriso -indev "$ISO" -find /pool -type f \
        -name "${pkg}_*.deb" 2>/dev/null | grep "${pkg}_" || true)
    if [ -z "$found" ]; then
        echo "ERROR: $pkg package missing from ISO pool"
        exit 1
    fi
    echo "Verified: $pkg present in ISO pool"
done

cd output
sha256sum basalt-linux-1.0-server-amd64.iso > basalt-linux-1.0-server-amd64.iso.sha256
ls -lh
cat basalt-linux-1.0-server-amd64.iso.sha256
