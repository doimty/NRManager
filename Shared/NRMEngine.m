#import "NRMEngine.h"
#import "NRMCore.h"
#import "NRMPaths.h"
#import "NRMTelephony.h"

#import <errno.h>
#import <fcntl.h>
#import <pwd.h>
#import <string.h>
#import <sys/file.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <unistd.h>

NSString *const NRMResultSuccessKey = @"success";
NSString *const NRMResultErrorKey = @"error";
NSString *const NRMResultMessageKey = @"message";
NSString *const NRMResultProbationKey = @"probation";
NSString *const NRMResultRolledBackKey = @"rolledBack";
NSString *const NRMResultNoWriteKey = @"noWrite";

NSString *const NRMErrorBusy = @"busy";
NSString *const NRMErrorSIMUnavailable = @"simUnavailable";
NSString *const NRMErrorBandRead = @"bandRead";
NSString *const NRMErrorLTEEmpty = @"lteEmpty";
NSString *const NRMErrorOutsideDomain = @"outsideDomain";
NSString *const NRMErrorNoLTE = @"noLTE";
NSString *const NRMErrorBaselineIncompatible = @"baselineIncompatible";
NSString *const NRMErrorNeedsRecovery = @"needsRecovery";
NSString *const NRMErrorPersistence = @"persistence";
NSString *const NRMErrorSetterFailed = @"setterFailed";
NSString *const NRMErrorSetterUncertain = @"setterUncertain";
NSString *const NRMErrorReadBackMismatch = @"readBackMismatch";
NSString *const NRMErrorNoService = @"noService";
NSString *const NRMErrorInternal = @"internal";

static NSString *const NRMOwner = @"com.doimty.nrmanager";
static const NSTimeInterval NRMSetterDeadlineSeconds = 20.0;
static const NSTimeInterval NRMReadBackDeadlineSeconds = 30.0;
static const useconds_t NRMProbationIntervalMicroseconds = 2000000;

@protocol NRMCTWriter <NSObject>
- (void)setActiveBandInfo:(id)context bands:(id)bands error:(NSError **)error;
@end

@protocol NRMCTBandInfoInit <NSObject>
- (instancetype)initWithActiveBands:(NSDictionary *)bands;
- (NSDictionary *)activeBands;
@end

@implementation NRMSIM
@end

#pragma mark - Results

static NSDictionary *NRMOK(NSDictionary *extra) {
    NSMutableDictionary *result = [@{ NRMResultSuccessKey: @YES } mutableCopy];
    if (extra) [result addEntriesFromDictionary:extra];
    return result;
}

static NSDictionary *NRMFail(NSString *code, NSString *message) {
    return @{
        NRMResultSuccessKey: @NO,
        NRMResultErrorKey: code ?: NRMErrorInternal,
        NRMResultMessageKey: message ?: @""
    };
}

#pragma mark - Small helpers

static NSString *NRMSysctl(const char *name) {
    char buffer[256] = {0};
    size_t size = sizeof(buffer) - 1;
    if (sysctlbyname(name, buffer, &size, NULL, 0) != 0) return @"";
    return [NSString stringWithUTF8String:buffer] ?: @"";
}

static size_t NRMCopyBands(NSArray *bands, int *out) {
    size_t count = 0;
    for (NSNumber *band in NRMBandArray(bands) ?: @[]) {
        if (count >= NRM_MAX_BANDS) break;
        out[count++] = band.intValue;
    }
    return count;
}

static NSArray<NSNumber *> *NRMArrayFromBands(const int *bands, size_t count) {
    NSMutableArray *array = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) [array addObject:@(bands[i])];
    return array;
}

static NSArray<NSNumber *> *NRMDomain(NSArray *base, NSArray *supported) {
    int b[NRM_MAX_BANDS], s[NRM_MAX_BANDS], out[NRM_MAX_BANDS];
    size_t bc = NRMCopyBands(base, b), sc = NRMCopyBands(supported, s);
    return NRMArrayFromBands(out, NRMSelectableDomain(b, bc, s, sc, out));
}

static id NRMMutableDeepCopy(id plist) {
    if (!plist) return nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    return data ? [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListMutableContainersAndLeaves format:NULL error:NULL] : nil;
}

#pragma mark - Durable state

static void NRMChownMobile(int fd) {
    if (geteuid() != 0) return;
    struct passwd *mobile = getpwnam("mobile");
    (void)fchown(fd, mobile ? mobile->pw_uid : 501, mobile ? mobile->pw_gid : 501);
}

static void NRMSyncDirectory(NSString *path) {
    int fd = open([path stringByDeletingLastPathComponent].fileSystemRepresentation, O_RDONLY);
    if (fd >= 0) {
        fsync(fd);
        close(fd);
    }
}

static NSMutableDictionary *NRMLoadState(void) {
    NSMutableDictionary *state = NRMMutableDeepCopy(NRMReadStateFile());
    if (![state isKindOfClass:NSMutableDictionary.class] || ![state[@"schemaVersion"] isEqual:@2]) {
        state = [NSMutableDictionary dictionary];
    }
    if (![state[@"sims"] isKindOfClass:NSMutableDictionary.class]) {
        state[@"sims"] = [NSMutableDictionary dictionary];
    }
    state[@"schemaVersion"] = @2;
    state[@"owner"] = NRMOwner;
    return state;
}

// Atomic replace: temp file in the same directory, full sync, rename, sync the
// directory, read back. A state without any SIM record is not written at all:
// the file is removed, so a device with nothing restricted carries no file.
static BOOL NRMSaveState(NSMutableDictionary *state, NSString **failure) {
    NSString *path = NRMStatePath();
    NSMutableDictionary *sims = state[@"sims"];
    if (sims.count == 0) {
        if (unlink(path.fileSystemRepresentation) != 0 && errno != ENOENT) {
            if (failure) *failure = [NSString stringWithFormat:@"Could not remove the state file: %s", strerror(errno)];
            return NO;
        }
        NRMSyncDirectory(path);
        return YES;
    }
    state[@"updatedAt"] = @(NRMNowMilliseconds());
    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:state
        format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!data) {
        if (failure) *failure = error.localizedDescription ?: @"State is not a property list.";
        return NO;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
        withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *temporary = [NSString stringWithFormat:@"%@.%d.tmp", path, getpid()];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        if (failure) *failure = [NSString stringWithFormat:@"Could not create the state file: %s", strerror(errno)];
        return NO;
    }
    NRMChownMobile(fd);
    fchmod(fd, 0644);
    const uint8_t *bytes = data.bytes;
    size_t remaining = data.length;
    BOOL ok = YES;
    while (remaining > 0) {
        ssize_t written = write(fd, bytes, remaining);
        if (written < 0 && errno == EINTR) continue;
        if (written <= 0) { ok = NO; break; }
        bytes += written;
        remaining -= (size_t)written;
    }
#ifdef F_FULLFSYNC
    if (ok && fcntl(fd, F_FULLFSYNC, 0) != 0 && fsync(fd) != 0) ok = NO;
#else
    if (ok && fsync(fd) != 0) ok = NO;
#endif
    if (close(fd) != 0) ok = NO;
    if (!ok || rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
        unlink(temporary.fileSystemRepresentation);
        if (failure) *failure = [NSString stringWithFormat:@"Could not write the state file: %s", strerror(errno ?: EIO)];
        return NO;
    }
    NRMSyncDirectory(path);
    NSDictionary *readBack = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![readBack isEqualToDictionary:state]) {
        if (failure) *failure = @"The state file failed read-back verification.";
        return NO;
    }
    return YES;
}

#pragma mark - Lock

static int NRMLeakedLock = -1; // held for good after a setter timed out

static int NRMAcquireLock(NSTimeInterval timeout) {
    [[NSFileManager defaultManager] createDirectoryAtPath:NRMPreferencesDirectory()
        withIntermediateDirectories:YES attributes:nil error:NULL];
    int fd = open(NRMLockPath().fileSystemRepresentation, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return -1;
    NRMChownMobile(fd);
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        if (errno != EWOULDBLOCK && errno != EAGAIN && errno != EINTR) {
            close(fd);
            return -1;
        }
        if ([deadline timeIntervalSinceNow] <= 0) {
            close(fd);
            return -1;
        }
        usleep(100000);
    }
    return fd;
}

static void NRMReleaseLock(int fd) {
    if (fd < 0 || fd == NRMLeakedLock) return;
    flock(fd, LOCK_UN);
    close(fd);
}

#pragma mark - Modem write

typedef NS_ENUM(NSInteger, NRMSetterOutcome) {
    NRMSetterReturned = 0,
    NRMSetterFailed,
    NRMSetterUncertain,
};

static BOOL NRMSetterLatched = NO;

static BOOL NRMSetterABIValid(id client) {
    SEL selector = @selector(setActiveBandInfo:bands:error:);
    if (![client respondsToSelector:selector]) return NO;
    NSMethodSignature *signature = [client methodSignatureForSelector:selector];
    if (!signature || signature.numberOfArguments != 5) return NO;
    const char *ret = signature.methodReturnType;
    const char *errorType = [signature getArgumentTypeAtIndex:4];
    while (errorType && *errorType && strchr("rnNoORV", *errorType)) errorType++;
    return ret && ret[0] == 'v' &&
        [signature getArgumentTypeAtIndex:2][0] == '@' &&
        [signature getArgumentTypeAtIndex:3][0] == '@' &&
        errorType && errorType[0] == '^' && errorType[1] == '@';
}

static id NRMCreateBandInfoObject(NSDictionary *payload, NSString **failure) {
    Class bandInfoClass = NSClassFromString(@"CTBandInfo");
    if (!bandInfoClass || ![bandInfoClass instancesRespondToSelector:@selector(initWithActiveBands:)]) {
        if (failure) *failure = @"CTBandInfo is unavailable.";
        return nil;
    }
    id info = nil;
    @try {
        info = [(id<NRMCTBandInfoInit>)[bandInfoClass alloc] initWithActiveBands:[payload mutableCopy]];
    } @catch (NSException *exception) {
        if (failure) *failure = [NSString stringWithFormat:@"CTBandInfo raised %@.", exception.name];
        return nil;
    }
    NSDictionary *echo = [info respondsToSelector:@selector(activeBands)] ? [info activeBands] : nil;
    if (![echo isKindOfClass:NSDictionary.class] || ![echo isEqualToDictionary:payload]) {
        if (failure) *failure = @"CTBandInfo altered the payload.";
        return nil;
    }
    return info;
}

// The one place a band table reaches the modem. The call runs on its own queue
// with a deadline; an exception or a missed deadline latches this process so it
// never issues a second write while the first one's fate is unknown, and the
// cross-process lock is deliberately kept so no other process can either.
static NRMSetterOutcome NRMCallSetter(id context, NSDictionary *payload, int *lockFD, NSString **failure) {
    @synchronized([NRMEngine class]) {
        if (NRMSetterLatched) {
            if (failure) *failure = @"An earlier write in this process never finished.";
            return NRMSetterUncertain;
        }
    }
    id client = NRMTelephonyClient(failure);
    if (!client || !NRMSetterABIValid(client)) {
        if (failure && !*failure) *failure = @"setActiveBandInfo:bands:error: is unavailable.";
        return NRMSetterFailed;
    }
    id bandInfo = NRMCreateBandInfoObject(payload, failure);
    if (!bandInfo) return NRMSetterFailed;

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *setterError = nil;
    __block BOOL raised = NO;
    dispatch_async(dispatch_queue_create("com.doimty.nrmanager.setter", DISPATCH_QUEUE_SERIAL), ^{
        @try {
            NSError *error = nil;
            [(id<NRMCTWriter>)client setActiveBandInfo:context bands:bandInfo error:&error];
            setterError = error;
        } @catch (__unused NSException *exception) {
            raised = YES;
        }
        dispatch_semaphore_signal(done);
    });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(NRMSetterDeadlineSeconds * NSEC_PER_SEC))) != 0 || raised) {
        @synchronized([NRMEngine class]) {
            NRMSetterLatched = YES;
            if (lockFD && *lockFD >= 0) {
                NRMLeakedLock = *lockFD;
            }
        }
        if (failure) *failure = raised ? @"The band write raised an exception."
                                       : @"The band write did not return within 20 s.";
        NRMLog(@"setter uncertain: %@", failure ? *failure : @"");
        return NRMSetterUncertain;
    }
    if (setterError) {
        if (failure) *failure = setterError.localizedDescription ?: @"The band write failed.";
        return NRMSetterFailed;
    }
    return NRMSetterReturned;
}

// Polls the modem until it reports `expected` (per-RAT set equality), or 30 s.
static NSDictionary *NRMWaitForBands(NRMSubscription *subscription, NSDictionary *expected, BOOL *matched) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:NRMReadBackDeadlineSeconds];
    NSDictionary *last = nil;
    *matched = NO;
    do {
        NSDictionary *info = NRMReadBandInfo(subscription.context, NULL);
        if (info) {
            last = info[@"activeBands"];
            if (NRMBandDictionariesEquivalent(last, expected)) {
                *matched = YES;
                return last;
            }
        }
        usleep(1000000);
    } while ([deadline timeIntervalSinceNow] > 0);
    return last;
}

#pragma mark - Engine

@interface NRMEngine ()
@property (nonatomic, strong) dispatch_queue_t operationQueue;
@property (nonatomic, strong) dispatch_queue_t watchQueue;
@property (nonatomic, assign) BOOL migrated;
@end

@implementation NRMEngine

+ (instancetype)shared {
    static NRMEngine *engine;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        engine = [[self alloc] init];
    });
    return engine;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _operationQueue = dispatch_queue_create("com.doimty.nrmanager.engine", DISPATCH_QUEUE_SERIAL);
        _watchQueue = dispatch_queue_create("com.doimty.nrmanager.watch", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)deliver:(NRMResultBlock)completion result:(NSDictionary *)result {
    NRMPostStateDidChange();
    if (completion) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result); });
    }
}

#pragma mark Legacy migration

// Imports what earlier releases left in Preferences, restore-critical evidence
// first, and only deletes legacy files once the new state file holding that
// evidence is durably written and verified.
- (BOOL)migrateLegacyLocked {
    NSString *directory = NRMPreferencesDirectory();
    NSArray *names = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL] ?: @[];
    NSMutableArray *legacy = [NSMutableArray array];
    NSMutableArray *baselines = [NSMutableArray array];
    for (NSString *name in names) {
        if (!NRMIsLegacyFileName(name)) continue;
        [legacy addObject:name];
        if (NRMIsLegacyCriticalFileName(name) && [name hasSuffix:@".baseline.plist"]) {
            [baselines addObject:name];
        }
    }
    // Leftovers of an interrupted 2.0 write.
    for (NSString *name in names) {
        if ([name hasPrefix:@"com.doimty.nrmanager.plist."] && [name hasSuffix:@".tmp"]) {
            unlink([directory stringByAppendingPathComponent:name].fileSystemRepresentation);
        }
    }
    if (legacy.count == 0) {
        return YES;
    }
    NSMutableDictionary *state = NRMLoadState();
    NSMutableDictionary *sims = state[@"sims"];
    NSArray<NRMSubscription *> *subscriptions = NRMListSubscriptions(NULL) ?: @[];
    NSUInteger presentCount = 0;
    for (NRMSubscription *subscription in subscriptions) presentCount += subscription.present ? 1 : 0;

    BOOL importFailed = NO;
    for (NSString *name in baselines) {
        NSString *stem = [name substringToIndex:name.length - @".baseline.plist".length];
        NSDictionary *baseline = [NSDictionary dictionaryWithContentsOfFile:
            [directory stringByAppendingPathComponent:name]];
        NSDictionary *legacyState = [NSDictionary dictionaryWithContentsOfFile:
            [directory stringByAppendingPathComponent:[stem stringByAppendingString:@".state.plist"]]];
        BOOL transition = [names containsObject:[stem stringByAppendingString:@".intent.plist"]] ||
            [names containsObject:[stem stringByAppendingString:@".inflight.plist"]];
        NSDictionary *active = baseline[@"activeBands"];
        if (!NRMValidBandDictionary(active)) {
            NRMLog(@"legacy baseline %@ is unreadable; kept on disk", name);
            importFailed = YES;
            continue;
        }
        NSString *uuid = NRMCanonicalUUID(baseline[@"subscriptionUUID"]);
        NSInteger slot = [baseline[@"slotID"] integerValue];
        if (!uuid) {
            for (NRMSubscription *subscription in subscriptions) {
                if ((slot > 0 && subscription.slot == slot) || (slot <= 0 && presentCount == 1 && subscription.present)) {
                    uuid = subscription.uuid;
                }
            }
        }
        if (!uuid) {
            NRMLog(@"legacy baseline %@ names no SIM that can be identified; kept on disk", name);
            importFailed = YES;
            continue;
        }
        if ([sims[uuid][@"baseline"] isKindOfClass:NSDictionary.class]) {
            continue; // a 2.0 baseline already exists and is the true original
        }
        NSMutableDictionary *record = [sims[uuid] isKindOfClass:NSMutableDictionary.class]
            ? sims[uuid] : [NSMutableDictionary dictionary];
        record[@"slotID"] = @(slot);
        record[@"baseline"] = @{
            @"activeBands": active,
            @"supportedBands": [baseline[@"supportedBands"] isKindOfClass:NSDictionary.class]
                ? baseline[@"supportedBands"] : @{},
            @"createdAt": baseline[@"createdAt"] ?: @(NRMNowMilliseconds()),
            @"migratedFrom": name
        };
        BOOL stableEnabled = !transition &&
            [legacyState[@"requestedMode"] isEqual:@"n78Preferred"] &&
            [legacyState[@"appliedPolicy"] isEqual:@"verifiedN78Only"] &&
            [legacyState[@"verifiedActiveBands"] isKindOfClass:NSDictionary.class];
        if (stableEnabled) {
            record[@"enabled"] = @YES;
            record[@"applied"] = legacyState[@"verifiedActiveBands"];
            record[@"appliedAt"] = legacyState[@"verifiedAt"] ?: @(NRMNowMilliseconds());
            NSArray *nr = NRMBandArray(legacyState[@"targetNRBands"]);
            record[@"selection"] = nr ? @{ @"nr": nr } : @{};
        } else {
            // Anything but a settled enable is undone: the next maintenance pass
            // or a tap on Restore puts the saved table back.
            record[@"pendingOp"] = @{ @"op": @"legacy", @"startedAt": @(NRMNowMilliseconds()), @"pid": @0 };
        }
        sims[uuid] = record;
        NRMLog(@"migrated legacy baseline %@ for slot %ld", name, (long)slot);
    }
    NSString *failure = nil;
    if (sims.count > 0 && !NRMSaveState(state, &failure)) {
        NRMLog(@"legacy migration could not save: %@", failure);
        return NO;
    }
    for (NSString *name in legacy) {
        if (importFailed && NRMIsLegacyCriticalFileName(name)) continue;
        unlink([directory stringByAppendingPathComponent:name].fileSystemRepresentation);
    }
    NRMSyncDirectory(NRMStatePath());
    return !importFailed;
}

- (BOOL)migrateLegacyIfNeeded {
    int lock = NRMAcquireLock(10.0);
    if (lock < 0) return NO;
    BOOL ok = NO;
    @try {
        ok = [self migrateLegacyLocked];
    } @finally {
        NRMReleaseLock(lock);
    }
    if (ok) self.migrated = YES;
    return ok;
}

#pragma mark Snapshot

- (NSArray<NRMSIM *> *)snapshotSIMs {
    if (!self.migrated) {
        [self migrateLegacyIfNeeded];
    }
    NSDictionary *sims = NRMReadStateFile()[@"sims"];
    if (![sims isKindOfClass:NSDictionary.class]) sims = @{};
    NSMutableArray<NRMSIM *> *result = [NSMutableArray array];
    NSMutableSet *listed = [NSMutableSet set];
    for (NRMSubscription *subscription in NRMListSubscriptions(NULL) ?: @[]) {
        if (!subscription.present) continue;
        NRMSIM *sim = [NRMSIM new];
        sim.uuid = subscription.uuid;
        sim.slot = subscription.slot;
        sim.present = YES;
        sim.writable = subscription.writable;
        sim.isDataSIM = subscription.isDataSIM;
        sim.carrierName = subscription.carrierName;
        NSDictionary *record = [sims[subscription.uuid] isKindOfClass:NSDictionary.class] ? sims[subscription.uuid] : nil;
        [self fillSIM:sim record:record subscription:subscription];
        [result addObject:sim];
        [listed addObject:subscription.uuid];
    }
    // A SIM that carries a restriction but is not in the phone right now.
    for (NSString *uuid in sims) {
        NSDictionary *record = sims[uuid];
        if ([listed containsObject:uuid] || ![record isKindOfClass:NSDictionary.class] ||
            !record[@"baseline"]) {
            continue;
        }
        NRMSIM *sim = [NRMSIM new];
        sim.uuid = uuid;
        sim.slot = [record[@"slotID"] integerValue];
        sim.hasBaseline = YES;
        sim.domainNR = @[];
        sim.domainLTE = @[];
        sim.policy = record[@"pendingOp"] ? NRMPolicyStateNeedsRecovery : NRMPolicyStateRestricted;
        sim.readError = @"absent";
        [result addObject:sim];
    }
    return result;
}

- (void)fillSIM:(NRMSIM *)sim record:(NSDictionary *)record subscription:(NRMSubscription *)subscription {
    NSString *failure = nil;
    NSDictionary *info = NRMReadBandInfo(subscription.context, &failure);
    NSDictionary *baseline = [record[@"baseline"] isKindOfClass:NSDictionary.class] ? record[@"baseline"][@"activeBands"] : nil;
    sim.hasBaseline = baseline != nil;
    sim.lastEvent = [record[@"lastEvent"] isKindOfClass:NSDictionary.class] ? record[@"lastEvent"] : nil;
    sim.appliedAt = [record[@"appliedAt"] longLongValue];
    NSDictionary *selection = [record[@"selection"] isKindOfClass:NSDictionary.class] ? record[@"selection"] : nil;
    sim.selectedNR = NRMBandArray(selection[@"nr"]);
    sim.selectedLTE = NRMBandArray(selection[@"lte"]);
    if (!info) {
        sim.readError = failure ?: @"bandRead";
        sim.domainNR = @[];
        sim.domainLTE = @[];
    } else {
        NSDictionary *base = baseline ?: info[@"activeBands"];
        sim.domainNR = NRMDomain(base[NRMRATKeyNR], info[@"supportedBands"][NRMRATKeyNR]);
        sim.domainLTE = NRMDomain(base[NRMRATKeyLTE], info[@"supportedBands"][NRMRATKeyLTE]);
    }
    if (record[@"pendingOp"]) {
        sim.policy = NRMPolicyStateNeedsRecovery;
    } else if ([record[@"enabled"] boolValue]) {
        BOOL inForce = !info || NRMBandDictionariesEquivalent(info[@"activeBands"], record[@"applied"]);
        if (!inForce) {
            sim.policy = NRMPolicyStateReverted;
        } else {
            sim.policy = record[@"probation"] ? NRMPolicyStateProbation : NRMPolicyStateRestricted;
        }
    } else {
        sim.policy = NRMPolicyStateDefault;
    }
}

- (void)loadSIMsWithCompletion:(void (^)(NSArray<NRMSIM *> *, NSString *))completion {
    dispatch_async(self.operationQueue, ^{
        NSArray *sims = nil;
        NSString *error = nil;
        @autoreleasepool {
            @try {
                NSString *listFailure = nil;
                if (!NRMListSubscriptions(&listFailure)) {
                    error = listFailure ?: @"CoreTelephony unavailable";
                }
                sims = [self snapshotSIMs];
            } @catch (NSException *exception) {
                error = [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(sims ?: @[], error);
        });
    });
}

#pragma mark Restore (lock held)

// Puts the SIM's original NR and LTE arrays back, verified by read-back.
// `keepSelection` keeps the user's choice (automatic rollback, crash recovery)
// so it can be re-applied after editing; a manual restore forgets it.
- (NSDictionary *)restoreLocked:(NSMutableDictionary *)state
                           uuid:(NSString *)uuid
                  keepSelection:(BOOL)keepSelection
                          event:(NSDictionary *)event
                         lockFD:(int *)lockFD {
    NSMutableDictionary *sims = state[@"sims"];
    NSMutableDictionary *record = [sims[uuid] isKindOfClass:NSMutableDictionary.class] ? sims[uuid] : nil;
    NSDictionary *baseline = [record[@"baseline"] isKindOfClass:NSDictionary.class] ? record[@"baseline"][@"activeBands"] : nil;
    NSString *failure = nil;
    if (!record || !baseline) {
        if (record && !keepSelection) [sims removeObjectForKey:uuid];
        else if (record) [record removeObjectsForKeys:@[ @"enabled", @"applied", @"pendingOp", @"probation" ]];
        return NRMSaveState(state, &failure) ? NRMOK(@{ NRMResultNoWriteKey: @YES })
                                             : NRMFail(NRMErrorPersistence, failure);
    }
    NRMSubscription *subscription = NRMFindSubscription(NRMListSubscriptions(NULL) ?: @[], uuid,
        [record[@"slotID"] integerValue]);
    if (!subscription.writable) {
        return NRMFail(NRMErrorSIMUnavailable, @"The SIM this restriction belongs to is not available.");
    }
    NSDictionary *info = NRMReadBandInfo(subscription.context, &failure);
    if (!info) return NRMFail(NRMErrorBandRead, failure);
    NSMutableDictionary *payload = [info[@"activeBands"] mutableCopy];
    for (NSString *key in @[ NRMRATKeyNR, NRMRATKeyLTE ]) {
        if (baseline[key] && payload[key]) payload[key] = baseline[key];
    }
    BOOL noWrite = NRMBandDictionariesEquivalent(payload, info[@"activeBands"]);
    if (!noWrite) {
        record[@"pendingOp"] = @{
            @"op": @"restore", @"startedAt": @(NRMNowMilliseconds()),
            @"boot": NRMBootSessionUUID() ?: @"", @"pid": @(getpid())
        };
        if (!NRMSaveState(state, &failure)) return NRMFail(NRMErrorPersistence, failure);
        NRMSetterOutcome outcome = NRMCallSetter(subscription.context, payload, lockFD, &failure);
        if (outcome == NRMSetterUncertain) {
            return NRMFail(NRMErrorSetterUncertain, failure);
        }
        if (outcome == NRMSetterFailed) {
            return NRMFail(NRMErrorSetterFailed, failure);
        }
        BOOL matched = NO;
        NRMWaitForBands(subscription, payload, &matched);
        if (!matched) {
            NRMSaveState(state, NULL);
            return NRMFail(NRMErrorReadBackMismatch, @"The modem did not confirm the original band table.");
        }
    }
    // Verified: the original table is in force, so the baseline has done its job.
    if (keepSelection) {
        [record removeObjectsForKeys:@[ @"enabled", @"applied", @"appliedAt", @"pendingOp", @"probation", @"baseline", @"daemon" ]];
        if (event) record[@"lastEvent"] = event;
    } else {
        [sims removeObjectForKey:uuid];
    }
    if (!NRMSaveState(state, &failure)) return NRMFail(NRMErrorPersistence, failure);
    NRMLog(@"restored slot %@ (%@)", record[@"slotID"], noWrite ? @"no write needed" : @"verified");
    return NRMOK(@{ NRMResultNoWriteKey: @(noWrite), NRMResultRolledBackKey: @YES });
}

#pragma mark Apply (lock held)

- (NSDictionary *)applyLocked:(NSMutableDictionary *)state
                         uuid:(NSString *)uuid
                           nr:(NSArray *)nrSelection
                          lte:(NSArray *)lteSelection
                       lockFD:(int *)lockFD {
    NSMutableDictionary *sims = state[@"sims"];
    NSMutableDictionary *record = [sims[uuid] isKindOfClass:NSMutableDictionary.class]
        ? sims[uuid] : [NSMutableDictionary dictionary];
    if (record[@"pendingOp"]) {
        return NRMFail(NRMErrorNeedsRecovery, @"An earlier change was interrupted; restore defaults first.");
    }
    NRMSubscription *subscription = NRMFindSubscription(NRMListSubscriptions(NULL) ?: @[], uuid,
        [record[@"slotID"] integerValue]);
    if (!subscription.writable) {
        return NRMFail(NRMErrorSIMUnavailable, @"This SIM is not available for changes.");
    }
    NSString *failure = nil;
    NSDictionary *info = NRMReadBandInfo(subscription.context, &failure);
    if (!info) return NRMFail(NRMErrorBandRead, failure);
    NSDictionary *live = info[@"activeBands"];
    NSDictionary *supported = info[@"supportedBands"];
    NSDictionary *storedBaseline = [record[@"baseline"] isKindOfClass:NSDictionary.class]
        ? record[@"baseline"][@"activeBands"] : nil;
    if (storedBaseline && ![[NSSet setWithArray:storedBaseline.allKeys] isEqualToSet:[NSSet setWithArray:live.allKeys]]) {
        return NRMFail(NRMErrorBaselineIncompatible, @"The saved original table no longer matches this modem.");
    }
    if (!storedBaseline && [record[@"enabled"] boolValue]) {
        return NRMFail(NRMErrorNeedsRecovery, @"A restriction is recorded without its original table.");
    }
    NSDictionary *base = storedBaseline ?: live;

    int baseNR[NRM_MAX_BANDS], supNR[NRM_MAX_BANDS], selNR[NRM_MAX_BANDS], outNR[NRM_MAX_BANDS];
    int baseLTE[NRM_MAX_BANDS], supLTE[NRM_MAX_BANDS], selLTE[NRM_MAX_BANDS], outLTE[NRM_MAX_BANDS];
    size_t baseNRCount = NRMCopyBands(base[NRMRATKeyNR], baseNR);
    size_t supNRCount = NRMCopyBands(supported[NRMRATKeyNR], supNR);
    size_t selNRCount = NRMCopyBands(nrSelection, selNR);
    size_t baseLTECount = NRMCopyBands(base[NRMRATKeyLTE], baseLTE);
    size_t supLTECount = NRMCopyBands(supported[NRMRATKeyLTE], supLTE);
    size_t selLTECount = NRMCopyBands(lteSelection, selLTE);
    NRMPlanInfo plan;
    NRMPlanResult planResult = NRMBuildPlan(baseNR, baseNRCount, supNR, supNRCount,
        selNR, selNRCount, nrSelection == nil,
        baseLTE, baseLTECount, supLTE, supLTECount, selLTE, selLTECount, lteSelection == nil,
        outNR, outLTE, &plan);
    switch (planResult) {
        case NRMPlanOK:
            break;
        case NRMPlanNothingToRestrict:
            // Everything selected is the original table: that is a restore.
            return [self restoreLocked:state uuid:uuid keepSelection:NO event:nil lockFD:lockFD];
        case NRMPlanLTEEmpty:
            return NRMFail(NRMErrorLTEEmpty, @"At least one LTE band must stay enabled.");
        case NRMPlanNROutsideDomain:
        case NRMPlanLTEOutsideDomain:
            return NRMFail(NRMErrorOutsideDomain, @"The selection contains a band this SIM does not allow.");
        case NRMPlanNoLTEDomain:
            return NRMFail(NRMErrorNoLTE, @"This SIM reports no selectable LTE band.");
        default:
            return NRMFail(NRMErrorInternal, @"The selection could not be validated.");
    }

    NSMutableDictionary *payload = [live mutableCopy];
    if (payload[NRMRATKeyNR]) {
        payload[NRMRATKeyNR] = plan.nrUntouched ? (base[NRMRATKeyNR] ?: @[]) : NRMArrayFromBands(outNR, plan.nrCount);
    }
    payload[NRMRATKeyLTE] = plan.lteUntouched ? base[NRMRATKeyLTE] : NRMArrayFromBands(outLTE, plan.lteCount);

    NSMutableDictionary *selection = [NSMutableDictionary dictionary];
    if (!plan.nrUntouched) selection[@"nr"] = NRMArrayFromBands(outNR, plan.nrCount);
    if (!plan.lteUntouched) selection[@"lte"] = NRMArrayFromBands(outLTE, plan.lteCount);

    if (!storedBaseline) {
        record[@"baseline"] = @{
            @"activeBands": live,
            @"supportedBands": supported,
            @"createdAt": @(NRMNowMilliseconds()),
            @"deviceModel": NRMSysctl("hw.machine"),
            @"systemBuild": NRMSysctl("kern.osversion")
        };
    }
    record[@"slotID"] = @(subscription.slot);
    record[@"selection"] = selection;
    [record removeObjectForKey:@"lastEvent"];
    sims[uuid] = record;

    BOOL noWrite = NRMBandDictionariesEquivalent(payload, live);
    if (!noWrite) {
        record[@"generation"] = @([record[@"generation"] longLongValue] + 1);
        record[@"pendingOp"] = @{
            @"op": @"apply", @"startedAt": @(NRMNowMilliseconds()),
            @"boot": NRMBootSessionUUID() ?: @"", @"pid": @(getpid())
        };
        // The baseline and the "write in progress" marker are on disk before the
        // modem is touched, so a crash anywhere after this line is recoverable.
        if (!NRMSaveState(state, &failure)) {
            return NRMFail(NRMErrorPersistence, failure);
        }
        NRMSetterOutcome outcome = NRMCallSetter(subscription.context, payload, lockFD, &failure);
        if (outcome == NRMSetterUncertain) {
            record[@"lastEvent"] = @{ @"kind": @"uncertain", @"message": failure ?: @"", @"at": @(NRMNowMilliseconds()) };
            NRMSaveState(state, NULL);
            return NRMFail(NRMErrorSetterUncertain, failure);
        }
        if (outcome == NRMSetterFailed) {
            NSDictionary *after = NRMReadBandInfo(subscription.context, NULL)[@"activeBands"];
            if (NRMBandDictionariesEquivalent(after, live)) {
                [record removeObjectForKey:@"pendingOp"];
                if (!storedBaseline) {
                    [sims removeObjectForKey:uuid];
                }
                NRMSaveState(state, NULL);
            }
            return NRMFail(NRMErrorSetterFailed, failure);
        }
        BOOL matched = NO;
        NSDictionary *seen = NRMWaitForBands(subscription, payload, &matched);
        if (!matched) {
            NRMLog(@"read-back mismatch on slot %ld: %@", (long)subscription.slot, seen);
            NSDictionary *rollback = [self restoreLocked:state uuid:uuid keepSelection:YES
                event:@{ @"kind": @"mismatch", @"at": @(NRMNowMilliseconds()) } lockFD:lockFD];
            return @{
                NRMResultSuccessKey: @NO,
                NRMResultErrorKey: NRMErrorReadBackMismatch,
                NRMResultMessageKey: @"The modem did not confirm the new band table.",
                NRMResultRolledBackKey: rollback[NRMResultSuccessKey] ?: @NO
            };
        }
        live = seen;
    }
    record[@"enabled"] = @YES;
    record[@"applied"] = live;
    record[@"appliedAt"] = @(NRMNowMilliseconds());
    [record removeObjectForKey:@"pendingOp"];
    BOOL probation = NRMPlanNeedsProbation(&plan) && !noWrite;
    if (probation) {
        record[@"probation"] = @{
            @"startedAt": @(NRMNowMilliseconds()),
            @"generation": record[@"generation"] ?: @0,
            @"boot": NRMBootSessionUUID() ?: @""
        };
    } else if (!NRMPlanNeedsProbation(&plan)) {
        [record removeObjectForKey:@"probation"];
    }
    if (!NRMSaveState(state, &failure)) {
        return NRMFail(NRMErrorPersistence, failure);
    }
    NRMLog(@"applied slot %ld nr=%@ lte=%@", (long)subscription.slot, selection[@"nr"] ?: @"all", selection[@"lte"] ?: @"all");
    return NRMOK(@{ NRMResultProbationKey: @(probation), NRMResultNoWriteKey: @(noWrite) });
}

#pragma mark Public asynchronous API

- (void)runLocked:(NSTimeInterval)wait
            block:(NSDictionary *(^)(NSMutableDictionary *state, int *lockFD))block
       completion:(NRMResultBlock)completion {
    dispatch_async(self.operationQueue, ^{
        NSDictionary *result = nil;
        @autoreleasepool {
            int lock = NRMAcquireLock(wait);
            if (lock < 0) {
                result = NRMFail(NRMErrorBusy, @"Another NR Manager operation is running.");
            } else {
                @try {
                    result = block(NRMLoadState(), &lock);
                } @catch (NSException *exception) {
                    result = NRMFail(NRMErrorInternal, [NSString stringWithFormat:@"%@: %@", exception.name, exception.reason]);
                } @finally {
                    NRMReleaseLock(lock);
                }
            }
        }
        [self deliver:completion result:result];
    });
}

- (void)applyToSIM:(NSString *)uuid nr:(NSArray *)nr lte:(NSArray *)lte completion:(NRMResultBlock)completion {
    [self runLocked:5.0 block:^NSDictionary *(NSMutableDictionary *state, int *lockFD) {
        return [self applyLocked:state uuid:uuid nr:nr lte:lte lockFD:lockFD];
    } completion:completion];
}

- (void)restoreSIM:(NSString *)uuid completion:(NRMResultBlock)completion {
    [self runLocked:5.0 block:^NSDictionary *(NSMutableDictionary *state, int *lockFD) {
        return [self restoreLocked:state uuid:uuid keepSelection:NO event:nil lockFD:lockFD];
    } completion:completion];
}

- (void)watchProbationForSIM:(NSString *)uuid progress:(NRMProbationProgress)progress completion:(NRMResultBlock)completion {
    dispatch_async(self.watchQueue, ^{
        NSDictionary *result = [self runProbationSyncForSIM:uuid progress:^(NSTimeInterval elapsed, NSNumber *registered) {
            if (progress) {
                dispatch_async(dispatch_get_main_queue(), ^{ progress(elapsed, registered); });
            }
        }];
        [self deliver:completion result:result];
    });
}

#pragma mark Probation

// Watches registration after a risky change. Holds no lock while watching;
// the verdict is committed under the lock only if the same probation is still
// open, so Settings and the daemon can both watch without acting twice.
- (NSDictionary *)runProbationSyncForSIM:(NSString *)uuid progress:(NRMProbationProgress)progress {
    NSDictionary *record = NRMReadStateFile()[@"sims"][uuid];
    NSDictionary *probation = [record isKindOfClass:NSDictionary.class] ? record[@"probation"] : nil;
    if (![probation isKindOfClass:NSDictionary.class]) {
        return NRMOK(@{ NRMResultNoWriteKey: @YES });
    }
    NSNumber *generation = probation[@"generation"];
    NRMSubscription *subscription = NRMFindSubscription(NRMListSubscriptions(NULL) ?: @[], uuid,
        [record[@"slotID"] integerValue]);
    NRMProbationState machine;
    long long started = [probation[@"startedAt"] longLongValue];
    long long now = NRMNowMilliseconds();
    BOOL sameBoot = [probation[@"boot"] isEqual:NRMBootSessionUUID() ?: @"-"];
    NRMProbationBegin(&machine, (sameBoot && started > 0 && now - started < NRM_PROBATION_MAX_MS) ? started : now);
    NRMProbationVerdict verdict = NRMProbationContinue;
    while (verdict == NRMProbationContinue) {
        NSNumber *registered = subscription ? NRMRegistrationState(subscription) : nil;
        now = NRMNowMilliseconds();
        // Unknown registration cannot justify a rollback.
        verdict = NRMProbationStep(&machine, now, registered ? registered.boolValue : 1);
        if (progress) progress((now - machine.startMs) / 1000.0, registered);
        if (verdict == NRMProbationContinue) {
            usleep(NRMProbationIntervalMicroseconds);
            NSDictionary *current = NRMReadStateFile()[@"sims"][uuid];
            if (![current[@"probation"][@"generation"] isEqual:generation]) {
                return NRMOK(@{ NRMResultNoWriteKey: @YES }); // handled elsewhere
            }
        }
    }
    int lock = NRMAcquireLock(30.0);
    if (lock < 0) return NRMFail(NRMErrorBusy, @"Could not take the lock to finish the service check.");
    NSDictionary *result = nil;
    @try {
        NSMutableDictionary *state = NRMLoadState();
        NSMutableDictionary *current = state[@"sims"][uuid];
        if (![current[@"probation"][@"generation"] isEqual:generation]) {
            result = NRMOK(@{ NRMResultNoWriteKey: @YES });
        } else if (verdict == NRMProbationPass) {
            [current removeObjectForKey:@"probation"];
            NSString *failure = nil;
            result = NRMSaveState(state, &failure) ? NRMOK(nil) : NRMFail(NRMErrorPersistence, failure);
        } else {
            NRMLog(@"no service for 30 s on slot %@; rolling back", current[@"slotID"]);
            NSDictionary *restore = [self restoreLocked:state uuid:uuid keepSelection:YES
                event:@{ @"kind": @"rollback", @"reason": NRMErrorNoService, @"at": @(NRMNowMilliseconds()) }
                lockFD:&lock];
            result = @{
                NRMResultSuccessKey: @NO,
                NRMResultErrorKey: NRMErrorNoService,
                NRMResultMessageKey: restore[NRMResultMessageKey] ?: @"",
                NRMResultRolledBackKey: restore[NRMResultSuccessKey] ?: @NO
            };
        }
    } @finally {
        NRMReleaseLock(lock);
    }
    NRMPostStateDidChange();
    return result;
}

#pragma mark Daemon

- (NSDictionary *)performMaintenancePass {
    [self migrateLegacyIfNeeded];
    int lock = NRMAcquireLock(30.0);
    if (lock < 0) {
        return @{ @"resident": @YES, @"retryAfter": @30 };
    }
    BOOL resident = NO;
    long long retryAfter = 0;
    NSMutableArray *probation = [NSMutableArray array];
    @try {
        NSMutableDictionary *state = NRMLoadState();
        NSDictionary *original = NRMMutableDeepCopy(state);
        NSMutableDictionary *sims = state[@"sims"];
        NSString *boot = NRMBootSessionUUID() ?: @"";
        for (NSString *uuid in [sims.allKeys copy]) {
            NSMutableDictionary *record = sims[uuid];
            if (![record isKindOfClass:NSMutableDictionary.class]) {
                [sims removeObjectForKey:uuid];
                continue;
            }
            if (record[@"pendingOp"]) {
                // The lock is ours, so whoever started that write is gone.
                NRMLog(@"interrupted %@ on slot %@; restoring the original table",
                    record[@"pendingOp"][@"op"], record[@"slotID"]);
                NSDictionary *r = [self restoreLocked:state uuid:uuid keepSelection:YES
                    event:@{ @"kind": @"recovered", @"at": @(NRMNowMilliseconds()) } lockFD:&lock];
                if (![r[NRMResultSuccessKey] boolValue]) {
                    NRMLog(@"recovery failed: %@ %@", r[NRMResultErrorKey], r[NRMResultMessageKey]);
                    resident = YES;
                    retryAfter = retryAfter ?: NRMBackoffSeconds(1);
                }
                continue;
            }
            if (![record[@"enabled"] boolValue]) continue;
            resident = YES;
            if (record[@"probation"]) [probation addObject:uuid];
            NRMSubscription *subscription = NRMFindSubscription(NRMListSubscriptions(NULL) ?: @[], uuid,
                [record[@"slotID"] integerValue]);
            if (!subscription.writable) continue; // card out: keep the record, wait
            NSDictionary *info = NRMReadBandInfo(subscription.context, NULL);
            NSDictionary *baseline = record[@"baseline"][@"activeBands"];
            if (!info || ![baseline isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *live = info[@"activeBands"];
            NSDictionary *applied = record[@"applied"];
            int lnr[NRM_MAX_BANDS], llte[NRM_MAX_BANDS], anr[NRM_MAX_BANDS], alte[NRM_MAX_BANDS], bnr[NRM_MAX_BANDS], blte[NRM_MAX_BANDS];
            NRMReapplyDecision decision = NRMDecideReapply(
                lnr, NRMCopyBands(live[NRMRATKeyNR], lnr), llte, NRMCopyBands(live[NRMRATKeyLTE], llte),
                anr, NRMCopyBands(applied[NRMRATKeyNR], anr), alte, NRMCopyBands(applied[NRMRATKeyLTE], alte),
                bnr, NRMCopyBands(baseline[NRMRATKeyNR], bnr), blte, NRMCopyBands(baseline[NRMRATKeyLTE], blte));
            if (decision == NRMReapplyNone) continue;
            if (decision == NRMReapplyDiverged) {
                NRMLog(@"slot %ld bands were changed by something else; leaving them alone", (long)subscription.slot);
                continue;
            }
            NSMutableDictionary *daemon = [record[@"daemon"] isKindOfClass:NSMutableDictionary.class]
                ? record[@"daemon"] : [NSMutableDictionary dictionary];
            if (![daemon[@"boot"] isEqual:boot]) {
                daemon = [@{ @"boot": boot, @"attempts": @0, @"nextAt": @0 } mutableCopy];
            }
            int attempts = [daemon[@"attempts"] intValue];
            long long nextAt = [daemon[@"nextAt"] longLongValue];
            long long now = NRMNowMilliseconds();
            if (attempts >= NRM_DAEMON_MAX_ATTEMPTS_PER_BOOT) continue;
            if (now < nextAt) {
                long long wait = (nextAt - now) / 1000 + 1;
                retryAfter = retryAfter ? MIN(retryAfter, wait) : wait;
                continue;
            }
            NSDictionary *selection = record[@"selection"];
            NRMLog(@"slot %ld fell back to the original table; re-applying (attempt %d)",
                (long)subscription.slot, attempts + 1);
            NSDictionary *r = [self applyLocked:state uuid:uuid nr:NRMBandArray(selection[@"nr"])
                lte:NRMBandArray(selection[@"lte"]) lockFD:&lock];
            record = state[@"sims"][uuid];
            if ([r[NRMResultSuccessKey] boolValue]) {
                daemon[@"attempts"] = @0;
                daemon[@"nextAt"] = @0;
                if ([r[NRMResultProbationKey] boolValue] && ![probation containsObject:uuid]) {
                    [probation addObject:uuid];
                }
            } else {
                attempts++;
                daemon[@"attempts"] = @(attempts);
                daemon[@"nextAt"] = @(now + NRMBackoffSeconds(attempts) * 1000LL);
                if (attempts < NRM_DAEMON_MAX_ATTEMPTS_PER_BOOT) {
                    long long wait = NRMBackoffSeconds(attempts);
                    retryAfter = retryAfter ? MIN(retryAfter, wait) : wait;
                }
                NRMLog(@"re-apply failed: %@ %@", r[NRMResultErrorKey], r[NRMResultMessageKey]);
            }
            if ([record isKindOfClass:NSMutableDictionary.class]) {
                record[@"daemon"] = daemon;
            }
        }
        // Only write when something changed: the daemon is launched by changes
        // to this very file, and an unconditional write would relaunch it.
        if (![state isEqualToDictionary:original]) {
            NRMSaveState(state, NULL);
        }
    } @finally {
        NRMReleaseLock(lock);
    }
    NSMutableDictionary *result = [@{ @"resident": @(resident), @"probation": probation } mutableCopy];
    if (retryAfter > 0) result[@"retryAfter"] = @(retryAfter);
    return result;
}

- (NSDictionary *)performRestoreAllAndPurge {
    [self migrateLegacyIfNeeded];
    int lock = NRMAcquireLock(30.0);
    if (lock < 0) return NRMFail(NRMErrorBusy, @"lock");
    NSMutableArray *failures = [NSMutableArray array];
    @try {
        NSMutableDictionary *state = NRMLoadState();
        for (NSString *uuid in [[state[@"sims"] allKeys] copy]) {
            NSDictionary *r = [self restoreLocked:state uuid:uuid keepSelection:NO event:nil lockFD:&lock];
            if (![r[NRMResultSuccessKey] boolValue]) {
                [failures addObject:[NSString stringWithFormat:@"slot %@: %@ %@",
                    state[@"sims"][uuid][@"slotID"], r[NRMResultErrorKey], r[NRMResultMessageKey]]];
            }
        }
        NRMSaveState(state, NULL);
        if (failures.count == 0) {
            NSString *directory = NRMPreferencesDirectory();
            for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory error:NULL] ?: @[]) {
                // Restore-critical legacy evidence that could not be migrated
                // stays: deleting it would strand a still-narrowed modem.
                if (NRMIsLegacyFileName(name) && !NRMIsLegacyCriticalFileName(name)) {
                    unlink([directory stringByAppendingPathComponent:name].fileSystemRepresentation);
                }
            }
            unlink(NRMStatePath().fileSystemRepresentation);
        }
    } @finally {
        NRMReleaseLock(lock);
    }
    if (failures.count) {
        NRMLog(@"uninstall restore incomplete: %@", failures);
        return NRMFail(NRMErrorSetterFailed, [failures componentsJoinedByString:@"; "]);
    }
    unlink(NRMLockPath().fileSystemRepresentation);
    NRMLog(@"uninstall restore complete; all state removed");
    return NRMOK(nil);
}

@end
