#import <AVFoundation/AVFoundation.h>
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import "Core/SGCore.h"
#import "GameMode.h"
#import "Shared/Player/SpeedPitch.h"

// Game Mode only adjusts Spotify's own audio-session request. It cannot control
// another process or prevent iOS from granting a game exclusive audio focus.
static AVAudioSessionCategory sgGameModeCategory;
static AVAudioSessionMode sgGameModeMode;
static AVAudioSessionCategoryOptions sgGameModeOriginalOptions;
static BOOL sgGameModeHasOriginalOptions;
static BOOL sgGameModeApplying;

static AVAudioSessionCategoryOptions sgGameModeOptions(AVAudioSessionCategoryOptions options) {
    if (!SGGameModeEnabled()) return options;
    return (options | AVAudioSessionCategoryOptionMixWithOthers) & ~AVAudioSessionCategoryOptionDuckOthers;
}

static void sgGameModeEnsureRemoteCommands(void) {
    if (!SGGameModeEnabled()) return;
    MPRemoteCommandCenter *rcc = MPRemoteCommandCenter.sharedCommandCenter;
    rcc.playCommand.enabled = YES;
    rcc.pauseCommand.enabled = YES;
    rcc.togglePlayPauseCommand.enabled = YES;
    rcc.nextTrackCommand.enabled = YES;
    rcc.previousTrackCommand.enabled = YES;
}

static void sgGameModeRefreshNowPlayingInfo(void) {
    if (!SGGameModeEnabled()) return;
    MPNowPlayingInfoCenter *center = MPNowPlayingInfoCenter.defaultCenter;
    NSMutableDictionary *info = [center.nowPlayingInfo mutableCopy];
    if (!info.count) return;
    if (!info[MPNowPlayingInfoPropertyPlaybackRate]) {
        double activeSpeed = SGPlayerSpeed();
        info[MPNowPlayingInfoPropertyPlaybackRate] = @(activeSpeed > 0 ? activeSpeed : 1.0);
    }
    center.nowPlayingInfo = info;
}

static void sgGameModeApplySession(AVAudioSession *session) {
    if (!sgGameModeHasOriginalOptions || !session) return;
    sgGameModeApplying = YES;
    [session setCategory:sgGameModeCategory
                    mode:sgGameModeMode
                 options:sgGameModeOptions(sgGameModeOriginalOptions)
                   error:nil];
    [session setActive:YES
           withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                 error:nil];
    sgGameModeApplying = NO;
    sgGameModeEnsureRemoteCommands();
    sgGameModeRefreshNowPlayingInfo();
}

void SGGameModeSettingsChanged(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGGameModeSettingsChanged(); });
        return;
    }
    sgGameModeApplySession(AVAudioSession.sharedInstance);
}

%hook AVAudioSession
- (BOOL)setCategory:(AVAudioSessionCategory)category
               mode:(AVAudioSessionMode)mode
            options:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError {
    if (!sgGameModeApplying) {
        sgGameModeCategory = category;
        sgGameModeMode = mode;
        sgGameModeOriginalOptions = options;
        sgGameModeHasOriginalOptions = YES;
    }
    BOOL ok = %orig(category, mode, sgGameModeOptions(options), outError);
    if (ok && SGGameModeEnabled() && !sgGameModeApplying) {
        sgGameModeEnsureRemoteCommands();
        sgGameModeRefreshNowPlayingInfo();
    }
    return ok;
}

- (BOOL)setCategory:(AVAudioSessionCategory)category
        withOptions:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError {
    if (!sgGameModeApplying) {
        sgGameModeCategory = category;
        sgGameModeMode = self.mode;
        sgGameModeOriginalOptions = options;
        sgGameModeHasOriginalOptions = YES;
    }
    BOOL ok = %orig(category, sgGameModeOptions(options), outError);
    if (ok && SGGameModeEnabled() && !sgGameModeApplying) {
        sgGameModeEnsureRemoteCommands();
        sgGameModeRefreshNowPlayingInfo();
    }
    return ok;
}

- (BOOL)setActive:(BOOL)active
      withOptions:(AVAudioSessionSetActiveOptions)options
            error:(NSError **)outError {
    if (SGGameModeEnabled() && !active && !sgGameModeApplying) {
        // Keep remote controls responsive when another app (e.g. Roblox) attempts deactivation.
        sgGameModeEnsureRemoteCommands();
        return YES;
    }
    BOOL ok = %orig(active, options, outError);
    if (ok && active && SGGameModeEnabled()) {
        sgGameModeEnsureRemoteCommands();
        sgGameModeRefreshNowPlayingInfo();
    }
    return ok;
}
%end

%ctor {
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:AVAudioSessionInterruptionNotification
                                                  object:nil
                                                   queue:[NSOperationQueue mainQueue]
                                              usingBlock:^(NSNotification *note) {
        if (!SGGameModeEnabled()) return;
        NSNumber *typeNum = note.userInfo[AVAudioSessionInterruptionTypeKey];
        if (typeNum.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded) {
            sgGameModeApplySession(AVAudioSession.sharedInstance);
        } else {
            sgGameModeEnsureRemoteCommands();
        }
    }];
    SGLog(@"game mode: audio mixing and control center remote commands ready");
}
