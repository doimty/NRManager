#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Every file NR Manager 2.0 owns.
//
//   Preferences/com.doimty.nrmanager.plist   the one state file (per-SIM records)
//   Preferences/com.doimty.nrmanager.lock    cross-process write lock
//   Preferences/com.doimty.nrmanager.request transient uninstall request (prerm)
//   Preferences/com.doimty.nrmanager.result  transient answer to that request
//   /var/tmp/com.doimty.nrmanager.log(.1)    small rotating daemon log
//   /var/tmp/com.doimty.nrmanager.ui.log(.1) same, for SpringBoard and Settings
//
// Preferences means <jbroot>/var/mobile/Library/Preferences on roothide and the
// real /var/mobile/Library/Preferences on rootless.

FOUNDATION_EXPORT NSString *const NRMStateDidChangeNotification; // Darwin
FOUNDATION_EXPORT NSString *const NRMBundleIdentifier;

FOUNDATION_EXPORT NSString *NRMRootedPath(NSString *path);
FOUNDATION_EXPORT NSString *NRMPreferencesDirectory(void);
FOUNDATION_EXPORT NSString *NRMStatePath(void);
FOUNDATION_EXPORT NSString *NRMLockPath(void);
FOUNDATION_EXPORT NSString *NRMRequestPath(void);
FOUNDATION_EXPORT NSString *NRMResultPath(void);
FOUNDATION_EXPORT NSString *NRMLogPath(void);
FOUNDATION_EXPORT NSString *NRMUILogPath(void);   // SpringBoard / Settings log

/// Read-only view of the state file. Never nil; empty when absent or unreadable.
FOUNDATION_EXPORT NSDictionary *NRMReadStateFile(void);

/// Whether a SIM record (from NRMReadStateFile()[@"sims"]) has a restriction in force.
FOUNDATION_EXPORT BOOL NRMRecordIsRestricting(NSDictionary *record);

FOUNDATION_EXPORT void NRMPostStateDidChange(void);

/// Appends one line to the rotating log (capped at 64 KB, one rotation).
FOUNDATION_EXPORT void NRMLog(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

/// Whether a file name belongs to an NR Manager release before 2.0
/// (com.doimty.nrmanager.* other than the 2.0 names, or me.nixuge.networkmanager*).
FOUNDATION_EXPORT BOOL NRMIsLegacyFileName(NSString *name);

/// Whether a legacy file holds restore-critical evidence (an old baseline or
/// policy transition record) that must be migrated before it may be deleted.
FOUNDATION_EXPORT BOOL NRMIsLegacyCriticalFileName(NSString *name);

FOUNDATION_EXPORT long long NRMNowMilliseconds(void);
FOUNDATION_EXPORT NSString *_Nullable NRMBootSessionUUID(void);

NS_ASSUME_NONNULL_END
