#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "AutoMix.h"
#import "Shared/Player/PlayerState.h"

@interface SGAutoMixWatch : NSObject <SGPlayerStateObserver>
@end

static dispatch_queue_t sgMixQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("spotifyglass.automix.queue", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSMutableArray<NSString *> *sgRecentURIs;
static NSMutableArray<NSNumber *> *sgRecentDurations;
static NSString *const sgRecentHistoryKey = @"spotifyglass.automix.recentTrackURIs";

static void sgLoadRecentHistoryIfNeeded(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:sgRecentHistoryKey];
        sgRecentURIs = [NSMutableArray array];
        for (id value in saved) {
            if (![value isKindOfClass:NSString.class] || ![value hasPrefix:@"spotify:track:"]) continue;
            [sgRecentURIs addObject:value];
            if (sgRecentURIs.count >= 100) break;
        }
    });
}

static void sgPersistRecentHistory(void) {
    if (sgRecentURIs.count > 100) {
        [sgRecentURIs removeObjectsInRange:NSMakeRange(0, sgRecentURIs.count - 100)];
    }
    [NSUserDefaults.standardUserDefaults setObject:[sgRecentURIs copy] forKey:sgRecentHistoryKey];
}
static NSString *sgLastTrackedURI;
static NSString *sgLastContextURI;
static NSString *sgLastMixSnapshot;
static NSInteger sgSavedBaseCrossfade = -1;
static BOOL sgHasSavedBaseCrossfade;

static NSString *sgURIString(id obj) {
    if (!obj) return nil;
    if ([obj isKindOfClass:NSString.class]) return obj;
    if ([obj respondsToSelector:@selector(absoluteString)]) return [obj absoluteString];
    if ([obj respondsToSelector:@selector(URI)]) {
        id inner = [obj URI];
        if ([inner isKindOfClass:NSString.class]) return inner;
        if ([inner respondsToSelector:@selector(absoluteString)]) return [inner absoluteString];
    }
    return nil;
}

static double sgExtractDurationSec(id target) {
    if (!target) return 0;
    for (NSString *selName in @[@"duration", @"trackDuration", @"durationMs", @"durationMilliseconds"]) {
        SEL sel = NSSelectorFromString(selName);
        if ([target respondsToSelector:sel]) {
            NSMethodSignature *sig = [target methodSignatureForSelector:sel];
            if (!sig) continue;
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            [inv setSelector:sel];
            [inv setTarget:target];
            [inv invoke];
            const char *retType = sig.methodReturnType;
            if (strcmp(retType, @encode(double)) == 0 || strcmp(retType, @encode(NSTimeInterval)) == 0) {
                double val = 0;
                [inv getReturnValue:&val];
                return val > 10000 ? val / 1000.0 : val;
            }
            if (strcmp(retType, @encode(float)) == 0) {
                float val = 0;
                [inv getReturnValue:&val];
                return val > 10000 ? (double)val / 1000.0 : (double)val;
            }
            if (strcmp(retType, @encode(NSInteger)) == 0 || strcmp(retType, @encode(long)) == 0 || strcmp(retType, @encode(long long)) == 0) {
                long long val = 0;
                [inv getReturnValue:&val];
                return val > 10000 ? (double)val / 1000.0 : (double)val;
            }
        }
    }
    return 0;
}

static BOOL sgIsSingleSongOrRecommendedContext(NSString *ctx, NSString *trackURI) {
    NSString *c = [ctx lowercaseString] ?: @"";
    if ([c hasPrefix:@"spotify:track:"]) return YES;
    if ([c containsString:@"station"] || [c containsString:@"radio"] || [c containsString:@"autoplay"] || [c containsString:@"recommended"] || [c containsString:@"seed"]) {
        return YES;
    }
    if (c.length == 0 && trackURI.length > 0) return YES;
    return NO;
}

static BOOL sgSourceAllowsAutoMix(NSString *ctx, NSString *trackURI) {
    NSString *c = [ctx lowercaseString] ?: @"";
    if (sgIsSingleSongOrRecommendedContext(c, trackURI)) {
        BOOL autoplayOn = SGFlag(SGKeyAutoMixAutoplay, YES);
        BOOL radioOn = SGFlag(SGKeyAutoMixRadio, YES);
        return autoplayOn || radioOn;
    }
    if ([c hasPrefix:@"spotify:album:"]) {
        return SGFlag(SGKeyAutoMixAlbums, YES);
    }
    if ([c containsString:@"collection:tracks"] || [c containsString:@"library"]) {
        return SGFlag(SGKeyAutoMixLikedSongs, YES);
    }
    if ([c hasPrefix:@"spotify:playlist:"] || [c hasPrefix:@"spotify:user:"]) {
        return SGFlag(SGKeyAutoMixPlaylists, YES);
    }
    return SGFlag(SGKeyAutoMixQueue, YES);
}

static double sgAverageTrackDurationSec(void) {
    __block double avg = 0;
    dispatch_sync(sgMixQueue(), ^{
        if (!sgRecentDurations.count) return;
        double sum = 0;
        NSUInteger count = 0;
        for (NSNumber *num in sgRecentDurations) {
            double v = num.doubleValue;
            if (v > 15.0 && v < 1800.0) {
                sum += v;
                count++;
            }
        }
        if (count > 0) avg = sum / (double)count;
    });
    return avg;
}

static NSInteger sgComputedBlendSeconds(NSInteger configured) {
    NSInteger libBlend = SGAutoMixBlendSeconds();
    NSInteger base = configured > 0 ? configured : (libBlend > 0 ? libBlend : 5);
    base = MAX(1, MIN(12, base));
    if (!SGAutoMixEnabled()) return base;

    SPTPlayerState *state = SGPlayerState();
    NSString *ctx = sgURIString(state.contextURI) ?: @"";
    NSString *trackURI = sgURIString(state.track) ?: @"";
    if (!sgSourceAllowsAutoMix(ctx, trackURI)) {
        return base;
    }

    if (SGAutoMixUsesBeatMatching()) {
        double startSec = 0, endSec = 0;
        NSString *nextTitle = nil;
        if (SGAutoMixMixWindow(&startSec, &endSec, &nextTitle) && endSec > startSec) {
            NSInteger planned = (NSInteger)llround(endSec - startSec);
            if (planned >= 1 && planned <= 12) return planned;
        }
        return base;
    }

    NSString *lowerCtx = [ctx lowercaseString];
    if (sgIsSingleSongOrRecommendedContext(lowerCtx, trackURI) || [lowerCtx hasPrefix:@"spotify:album:"]) {
        base = MAX(1, base - 1);
    } else if ([lowerCtx hasPrefix:@"spotify:playlist:"] || [lowerCtx hasPrefix:@"spotify:user:"] || [lowerCtx containsString:@"collection:tracks"]) {
        base = MIN(12, base + 1);
    }

    double durSec = sgExtractDurationSec(state);
    if (durSec <= 0) durSec = sgExtractDurationSec(state.track);
    double avgDur = sgAverageTrackDurationSec();
    if (durSec > 0 && avgDur > 0 && (avgDur - durSec > 60.0)) {
        base = MAX(1, base - 1);
    }

    if (durSec > 0 && durSec < 75.0) {
        NSInteger shortCap = MAX(1, (NSInteger)(durSec / 6.0));
        base = MIN(base, shortCap);
    }

    return MAX(1, MIN(12, base));
}

static NSString *sgPayloadTrackURI(id item) {
    if ([item isKindOfClass:NSString.class]) return sgURIString(item);
    if (![item isKindOfClass:NSDictionary.class]) return sgURIString(item);

    NSDictionary *dict = (NSDictionary *)item;
    id value = dict[@"uri"] ?: dict[@"URI"] ?: dict[@"trackURI"] ?: dict[@"track_uri"];
    NSString *uri = sgURIString(value);
    if (uri.length) return uri;

    id nestedTrack = dict[@"track"];
    if ([nestedTrack isKindOfClass:NSDictionary.class]) {
        NSDictionary *track = (NSDictionary *)nestedTrack;
        return sgURIString(track[@"uri"] ?: track[@"URI"]);
    }
    return nil;
}

static id sgFilterPayloadWithHistory(id obj,
                                     NSArray<NSString *> *recentSnapshot,
                                     NSString *lastTrackedSnapshot,
                                     NSMutableSet<NSString *> *seen,
                                     BOOL *preservedSeed) {
    if ([obj isKindOfClass:NSArray.class]) {
        NSArray *arr = (NSArray *)obj;
        NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:arr.count];

        for (id item in arr) {
            NSString *uri = sgPayloadTrackURI(item);
            BOOL isTrack = uri.length > 0 && [uri hasPrefix:@"spotify:track:"];

            // Preserve only the first track in the complete playback payload:
            // it is the user's selected starting track. Every subsequent
            // occurrence is checked against both session history and this
            // payload, including entries in nested pages/items arrays.
            if (isTrack && !*preservedSeed) {
                *preservedSeed = YES;
                [seen addObject:uri];
                [filtered addObject:item];
                continue;
            }

            if (isTrack && ([seen containsObject:uri] ||
                            [uri isEqualToString:lastTrackedSnapshot] ||
                            [recentSnapshot containsObject:uri])) {
                continue;
            }

            [filtered addObject:item];
            if (isTrack) [seen addObject:uri];
        }
        return filtered.count == arr.count ? obj : filtered;
    }

    if ([obj isKindOfClass:NSDictionary.class]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *mutable = [dict mutableCopy];
        BOOL changed = NO;

        for (NSString *key in @[@"tracks", @"items", @"pages", @"elements"]) {
            id value = dict[key];
            if (!value) continue;
            id updated = sgFilterPayloadWithHistory(value, recentSnapshot, lastTrackedSnapshot, seen, preservedSeed);
            if (updated && updated != value) {
                mutable[key] = updated;
                changed = YES;
            }
        }
        return changed ? mutable : obj;
    }

    return obj;
}

static id sgFilterPayload(id obj) {
    if (!obj || !SGAutoMixAvoidRepeatsEnabled()) return obj;
    sgLoadRecentHistoryIfNeeded();

    __block NSArray<NSString *> *recentSnapshot = nil;
    __block NSString *lastTrackedSnapshot = nil;
    dispatch_sync(sgMixQueue(), ^{
        recentSnapshot = [sgRecentURIs copy] ?: @[];
        lastTrackedSnapshot = [sgLastTrackedURI copy];
    });

    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    BOOL preservedSeed = NO;
    return sgFilterPayloadWithHistory(obj, recentSnapshot, lastTrackedSnapshot, seen, &preservedSeed);
}

static id sgPrepareContext(id context) {
    id copied = SGAutoMixCopyContext(context);
    if (!copied || (!SGAutoMixEnabled() && !SGAutoMixAvoidRepeatsEnabled())) return copied;
    id filtered = sgFilterPayload(copied);
    return filtered ?: copied;
}

static id sgPrepareRequest(id request, BOOL nested) {
    id copied = SGAutoMixCopyRequest(request, nested);
    if (!copied || (!SGAutoMixEnabled() && !SGAutoMixAvoidRepeatsEnabled())) return copied;
    id filtered = sgFilterPayload(copied);
    return filtered ?: copied;
}

static void sgEmitMixTelemetry(SPTPlayerState *state) {
    if ((!SGAutoMixEnabled() && !SGAutoMixAvoidRepeatsEnabled()) || !state) return;
    sgLoadRecentHistoryIfNeeded();
    NSString *uri = sgURIString(state.track) ?: @"";
    NSString *ctx = sgURIString(state.contextURI) ?: @"";
    double durSec = sgExtractDurationSec(state);
    if (durSec <= 0) durSec = sgExtractDurationSec(state.track);

    __block BOOL contextChanged = NO;
    dispatch_sync(sgMixQueue(), ^{
        if (uri.length && ![uri isEqualToString:sgLastTrackedURI]) {
            sgLastTrackedURI = [uri copy];
            if (!sgRecentURIs) sgRecentURIs = [NSMutableArray array];
            [sgRecentURIs removeObject:uri];
            [sgRecentURIs addObject:uri];
            while (sgRecentURIs.count > 100) {
                [sgRecentURIs removeObjectAtIndex:0];
            }
            sgPersistRecentHistory();

            if (durSec > 15.0 && durSec < 1800.0) {
                if (!sgRecentDurations) sgRecentDurations = [NSMutableArray array];
                [sgRecentDurations addObject:@(durSec)];
                while (sgRecentDurations.count > 8) {
                    [sgRecentDurations removeObjectAtIndex:0];
                }
            }
        }

        if (ctx.length && ![ctx isEqualToString:sgLastContextURI]) {
            sgLastContextURI = [ctx copy];
            contextChanged = YES;
        }
    });

    if (contextChanged && SGAutoMixEnabled()) {
        SGAutoMixApplyCurrentPlayback();
    }

    double startSec = 0, endSec = 0;
    NSString *nextTitle = nil;
    BOOL hasWindow = SGAutoMixMixWindow(&startSec, &endSec, &nextTitle);
    NSString *status = SGAutoMixStatus() ?: @"";
    NSString *details = SGAutoMixTransitionDetails() ?: @"";
    NSString *lastTr = SGAutoMixLastTransition() ?: @"";

    NSString *snapshot = [NSString stringWithFormat:@"%@|%@|%@|%@|%d|%.1f|%.1f|%@",
                          ctx, uri, status, details, hasWindow ? 1 : 0, startSec, endSec, nextTitle ?: @""];

    __block BOOL snapshotChanged = NO;
    dispatch_sync(sgMixQueue(), ^{
        if (![snapshot isEqualToString:sgLastMixSnapshot]) {
            sgLastMixSnapshot = [snapshot copy];
            snapshotChanged = YES;
        }
    });
    if (!snapshotChanged) return;

    if (hasWindow) {
        SGLog(@"automix window: %.1fs–%.1fs -> %@ (%@)", startSec, endSec, nextTitle ?: @"next", details);
    } else if (lastTr.length) {
        SGLog(@"automix last: %@", lastTr);
    }

    if (SGAutoMixStatusDidChangeNotification) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:SGAutoMixStatusDidChangeNotification object:nil];
        });
    }
}

@implementation SGAutoMixWatch
- (void)playerStateDidChange:(SPTPlayerState *)state {
    SGAutoMixPlayerStateChanged(state);
    sgEmitMixTelemetry(state);
}
@end

%hook SPTEsperantoPlayer
- (void)addPlayerObserver:(id)observer {
    %orig;
    SGAutoMixPlayerAvailable(self);
}
- (id)playContext:(id)context options:(id)options loggingParams:(id)logging origin:(id)origin {
    SGAutoMixPlayerAvailable(self);
    return %orig(sgPrepareContext(context), options, logging, origin);
}
- (id)executePlayCommand:(id)context options:(id)options loggingParams:(id)logging origin:(id)origin {
    SGAutoMixPlayerAvailable(self);
    return %orig(sgPrepareContext(context), options, logging, origin);
}
- (id)preparePlaybackOfContext:(id)context options:(id)options viewURI:(id)uri playOrigin:(id)origin {
    return %orig(sgPrepareContext(context), options, uri, origin);
}
- (id)preparePlaybackOfContext:(id)context options:(id)options viewURI:(id)uri {
    return %orig(sgPrepareContext(context), options, uri);
}
- (id)updateWithContext:(id)context {
    return %orig(sgPrepareContext(context));
}
%end
%hook ESPContextPlayerClientImpl
- (id)play:(id)request onResponse:(id)response {
    return %orig(sgPrepareRequest(request, YES), response);
}
- (id)preparePlay:(id)request onResponse:(id)response {
    return %orig(sgPrepareRequest(request, NO), response);
}
- (id)updateContext:(id)request onResponse:(id)response {
    return %orig(sgPrepareRequest(request, NO), response);
}
%end

%hook _TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation
- (id)initWithScheduler:(id)scheduler {
    id preferences = %orig;
    SGAutoMixPreferencesAvailable(preferences);
    return preferences;
}
- (BOOL)audioAutomix {
    SGAutoMixPreferencesAvailable(self);
    if (SGAutoMixEnabled()) return NO;
    return %orig;
}
- (BOOL)audioCrossfade {
    SGAutoMixPreferencesAvailable(self);
    BOOL orig = %orig;
    if (!SGAutoMixEnabled()) return orig;

    SPTPlayerState *state = SGPlayerState();
    NSString *ctx = sgURIString(state.contextURI) ?: @"";
    NSString *trackURI = sgURIString(state.track) ?: @"";
    if (!sgSourceAllowsAutoMix(ctx, trackURI)) return orig;

    return YES;
}
- (NSInteger)audioCrossfadeTime {
    SGAutoMixPreferencesAvailable(self);
    NSInteger orig = %orig;
    __block NSInteger baseToUse = orig;
    dispatch_sync(sgMixQueue(), ^{
        if (!sgHasSavedBaseCrossfade && orig > 0) {
            sgSavedBaseCrossfade = orig;
            sgHasSavedBaseCrossfade = YES;
        }
        if (sgHasSavedBaseCrossfade) {
            baseToUse = sgSavedBaseCrossfade;
        }
    });
    if (!SGAutoMixEnabled()) return orig;

    // Spotify stores audioCrossfadeTime in milliseconds. The AutoMix
    // calculation works in seconds, so convert in both directions.
    NSInteger baseSeconds = baseToUse > 0
        ? MAX(1, (NSInteger)llround((double)baseToUse / 1000.0))
        : 0;
    return sgComputedBlendSeconds(baseSeconds) * 1000;
}
- (void)setAudioAutomix:(BOOL)value {
    BOOL effectiveValue = SGAutoMixEnabled() ? NO : value;
    SGAutoMixPreferenceChanged(self, @"automix", @(effectiveValue));
    %orig(effectiveValue);
    SGAutoMixPreferencesAvailable(self);
    SGAutoMixSettingsChanged();
}
- (void)setAudioCrossfade:(BOOL)value {
    SGAutoMixPreferenceChanged(self, @"crossfade", @(value));
    %orig;
    SGAutoMixPreferencesAvailable(self);
    SGAutoMixSettingsChanged();
}
- (void)setAudioCrossfadeTime:(NSInteger)value {
    dispatch_sync(sgMixQueue(), ^{
        sgSavedBaseCrossfade = value;
        sgHasSavedBaseCrossfade = value > 0;
    });
    SGAutoMixPreferenceChanged(self, @"time", @(value));
    %orig;
    SGAutoMixPreferencesAvailable(self);
    SGAutoMixSettingsChanged();
}
%end

%hook SPTRemoteConfigCoreImpl
- (BOOL)setConfigurationProto:(id)configuration bootstrap:(BOOL)bootstrap {
    return %orig(SGAutoMixConfiguration(configuration), bootstrap);
}
%end

%ctor {
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (!SGAutoMixSupportedVersion(version)) return;
    if (SGAutoMixEnabled()) {
        SGFlagForcer force = ^id(NSString *key) {
            return SGAutoMixForcedFlagValue(key);
        };
        SGRegisterFlagForcer(YES, force, force);
    }
    %init;
    static SGAutoMixWatch *watch;
    watch = [SGAutoMixWatch new];
    SGAddPlayerStateObserver(watch);
    SGRequireClasses(@[@"SPTEsperantoPlayer", @"SPTPlayerContext", @"ESPContextPlayerClientImpl", @"ESPContext", @"SPTRemoteConfigCoreImpl",
        @"_TtC31Preferences_CorePreferencesImpl28SPTPreferencesImplementation"]);
}