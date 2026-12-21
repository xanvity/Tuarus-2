#import "SGLog.h"
#import <execinfo.h>
#import <signal.h>

static const NSUInteger kLogLimit = 256 * 1024;
static dispatch_queue_t sg_logQueue;
static const void *sg_logQueueKey = &sg_logQueueKey;
static NSSetUncaughtExceptionHandler *sg_prevExceptionHandler;
static struct sigaction sg_prevSigActions[NSRT_MAX_SIGNALS];
static BOOL sg_crashHandlersInstalled;

static dispatch_queue_t logQueue(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sg_logQueue = dispatch_queue_create("spotifyglass.diagnostics.log", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(sg_logQueue, sg_logQueueKey, (void *)sg_logQueueKey, NULL);
    });
    return sg_logQueue;
}

static NSURL *logFile(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"spoti.pw" isDirectory:YES]
            URLByAppendingPathComponent:@"diagnostics.log"];
}

static void appendLog(NSString *message) {
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    }
    NSString *line = [NSString stringWithFormat:@"%@ [spotifyglass] %@\n", [formatter stringFromDate:NSDate.date], message];
    NSData *addition = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSURL *url = logFile();
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES attributes:nil error:&error]) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot create diagnostics directory: %{public}s",
                         error.localizedDescription.UTF8String ?: "unknown error");
        return;
    }
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path] &&
        ![NSFileManager.defaultManager createFileAtPath:url.path contents:nil attributes:nil]) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot create diagnostics log");
        return;
    }
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:&error]) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot inspect diagnostics log: %{public}s",
                         error.localizedDescription.UTF8String ?: "unknown error");
        return;
    }
    if (size.unsignedIntegerValue + addition.length > kLogLimit) {
        NSMutableData *data = [[NSData dataWithContentsOfURL:url options:0 error:&error] mutableCopy];
        if (!data) {
            os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot rotate diagnostics log: %{public}s",
                             error.localizedDescription.UTF8String ?: "unknown error");
            return;
        }
        [data appendData:addition];
        NSUInteger discard = data.length - kLogLimit;
        const uint8_t *bytes = data.bytes;
        while (discard < data.length && bytes[discard] != '\n') discard++;
        if (discard < data.length) {
            discard++;
        } else {
            discard = data.length - kLogLimit;
            while (discard < data.length && (bytes[discard] & 0xC0) == 0x80) discard++;
        }
        [data replaceBytesInRange:NSMakeRange(0, discard) withBytes:NULL length:0];
        if (![data writeToURL:url options:NSDataWritingAtomic error:&error]) {
            os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot save diagnostics log: %{public}s",
                             error.localizedDescription.UTF8String ?: "unknown error");
        }
        return;
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:url.path];
    if (!handle) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot open diagnostics log");
        return;
    }
    [handle seekToEndOfFile];
    if (![handle writeData:addition error:&error]) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot append diagnostics log: %{public}s",
                         error.localizedDescription.UTF8String ?: "unknown error");
    }
    error = nil;
    if (![handle closeAndReturnError:&error]) {
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot close diagnostics log: %{public}s",
                         error.localizedDescription.UTF8String ?: "unknown error");
    }
}

static void appendCrashLineSync(NSString *message) {
    NSString *text = message ?: @"(empty crash message)";
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_FAULT, "[spotifyglass] %{public}s", text.UTF8String);
    static NSDateFormatter *formatter;
    if (!formatter) {
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    }
    NSString *line = [NSString stringWithFormat:@"%@ [spotifyglass] %@\n", [formatter stringFromDate:NSDate.date], text];
    NSData *addition = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSURL *url = logFile();
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                           withIntermediateDirectories:YES attributes:nil error:nil];
    if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
        [NSFileManager.defaultManager createFileAtPath:url.path contents:nil attributes:nil];
    }
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:url.path];
    if (!handle) return;
    [handle seekToEndOfFile];
    [handle writeData:addition];
    [handle synchronizeFile];
    [handle closeFile];
}

static NSString *formatStackSymbols(NSArray<NSString *> *symbols) {
    if (!symbols.count) return @"";
    NSUInteger limit = MIN(symbols.count, (NSUInteger)24);
    NSArray<NSString *> *slice = [symbols subarrayWithRange:NSMakeRange(0, limit)];
    return [slice componentsJoinedByString:@"\n  "];
}

static void handleUncaughtException(NSException *exception) {
    NSString *detail = [NSString stringWithFormat:@"UNCAUGHT EXCEPTION %@: %@\n  %@",
                        exception.name ?: @"NSException",
                        exception.reason ?: @"(no reason)",
                        formatStackSymbols(exception.callStackSymbols)];
    appendCrashLineSync(detail);
    if (sg_prevExceptionHandler) sg_prevExceptionHandler(exception);
}

static void handleFatalSignal(int sig, siginfo_t *info, void *context) {
    (void)info;
    (void)context;
    void *frames[24];
    int count = backtrace(frames, 24);
    char **symbols = backtrace_symbols(frames, count);
    NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:(NSUInteger)MAX(count, 0)];
    for (int i = 0; i < count; i++) {
        if (symbols && symbols[i]) [lines addObject:[NSString stringWithUTF8String:symbols[i]]];
    }
    if (symbols) free(symbols);
    NSString *detail = [NSString stringWithFormat:@"FATAL SIGNAL %d (%s)\n  %@",
                        sig, strsignal(sig), formatStackSymbols(lines)];
    appendCrashLineSync(detail);
    struct sigaction prev = sg_prevSigActions[sig];
    sigaction(sig, &prev, NULL);
    raise(sig);
}

static void installCrashHandlers(void) {
    if (sg_crashHandlersInstalled) return;
    sg_crashHandlersInstalled = YES;
    sg_prevExceptionHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(&handleUncaughtException);

    const int signals[] = {SIGABRT, SIGILL, SIGSEGV, SIGFPE, SIGBUS, SIGTRAP};
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = &handleFatalSignal;
    sa.sa_flags = SA_SIGINFO | SA_RESETHAND;
    sigemptyset(&sa.sa_mask);
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        int s = signals[i];
        if (s > 0 && s < NSRT_MAX_SIGNALS) {
            sigaction(s, &sa, &sg_prevSigActions[s]);
        }
    }
}

void SGLogMessage(NSString *message) {
    installCrashHandlers();
    NSString *text = message ?: @"(empty log message)";
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[spotifyglass] %{public}s", text.UTF8String);
    dispatch_async(logQueue(), ^{ appendLog(text); });
}

NSString *SGLogContents(void) {
    __block NSString *contents;
    dispatch_block_t read = ^{
        NSError *error = nil;
        contents = [NSString stringWithContentsOfURL:logFile() encoding:NSUTF8StringEncoding error:&error];
        if (!contents && error && error.code != NSFileReadNoSuchFileError) {
            os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_ERROR, "[spotifyglass] cannot read diagnostics log: %{public}s",
                             error.localizedDescription.UTF8String ?: "unknown error");
            contents = [NSString stringWithFormat:@"Could not read the diagnostics log: %@", error.localizedDescription];
        }
        if (!contents) contents = @"No diagnostics have been recorded yet.";
    };
    dispatch_queue_t queue = logQueue();
    if (dispatch_get_specific(sg_logQueueKey)) read();
    else dispatch_sync(queue, read);
    return contents;
}

// The unified log cuts a message at about 1 KB, so long dumps go out as numbered parts.
void SGLogLong(NSString *tag, NSString *text) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSMutableString *current = [NSMutableString string];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (current.length && [current lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + [line lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 900) {
            [parts addObject:[current copy]];
            [current setString:@""];
        }
        [current appendFormat:@"%@\n", line];
    }
    if (current.length) [parts addObject:current];
    [parts enumerateObjectsUsingBlock:^(NSString *part, NSUInteger i, BOOL *stop) {
        SGLog(@"%@ %lu/%lu\n%@", tag, (unsigned long)i + 1, (unsigned long)parts.count, part);
    }];
}

void SGRequireClasses(NSArray<NSString *> *names) {
    installCrashHandlers();
    for (NSString *name in names) {
        if (!NSClassFromString(name)) SGLog(@"class %@ not found, its hooks are inactive", name);
    }
}
