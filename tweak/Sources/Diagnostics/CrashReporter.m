#import <Foundation/Foundation.h>
#import "Diagnostics/Diagnostics.h"
#import "Core/SGLog.h"

static NSString *const kSGLastPageKey = @"spotifyglass.diagnostics.lastPage";
static NSString *const kSGCrashReportName = @"last-crash.txt";
static NSUncaughtExceptionHandler *sgPreviousExceptionHandler;

static NSURL *crashReportURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"spoti.pw" isDirectory:YES] URLByAppendingPathComponent:kSGCrashReportName];
}

void SGDiagnosticsRecordPage(NSString *page) {
    if (!page.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:page forKey:kSGLastPageKey];
    [defaults synchronize];
}

NSString *SGDiagnosticsLastCrash(void) {
    NSError *error = nil;
    NSString *report = [NSString stringWithContentsOfURL:crashReportURL() encoding:NSUTF8StringEncoding error:&error];
    if (report.length) return report;
    return @"No uncaught Objective-C exception has been recorded. This does not rule out a watchdog termination, memory kill, native signal crash, or crash inside Spotify.";
}

void SGDiagnosticsClearCrash(void) {
    NSError *error = nil;
    NSURL *url = crashReportURL();
    if ([NSFileManager.defaultManager fileExistsAtPath:url.path] &&
        ![NSFileManager.defaultManager removeItemAtURL:url error:&error]) {
        SGLog(@"diagnostics: could not clear crash report: %@", error.localizedDescription);
    }
}

static void SGHandleUncaughtException(NSException *exception) {
    @autoreleasepool {
        NSString *page = [NSUserDefaults.standardUserDefaults stringForKey:kSGLastPageKey] ?: @"Unknown / not in a Taurus settings page";
        NSArray *symbols = exception.callStackSymbols ?: @[];
        NSMutableString *report = [NSMutableString stringWithFormat:
            @"TAURUS 2 CRASH REPORT\nDate: %@\nApp: %@\niOS: %@\nLast Taurus page: %@\nException: %@\nReason: %@\n\nSTACK TRACE\n%@\n",
            NSDate.date,
            NSBundle.mainBundle.bundleIdentifier ?: @"unknown",
            UIDevice.currentDevice.systemVersion ?: @"unknown",
            page,
            exception.name ?: @"unknown",
            exception.reason ?: @"No reason provided",
            [symbols componentsJoinedByString:@"\n"]];
        NSError *error = nil;
        NSURL *url = crashReportURL();
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES attributes:nil error:&error];
        if (![report writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
            os_log_error(OS_LOG_DEFAULT, "Taurus crash report could not be saved: %{public}s", error.localizedDescription.UTF8String ?: "unknown");
        }
        SGLog(@"uncaught exception %@: %@", exception.name, exception.reason);
    }
    if (sgPreviousExceptionHandler && sgPreviousExceptionHandler != SGHandleUncaughtException) {
        sgPreviousExceptionHandler(exception);
    }
}

__attribute__((constructor))
static void SGInstallCrashDiagnostics(void) {
    sgPreviousExceptionHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&SGHandleUncaughtException);
    SGLog(@"crash diagnostics: uncaught Objective-C exception capture installed");
}
