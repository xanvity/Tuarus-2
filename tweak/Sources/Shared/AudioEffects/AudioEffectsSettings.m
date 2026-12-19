#import <AVFAudio/AVFAudio.h>
#import "Core/SGCore.h"
#import "AudioEffects.h"
#import "AudioEffectsApply.h"

const double SGDSPEqualizerFrequencies[15] = {25, 40, 63, 100, 160, 250, 400, 630, 1000, 1600, 2500, 4000, 6300, 10000, 16000};
const double SGDSPEqualizerGainLimit = 12;
const double SGDSPCompanderFrequencies[7] = {95, 200, 400, 800, 1600, 3400, 7500};
const double SGDSPCompanderGainLimit = 1;

static NSUserDefaults *store(void);
static NSString *const kDSPOutputBalancesKey = @"spotifyglass.dsp.outputBalances";

static NSString *currentOutputRouteIdentifier(void) {
    NSArray<AVAudioSessionPortDescription *> *outputs = AVAudioSession.sharedInstance.currentRoute.outputs;
    NSMutableArray<NSString *> *identifiers = [NSMutableArray arrayWithCapacity:outputs.count];
    for (AVAudioSessionPortDescription *output in outputs) {
        NSString *identifier = output.portUID.length ? output.portUID : output.portType;
        if (identifier.length) [identifiers addObject:identifier];
    }
    [identifiers sortUsingSelector:@selector(compare:)];
    return identifiers.count ? [identifiers componentsJoinedByString:@"|"] : @"no-output";
}

#pragma mark - the keys

typedef struct {
    NSString *__unsafe_unretained key;
    SGDSPRange range;
} SGDSPNumberKey;

static const SGDSPNumberKey kNumbers[] = {
    {SGKeyDSPPostGain,          {-12, 12, 0, 0.5}},
    {SGKeyDSPLimiterThreshold,  {-24, 0, -0.3, 0.1}},
    {SGKeyDSPBalance,            {-100, 100, 0, 1}},
    {SGKeyDSPLimiterRelease,    {10, 500, 100, 5}},
    {SGKeyDSPCompanderTime,     {0.05, 0.5, 0.2, 0.01}},
    {SGKeyDSPBassGain,          {1, 15, 6, 0.5}},
    {SGKeyDSPConvolverMode,     {0, 2, 0, 1}},
    {SGKeyDSPReverbPreset,      {0, 8, 5, 1}},
    {SGKeyDSPReverbAmount,      {0, 100, 35, 1}},
    {SGKeyDSP8DSpeed,           {0.05, 1.0, 0.18, 0.01}},
    {SGKeyDSP8DDepth,           {0.0, 1.0, 0.85, 0.01}},
    {SGKeyDSP8DPattern,         {0, 2, 0, 1}},
    {SGKeyDSPStereoWideLevel,   {0, 100, 60, 1}},
    {SGKeyDSPCrossfeedMode,     {0, 2, 2, 1}},
    {SGKeyDSPTubeDrive,         {0, 18, 4, 0.5}},
    {SGKeyDSPSpatialWidth,       {0, 100, 58, 1}},
    {SGKeyDSPSpatialDepth,       {0, 100, 32, 1}},
    {SGKeyDSPSpatialFocus,       {0, 100, 25, 1}},
    {SGKeyDSPSpatialProfile,     {0, 6, 0, 1}},
};

static NSDictionary<NSString *, NSString *> *stringDefaults(void) {
    static NSDictionary<NSString *, NSString *> *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{
            SGKeyDSPCompanderGains: @"0;0;0;0;0;0;0",
            SGKeyDSPEqualizerGains: @"0;0;0;0;0;0;0;0;0;0;0;0;0;0;0",
            SGKeyDSPGraphicEqNodes: @"GraphicEQ: 0.0 0.0;",
            SGKeyDSPConvolverFile: @"",
            SGKeyDSPDDCFile: @"",
            SGKeyDSPLiveprogFile: @"",
        };
    });
    return defaults;
}

static NSArray<NSString *> *effectSwitches(void) {
    return @[SGKeyDSPCompander, SGKeyDSPBass, SGKeyDSPEqualizer, SGKeyDSPGraphicEq, SGKeyDSPConvolver, SGKeyDSPDDC,
             SGKeyDSPLiveprog, SGKeyDSPReverb, SGKeyDSPStereoWide, SGKeyDSPCrossfeed, SGKeyDSPTube, SGKeyDSP8D, SGKeyDSPSpatial];
}

NSString *SGDSPEffectOf(NSString *key) {
    for (NSString *effect in effectSwitches()) {
        if ([key isEqualToString:effect] || [key hasPrefix:[effect stringByAppendingString:@"."]]) return effect;
    }
    return SGKeyDSP;
}

NSString *SGDSPOutputRouteSummary(void) {
    AVAudioSessionRouteDescription *route = AVAudioSession.sharedInstance.currentRoute;
    NSArray<AVAudioSessionPortDescription *> *outputs = route.outputs;
    if (!outputs.count) return @"No active output";

    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:outputs.count];
    for (AVAudioSessionPortDescription *output in outputs) {
        NSString *kind = @"Audio output";
        NSString *type = output.portType;
        if ([type isEqualToString:AVAudioSessionPortBluetoothA2DP] ||
            [type isEqualToString:AVAudioSessionPortBluetoothHFP] ||
            [type isEqualToString:AVAudioSessionPortBluetoothLE]) kind = @"Bluetooth";
        else if ([type isEqualToString:AVAudioSessionPortAirPlay]) kind = @"AirPlay";
        else if ([type isEqualToString:AVAudioSessionPortHeadphones]) kind = @"Wired headphones";
        else if ([type isEqualToString:AVAudioSessionPortBuiltInSpeaker] ||
                 [type isEqualToString:AVAudioSessionPortBuiltInReceiver]) kind = @"iPhone";
        else if ([type isEqualToString:AVAudioSessionPortHDMI] ||
                 [type isEqualToString:AVAudioSessionPortUSBAudio]) kind = @"External audio";
        NSString *name = output.portName.length ? output.portName : kind;
        NSString *label = [name caseInsensitiveCompare:kind] == NSOrderedSame ? kind : [NSString stringWithFormat:@"%@ · %@", kind, name];
        if (![parts containsObject:label]) [parts addObject:label];
    }
    return [parts componentsJoinedByString:@", "];
}

void SGDSPRefreshSpatialRouteProfile(void) {
    if ((NSInteger)lround(SGDSPNumber(SGKeyDSPSpatialProfile)) != 0) return;

    AVAudioSessionRouteDescription *route = AVAudioSession.sharedInstance.currentRoute;
    BOOL bluetooth = NO, airPlay = NO, external = NO;
    for (AVAudioSessionPortDescription *output in route.outputs) {
        NSString *type = output.portType;
        bluetooth |= [type isEqualToString:AVAudioSessionPortBluetoothA2DP] ||
                     [type isEqualToString:AVAudioSessionPortBluetoothHFP] ||
                     [type isEqualToString:AVAudioSessionPortBluetoothLE] ||
                     [type isEqualToString:AVAudioSessionPortHeadphones];
        airPlay |= [type isEqualToString:AVAudioSessionPortAirPlay];
        external |= [type isEqualToString:AVAudioSessionPortHDMI] ||
                    [type isEqualToString:AVAudioSessionPortUSBAudio];
    }

    NSUInteger profile = airPlay ? 6 : bluetooth ? 5 : external ? 2 : 1;
    static const double profiles[7][3] = {
        {58, 32, 25}, {58, 32, 25}, {72, 62, 12}, {42, 20, 78},
        {64, 42, 35}, {48, 22, 52}, {56, 28, 40}
    };
    [store() setDouble:profiles[profile][0] forKey:SGKeyDSPSpatialWidth];
    [store() setDouble:profiles[profile][1] forKey:SGKeyDSPSpatialDepth];
    [store() setDouble:profiles[profile][2] forKey:SGKeyDSPSpatialFocus];
    if (SGDSPSwitch(SGKeyDSPSpatial)) SGDSPApply(SGKeyDSPSpatial);
}

SGDSPRange SGDSPRangeFor(NSString *key) {
    for (size_t i = 0; i < sizeof kNumbers / sizeof *kNumbers; i++) {
        if ([kNumbers[i].key isEqualToString:key]) return kNumbers[i].range;
    }
    return (SGDSPRange){0, 1, 0, 0};
}

#pragma mark - reading and writing

static NSUserDefaults *store(void) {
    return NSUserDefaults.standardUserDefaults;
}

BOOL SGDSPSwitch(NSString *key) {
    return SGHidden(key);
}

void SGDSPSetSwitch(NSString *key, BOOL on) {
    if (on && [key isEqualToString:SGKeyDSPReverb] && SGDSPNumber(SGKeyDSPReverbAmount) == 0) {
        [store() setDouble:SGDSPRangeFor(SGKeyDSPReverbAmount).max forKey:SGKeyDSPReverbAmount];
    }
    SGSetEnabled(key, on);
    SGDSPApply(SGDSPEffectOf(key));
}

double SGDSPNumber(NSString *key) {
    SGDSPRange range = SGDSPRangeFor(key);
    if ([key isEqualToString:SGKeyDSPBalance]) {
        NSDictionary<NSString *, NSNumber *> *balances = [store() dictionaryForKey:kDSPOutputBalancesKey];
        id value = balances[currentOutputRouteIdentifier()];
        if (![value isKindOfClass:NSNumber.class]) return range.fallback;
        return MAX(range.min, MIN(range.max, [value doubleValue]));
    }
    id value = [store() objectForKey:key];
    if (![value isKindOfClass:NSNumber.class]) return range.fallback;
    return MAX(range.min, MIN(range.max, [value doubleValue]));
}

void SGDSPSetNumber(NSString *key, double value) {
    SGDSPRange range = SGDSPRangeFor(key);
    value = MAX(range.min, MIN(range.max, value));
    if ([key isEqualToString:SGKeyDSPBalance]) {
        NSMutableDictionary<NSString *, NSNumber *> *balances =
            [[store() dictionaryForKey:kDSPOutputBalancesKey] mutableCopy] ?: [NSMutableDictionary dictionary];
        balances[currentOutputRouteIdentifier()] = @(value);
        [store() setObject:[balances copy] forKey:kDSPOutputBalancesKey];
    } else {
        [store() setDouble:value forKey:key];
    }
    if ([key isEqualToString:SGKeyDSPSpatialProfile]) {
        static const double profiles[7][3] = {
            {58, 32, 25},
            {58, 32, 25},
            {72, 62, 12},
            {42, 20, 78},
            {64, 42, 35},
            {48, 22, 52},
            {56, 28, 40}
        };
        NSUInteger profile = (NSUInteger)lround(value);
        [store() setDouble:profiles[profile][0] forKey:SGKeyDSPSpatialWidth];
        [store() setDouble:profiles[profile][1] forKey:SGKeyDSPSpatialDepth];
        [store() setDouble:profiles[profile][2] forKey:SGKeyDSPSpatialFocus];
    }
    SGDSPApply(SGDSPEffectOf(key));
}

void SGDSPSetReverbAmount(double amount) {
    SGDSPRange range = SGDSPRangeFor(SGKeyDSPReverbAmount);
    amount = MAX(range.min, MIN(range.max, amount));
    [store() setDouble:amount forKey:SGKeyDSPReverbAmount];
    SGSetEnabled(SGKeyDSPReverb, amount > 0);
    if (amount > 0) SGSetEnabled(SGKeyDSP, YES);
    if (amount > 0) SGDSPApply(SGKeyDSP);
    SGDSPApply(SGKeyDSPReverb);
}

NSString *SGDSPString(NSString *key) {
    id value = [store() objectForKey:key];
    return [value isKindOfClass:NSString.class] ? value : (stringDefaults()[key] ?: @"");
}

void SGDSPSetString(NSString *key, NSString *value) {
    [store() setObject:value ?: @"" forKey:key];
    SGDSPApply(SGDSPEffectOf(key));
}

static NSUInteger gainCount(NSString *key) {
    return [key isEqualToString:SGKeyDSPCompanderGains] ? 7 : 15;
}

static double gainLimit(NSString *key) {
    return [key isEqualToString:SGKeyDSPCompanderGains] ? SGDSPCompanderGainLimit : SGDSPEqualizerGainLimit;
}

NSArray<NSNumber *> *SGDSPGains(NSString *key) {
    NSArray<NSString *> *parts = [SGDSPString(key) componentsSeparatedByString:@";"];
    NSUInteger count = gainCount(key);
    double limit = gainLimit(key);
    NSMutableArray<NSNumber *> *gains = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        double gain = i < parts.count ? parts[i].doubleValue : 0;
        [gains addObject:@(MAX(-limit, MIN(limit, gain)))];
    }
    return gains;
}

void SGDSPSetGains(NSString *key, NSArray<NSNumber *> *gains) {
    NSUInteger count = gainCount(key);
    double limit = gainLimit(key);
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) {
        double gain = i < gains.count ? gains[i].doubleValue : 0;
        [parts addObject:[NSString stringWithFormat:@"%.2f", MAX(-limit, MIN(limit, gain))]];
    }
    SGDSPSetString(key, [parts componentsJoinedByString:@";"]);
}

void SGDSPResetAll(void) {
    for (size_t i = 0; i < sizeof kNumbers / sizeof *kNumbers; i++) [store() removeObjectForKey:kNumbers[i].key];
    for (NSString *key in stringDefaults()) [store() removeObjectForKey:key];
    [store() removeObjectForKey:kDSPOutputBalancesKey];
    for (NSString *effect in effectSwitches()) [store() removeObjectForKey:effect];
    SGDSPApply(SGKeyDSP);
    for (NSString *effect in effectSwitches()) SGDSPApply(effect);
}

#pragma mark - lists

NSArray<NSString *> *SGDSPConvolverModeNames(void) {
    return @[@"Original", @"Trimmed", @"Minimum phase"];
}

NSArray<NSString *> *SGDSPCrossfeedModeNames(void) {
    return @[@"Jan Meier (650 Hz, 9.5 dB)", @"Chu Moy (700 Hz, 6 dB)", @"Default (700 Hz, 4.5 dB)"];
}

NSArray<NSString *> *SGDSPReverbPresetNames(void) {
    return @[@"Ambience", @"Small room", @"Medium room", @"Large room", @"Chamber", @"Plate", @"Small hall", @"Large hall", @"Cathedral"];
}

NSArray<NSString *> *SGDSPEqualizerPresetNames(void) {
    return @[@"Flat", @"Bass", @"Loudness", @"Treble", @"Vocal", @"Warm", @"Bright", @"Rock", @"Electronic", @"Acoustic",
             @"Classical", @"Podcast"];
}

NSArray<NSNumber *> *SGDSPEqualizerPreset(NSInteger index) {
    static const double presets[][15] = {
        {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0},
        {6, 6, 5, 4, 2, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0},
        {5, 5, 4, 2, 1, 0, 0, 0, 0, 0, 1, 2, 3, 4, 4},
        {0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 5},
        {-2, -2, -2, -1, -1, 0, 1, 2, 3, 3, 2, 1, 0, -1, -1},
        {2, 2, 2, 2, 1, 1, 0, 0, 0, -1, -1, -2, -2, -2, -2},
        {-1, -1, -1, 0, 0, 0, 0, 0, 1, 2, 3, 3, 3, 3, 3},
        {4, 4, 3, 1, -1, -2, -2, -1, 0, 1, 2, 3, 3, 3, 2},
        {5, 5, 4, 2, 0, -1, -2, -1, 0, 1, 1, 2, 3, 4, 4},
        {2, 2, 2, 1, 1, 0, 0, 1, 1, 2, 2, 2, 2, 1, 1},
        {3, 3, 2, 1, 0, 0, 0, 0, 0, 0, 0, 1, 2, 2, 3},
        {-6, -6, -4, -2, -1, 0, 1, 2, 2, 2, 1, 0, -1, -2, -3},
    };
    if (index < 0 || index >= (NSInteger)(sizeof presets / sizeof *presets)) return nil;
    NSMutableArray<NSNumber *> *gains = [NSMutableArray arrayWithCapacity:15];
    for (int i = 0; i < 15; i++) [gains addObject:@(presets[index][i])];
    return gains;
}
