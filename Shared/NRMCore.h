// NR Manager 2.0 — pure decision logic.
//
// Everything in this file is plain C with no Apple framework dependency so the
// rules that decide what may be written to the modem can be unit-tested on any
// host (tests/test_core.py compiles this file and drives it through ctypes).

#ifndef NRM_CORE_H
#define NRM_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NRM_MAX_BAND 1024
#define NRM_MAX_BANDS 256

typedef enum {
    NRMRATNR = 0,
    NRMRATLTE = 1,
} NRMRAT;

// A short, well-known frequency hint for a band ("3.5 GHz", "1800 MHz"), or NULL
// when the band is not in the small static table. Never guessed.
const char *NRMBandHint(NRMRAT rat, int band);

// Ascending, de-duplicated copy of `in`, dropping values outside 1...NRM_MAX_BAND.
size_t NRMCanonicalize(const int *in, size_t count, int *out);

// The bands a user may choose from for one RAT: the baseline (original) active
// list intersected with the modem's supported list. Ascending. Returns the count.
size_t NRMSelectableDomain(const int *baselineActive, size_t activeCount,
                           const int *supported, size_t supportedCount,
                           int *out);

// Whether two band lists hold the same set (order and duplicates ignored).
int NRMSameBandSet(const int *a, size_t aCount, const int *b, size_t bCount);

typedef enum {
    NRMBuildOK = 0,
    NRMBuildOutsideDomain = 1,   // the selection names a band iOS did not allow
    NRMBuildInvalid = 2,         // malformed input
} NRMBuildResult;

// Builds the array one RAT should be written with.
//
//  - selectAll, or a selection equal to the whole domain: the RAT is left
//    untouched, i.e. the baseline array verbatim (*untouched = 1).
//  - otherwise: the selection, ascending. Only bands inside the domain are
//    accepted, so the result can only ever narrow what iOS had enabled.
//
// An empty selection yields an empty array; whether that is acceptable is a
// per-RAT policy decision made by NRMValidatePlan.
NRMBuildResult NRMBuildRATArray(const int *baselineActive, size_t activeCount,
                                const int *domain, size_t domainCount,
                                const int *selection, size_t selectionCount,
                                int selectAll,
                                int *out, size_t *outCount, int *untouched);

typedef enum {
    NRMPlanOK = 0,
    NRMPlanNothingToRestrict = 1, // both RATs untouched: this is a restore
    NRMPlanLTEEmpty = 2,          // refused: no LTE band means no service
    NRMPlanNROutsideDomain = 3,
    NRMPlanLTEOutsideDomain = 4,
    NRMPlanInvalid = 5,
    NRMPlanNoLTEDomain = 6,       // device reports no selectable LTE band
} NRMPlanResult;

typedef struct {
    int nrUntouched;
    int lteUntouched;
    int nrEmpty;          // 5G disabled by this plan
    int lteChanged;       // LTE narrowed relative to baseline
    size_t nrCount;
    size_t lteCount;
} NRMPlanInfo;

// Validates a whole NR + LTE plan and produces both arrays.
NRMPlanResult NRMBuildPlan(const int *baseNR, size_t baseNRCount,
                           const int *supNR, size_t supNRCount,
                           const int *selNR, size_t selNRCount, int nrAll,
                           const int *baseLTE, size_t baseLTECount,
                           const int *supLTE, size_t supLTECount,
                           const int *selLTE, size_t selLTECount, int lteAll,
                           int *outNR, int *outLTE, NRMPlanInfo *info);

// Whether an applied plan needs the no-service safety watch.
int NRMPlanNeedsProbation(const NRMPlanInfo *info);

// ---- Safety probation -------------------------------------------------------
//
// After a write that narrows LTE or disables NR, the device must still find
// service. Samples of "registered or not" are fed in; the machine answers
// continue / pass / rollback.

typedef enum {
    NRMProbationContinue = 0,
    NRMProbationPass = 1,
    NRMProbationRollback = 2,
} NRMProbationVerdict;

typedef struct {
    int64_t startMs;
    int64_t unregisteredSinceMs;  // -1 while registered
    int64_t registeredSinceMs;    // -1 while unregistered
    int sawSample;
} NRMProbationState;

#define NRM_PROBATION_NO_SERVICE_MS 30000
#define NRM_PROBATION_MIN_MS 30000
#define NRM_PROBATION_STABLE_MS 6000
#define NRM_PROBATION_MAX_MS 90000

void NRMProbationBegin(NRMProbationState *state, int64_t nowMs);
NRMProbationVerdict NRMProbationStep(NRMProbationState *state, int64_t nowMs,
                                     int registered);

// ---- Daemon decisions -------------------------------------------------------

typedef enum {
    NRMReapplyNone = 0,       // live matches what we applied
    NRMReapplyNeeded = 1,     // modem fell back to the original table
    NRMReapplyDiverged = 2,   // live is neither ours nor the original: hands off
} NRMReapplyDecision;

NRMReapplyDecision NRMDecideReapply(const int *liveNR, size_t liveNRCount,
                                    const int *liveLTE, size_t liveLTECount,
                                    const int *appliedNR, size_t appliedNRCount,
                                    const int *appliedLTE, size_t appliedLTECount,
                                    const int *baseNR, size_t baseNRCount,
                                    const int *baseLTE, size_t baseLTECount);

#define NRM_DAEMON_MAX_ATTEMPTS_PER_BOOT 3

// Seconds to wait before the next automatic attempt (attempt is 1-based).
int NRMBackoffSeconds(int attempt);

#ifdef __cplusplus
}
#endif

#endif
