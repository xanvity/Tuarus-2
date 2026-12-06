#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// A song-specific, locally generated laser-show timeline. Completion is always delivered
// on the main queue. A model-backed request may deliver a fallback immediately, then replace it
// with the NOVA-generated plan when generation finishes. "ai" is NO for the fallback.
typedef void (^SGRLaserChoreographyCompletion)(NSDictionary *plan);

void SGRLaserChoreographyRequest(NSString *trackURI,
                                 NSString *title,
                                 NSString *artist,
                                 NSTimeInterval duration,
                                 double estimatedBPM,
                                 SGRLaserChoreographyCompletion completion);

NSDictionary * _Nullable SGRLaserChoreographyCueAtPosition(NSDictionary *plan,
                                                             NSTimeInterval position,
                                                             NSUInteger * _Nullable cueIndex);

NS_ASSUME_NONNULL_END
