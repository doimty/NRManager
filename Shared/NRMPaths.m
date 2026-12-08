#import "NRMPaths.h"

#import <fcntl.h>
#import <limits.h>
#import <stdarg.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <unistd.h>

#if defined(NRM_DAEMON)
#import <mach-o/dyld.h>
#elif !defined(NRM_SCHEME_ROOTLESS) && __has_include(<roothide.h>)
#import <roothide.h>
#define NRM_HAS_JBROOT 1
#endif

NSString *const NRMStateDidChangeNotification = @"com.doimty.nrmanager/state-changed";
NSString *const NRMBundleIdentifier = @"com.doimty.nrmanager";

static NSString *const NRMPreferencesRelative = @"/var/mobile/Library/Preferences";

#if defined(NRM_DAEMON) && defined(NRM_ROOTHIDE)
// A launchd daemon gets no bootstrap injection on roothide, so libroothide is not
// linked here (it would fail to load from @loader_path/.jbroot). The jailbreak
// root is recovered from the daemon's own path instead:
// <jbroot>/usr/libexec/nrmanager-maintenance.
static NSString *NRMDaemonInstallPrefix(void) {
    static NSString *prefix = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        static const char *suffix = "/usr/libexec/nrmanager-maintenance";
        char buffer[PATH_MAX * 2];
        uint32_t size = (uint32_t)sizeof(buffer);
        if (_NSGetExecutablePath(buffer, &size) != 0) {
            return;
        }
        buffer[sizeof(buffer) - 1] = '\0';
        char resolved[PATH_MAX];
        const char *candidates[2] = { buffer, realpath(buffer, resolved) };
        for (int i = 0; i < 2 && !prefix; i++) {
            const char *path = candidates[i];
            if (!path) continue;
            size_t length = strlen(path), suffixLength = strlen(suffix);
            if (length > suffixLength && path[0] == '/' &&
                strcmp(path + (length - suffixLength), suffix) == 0) {
                prefix = [[NSString alloc] initWithBytes:path
                                                  length:length - suffixLength
                                                encoding:NSUTF8StringEncoding];
            }
        }
    });
    return prefix;
}
#endif

NSString *NRMRootedPath(NSString *path) {
#if defined(NRM_SCHEME_ROOTLESS)
    return [@"/var/jb" stringByAppendingString:path];
#elif defined(NRM_DAEMON) && defined(NRM_ROOTHIDE)
    NSString *prefix = NRMDaemonInstallPrefix();
    // Deliberately unusable rather than a bare path: reading the wrong root would
    // look like "nothing to do" and silently skip a restore.
    return prefix ? [prefix stringByAppendingString:path]
                  : [@"/.nrmanager-unresolved-jbroot" stringByAppendingString:path];
#elif defined(NRM_HAS_JBROOT)
    return jbroot(path);
#else
    return path;
#endif
}

NSString *NRMPreferencesDirectory(void) {
    return NRMRootedPath(NRMPreferencesRelative);
}

static NSString *NRMPreferencesFile(NSString *name) {
    return [NRMPreferencesDirectory() stringByAppendingPathComponent:name];
}

NSString *NRMStatePath(void) { return NRMPreferencesFile(@"com.doimty.nrmanager.plist"); }
NSString *NRMLockPath(void) { return NRMPreferencesFile(@"com.doimty.nrmanager.lock"); }
NSString *NRMRequestPath(void) { return NRMPreferencesFile(@"com.doimty.nrmanager.request"); }
NSString *NRMResultPath(void) { return NRMPreferencesFile(@"com.doimty.nrmanager.result"); }
NSString *NRMLogPath(void) { return NRMRootedPath(@"/var/tmp/com.doimty.nrmanager.log"); }
NSString *NRMUILogPath(void) { return NRMRootedPath(@"/var/tmp/com.doimty.nrmanager.ui.log"); }

NSDictionary *NRMReadStateFile(void) {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:NRMStatePath()];
    if (![state isKindOfClass:NSDictionary.class] ||
        ![state[@"schemaVersion"] isEqual:@2]) {
        return @{};
    }
    return state;
}

BOOL NRMRecordIsRestricting(NSDictionary *record) {
    if (![record isKindOfClass:NSDictionary.class]) {
        return NO;
    }
    return [record[@"enabled"] boolValue] || record[@"pendingOp"] != nil;
}

void NRMPostStateDidChange(void) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)NRMStateDidChangeNotification, NULL, NULL, true);
}

long long NRMNowMilliseconds(void) {
    return (long long)([[NSDate date] timeIntervalSince1970] * 1000.0);
}

NSString *NRMBootSessionUUID(void) {
    char buffer[64] = {0};
    size_t size = sizeof(buffer) - 1;
    if (sysctlbyname("kern.bootsessionuuid", buffer, &size, NULL, 0) != 0) {
        return nil;
    }
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:buffer]];
    return uuid.UUIDString;
}

void NRMLog(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
#if !defined(NRM_DAEMON)
    // SpringBoard / Preferences run as mobile and cannot append to the
    // daemon's root-owned log, so they keep their own file.
    NSLog(@"[NRManager] %@", message);
    NSString *(*pathFunction)(void) = NRMUILogPath;
    const mode_t mode = 0666;
#else
    NSString *(*pathFunction)(void) = NRMLogPath;
    const mode_t mode = 0644;
#endif
    static const off_t NRMLogCapBytes = 64 * 1024;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.doimty.nrmanager.log", DISPATCH_QUEUE_SERIAL);
    });
    NSString *line = [NSString stringWithFormat:@"%@ [%d %s] %@\n",
        [NSDate date], getpid(), getprogname() ?: "?", message];
    void (^append)(void) = ^{
        NSString *path = pathFunction();
        [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:NULL];
        struct stat info;
        if (stat(path.fileSystemRepresentation, &info) == 0 && info.st_size > NRMLogCapBytes) {
            NSString *rotated = [path stringByAppendingString:@".1"];
            rename(path.fileSystemRepresentation, rotated.fileSystemRepresentation);
        }
        int fd = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, mode);
        if (fd >= 0) {
            fchmod(fd, mode);
            NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
            (void)write(fd, data.bytes, data.length);
            close(fd);
        }
    };
#if defined(NRM_DAEMON)
    dispatch_sync(queue, append); // the daemon may exit right after logging
#else
    dispatch_async(queue, append); // never touch the disk on SpringBoard's main thread
#endif
}

BOOL NRMIsLegacyFileName(NSString *name) {
    if ([name hasPrefix:@"me.nixuge.networkmanager"]) {
        return YES;
    }
    if (![name hasPrefix:@"com.doimty.nrmanager."]) {
        return NO;
    }
    static NSSet *current;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        current = [NSSet setWithArray:@[
            @"com.doimty.nrmanager.plist", @"com.doimty.nrmanager.lock",
            @"com.doimty.nrmanager.request", @"com.doimty.nrmanager.result",
            @"com.doimty.nrmanager.log", @"com.doimty.nrmanager.log.1",
            @"com.doimty.nrmanager.ui.log", @"com.doimty.nrmanager.ui.log.1"
        ]];
    });
    if ([current containsObject:name]) {
        return NO;
    }
    // Temporary files from an interrupted 2.0 atomic write are ours too, but
    // they are not legacy: they are swept by the state store itself.
    return ![name hasPrefix:@"com.doimty.nrmanager.plist."];
}

BOOL NRMIsLegacyCriticalFileName(NSString *name) {
    if (!NRMIsLegacyFileName(name) || ![name containsString:@".n78-policy."]) {
        return NO;
    }
    return [name hasSuffix:@".baseline.plist"] || [name hasSuffix:@".state.plist"] ||
        [name hasSuffix:@".intent.plist"] || [name hasSuffix:@".inflight.plist"];
}
