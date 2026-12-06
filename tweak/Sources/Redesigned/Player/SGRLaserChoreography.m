#import "SGRLaserChoreography.h"
#import "Shared/NOVA/NOVA.h"
#import <math.h>

static NSString * const kSGRLaserPlanCacheKey = @"spotifyglass.taurus.laser.aiPlans";
static dispatch_queue_t SGRLaserPlanningQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("com.taurus.laser.choreography", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSArray<NSDictionary *> *SGRLaserFallbackCues(NSTimeInterval duration, NSString *seed) {
    static NSArray<NSString *> *shapes;
    static NSArray<NSString *> *motions;
    static NSArray<NSString *> *palettes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shapes = @[@"fan", @"crossed_fans", @"tunnel", @"starburst", @"canopy", @"diamond", @"wave", @"fan"];
        motions = @[@"sweep", @"pan", @"rotate", @"pulse", @"scan", @"sweep", @"ripple", @"fade"];
        palettes = @[@"ice", @"violet", @"blue", @"magenta", @"ice", @"amber", @"violet", @"ice"];
    });

    NSUInteger hash = seed.hash;
    NSUInteger count = shapes.count;
    NSMutableArray<NSDictionary *> *cues = [NSMutableArray arrayWithCapacity:count];
    NSTimeInterval span = MAX(1.0, duration - 8.0) / (double)(count - 1);
    for (NSUInteger i = 0; i < count; i++) {
        NSUInteger index = (i + hash % count) % count;
        [cues addObject:@{
            @"at": @(floor(span * i)),
            @"shape": shapes[index],
            @"motion": motions[index],
            @"palette": palettes[index],
            @"power": @(0.62 + 0.035 * (double)(i % 4)),
            @"spread": @(0.62 + 0.06 * (double)(i % 5)),
            @"layers": @(3 + (i % 5)),
            @"beams": @(10 + 2 * (i % 7)),
            @"tilt": @(((double)((NSInteger)(i % 5) - 2)) * 0.08),
            @"depth": @(0.58 + 0.07 * (double)(i % 5))
        }];
    }
    return cues;
}

static NSDictionary *SGRLaserPlanFromAIText(NSString *raw, NSTimeInterval duration) {
    if (!raw.length) return nil;
    NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSRange first = [text rangeOfString:@"{"];
    NSRange last = [text rangeOfString:@"}" options:NSBackwardsSearch];
    if (first.location == NSNotFound || last.location == NSNotFound || last.location < first.location) return nil;
    text = [text substringWithRange:NSMakeRange(first.location, NSMaxRange(last) - first.location)];

    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil] : nil;
    NSArray *source = [object isKindOfClass:NSDictionary.class] ? object[@"cues"] : nil;
    if (![source isKindOfClass:NSArray.class] || source.count < 5 || source.count > 14) return nil;

    NSSet *shapes = [NSSet setWithArray:@[@"fan", @"crossed_fans", @"tunnel", @"starburst", @"canopy", @"diamond", @"wave"]];
    NSSet *motions = [NSSet setWithArray:@[@"sweep", @"pan", @"rotate", @"pulse", @"scan", @"ripple", @"fade"]];
    NSSet *palettes = [NSSet setWithArray:@[@"ice", @"blue", @"violet", @"magenta", @"red", @"amber", @"green", @"white"]];

    NSMutableArray<NSDictionary *> *cues = [NSMutableArray arrayWithCapacity:source.count];
    NSTimeInterval previous = -1;
    NSString *previousShape = nil;
    for (id item in source) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *cue = item;
        id atValue = cue[@"at"];
        if (![atValue respondsToSelector:@selector(doubleValue)]) continue;
        NSTimeInterval at = [atValue doubleValue];
        NSString *shape = [cue[@"shape"] isKindOfClass:NSString.class] ? [cue[@"shape"] lowercaseString] : nil;
        NSString *motion = [cue[@"motion"] isKindOfClass:NSString.class] ? [cue[@"motion"] lowercaseString] : nil;
        NSString *palette = [cue[@"palette"] isKindOfClass:NSString.class] ? [cue[@"palette"] lowercaseString] : nil;
        if (!shape.length || !motion.length || !palette.length ||
            !isfinite(at) || at < 0 || at > duration || at <= previous ||
            ![shapes containsObject:shape] || ![motions containsObject:motion] || ![palettes containsObject:palette] ||
            [shape isEqualToString:previousShape]) continue;
        double power = [cue[@"power"] respondsToSelector:@selector(doubleValue)] ? [cue[@"power"] doubleValue] : 0.7;
        if (!isfinite(power)) power = 0.7;
        power = MIN(1.0, MAX(0.25, power));
        double spread = [cue[@"spread"] respondsToSelector:@selector(doubleValue)] ? [cue[@"spread"] doubleValue] : 0.75;
        double layers = [cue[@"layers"] respondsToSelector:@selector(doubleValue)] ? [cue[@"layers"] doubleValue] : 5;
        double beams = [cue[@"beams"] respondsToSelector:@selector(doubleValue)] ? [cue[@"beams"] doubleValue] : 16;
        double tilt = [cue[@"tilt"] respondsToSelector:@selector(doubleValue)] ? [cue[@"tilt"] doubleValue] : 0;
        double depth = [cue[@"depth"] respondsToSelector:@selector(doubleValue)] ? [cue[@"depth"] doubleValue] : 0.8;
        if (!isfinite(spread)) spread = 0.75;
        if (!isfinite(layers)) layers = 5;
        if (!isfinite(beams)) beams = 16;
        if (!isfinite(tilt)) tilt = 0;
        if (!isfinite(depth)) depth = 0.8;
        [cues addObject:@{@"at": @(at), @"shape": shape, @"motion": motion, @"palette": palette,
                          @"power": @(power), @"spread": @(MIN(1.0, MAX(0.35, spread))),
                          @"layers": @(MIN(8, MAX(2, (NSInteger)lround(layers)))),
                          @"beams": @(MIN(24, MAX(6, (NSInteger)lround(beams)))),
                          @"tilt": @(MIN(0.45, MAX(-0.45, tilt))),
                          @"depth": @(MIN(0.95, MAX(0.35, depth)))}];
        previous = at;
        previousShape = shape;
    }
    if (cues.count < 5) return nil;
    if ([cues.firstObject[@"at"] doubleValue] > 0) {
        NSMutableDictionary *firstCue = [cues.firstObject mutableCopy];
        firstCue[@"at"] = @0;
        cues[0] = firstCue;
    }
    NSTimeInterval lastCueAt = [cues.lastObject[@"at"] doubleValue];
    if (duration > 25 && duration - lastCueAt > 15) {
        NSMutableDictionary *finalCue = [cues.lastObject mutableCopy];
        finalCue[@"at"] = @(MAX(lastCueAt + 1, duration - 8));
        cues[cues.count - 1] = finalCue;
    }
    return @{@"ai": @YES, @"cues": [cues copy], @"duration": @(duration)};
}

static NSDictionary *SGRLaserCachedPlan(NSString *trackURI) {
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kSGRLaserPlanCacheKey];
    NSDictionary *entry = cache[trackURI];
    if (![entry isKindOfClass:NSDictionary.class]) return nil;
    NSArray *cues = entry[@"cues"];
    return [cues isKindOfClass:NSArray.class] && cues.count >= 5 ? entry : nil;
}

static void SGRLaserStorePlan(NSDictionary *plan, NSString *trackURI) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *cache = [[defaults dictionaryForKey:kSGRLaserPlanCacheKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    cache[trackURI] = plan;
    if (cache.count > 24) {
        NSArray *keys = [cache keysSortedByValueUsingComparator:^NSComparisonResult(id a, id b) {
            return [a[@"saved"] compare:b[@"saved"]];
        }];
        NSUInteger removeCount = cache.count - 24;
        for (NSUInteger i = 0; i < removeCount && i < keys.count; i++) [cache removeObjectForKey:keys[i]];
    }
    [defaults setObject:cache forKey:kSGRLaserPlanCacheKey];
}

void SGRLaserChoreographyRequest(NSString *trackURI,
                                 NSString *title,
                                 NSString *artist,
                                 NSTimeInterval duration,
                                 double estimatedBPM,
                                 SGRLaserChoreographyCompletion completion) {
    if (!trackURI.length || !completion) return;
    NSTimeInterval safeDuration = isfinite(duration) && duration > 1 ? MIN(duration, 7200) : 210;
    NSString *safeTitle = title.length ? title : @"Unknown track";
    NSString *safeArtist = artist.length ? artist : @"Unknown artist";
    dispatch_async(SGRLaserPlanningQueue(), ^{
        NSDictionary *cached = SGRLaserCachedPlan(trackURI);
        if (cached) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
            return;
        }

        NSDictionary *fallback = @{@"ai": @NO, @"cues": SGRLaserFallbackCues(safeDuration, trackURI), @"duration": @(safeDuration)};
        if (!SGNOVAEngineIsModelLoaded()) {
            dispatch_async(dispatch_get_main_queue(), ^{ completion(fallback); });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(fallback); });

        NSString *prompt = [NSString stringWithFormat:
            @"Design a complete professional concert laser-light performance for this exact song. "
             @"Track: %@. Artist: %@. Duration: %.0f seconds. Estimated live BPM: %.0f. "
             @"Create a full-song timeline, not a repeating visualizer. Output ONLY valid JSON with this exact schema: "
             @"{\"cues\":[{\"at\":0,\"shape\":\"fan\",\"motion\":\"sweep\",\"palette\":\"ice\",\"power\":0.8,\"spread\":0.8,\"layers\":5,\"beams\":18,\"tilt\":0.1,\"depth\":0.8}]}. "
             @"Create 8 to 12 cues spanning from 0 seconds through the final 10 seconds. "
             @"Each cue changes the physical-looking stage formation. Allowed shapes: fan, crossed_fans, tunnel, starburst, canopy, diamond, wave. "
             @"Allowed motions: sweep, pan, rotate, pulse, scan, ripple, fade. "
             @"Allowed palettes: ice, blue, violet, magenta, red, amber, green, white. "
             @"Power must be between 0.25 and 1.0. For every cue also invent distinct geometric parameters: spread 0.35-1.0, layers 2-8, beams 6-24, tilt -0.45 to 0.45, depth 0.35-0.95. "
             @"Use authentic large concert laser design: symmetrical aerial fans, intersecting beam arrays, layered perspective tunnels, "
             @"wide starbursts, overhead canopies and geometric beam lattices. "
             @"Vary the formations and pacing across intro, verses, builds, drops, breakdowns and outro. "
             @"Reserve the strongest, densest formations for the biggest musical moments. "
             @"Times must increase, start at 0, stay within the song duration, and avoid adjacent duplicate shapes. "
             @"Do not include markdown, commentary, or fields other than cues.",
            safeTitle, safeArtist, safeDuration, isfinite(estimatedBPM) ? estimatedBPM : 120.0];
        NSString *raw = SGNOVAEngineGenerate(prompt, 420);
        NSDictionary *plan = SGRLaserPlanFromAIText(raw, safeDuration);
        if (!plan) return;
        NSMutableDictionary *stored = [plan mutableCopy];
        stored[@"saved"] = [NSDate date];
        SGRLaserStorePlan(stored, trackURI);
        dispatch_async(dispatch_get_main_queue(), ^{ completion(stored); });
    });
}

NSDictionary *SGRLaserChoreographyCueAtPosition(NSDictionary *plan,
                                                 NSTimeInterval position,
                                                 NSUInteger *cueIndex) {
    NSArray *cues = [plan[@"cues"] isKindOfClass:NSArray.class] ? plan[@"cues"] : nil;
    if (!cues.count) return nil;
    NSTimeInterval safePosition = isfinite(position) ? MAX(0, position) : 0;
    NSUInteger selected = 0;
    for (NSUInteger i = 1; i < cues.count; i++) {
        if ([cues[i][@"at"] doubleValue] > safePosition) break;
        selected = i;
    }
    if (cueIndex) *cueIndex = selected;
    return cues[selected];
}
