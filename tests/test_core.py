"""Unit tests for Shared/NRMCore.c, the rules that decide what reaches the modem.

The C file is compiled into a throwaway shared library with the host compiler
(cc, or `python -m ziglang cc` when no system compiler exists) and driven
through ctypes.
"""
import ctypes
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Shared" / "NRMCore.c"


def _compiler():
    for name in ("cc", "gcc", "clang"):
        path = shutil.which(name)
        if path:
            return [path]
    try:
        import ziglang  # noqa: F401
        return [sys.executable, "-m", "ziglang", "cc", "-mcpu=baseline"]
    except ImportError:
        return None


def _build():
    compiler = _compiler()
    if not compiler:
        raise unittest.SkipTest("no C compiler available")
    out = Path(tempfile.mkdtemp()) / "libnrmcore.so"
    subprocess.check_call(compiler + ["-std=c99", "-O1", "-Wall", "-Werror", "-shared",
                                      "-fPIC", str(SOURCE), "-o", str(out)])
    return ctypes.CDLL(str(out))


LIB = None


def lib():
    global LIB
    if LIB is None:
        LIB = _build()
        LIB.NRMBandHint.restype = ctypes.c_char_p
        LIB.NRMBackoffSeconds.restype = ctypes.c_int
    return LIB


def arr(values):
    values = list(values)
    return (ctypes.c_int * max(len(values), 1))(*values), len(values)


class PlanInfo(ctypes.Structure):
    _fields_ = [("nrUntouched", ctypes.c_int), ("lteUntouched", ctypes.c_int),
                ("nrEmpty", ctypes.c_int), ("lteChanged", ctypes.c_int),
                ("nrCount", ctypes.c_size_t), ("lteCount", ctypes.c_size_t)]


class Probation(ctypes.Structure):
    _fields_ = [("startMs", ctypes.c_int64), ("unregisteredSinceMs", ctypes.c_int64),
                ("registeredSinceMs", ctypes.c_int64), ("sawSample", ctypes.c_int)]


PLAN_OK, NOTHING, LTE_EMPTY, NR_OUTSIDE, LTE_OUTSIDE, INVALID, NO_LTE = range(7)


def plan(base_nr, sup_nr, sel_nr, base_lte, sup_lte, sel_lte):
    """sel_* == None means 'all'."""
    l = lib()
    bn, bnc = arr(base_nr)
    sn, snc = arr(sup_nr)
    xn, xnc = arr(sel_nr or [])
    bl, blc = arr(base_lte)
    sl, slc = arr(sup_lte)
    xl, xlc = arr(sel_lte or [])
    out_nr = (ctypes.c_int * 256)()
    out_lte = (ctypes.c_int * 256)()
    info = PlanInfo()
    result = l.NRMBuildPlan(bn, ctypes.c_size_t(bnc), sn, ctypes.c_size_t(snc), xn,
                            ctypes.c_size_t(xnc), int(sel_nr is None),
                            bl, ctypes.c_size_t(blc), sl, ctypes.c_size_t(slc), xl,
                            ctypes.c_size_t(xlc), int(sel_lte is None),
                            out_nr, out_lte, ctypes.byref(info))
    return (result, list(out_nr[:info.nrCount]), list(out_lte[:info.lteCount]), info)


BASE_NR = [1, 3, 5, 8, 28, 41, 78, 79, 258]
SUP_NR = [1, 3, 5, 8, 28, 41, 78, 79]
BASE_LTE = [1, 3, 5, 8, 34, 38, 39, 40, 41]
SUP_LTE = [1, 3, 5, 8, 34, 38, 39, 40, 41]


class BandHints(unittest.TestCase):
    def test_known(self):
        self.assertEqual(lib().NRMBandHint(0, 78), b"3.5 GHz")
        self.assertEqual(lib().NRMBandHint(1, 3), b"1800 MHz")

    def test_unknown_is_null(self):
        self.assertIsNone(lib().NRMBandHint(0, 999))
        self.assertIsNone(lib().NRMBandHint(1, 255))


class Plans(unittest.TestCase):
    def test_nr_subset_lte_untouched(self):
        r, nr, lte, info = plan(BASE_NR, SUP_NR, [79, 78], BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, PLAN_OK)
        self.assertEqual(nr, [78, 79])
        self.assertEqual(lte, BASE_LTE)
        self.assertTrue(info.lteUntouched)
        self.assertFalse(lib().NRMPlanNeedsProbation(ctypes.byref(info)))

    def test_whole_domain_means_untouched(self):
        r, nr, lte, info = plan(BASE_NR, SUP_NR, SUP_NR, BASE_LTE, SUP_LTE, [3, 1])
        self.assertEqual(r, PLAN_OK)
        self.assertEqual(nr, BASE_NR)  # baseline verbatim, unsupported n258 kept
        self.assertTrue(info.nrUntouched)
        self.assertEqual(lte, [1, 3])
        self.assertTrue(info.lteChanged)
        self.assertTrue(lib().NRMPlanNeedsProbation(ctypes.byref(info)))

    def test_both_all_is_restore(self):
        r, *_ = plan(BASE_NR, SUP_NR, None, BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, NOTHING)

    def test_never_expands(self):
        r, *_ = plan(BASE_NR, SUP_NR, [77], BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, NR_OUTSIDE)
        r, *_ = plan(BASE_NR, SUP_NR, None, BASE_LTE, SUP_LTE, [7])
        self.assertEqual(r, LTE_OUTSIDE)
        # n258 is active but unsupported: not selectable
        r, *_ = plan(BASE_NR, SUP_NR, [258], BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, NR_OUTSIDE)

    def test_lte_empty_refused(self):
        r, *_ = plan(BASE_NR, SUP_NR, None, BASE_LTE, SUP_LTE, [])
        self.assertEqual(r, LTE_EMPTY)

    def test_nr_empty_allowed_and_watched(self):
        r, nr, lte, info = plan(BASE_NR, SUP_NR, [], BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, PLAN_OK)
        self.assertEqual(nr, [])
        self.assertTrue(info.nrEmpty)
        self.assertTrue(lib().NRMPlanNeedsProbation(ctypes.byref(info)))

    def test_duplicates_and_order_canonicalised(self):
        r, nr, _, _ = plan(BASE_NR, SUP_NR, [78, 3, 78, 1], BASE_LTE, SUP_LTE, None)
        self.assertEqual(r, PLAN_OK)
        self.assertEqual(nr, [1, 3, 78])

    def test_device_without_nr(self):
        r, nr, lte, info = plan([], [], None, BASE_LTE, SUP_LTE, [3])
        self.assertEqual(r, PLAN_OK)
        self.assertTrue(info.nrUntouched)
        self.assertEqual(lte, [3])


class ProbationMachine(unittest.TestCase):
    def run_samples(self, samples):
        l = lib()
        st = Probation()
        l.NRMProbationBegin(ctypes.byref(st), ctypes.c_int64(0))
        verdict = 0
        for t, reg in samples:
            verdict = l.NRMProbationStep(ctypes.byref(st), ctypes.c_int64(t), int(reg))
            if verdict:
                return verdict, t
        return verdict, None

    def test_pass_when_registered_and_stable(self):
        v, t = self.run_samples([(i * 2000, True) for i in range(40)])
        self.assertEqual(v, 1)
        self.assertEqual(t, 30000)

    def test_rollback_after_30s_without_service(self):
        v, t = self.run_samples([(i * 2000, False) for i in range(40)])
        self.assertEqual(v, 2)
        self.assertEqual(t, 30000)

    def test_brief_drop_does_not_roll_back(self):
        samples = [(i * 2000, not (5 <= i <= 10)) for i in range(40)]
        v, _ = self.run_samples(samples)
        self.assertEqual(v, 1)

    def test_late_drop_rolls_back_unless_recovered(self):
        samples = [(i * 2000, i < 10) for i in range(60)]
        v, t = self.run_samples(samples)
        self.assertEqual(v, 2)
        self.assertEqual(t, 50000)


class Reapply(unittest.TestCase):
    def decide(self, live_nr, live_lte, app_nr, app_lte, base_nr, base_lte):
        args = []
        for values in (live_nr, live_lte, app_nr, app_lte, base_nr, base_lte):
            a, n = arr(values)
            args += [a, ctypes.c_size_t(n)]
        return lib().NRMDecideReapply(*args)

    def test_matches_applied(self):
        self.assertEqual(self.decide([78], [1, 3], [78], [3, 1], BASE_NR, BASE_LTE), 0)

    def test_fell_back_to_original(self):
        self.assertEqual(self.decide(list(reversed(BASE_NR)), BASE_LTE, [78], BASE_LTE,
                                     BASE_NR, BASE_LTE), 1)

    def test_foreign_change_left_alone(self):
        self.assertEqual(self.decide([41], BASE_LTE, [78], BASE_LTE, BASE_NR, BASE_LTE), 2)

    def test_backoff(self):
        l = lib()
        self.assertEqual([l.NRMBackoffSeconds(i) for i in range(1, 8)],
                         [60, 120, 240, 480, 960, 1800, 1800])


if __name__ == "__main__":
    unittest.main()
