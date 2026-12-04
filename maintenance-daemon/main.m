// nrmanager-maintenance — event-driven keeper of the per-SIM band selection.
//
// Launched by launchd (RunAtLoad, and WatchPaths on the state file and the
// uninstall request file). Each launch does one pass and then either exits,
// when no SIM carries a restriction, or idles on notifications with no timers
// and no polling:
//
//   - a CoreTelephony RAT change (also fires after CommCenter restarts),
//   - a SIM / carrier change,
//   - NR Manager's own state-changed notification.
//
// Each event is debounced and triggers at most one pass; each pass makes at
// most one correction attempt per SIM, with exponential back-off and a per-boot
// attempt cap. A service watch (probation) after a risky change is the only
// bounded loop, at one registration read every 2 s for at most 90 s.

#import <CoreTelephony/CTTelephonyNetworkInfo.h>
#import <Foundation/Foundation.h>
#import <unistd.h>

#import "../Shared/NRMEngine.h"
#import "../Shared/NRMPaths.h"

static const NSTimeInterval NRMEventDebounceSeconds = 5.0;
static const NSTimeInterval NRMMinimumPassIntervalSeconds = 20.0;

@interface NRMDaemon : NSObject
@property (nonatomic, strong) CTTelephonyNetworkInfo *networkInfo;
@property (nonatomic, strong) NSTimer *debounceTimer;
@property (nonatomic, strong) NSTimer *retryTimer;
@property (nonatomic, strong) NSDate *lastPass;
@property (nonatomic, assign) BOOL listening;
- (void)runPassAndDecide;
- (void)scheduleEvent:(NSString *)reason force:(BOOL)force;
@end

static void NRMStateChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                            const void *object, CFDictionaryRef userInfo) {
    NRMDaemon *daemon = (__bridge NRMDaemon *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [daemon scheduleEvent:@"state changed" force:YES];
    });
}

@implementation NRMDaemon

- (BOOL)handleUninstallRequest {
    NSString *request = [NSString stringWithContentsOfFile:NRMRequestPath()
        encoding:NSUTF8StringEncoding error:NULL];
    if (request.length == 0) {
        return NO;
    }
    NSString *nonce = [[request componentsSeparatedByCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet] lastObject] ?: @"";
    NRMLog(@"uninstall request %@", nonce);
    NSDictionary *result = [[NRMEngine shared] performRestoreAllAndPurge];
    NSString *answer = [result[NRMResultSuccessKey] boolValue]
        ? [NSString stringWithFormat:@"ok %@\n", nonce]
        : [NSString stringWithFormat:@"fail %@ %@\n", nonce, result[NRMResultMessageKey] ?: @""];
    unlink(NRMRequestPath().fileSystemRepresentation);
    [answer writeToFile:NRMResultPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return YES;
}

- (void)runPassAndDecide {
    self.lastPass = [NSDate date];
    [self.retryTimer invalidate];
    self.retryTimer = nil;
    NSDictionary *pass = [[NRMEngine shared] performMaintenancePass];
    for (NSString *uuid in pass[@"probation"]) {
        NSDictionary *watch = [[NRMEngine shared] runProbationSyncForSIM:uuid progress:nil];
        if (watch[NRMResultErrorKey]) {
            NRMLog(@"service watch: %@ (rolled back: %@)", watch[NRMResultErrorKey], watch[NRMResultRolledBackKey]);
        }
    }
    if ([pass[@"probation"] count] > 0) {
        pass = [[NRMEngine shared] performMaintenancePass];
    }
    if (![pass[@"resident"] boolValue]) {
        NRMLog(@"nothing restricted; exiting");
        exit(0);
    }
    NSNumber *retryAfter = pass[@"retryAfter"];
    if (retryAfter.doubleValue > 0) {
        __weak typeof(self) weakSelf = self;
        self.retryTimer = [NSTimer scheduledTimerWithTimeInterval:retryAfter.doubleValue repeats:NO
            block:^(__unused NSTimer *timer) {
                [weakSelf scheduleEvent:@"retry" force:YES];
            }];
        self.retryTimer.tolerance = MAX(5.0, retryAfter.doubleValue * 0.1);
    }
    [self startListening];
}

- (void)scheduleEvent:(NSString *)reason force:(BOOL)force {
    if (!force && self.lastPass &&
        -[self.lastPass timeIntervalSinceNow] < NRMMinimumPassIntervalSeconds) {
        return;
    }
    [self.debounceTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.debounceTimer = [NSTimer scheduledTimerWithTimeInterval:NRMEventDebounceSeconds repeats:NO
        block:^(__unused NSTimer *timer) {
            NRMDaemon *daemon = weakSelf;
            daemon.debounceTimer = nil;
            if (![daemon handleUninstallRequest]) {
                [daemon runPassAndDecide];
            } else {
                exit(0);
            }
        }];
    self.debounceTimer.tolerance = 1.0;
    (void)reason;
}

- (void)startListening {
    if (self.listening) return;
    self.listening = YES;
    self.networkInfo = [[CTTelephonyNetworkInfo alloc] init];
    __weak typeof(self) weakSelf = self;
    [[NSNotificationCenter defaultCenter] addObserverForName:CTServiceRadioAccessTechnologyDidChangeNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *note) {
            [weakSelf scheduleEvent:@"rat" force:NO];
        }];
    self.networkInfo.serviceSubscriberCellularProvidersDidUpdateNotifier = ^(__unused NSString *service) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf scheduleEvent:@"sim" force:YES];
        });
    };
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge const void *)self, NRMStateChanged,
        (__bridge CFStringRef)NRMStateDidChangeNotification, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
}

@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        if (![NSProcessInfo.processInfo.arguments containsObject:@"--daemon"]) {
            fprintf(stderr, "usage: nrmanager-maintenance --daemon (started by launchd)\n");
            return 64;
        }
        NRMDaemon *daemon = [[NRMDaemon alloc] init];
        if ([daemon handleUninstallRequest]) {
            return 0;
        }
        [daemon runPassAndDecide];
        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
