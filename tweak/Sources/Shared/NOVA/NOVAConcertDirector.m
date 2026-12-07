#import "NOVAConcertDirector.h"
#import <math.h>

@implementation SGNOVAConcertDirector

+ (NSUInteger)cueIndexForTimeline:(NSArray<NSDictionary *> *)timeline
                         position:(double)position
                         duration:(double)duration {
    if (!timeline.count || !isfinite(position) || !isfinite(duration) || duration <= 0) return NSNotFound;
    double progress = MIN(0.9999, MAX(0.0, position / duration));
    NSUInteger selected = 0;
    for (NSUInteger i = 1; i < timeline.count; i++) {
        double start = [timeline[i][@"start"] respondsToSelector:@selector(doubleValue)]
            ? [timeline[i][@"start"] doubleValue] : 1.0;
        if (start <= progress) selected = i;
        else break;
    }
    return selected;
}

+ (BOOL)shouldRefillTimeline:(NSArray<NSDictionary *> *)timeline
                    cueIndex:(NSUInteger)cueIndex
              nextBatchStart:(double)nextBatchStart {
    if (!timeline.count || cueIndex == NSNotFound || cueIndex >= timeline.count ||
        !isfinite(nextBatchStart) || nextBatchStart >= 0.9999) return NO;
    NSUInteger remaining = timeline.count - cueIndex;
    // Keep approximately five drawings queued beyond the active cue.
    return remaining <= 5;
}

@end
