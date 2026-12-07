#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface SGNOVAConcertDirector : NSObject
+ (NSUInteger)cueIndexForTimeline:(NSArray<NSDictionary *> *)timeline
                         position:(double)position
                         duration:(double)duration;
+ (BOOL)shouldRefillTimeline:(NSArray<NSDictionary *> *)timeline
                    cueIndex:(NSUInteger)cueIndex
              nextBatchStart:(double)nextBatchStart;
@end

NS_ASSUME_NONNULL_END
