#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "PlayerEffects.h"

NSNotificationName const SGPlayerEffectsDidChangeNotification = @"spotifyglass.taurus.playerEffects.didChange";

static void SGPlayerEffectsPostChange(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGPlayerEffectsDidChangeNotification object:nil];
}

static BOOL SGPlayerEffectsBool(NSString *key, BOOL fallback) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value boolValue] : fallback;
}

static double SGPlayerEffectsNumber(NSString *key, double fallback) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:key];
    return value ? [value doubleValue] : fallback;
}

NSString *SGPlayerEffectsSummary(void) {
    if (!SGPlayerEffectsBool(SGPlayerEffectsEnabledKey, NO)) return @"Off";
    NSArray<NSString *> *environments = @[@"Deep Space", @"Wormhole", @"Supernova", @"Cosmic Arena"];
    NSInteger index = SGInt(SGPlayerEffectsEnvironmentKey, 0);
    NSString *environment = (index >= 0 && index < (NSInteger)environments.count) ? environments[(NSUInteger)index] : environments[0];
    return [NSString stringWithFormat:@"On · %@", environment];
}

UIViewController *SGPlayerEffectsSettingsPage(void) {
    UIColor *blue = [UIColor colorWithRed:0.18 green:0.52 blue:0.98 alpha:1.0];
    UIColor *violet = [UIColor colorWithRed:0.55 green:0.30 blue:0.98 alpha:1.0];
    UIColor *cyan = [UIColor colorWithRed:0.12 green:0.78 blue:0.88 alpha:1.0];

    SGModRow *master = SGOptionRow(@"Player Effects", @"Launch the immersive, audio-reactive 3D environment in the expanded player.", SGPlayerEffectsEnabledKey);
    master.symbol = @"sparkles";
    master.color = blue;
    master.glows = YES;
    master.changed = ^(BOOL on) { SGPlayerEffectsPostChange(); };

    SGModRow *environment = SGChoiceRow(@"3D environment", @"Choose the world surrounding your music.", SGPlayerEffectsEnvironmentKey,
        @[@"Deep Space", @"Wormhole", @"Supernova", @"Cosmic Arena"], 0);
    environment.choiceNotes = @[
        @"A deep starfield with distant nebula clouds and drifting light",
        @"A fast-moving tunnel with concentric depth rings",
        @"Expanding energy waves and radiant cosmic bursts",
        @"A huge event-stage atmosphere with sweeping orbital lights"
    ];
    environment.chosen = ^(NSInteger index) { SGPlayerEffectsPostChange(); };
    environment.symbol = @"globe.americas.fill";
    environment.color = violet;

    SGModRow *intensity = SGSliderRow(@"Bass reaction", @"How strongly the world responds to low frequencies and drops.", 0.25, 2.0, 0.05,
        ^double { return SGPlayerEffectsNumber(SGPlayerEffectsIntensityKey, 1.0); },
        ^(double value) { [NSUserDefaults.standardUserDefaults setDouble:value forKey:SGPlayerEffectsIntensityKey]; SGPlayerEffectsPostChange(); },
        ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value * 100.0]; });
    intensity.symbol = @"waveform.path";
    intensity.color = blue;

    SGModRow *camera = SGSwitchRow(@"Camera movement", @"Bass-driven push-ins, drift, and impact shake.", SGPlayerEffectsCameraKey);
    camera.defaultOn = YES;
    camera.changed = ^(BOOL on) { SGPlayerEffectsPostChange(); };
    camera.symbol = @"view.3d";
    camera.color = cyan;

    SGModRow *particles = SGSwitchRow(@"Particle field", @"Stars, floating dust, and depth particles.", SGPlayerEffectsParticlesKey);
    particles.defaultOn = YES;
    particles.changed = ^(BOOL on) { SGPlayerEffectsPostChange(); };
    particles.symbol = @"sparkles";
    particles.color = violet;

    SGModRow *impacts = SGSwitchRow(@"Bass impacts", @"Expanding shockwaves on strong bass hits.", SGPlayerEffectsImpactsKey);
    impacts.defaultOn = YES;
    impacts.changed = ^(BOOL on) { SGPlayerEffectsPostChange(); };
    impacts.symbol = @"circle.hexagongrid.fill";
    impacts.color = blue;

    SGModRow *lighting = SGSwitchRow(@"Reactive lighting", @"Nebula glow and scene lighting follow the song's energy.", SGPlayerEffectsLightingKey);
    lighting.defaultOn = YES;
    lighting.changed = ^(BOOL on) { SGPlayerEffectsPostChange(); };
    lighting.symbol = @"light.beacon.max.fill";
    lighting.color = cyan;

    SGModRow *quality = SGChoiceRow(@"Render quality", @"Balance detail and frame rate.", SGPlayerEffectsQualityKey,
        @[@"Performance", @"Balanced", @"Ultra"], 1);
    quality.choiceNotes = @[
        @"Fewer particles and lighter animation for cooler, steadier playback",
        @"Detailed space with a balanced frame budget",
        @"Maximum particle density and richer scene detail"
    ];
    quality.chosen = ^(NSInteger index) { SGPlayerEffectsPostChange(); };
    quality.symbol = @"dial.high";
    quality.color = violet;

    SGModRow *reset = SGActionRow(@"Reset Player Effects", @"Restore the recommended visual settings.", ^{
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        [defaults setInteger:0 forKey:SGPlayerEffectsEnvironmentKey];
        [defaults setDouble:1.0 forKey:SGPlayerEffectsIntensityKey];
        [defaults setBool:YES forKey:SGPlayerEffectsCameraKey];
        [defaults setBool:YES forKey:SGPlayerEffectsParticlesKey];
        [defaults setBool:YES forKey:SGPlayerEffectsImpactsKey];
        [defaults setBool:YES forKey:SGPlayerEffectsLightingKey];
        [defaults setInteger:1 forKey:SGPlayerEffectsQualityKey];
        SGPlayerEffectsPostChange();
    });
    reset.symbol = @"arrow.counterclockwise";
    reset.color = [UIColor secondaryLabelColor];

    SGModPage *page = [[SGModPage alloc] initWithTitle:@"Player Effects"
        intro:@"IMMERSIVE AUDIO ENVIRONMENT\nTurn your player into a living 3D space. Bass moves the camera, drops send shockwaves through the scene, and the atmosphere reacts to the music in real time."
        sections:@[
            SGNotedSection(@"EXPERIENCE", @[master, environment, intensity],
                @"Player Effects is its own visual engine. It does not replace NOVA AI Concert or change your selected player background."),
            SGSection(@"MOTION & ATMOSPHERE", @[camera, particles, impacts, lighting]),
            SGNotedSection(@"PERFORMANCE", @[quality, reset],
                @"Reduce Motion and Low Power Mode automatically lower animation work. Render quality is capped to the device's real display resolution.")
        ]
        footer:@"PLAYER EFFECTS  ·  TAURUS 2"];
    return page;
}
