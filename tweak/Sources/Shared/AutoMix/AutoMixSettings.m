#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "AutoMix.h"

static SGModRow *contextRow(NSString *title, NSString *key) {
    SGModRow *row = SGSwitchRow(title, nil, key);
    if (![key isEqualToString:SGKeyAutoMixAvoidRepeats]) row.waitsOn = SGKeyAutoMix;
    row.changed = ^(BOOL on) { SGAutoMixSettingsChanged(); };
    return row;
}

static NSString *configLines(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *file = [[caches URLByAppendingPathComponent:@"spoti.pw/AdBlock" isDirectory:YES] URLByAppendingPathComponent:@"live-config.txt"];
    NSString *text = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
    if (!text.length) return @"No config recorded yet: Spoof Premium off, or nothing fetched this launch.";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *lower = line.lowercaseString;
        if (![lower containsString:@"crossfade"] && ![lower containsString:@"automix"] && ![lower containsString:@"gapless"]) continue;
        [lines addObject:line];
    }
    return lines.count ? [lines componentsJoinedByString:@"\n"] : @"The config says nothing about crossfade or automix.";
}


static NSString *const kAutoMixPresetsKey = @"spotifyglass.automix.savedMixPresets";

static NSArray<NSDictionary *> *savedMixPresets(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:kAutoMixPresetsKey];
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *valid = [NSMutableArray array];
    for (id item in (NSArray *)value) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *name = item[@"name"];
        NSNumber *style = item[@"style"], *length = item[@"length"];
        if (![name isKindOfClass:NSString.class] || !name.length ||
            ![style isKindOfClass:NSNumber.class] || ![length isKindOfClass:NSNumber.class]) continue;
        [valid addObject:@{@"name": name, @"style": @([style integerValue] == 0 ? 0 : 1),
                           @"length": @(MAX(1, MIN(12, [length integerValue])))}];
    }
    return valid;
}

static void storeMixPreset(NSString *name) {
    NSString *clean = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) return;
    NSMutableArray *presets = [savedMixPresets() mutableCopy];
    NSIndexSet *duplicates = [presets indexesOfObjectsPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
        return [item[@"name"] caseInsensitiveCompare:clean] == NSOrderedSame;
    }];
    [presets removeObjectsAtIndexes:duplicates];
    [presets addObject:@{@"name": [clean copy], @"style": @(SGInt(SGKeyAutoMixStyle, 0)),
                         @"length": @(SGAutoMixBlendSeconds())}];
    if (presets.count > 20) [presets removeObjectAtIndex:0];
    [NSUserDefaults.standardUserDefaults setObject:presets forKey:kAutoMixPresetsKey];
}

UIViewController *SGAutoMixSettingsPage(void) {
    SGModRow *enabled = SGSwitchRow(@"Taurus AutoMix", @"Use Taurus-managed transitions; Spotify's native AutoMix stays off", SGKeyAutoMix);
    enabled.changed = ^(BOOL on) {
        SGAutoMixSettingsChanged();
        if (!on) return;

        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                       message:nil
                                                                preferredStyle:UIAlertControllerStyleAlert];
        NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"TAURUS AUTO MIX"
                                                                                   attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:18 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithRed:0.20 green:0.88 blue:0.56 alpha:1.0]
        }];
        NSMutableAttributedString *message = [[NSMutableAttributedString alloc] initWithString:@"Taurus AutoMix is enabled.\n\nSpotify needs one restart to load the new playback hooks and turn off its normal Mix engine. Spotify will close when you accept; reopen it to start using Taurus AutoMix."
                                                                                     attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightRegular],
            NSForegroundColorAttributeName: UIColor.secondaryLabelColor
        }];
        [alert setValue:title forKey:@"attributedTitle"];
        [alert setValue:message forKey:@"attributedMessage"];
        alert.view.tintColor = [UIColor colorWithRed:0.20 green:0.88 blue:0.56 alpha:1.0];
        [alert addAction:[UIAlertAction actionWithTitle:@"Not Now" style:UIAlertActionStyleCancel handler:nil]];
        UIAlertAction *restart = [UIAlertAction actionWithTitle:@"Accept & Restart" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            SGRestartSpotify();
        }];
        [alert addAction:restart];
        alert.preferredAction = restart;
        [top presentViewController:alert animated:YES completion:nil];
    };

    SGModRow *style = SGChoiceRow(@"Transition engine", nil, SGKeyAutoMixStyle, @[@"Smart blend", @"Clean crossfade"], 0);
    style.choiceNotes = @[
        @"Use track-aware Taurus timing when transition metadata is available, then fall back to your configured duration.",
        @"Use your configured crossfade duration consistently."
    ];
    style.choiceFooter = @"Taurus keeps Spotify's native AutoMix disabled and manages the crossfade duration for eligible playback.";
    style.waitsOn = SGKeyAutoMix;
    style.chosen = ^(NSInteger index) { SGAutoMixSettingsChanged(); };

    SGModRow *length = SGSliderRow(@"Fallback transition", @"Duration used when a native Spotify transition is unavailable",
                                   1, 12, 1, ^double { return SGAutoMixBlendSeconds(); }, ^(double value) {
        SGSetInt(SGKeyAutoMixLength, (NSInteger)llround(value));
        SGAutoMixSettingsChanged();
    }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f sec", value]; });
    length.waitsOn = SGKeyAutoMix;


    NSArray<NSDictionary *> *initialPresets = savedMixPresets();
    NSMutableArray<NSString *> *presetNames = [NSMutableArray arrayWithObject:@"Choose a saved mix"];
    for (NSDictionary *preset in initialPresets) [presetNames addObject:preset[@"name"]];
    SGModRow *presets = SGMenuRow(@"Saved mix presets", presetNames, ^NSString *{
        return @"Select a saved mix";
    }, ^(NSInteger index) {
        NSArray<NSDictionary *> *current = savedMixPresets();
        if (index <= 0 || index > (NSInteger)current.count) return;
        NSDictionary *preset = current[(NSUInteger)index - 1];
        SGSetInt(SGKeyAutoMixStyle, [preset[@"style"] integerValue]);
        SGSetInt(SGKeyAutoMixLength, [preset[@"length"] integerValue]);
        SGAutoMixSettingsChanged();
    });
    presets.waitsOn = SGKeyAutoMix;

    SGModRow *savePreset = SGActionRow(@"Save current mix", @"Save the transition engine and fallback duration as a reusable preset", ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Save mix preset"
                                                                       message:@"Give this transition setup a name."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"My mix";
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
            field.autocapitalizationType = UITextAutocapitalizationTypeWords;
            field.returnKeyType = UIReturnKeyDone;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            storeMixPreset(alert.textFields.firstObject.text ?: @"");
            SGAutoMixSettingsChanged();
        }]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    savePreset.waitsOn = SGKeyAutoMix;

    SGModRow *status = SGStatRow(@"Playback status", ^NSString *{ return SGAutoMixStatus(); });
    status.refreshOn = SGAutoMixStatusDidChangeNotification;
    SGModRow *last = SGStatRow(@"Last transition", ^NSString *{
        return SGAutoMixLastTransition() ?: @"No track change recorded this launch";
    });
    last.refreshOn = SGAutoMixStatusDidChangeNotification;

    SGModRow *apply = SGActionRow(@"Apply to current playlist", @"Apply the selected engine and fallback duration to active playback", ^{
        BOOL applied = SGAutoMixApplyCurrentPlayback();
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:applied ? @"Mix settings applied" : @"Mix is waiting"
                                                                      message:applied ? @"Your selected transition engine is active for eligible playback. Spotify's native editor remains responsible for its per-track mix curves." : SGAutoMixStatus()
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    apply.waitsOn = SGKeyAutoMix;

    SGModRow *preview = SGActionRow(@"Audition next transition", @"Jump to the final 15 seconds of the current track", ^{
        BOOL started = SGAutoMixPreviewTransition();
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:started ? @"Transition audition started" : @"Can't audition yet"
                                                                      message:started ? @"Listen for the queued track to enter during the ending. For a clear comparison, choose Clean crossfade and a 12-second fallback." : @"Start an eligible playlist or album with another track queued. The current track must be longer than 15 seconds."
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    preview.waitsOn = SGKeyAutoMix;

    SGModRow *details = SGStatActionRow(@"Transition diagnostics", @"Inspect the metadata and playback plan Spotify supplied", nil, ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Transition diagnostics"
                                                                      message:SGAutoMixTransitionDetails() preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    SGModRow *config = SGStatActionRow(@"Spotify playback configuration", @"Inspect the crossfade and AutoMix flags received from Spotify", nil, ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Spotify playback configuration"
                                                                      message:configLines() preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });

    return [[SGModPage alloc] initWithTitle:@"Mix Studio"
                                      intro:@"Taurus manages crossfades for eligible playback. While Taurus AutoMix is enabled, Spotify's native AutoMix engine is forced off; Taurus uses available transition metadata and your configured fallback duration instead."
                                   sections:@[
        SGSection(@"MIX ENGINE", @[enabled, style, length, presets, savePreset]),
        SGNotedSection(@"PLAYBACK SOURCES", @[
            contextRow(@"Playlists", SGKeyAutoMixPlaylists),
            contextRow(@"Albums", SGKeyAutoMixAlbums),
            contextRow(@"Liked Songs", SGKeyAutoMixLikedSongs),
            contextRow(@"Artists and radio", SGKeyAutoMixRadio),
            contextRow(@"Queued songs", SGKeyAutoMixQueue),
            contextRow(@"Autoplay", SGKeyAutoMixAutoplay),
            contextRow(@"Smart Shuffle · avoid repeats", SGKeyAutoMixAvoidRepeats),
        ], @"These switches control where Taurus AutoMix applies. Podcasts, audiobooks, local files and ads remain untouched."),
        SGSection(@"AUDITION", @[apply, preview]),
        SGSection(@"LIVE STATUS", @[status, last, details, config]),
    ] footer:@"Spotify's native AutoMix stays disabled while Taurus AutoMix is on. Taurus applies the selected crossfade duration to eligible playback; no synthetic waveform, BPM, key or per-track effect data is generated. Restart Spotify after enabling AutoMix. Changes to playback-source options apply to subsequent playback contexts."];
}
