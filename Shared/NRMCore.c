#include "NRMCore.h"

#include <string.h>

typedef struct {
    int band;
    const char *hint;
} NRMBandHintEntry;

// Common, well-known band frequencies (3GPP TS 36.101 / TS 38.101). Bands not
// listed here simply show no hint.
static const NRMBandHintEntry NRMLTEHints[] = {
    {1, "2100 MHz"}, {2, "1900 MHz"}, {3, "1800 MHz"}, {4, "1700/2100 MHz"},
    {5, "850 MHz"}, {7, "2600 MHz"}, {8, "900 MHz"}, {12, "700 MHz"},
    {13, "700 MHz"}, {14, "700 MHz"}, {17, "700 MHz"}, {18, "800 MHz"},
    {19, "800 MHz"}, {20, "800 MHz"}, {25, "1900 MHz"}, {26, "850 MHz"},
    {28, "700 MHz"}, {29, "700 MHz"}, {30, "2300 MHz"}, {32, "1500 MHz"},
    {34, "2000 MHz"}, {38, "2600 MHz"}, {39, "1900 MHz"}, {40, "2300 MHz"},
    {41, "2500 MHz"}, {42, "3500 MHz"}, {43, "3700 MHz"}, {46, "5 GHz"},
    {48, "3.6 GHz"}, {66, "1700/2100 MHz"}, {71, "600 MHz"},
};

static const NRMBandHintEntry NRMNRHints[] = {
    {1, "2100 MHz"}, {2, "1900 MHz"}, {3, "1800 MHz"}, {5, "850 MHz"},
    {7, "2600 MHz"}, {8, "900 MHz"}, {12, "700 MHz"}, {14, "700 MHz"},
    {20, "800 MHz"}, {25, "1900 MHz"}, {26, "850 MHz"}, {28, "700 MHz"},
    {29, "700 MHz"}, {30, "2300 MHz"}, {38, "2600 MHz"}, {40, "2300 MHz"},
    {41, "2.5 GHz"}, {48, "3.6 GHz"}, {66, "1700/2100 MHz"}, {71, "600 MHz"},
    {75, "1500 MHz"}, {76, "1500 MHz"}, {77, "3.7 GHz"}, {78, "3.5 GHz"},
    {79, "4.7 GHz"}, {257, "28 GHz"}, {258, "26 GHz"}, {260, "39 GHz"},
    {261, "28 GHz"},
};

const char *NRMBandHint(NRMRAT rat, int band) {
    const NRMBandHintEntry *table = rat == NRMRATNR ? NRMNRHints : NRMLTEHints;
    size_t count = rat == NRMRATNR
        ? sizeof(NRMNRHints) / sizeof(NRMNRHints[0])
        : sizeof(NRMLTEHints) / sizeof(NRMLTEHints[0]);
    for (size_t i = 0; i < count; i++) {
        if (table[i].band == band) {
            return table[i].hint;
        }
    }
    return NULL;
}

static int NRMContains(const int *list, size_t count, int value) {
    for (size_t i = 0; i < count; i++) {
        if (list[i] == value) {
            return 1;
        }
    }
    return 0;
}

size_t NRMCanonicalize(const int *in, size_t count, int *out) {
    size_t n = 0;
    for (size_t i = 0; i < count && n < NRM_MAX_BANDS; i++) {
        int v = in[i];
        if (v <= 0 || v > NRM_MAX_BAND || NRMContains(out, n, v)) {
            continue;
        }
        // insertion sort keeps the output ascending
        size_t j = n;
        while (j > 0 && out[j - 1] > v) {
            out[j] = out[j - 1];
            j--;
        }
        out[j] = v;
        n++;
    }
    return n;
}

size_t NRMSelectableDomain(const int *baselineActive, size_t activeCount,
                           const int *supported, size_t supportedCount,
                           int *out) {
    int tmp[NRM_MAX_BANDS];
    size_t n = 0;
    for (size_t i = 0; i < activeCount && n < NRM_MAX_BANDS; i++) {
        if (NRMContains(supported, supportedCount, baselineActive[i])) {
            tmp[n++] = baselineActive[i];
        }
    }
    return NRMCanonicalize(tmp, n, out);
}

int NRMSameBandSet(const int *a, size_t aCount, const int *b, size_t bCount) {
    int ca[NRM_MAX_BANDS], cb[NRM_MAX_BANDS];
    size_t na = NRMCanonicalize(a, aCount, ca);
    size_t nb = NRMCanonicalize(b, bCount, cb);
    if (na != nb) {
        return 0;
    }
    return na == 0 || memcmp(ca, cb, na * sizeof(int)) == 0;
}

NRMBuildResult NRMBuildRATArray(const int *baselineActive, size_t activeCount,
                                const int *domain, size_t domainCount,
                                const int *selection, size_t selectionCount,
                                int selectAll,
                                int *out, size_t *outCount, int *untouched) {
    if (!out || !outCount || !untouched || activeCount > NRM_MAX_BANDS ||
        selectionCount > NRM_MAX_BANDS || domainCount > NRM_MAX_BANDS) {
        return NRMBuildInvalid;
    }
    *outCount = 0;
    *untouched = 0;
    int canonical[NRM_MAX_BANDS];
    size_t n = selectAll ? 0 : NRMCanonicalize(selection, selectionCount, canonical);
    for (size_t i = 0; i < n; i++) {
        if (!NRMContains(domain, domainCount, canonical[i])) {
            return NRMBuildOutsideDomain;
        }
    }
    if (selectAll || (domainCount > 0 && NRMSameBandSet(canonical, n, domain, domainCount))) {
        for (size_t i = 0; i < activeCount; i++) {
            out[i] = baselineActive[i];
        }
        *outCount = activeCount;
        *untouched = 1;
        return NRMBuildOK;
    }
    memcpy(out, canonical, n * sizeof(int));
    *outCount = n;
    return NRMBuildOK;
}

NRMPlanResult NRMBuildPlan(const int *baseNR, size_t baseNRCount,
                           const int *supNR, size_t supNRCount,
                           const int *selNR, size_t selNRCount, int nrAll,
                           const int *baseLTE, size_t baseLTECount,
                           const int *supLTE, size_t supLTECount,
                           const int *selLTE, size_t selLTECount, int lteAll,
                           int *outNR, int *outLTE, NRMPlanInfo *info) {
    if (!outNR || !outLTE || !info) {
        return NRMPlanInvalid;
    }
    memset(info, 0, sizeof(*info));
    int domNR[NRM_MAX_BANDS], domLTE[NRM_MAX_BANDS];
    size_t domNRCount = NRMSelectableDomain(baseNR, baseNRCount, supNR, supNRCount, domNR);
    size_t domLTECount = NRMSelectableDomain(baseLTE, baseLTECount, supLTE, supLTECount, domLTE);

    NRMBuildResult r = NRMBuildRATArray(baseNR, baseNRCount, domNR, domNRCount,
        selNR, selNRCount, nrAll || domNRCount == 0, outNR, &info->nrCount, &info->nrUntouched);
    if (r == NRMBuildOutsideDomain) return NRMPlanNROutsideDomain;
    if (r != NRMBuildOK) return NRMPlanInvalid;

    if (domLTECount == 0 && !lteAll) {
        return NRMPlanNoLTEDomain;
    }
    r = NRMBuildRATArray(baseLTE, baseLTECount, domLTE, domLTECount,
        selLTE, selLTECount, lteAll || domLTECount == 0, outLTE, &info->lteCount, &info->lteUntouched);
    if (r == NRMBuildOutsideDomain) return NRMPlanLTEOutsideDomain;
    if (r != NRMBuildOK) return NRMPlanInvalid;
    if (!info->lteUntouched && info->lteCount == 0) {
        return NRMPlanLTEEmpty;
    }
    info->nrEmpty = !info->nrUntouched && info->nrCount == 0;
    info->lteChanged = !info->lteUntouched;
    if (info->nrUntouched && info->lteUntouched) {
        return NRMPlanNothingToRestrict;
    }
    return NRMPlanOK;
}

int NRMPlanNeedsProbation(const NRMPlanInfo *info) {
    return info && (info->lteChanged || info->nrEmpty);
}

void NRMProbationBegin(NRMProbationState *state, int64_t nowMs) {
    if (!state) return;
    memset(state, 0, sizeof(*state));
    state->startMs = nowMs;
    state->unregisteredSinceMs = -1;
    state->registeredSinceMs = -1;
}

NRMProbationVerdict NRMProbationStep(NRMProbationState *state, int64_t nowMs,
                                     int registered) {
    if (!state) return NRMProbationRollback;
    state->sawSample = 1;
    if (registered) {
        state->unregisteredSinceMs = -1;
        if (state->registeredSinceMs < 0) state->registeredSinceMs = nowMs;
    } else {
        state->registeredSinceMs = -1;
        if (state->unregisteredSinceMs < 0) state->unregisteredSinceMs = nowMs;
    }
    int64_t elapsed = nowMs - state->startMs;
    if (!registered && nowMs - state->unregisteredSinceMs >= NRM_PROBATION_NO_SERVICE_MS) {
        return NRMProbationRollback;
    }
    if (registered && elapsed >= NRM_PROBATION_MIN_MS &&
        nowMs - state->registeredSinceMs >= NRM_PROBATION_STABLE_MS) {
        return NRMProbationPass;
    }
    if (elapsed >= NRM_PROBATION_MAX_MS) {
        return registered ? NRMProbationPass : NRMProbationRollback;
    }
    return NRMProbationContinue;
}

NRMReapplyDecision NRMDecideReapply(const int *liveNR, size_t liveNRCount,
                                    const int *liveLTE, size_t liveLTECount,
                                    const int *appliedNR, size_t appliedNRCount,
                                    const int *appliedLTE, size_t appliedLTECount,
                                    const int *baseNR, size_t baseNRCount,
                                    const int *baseLTE, size_t baseLTECount) {
    if (NRMSameBandSet(liveNR, liveNRCount, appliedNR, appliedNRCount) &&
        NRMSameBandSet(liveLTE, liveLTECount, appliedLTE, appliedLTECount)) {
        return NRMReapplyNone;
    }
    if (NRMSameBandSet(liveNR, liveNRCount, baseNR, baseNRCount) &&
        NRMSameBandSet(liveLTE, liveLTECount, baseLTE, baseLTECount)) {
        return NRMReapplyNeeded;
    }
    return NRMReapplyDiverged;
}

int NRMBackoffSeconds(int attempt) {
    if (attempt < 1) attempt = 1;
    int seconds = 60;
    for (int i = 1; i < attempt && seconds < 1800; i++) {
        seconds *= 2;
    }
    return seconds > 1800 ? 1800 : seconds;
}
