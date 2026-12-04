#!/usr/bin/env python3
"""Finalise the staged package for one install scheme (run from `before-package`).

1. Writes the maintenance daemon's launchd plist paths.
   roothide: bare paths. Its launchctl prepends the jailbreak root to every
   absolute path in the plist on load, so a pre-expanded path would be doubled,
   and the jbroot name changes on every re-jailbreak anyway.
   rootless: /var/jb paths; nothing rewrites anything there.
2. Renders DEBIAN/postinst and DEBIAN/prerm from package-actions/*.sh.in.
"""
import argparse
import plistlib
import re
from pathlib import Path

LABEL = "com.doimty.nrmanager.maintenance"
PLIST_RELATIVE = Path("Library/LaunchDaemons") / f"{LABEL}.plist"
PROGRAM = "/usr/libexec/nrmanager-maintenance"
PREFS = "/var/mobile/Library/Preferences"
WATCHED = (f"{PREFS}/com.doimty.nrmanager.plist", f"{PREFS}/com.doimty.nrmanager.request")
SCRIPTS = ("postinst", "prerm")


def prefix_for(scheme: str) -> str:
    return "/var/jb" if scheme == "rootless" else ""


def launchd_plist(prefix: str) -> dict:
    return {
        "Label": LABEL,
        "ProgramArguments": [prefix + PROGRAM, "--daemon"],
        "RunAtLoad": True,
        "KeepAlive": {"SuccessfulExit": False},
        "WatchPaths": [prefix + path for path in WATCHED],
        "ThrottleInterval": 10,
        "ProcessType": "Background",
        "LowPriorityIO": True,
        "Nice": 5,
        "UserName": "root",
        "EnvironmentVariables": {"DISABLE_TWEAKS": "1"},
        "StandardOutPath": "/dev/null",
        "StandardErrorPath": "/dev/null",
    }


def render(source: Path, scheme: str) -> dict:
    prefix = prefix_for(scheme)
    common = (source / "common.sh.inc").read_text().rstrip("\n")
    launchctl = (source / "launchctl.sh.inc").read_text().rstrip("\n")
    values = {
        "@PREFIX@": prefix,
        "@NEEDS_JBROOT@": "" if scheme == "rootless" else "1",
        "@LAUNCHD_LABEL@": LABEL,
        "@LAUNCHD_PLIST@": f"{prefix}/{PLIST_RELATIVE.as_posix()}",
        "@COMMON_SUPPORT@": common,
        "@LAUNCHCTL_SUPPORT@": launchctl,
    }
    out = {}
    for name in SCRIPTS:
        text = (source / f"{name}.sh.in").read_text()
        for key, value in values.items():
            text = text.replace(key, value)
        leftover = re.findall(r"@[A-Z_]+@", text)
        if leftover:
            raise SystemExit(f"{name}: unrendered placeholders {sorted(set(leftover))}")
        out[name] = text
    return out


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--scheme", choices=("rootless", "roothide"), required=True)
    parser.add_argument("--staging-dir", type=Path, required=True)
    parser.add_argument("--source-dir", type=Path,
                        default=Path(__file__).resolve().parent.parent / "package-actions")
    args = parser.parse_args()

    plist_path = args.staging_dir / PLIST_RELATIVE
    plist_path.parent.mkdir(parents=True, exist_ok=True)
    with plist_path.open("wb") as handle:
        plistlib.dump(launchd_plist(prefix_for(args.scheme)), handle, fmt=plistlib.FMT_XML)

    control = args.staging_dir / "DEBIAN"
    control.mkdir(parents=True, exist_ok=True)
    for name, text in render(args.source_dir, args.scheme).items():
        target = control / name
        target.write_text(text)
        target.chmod(0o755)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
