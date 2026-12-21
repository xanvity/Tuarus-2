#import "SGLog.h"
#import <execinfo.h>
#import <fcntl.h>
#import <signal.h>
#import <unistd.h>

static const NSUInteger kLogLimit = 256 * 1024;
static dispatch_queue_t sg_logQueue;
static const void *sg_logQueueKey = &sg_logQueueKey;
static NSSetUncaughtExceptionHandler *sg_prevExceptionHandler;
static struct sigaction sg_prevSigActions[NSRT_MAX_SIGNALS];
static BOOL sg_crashHandlersInstalled;
static int sg_signalLogFD = -1;
static char sg_signalLogPath[PATH_MAX];
static void *sg_signalFrames[24];
static int sg_signalFrameCount;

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

static const char *signalNameLiteral(int sig) {
    switch (sig) {
        case SIGABRT: return "SIGABRT";
        case SIGILL:  return "SIGILL";
        case SIGSEGV: return "SIGSEGV";
        case SIGFPE:  return "SIGFPE";
        case SIGBUS:  return "SIGBUS";
        case SIGTRAP: return "SIGTRAP";
        default:      return "SIGNAL";
    }
}

static void writeAllSignalFD(int fd, const char *buf, size_t len) {
    if (fd < 0 || !buf || len == 0) return;
    size_t written = 0;
    while (written < len) {
        ssize_t n = write(fd, buf + written, len - written);
        if (n <= 0) break;
        written += (size_t)n;
    }
}

static void writeDecimalSignalFD(int fd, unsigned long val) {
    char digits[32];
    int i = 0;
    do {
        digits[i++] = (char)('0' + (val % 10));
        val /= 10;
    } while (val > 0 && i < (int)sizeof(digits));
    char out[32];
    for (int j = 0; j < i; j++) out[j] = digits[i - 1 - j];
    writeAllSignalFD(fd, out, (size_t)i);
}

static void prepareSignalLogFD(NSURL *url) {
    if (!url.path.length) return;
    const char *path = url.path.fileSystemRepresentation;
    if (!path) return;
    strlcpy(sg_signalLogPath, path, sizeof(sg_signalLogPath));
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        if (sg_signalLogFD >= 0 && sg_signalLogFD != fd) close(sg_signalLogFD);
        sg_signalLogFD = fd;
    }
}

static void trimLogFileOnQueueIfNeeded(void) {
    NSURL *url = logFile();
    NSError *error = nil;
    NSNumber *size = nil;
    if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:&error]) return;
    if (size.unsignedIntegerValue <= kLogLimit) return;
    NSMutableData *data = [[NSData dataWithContentsOfURL:url options:0 error:&error] mutableCopy];
    if (!data || data.length <= kLogLimit) return;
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
    [data writeToURL:url options:NSDataWritingAtomic error:&error];
}

static void handleFatalSignal(int sig, siginfo_t *info, void *context) {
    (void)info;
    (void)context;
    int fd = sg_signalLogFD;
    if (fd < 0 && sg_signalLogPath[0] != '\0') {
        fd = open(sg_signalLogPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    }
    if (fd >= 0) {
        static const char kPrefix[] = "\n[spotifyglass] FATAL SIGNAL ";
        writeAllSignalFD(fd, kPrefix, sizeof(kPrefix) - 1);
        writeDecimalSignalFD(fd, (unsigned long)(sig > 0 ? sig : 0));
        static const char kMid[] = " (";
        writeAllSignalFD(fd, kMid, sizeof(kMid) - 1);
        const char *name = signalNameLiteral(sig);
        writeAllSignalFD(fd, name, strlen(name));
        static const char kEnd[] = ")\n";
        writeAllSignalFD(fd, kEnd, sizeof(kEnd) - 1);

        int count = backtrace(sg_signalFrames, 24);
        sg_signalFrameCount = count;
        if (count > 0) {
            for (int i = 0; i < count; i++) {
                static const char kFramePrefix[] = "  frame #";
                writeAllSignalFD(fd, kFramePrefix, sizeof(kFramePrefix) - 1);
                writeDecimalSignalFD(fd, (unsigned long)i);
                static const char kAddrPrefix[] = ": 0x";
                writeAllSignalFD(fd, kAddrPrefix, sizeof(kAddrPrefix) - 1);
                uintptr_t addr = (uintptr_t)sg_signalFrames[i];
                char hex[2 * sizeof(uintptr_t)];
                for (int b = (int)(2 * sizeof(uintptr_t)) - 1; b >= 0; b--) {
                    unsigned nib = (unsigned)(addr & 0xF);
                    hex[b] = (char)(nib < 10 ? ('0' + nib) : ('a' + (nib - 10)));
                    addr >>= 4;
                }
                writeAllSignalFD(fd, hex, sizeof(hex));
                writeAllSignalFD(fd, "\n", 1);
            }
        }
        fsync(fd);
    }
    struct sigaction prev = sg_prevSigActions[sig];
    sigaction(sig, &prev, NULL);
    raise(sig);
}

static void installCrashHandlers(void) {
    if (sg_crashHandlersInstalled) return;
    sg_crashHandlersInstalled = YES;
    NSURL *url = logFile();
    NSError *error = nil;
    [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                           withIntermediateDirectories:YES attributes:nil error:&error];
    prepareSignalLogFD(url);
    dispatch_async(logQueue(), ^{
        trimLogFileOnQueueIfNeeded();
        NSURL *logURL = logFile();
        NSError *err = nil;
        NSNumber *currentSize = nil;
        if ([logURL getResourceValue:&currentSize forKey:NSURLFileSizeKey error:&err] &&
            currentSize.unsignedIntegerValue > kLogLimit &&
            sg_signalLogPath[0] != '\0') {
            int truncFD = open(sg_signalLogPath, O_WRONLY | O_TRUNC, 0644);
            if (truncFD >= 0) close(truncFD);
            prepareSignalLogFD(logURL);
        }
    });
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
