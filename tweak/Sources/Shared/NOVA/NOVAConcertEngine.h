#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^SGNOVAConcertGenerationCompletion)(NSString * _Nullable response,
                                                    NSTimeInterval elapsed,
                                                    NSUInteger requestID);

@interface SGNOVAConcertEngine : NSObject
+ (instancetype)sharedEngine;
- (NSUInteger)generatePrompt:(NSString *)prompt
                   maxTokens:(NSInteger)maxTokens
                  completion:(SGNOVAConcertGenerationCompletion)completion;
- (void)cancelRequestsBeforeID:(NSUInteger)requestID;
@property (atomic, readonly) BOOL generating;
@property (atomic, readonly) NSUInteger completedRequests;
@property (atomic, readonly) NSUInteger failedRequests;
@end

NS_ASSUME_NONNULL_END
