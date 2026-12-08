#!/bin/bash
# Basic package sanity, shared by GitHub Actions and Codemagic.
# usage: scripts/ci-sanity.sh <deb> <roothide|rootless>
set -euo pipefail
deb="$1"; scheme="$2"
here="$(cd "$(dirname "$0")" && pwd)"
dpkg-deb -f "$deb"
dpkg-deb -c "$deb"
work="$(mktemp -d)"
dpkg-deb -R "$deb" "$work"
test -x "$work/DEBIAN/postinst"
test -x "$work/DEBIAN/prerm"
sh -n "$work/DEBIAN/postinst"
sh -n "$work/DEBIAN/prerm"
root="$work"
[ "$scheme" = rootless ] && root="$work/var/jb"
plutil -lint "$root/Library/LaunchDaemons/com.doimty.nrmanager.maintenance.plist"
binaries=(
  "$root/Library/ControlCenter/Bundles/NRManager.bundle/NRManager"
  "$root/Library/ControlCenter/Bundles/NRMDataSIM.bundle/NRMDataSIM"
  "$root/Library/PreferenceBundles/NRManagerPrefs.bundle/NRManagerPrefs"
  "$root/usr/libexec/nrmanager-maintenance"
)
for binary in "${binaries[@]}"; do
  archs="$(lipo -archs "$binary")"
  echo "$binary: $archs"
  case " $archs " in *" arm64 "*) ;; *) echo "missing arm64" >&2; exit 1 ;; esac
  case " $archs " in *" arm64e "*) ;; *) echo "missing arm64e" >&2; exit 1 ;; esac
done
python3 "$here/check-arm64e.py" "${binaries[@]}"
ldid -e "$root/usr/libexec/nrmanager-maintenance" | grep -q CommCenter
rm -rf "$work"
echo "sanity ok: $(basename "$deb")"
