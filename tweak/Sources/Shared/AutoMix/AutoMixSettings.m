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
        SGSection(@"MIX ENGINE", @[enabled, style, length]),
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
