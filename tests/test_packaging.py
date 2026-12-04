"""Maintainer scripts and launchd plist rendered by scripts/finalize-package.py.

The rendered scripts are syntax-checked and run against a fake jailbreak root,
with no launchctl available, to check which files they delete and keep.
"""
import importlib.util
import os
import plistlib
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("finalize", ROOT / "scripts" / "finalize-package.py")
finalize = importlib.util.module_from_spec(spec)
spec.loader.exec_module(finalize)

LEGACY_CRITICAL = [
    "com.doimty.nrmanager.n78-policy.baseline.plist",
    "com.doimty.nrmanager.n78-policy.0123abcd.baseline.plist",
    "com.doimty.nrmanager.n78-policy.0123abcd.state.plist",
    "me.nixuge.networkmanager.n78-policy.inflight.plist",
]
LEGACY_JUNK = [
    "com.doimty.nrmanager.n78-policy.removal-guard.plist",
    "com.doimty.nrmanager.n78-selection.plist",
    "com.doimty.nrmanager.serving-status.plist",
    "com.doimty.nrmanager.livecc.serving-status.plist",
    "com.doimty.nrmanager.maintenance.record.plist",
    "com.doimty.nrmanager.maintenance.status.plist",
    "com.doimty.nrmanager.n78-policy.lock",
    "me.nixuge.networkmanager.serving-status.plist",
    "me.nixuge.networkmanager.bandwrite.lte-b1---85c15892.xml",
    "com.doimty.nrmanager.plist.123.tmp",
]
UNRELATED = ["com.apple.foo.plist", "com.doimty.other.plist"]


class Rendering(unittest.TestCase):
    def test_plists(self):
        roothide = finalize.launchd_plist(finalize.prefix_for("roothide"))
        rootless = finalize.launchd_plist(finalize.prefix_for("rootless"))
        self.assertEqual(roothide["ProgramArguments"][0], "/usr/libexec/nrmanager-maintenance")
        self.assertEqual(rootless["ProgramArguments"][0], "/var/jb/usr/libexec/nrmanager-maintenance")
        self.assertEqual(roothide["WatchPaths"][0], "/var/mobile/Library/Preferences/com.doimty.nrmanager.plist")
        self.assertNotIn("StartInterval", roothide)  # event driven, never polled
        self.assertEqual(roothide["KeepAlive"], {"SuccessfulExit": False})
        plistlib.dumps(roothide)

    def test_scripts_render_and_parse(self):
        for scheme in ("roothide", "rootless"):
            for name, text in finalize.render(ROOT / "package-actions", scheme).items():
                with tempfile.NamedTemporaryFile("w", suffix=".sh", delete=False) as handle:
                    handle.write(text)
                subprocess.check_call(["sh", "-n", handle.name])
                os.unlink(handle.name)


class ScriptBehaviour(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.prefs = self.root / "var/mobile/Library/Preferences"
        self.prefs.mkdir(parents=True)
        (self.root / "var/tmp").mkdir(parents=True)

    def run_script(self, name, action):
        text = finalize.render(ROOT / "package-actions", "rootless")[name]
        text = text.replace("SCHEME_PREFIX='/var/jb'", f"SCHEME_PREFIX='{self.root}'")
        text = text.replace("RESTORE_WAIT_SECONDS=150", "RESTORE_WAIT_SECONDS=2")
        script = self.root / name
        script.write_text(text)
        env = dict(os.environ, PATH="/usr/bin:/bin")
        return subprocess.run(["sh", str(script), action], env=env, capture_output=True, text=True, timeout=60)

    def touch(self, names):
        for name in names:
            (self.prefs / name).write_text("x")

    def present(self):
        return sorted(p.name for p in self.prefs.iterdir())

    def test_postinst_removes_only_noncritical_legacy(self):
        self.touch(LEGACY_CRITICAL + LEGACY_JUNK + UNRELATED + ["com.doimty.nrmanager.plist"])
        result = self.run_script("postinst", "configure")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.present(), sorted(LEGACY_CRITICAL + UNRELATED + ["com.doimty.nrmanager.plist"]))

    def test_prerm_upgrade_touches_nothing(self):
        self.touch(LEGACY_JUNK + ["com.doimty.nrmanager.plist"])
        result = self.run_script("prerm", "upgrade")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(self.present(), sorted(LEGACY_JUNK + ["com.doimty.nrmanager.plist"]))

    def test_prerm_remove_without_state_removes_everything(self):
        self.touch(LEGACY_JUNK + UNRELATED + ["com.doimty.nrmanager.lock"])
        (self.root / "var/tmp/com.doimty.nrmanager.log").write_text("x")
        result = self.run_script("prerm", "remove")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.present(), sorted(UNRELATED))
        self.assertFalse((self.root / "var/tmp/com.doimty.nrmanager.log").exists())

    def test_prerm_remove_keeps_unrestored_baselines(self):
        # No launchctl in the test environment, so the restore cannot be confirmed.
        self.touch(["com.doimty.nrmanager.plist", "com.doimty.nrmanager.lock"] + LEGACY_CRITICAL + LEGACY_JUNK)
        result = self.run_script("prerm", "remove")
        self.assertEqual(result.returncode, 0)
        self.assertIn("KEPT", result.stderr)
        kept = self.present()
        self.assertIn("com.doimty.nrmanager.plist", kept)
        for name in LEGACY_CRITICAL:
            self.assertIn(name, kept)
        for name in LEGACY_JUNK:
            self.assertNotIn(name, kept)


if __name__ == "__main__":
    unittest.main()
