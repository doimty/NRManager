"""Every NRMLocalized key used by the Settings sources exists in both languages."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "nrmanagerprefs" / "Resources"
PAIR = re.compile(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$')


def load(language):
    pairs = {}
    for line in (RESOURCES / f"{language}.lproj" / "NRManagerPrefs.strings").read_text("utf-8").splitlines():
        match = PAIR.match(line)
        if match:
            pairs[match.group(1)] = match.group(2)
    return pairs


class Localization(unittest.TestCase):
    def test_keys_exist(self):
        used = set()
        for source in (ROOT / "nrmanagerprefs").glob("*.m"):
            used.update(re.findall(r'NRMLocalized\(@"((?:[^"\\]|\\.)*)"\)', source.read_text("utf-8")))
        codes = re.findall(r'NRMError\w+ = @"(\w+)"', (ROOT / "Shared" / "NRMEngine.m").read_text("utf-8"))
        used.update(f"error.{code}" for code in codes)
        for language in ("en", "zh-Hans"):
            missing = sorted(used - set(load(language)))
            self.assertEqual(missing, [], f"{language} is missing {missing}")

    def test_same_keys_and_format_specifiers(self):
        en, zh = load("en"), load("zh-Hans")
        self.assertEqual(set(en), set(zh))
        spec = re.compile(r"%(?:l?[du]|lu|ld|@)")
        for key in en:
            self.assertEqual(sorted(spec.findall(en[key])), sorted(spec.findall(zh[key])), key)


if __name__ == "__main__":
    unittest.main()
