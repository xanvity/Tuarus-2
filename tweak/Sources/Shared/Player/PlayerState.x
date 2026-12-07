
#import <objc/runtime.h>
#import <objc/message.h>
#import "Core/SGCore.h"
#import "PlayerState.h"
#import "Shared/LocalFiles/LocalFiles.h"

NSString *SGURIString(id uri) {
    if ([uri isKindOfClass:NSString.class]) return uri;
    if ([uri isKindOfClass:NSURL.class]) return ((NSURL *)uri).absoluteString;
    return nil;
}

static NSHashTable<id> *sg_stateObservers;
static SPTPlayerState *sg_playerState;
static NSString *sg_stateKey;
static __weak id sg_activePlayer;
static BOOL sg_platformReported = NO;
static NSString *sg_lastStateSource = @"No state received";
static CFTimeInterval sg_lastStateReportTime = 0;

static void capturePlayer(id candidate) {
    if (!candidate || candidate == NSNull.null) return;
    if ([candidate respondsToSelector:@selector(pause:)] ||
        [candidate respondsToSelector:@selector(resume:)] ||
        [candidate respondsToSelector:@selector(skipToNextTrack)] ||
        [candidate respondsToSelector:@selector(skipToNextTrackWithOptions:)] ||
        [candidate respondsToSelector:@selector(skipToPreviousTrackWithOptions:)] ||
        [candidate respondsToSelector:@selector(addPlayerObserver:)]) {
        sg_activePlayer = candidate;
    }
}

id SGLandscapeRegisteredPlayer(void) {
    return sg_activePlayer;
}

void SGAddPlayerStateObserver(id observer) {
    if (!observer) return;
    if (!sg_stateObservers) sg_stateObservers = [NSHashTable weakObjectsHashTable];
    [sg_stateObservers addObject:observer];
}

SPTPlayerState *SGPlayerState(void) {
    return sg_playerState;
}

NSString *SGPlayerStateSourceDiagnostics(void) {
    SPTPlayerState *state = sg_playerState;
    return [NSString stringWithFormat:@"source=%@ age=%.2fs object=%p", sg_lastStateSource ?: @"unknown",
            sg_lastStateReportTime > 0 ? MAX(0, NSProcessInfo.processInfo.systemUptime - sg_lastStateReportTime) : -1.0, state];
}

static NSString *safeTrackUID(id track) {
    if (!track || track == NSNull.null) return @"";
    if (![track respondsToSelector:@selector(UID)]) return @"";
    id (*uidMsg)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id raw = uidMsg(track, @selector(UID));
    return [raw isKindOfClass:NSString.class] ? (NSString *)raw : @"";
}

static NSString *safeMetadataString(NSDictionary *metadata, NSString *key) {
    id value = metadata[key];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

// Include edited metadata so metadata-only changes are visible to observers.
static NSString *keyOf(SPTPlayerState *state) {
    SPTPlayerOptions *options =
        [state respondsToSelector:@selector(options)] ? state.options : nil;

    BOOL shuffling =
        [options respondsToSelector:@selector(shufflingContext)] &&
        options.shufflingContext;

    NSDictionary *metadata =
        [state.track.metadata isKindOfClass:NSDictionary.class]
            ? state.track.metadata : nil;

    NSString *canvas = safeMetadataString(metadata, @"canvas.url");
    NSString *kind = safeMetadataString(metadata, @"canvas.type");

    NSString *title = safeMetadataString(metadata, @"title");
    NSString *artist = safeMetadataString(metadata, @"artist_name");
    NSString *album = safeMetadataString(metadata, @"album_title");

    NSString *uid = safeTrackUID(state.track);

    return [NSString stringWithFormat:@"%@|%@|%@|%d%d%d%d|%@|%@|%@|%@|%@",
            SGURIString(state.track.URI) ?: @"",
            uid,
            SGURIString(state.contextURI) ?: @"",
            state.isPaused,
            state.isPlaying,
            [state respondsToSelector:@selector(isLoading)] && state.isLoading,
            shuffling,
            canvas,
            kind,
            title,
            artist,
            album];
}

static void publish(SPTPlayerState *state) {
    if (!state) return;

    NSString *key = keyOf(state);
    BOOL changed = ![key isEqualToString:sg_stateKey];

    sg_playerState = state;

    if (!changed) return;

    sg_stateKey = key;

    for (id observer in sg_stateObservers.allObjects) {
        if ([observer respondsToSelector:@selector(playerStateDidChange:)]) {
            [observer playerStateDidChange:state];
        }
    }
}

static void refreshStateAfterEdit(NSNotification *note) {
    dispatch_block_t apply = ^{
        SPTPlayerState *state = sg_playerState;
        if (!state || !state.track) return;

        NSString *currentURI = SGURIString(state.track.URI);

        NSDictionary *metadata =
            [state.track.metadata isKindOfClass:NSDictionary.class]
                ? state.track.metadata : nil;

        NSString *currentAlbum =
            safeMetadataString(metadata, @"album_uri");

        NSString *editedURI =
            [note.object isKindOfClass:NSString.class]
                ? (NSString *)note.object : nil;

        NSString *editedAlbum =
            [note.userInfo[@"albumURI"] isKindOfClass:NSString.class]
                ? note.userInfo[@"albumURI"] : nil;

        BOOL sameTrack =
            editedURI.length &&
            [editedURI isEqualToString:currentURI];

        BOOL sameAlbum =
            editedAlbum.length &&
            [editedAlbum isEqualToString:currentAlbum];

        if (!sameTrack && !sameAlbum) return;

        // Re-read the current track's metadata after the edit was saved.
        // keyOf() now sees the updated title, artist and album.
        publish(state);
    };

    if (NSThread.isMainThread) {
        apply();
    } else {
        dispatch_async(dispatch_get_main_queue(), apply);
    }
}

static void report(id state, BOOL platform) {
    if (![state isKindOfClass:objc_getClass("SPTPlayerState")]) return;

    dispatch_block_t apply = ^{
        SPTPlayerState *typed = (SPTPlayerState *)state;
        sg_lastStateSource = platform ? @"Spotify platform stateDidChange:" : @"SPTEsperantoPlayer observer";
        sg_lastStateReportTime = NSProcessInfo.processInfo.systemUptime;
        BOOL hasTrack = SGURIString(typed.track.URI).length > 0;

        if (platform) {
            if (hasTrack) {
                sg_platformReported = YES;
            }
            publish(typed);
        } else {
            if (!sg_platformReported ||
                !hasTrack ||
                !SGURIString(sg_playerState.track.URI).length) {
                publish(typed);
            }
        }
    };

    if (NSThread.isMainThread) apply();
    else dispatch_async(dispatch_get_main_queue(), apply);
}

@interface SGPlayerObserver : NSObject
@end

@implementation SGPlayerObserver

- (void)player:(id)player stateDidChange:(id)state {
    capturePlayer(player);
    report(state, NO);
}

@end

static SGPlayerObserver *sg_ownObserver;

%hook _TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation

- (void)player:(id)player stateDidChange:(id)state {
    %orig;

    capturePlayer(player);

    if ([player respondsToSelector:@selector(player)]) {
        capturePlayer([player valueForKey:@"player"]);
    }

    report(state, YES);
}

%end

%hook SPTEsperantoPlayer

- (void)addPlayerObserver:(id)observer {
    %orig;

    id player = self;
    capturePlayer(player);

    static dispatch_once_t once;

    dispatch_once(&once, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_ownObserver = [SGPlayerObserver new];

            [(id)player addPlayerObserver:sg_ownObserver];

            id state = nil;

            if ([player respondsToSelector:@selector(state)]) {
                id (*stateMsg)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
                state = stateMsg(player, @selector(state));
            }

            if (state) report(state, NO);
        });
    });
}

%end

%ctor {
    %init;

    [NSNotificationCenter.defaultCenter
        addObserverForName:SGLocalFileEditsDidChangeNotification
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *note) {
        refreshStateAfterEdit(note);
    }];

    SGRequireClasses(@[
        @"_TtC23NowPlaying_PlatformImpl28StatefulPlayerImplementation",
        @"SPTEsperantoPlayer",
        @"SPTPlayerState"
    ]);
}
