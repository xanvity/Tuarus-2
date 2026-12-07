#import "NOVAConcertEngine.h"
#import "NOVA.h"
#import <QuartzCore/QuartzCore.h>

@interface SGNOVAConcertEngine ()
@property (atomic, readwrite) BOOL generating;
@property (atomic, readwrite) NSUInteger completedRequests;
@property (atomic, readwrite) NSUInteger failedRequests;
@end

@implementation SGNOVAConcertEngine {
    dispatch_queue_t _worker;
    NSUInteger _nextRequestID;
    NSUInteger _minimumValidRequestID;
}

+ (instancetype)sharedEngine {
    static SGNOVAConcertEngine *engine;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ engine = [SGNOVAConcertEngine new]; });
    return engine;
}

- (instancetype)init {
    if ((self = [super init])) {
        _worker = dispatch_queue_create("com.taurus.nova.concert.worker", DISPATCH_QUEUE_SERIAL);
        _minimumValidRequestID = 1;
    }
    return self;
}

- (NSUInteger)generatePrompt:(NSString *)prompt
                   maxTokens:(NSInteger)maxTokens
                  completion:(SGNOVAConcertGenerationCompletion)completion {
    if (!prompt.length || !completion) return 0;
    NSUInteger requestID = 0;
    @synchronized (self) { requestID = ++_nextRequestID; }

    dispatch_async(_worker, ^{
        @synchronized (self) { if (requestID < self->_minimumValidRequestID) return; }
        if (!SGNOVAEngineIsModelLoaded()) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, 0, requestID);
            });
            return;
        }

        self.generating = YES;
        CFTimeInterval started = CACurrentMediaTime();
        // Keep each inference request short. The concert director submits small
        // batches and never waits for a full-song JSON response.
        // The renderer accepts and salvages individual completed cues, so allow
        // a compact batch to finish without consuming the model's full context.
        NSString *response = SGNOVAEngineGenerate(prompt, MIN(768, MAX(192, maxTokens)));
        NSTimeInterval elapsed = CACurrentMediaTime() - started;
        self.generating = NO;
        if (response.length) self.completedRequests++;
        else self.failedRequests++;

        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized (self) {
                if (requestID < self->_minimumValidRequestID) return;
            }
            completion(response, elapsed, requestID);
        });
    });
    return requestID;
}

- (void)cancelRequestsBeforeID:(NSUInteger)requestID {
    @synchronized (self) {
        _minimumValidRequestID = MAX(_minimumValidRequestID, requestID);
    }
}

@end
