#import <objc/runtime.h>
#import <objc/message.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGLastTrack.h"
#import "Shared/Player/SpeedPitch.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/LosslessSoulseek/LosslessSoulseek.h"
#import "Shared/SGRLocalCanvasStore.h"
#import "PlayerLocalCanvas.h"
#import "Player.h"
#import "SGRPlayerMenu.h"

// A sheet this soon after the ⋯'s tap is the player's.
static const NSTimeInterval kMenuAfterTap = 3;
static const NSTimeInterval kRowsWait = 4;
// The black behind the card; Spotify's dimming is 0.7, which is a sheet's and not a menu's.
static const CGFloat kDimming = 0; // Keep the player fully visible behind the menu.
// A sheet hidden as its presentation begins and still without a menu taken over by then is shown again.
static const NSTimeInterval kClaimWait = 1;
// How often the table is looked at while the card waits for Spotify's rows.
static const NSTimeInterval kRowsPoll = 0.05;
// The rows of the last menu, for the next one to open on.
static NSString *const kLastRowsKey = @"spotifyglass.redesign.player.menuRows";

// Whether the hooks are in, so the ⋯ is watched only when a menu can be taken over.
static BOOL sgr_menuOn;
static __weak UIView *sgr_moreButton;
static NSTimeInterval sgr_moreTappedAt;
static char kTakeoverKey, kWatchedKey, kDimmingKey, kMaskKey, kSavedMaskKey, kClaimKey, kTakenKey, kHiddenDimmingsKey;

#pragma mark - local canvas video picker

@interface SGRLocalCanvasPickerCoordinator : NSObject <UIDocumentPickerDelegate>
@property (nonatomic, copy) NSString *trackKey;
@end

static SGRLocalCanvasPickerCoordinator *sgr_activeCanvasPicker;

@implementation SGRLocalCanvasPickerCoordinator
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    #pragma unused(controller)
    NSURL *picked = urls.firstObject;
    NSString *key = self.trackKey;
    sgr_activeCanvasPicker = nil;
    if (!picked || !key.length) return;
    NSError *error = nil;
    BOOL saved = [[SGRLocalCanvasStore sharedStore] saveVideoFromURL:picked forTrackKey:key error:&error];
    if (saved) {
        SGLog(@"redesign player menu: saved local canvas video for key %@", key);
        SGRRefreshActiveLocalCanvas();
    } else {
        SGLog(@"redesign player menu: failed saving local canvas video (%@)", error.localizedDescription);
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    #pragma unused(controller)
    sgr_activeCanvasPicker = nil;
}
@end

static void SGRPresentLocalCanvasPicker(UIViewController *presenter, NSString *trackKey) {
    if (!presenter || !trackKey.length) return;
    UIDocumentPickerViewController *picker = nil;
    if (@available(iOS 14.0, *)) {
        picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeMovie, UTTypeVideo] asCopy:YES];
    } else {
        #pragma clang diagnostic push
        #pragma clang diagnostic ignored "-Wdeprecated-declarations"
        picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.movie", @"public.video"] inMode:UIDocumentPickerModeImport];
        #pragma clang diagnostic pop
    }
    SGRLocalCanvasPickerCoordinator *coordinator = [SGRLocalCanvasPickerCoordinator new];
    coordinator.trackKey = trackKey;
    sgr_activeCanvasPicker = coordinator;
    picker.delegate = coordinator;
    picker.allowsMultipleSelection = NO;
    [presenter presentViewController:picker animated:YES completion:nil];
}

static NSString *SGRLocalCanvasKeyForCurrentTrack(void) {
    SPTPlayerTrack *track = SGPlayerState().track;
    if (!track) return nil;
    NSString *uri = SGURIString(track.URI);
    NSDictionary *metadata = SGTrackOriginalMetadata(track) ?: ([track respondsToSelector:@selector(metadata)] ? track.metadata : nil);
    BOOL isLocal = SGLocalFileIs(uri) || [uri hasPrefix:@"spotify:local:"] || [uri hasPrefix:@"file://"] || (uri.length && ![uri hasPrefix:@"spotify:track:"] && ![uri hasPrefix:@"spotify:episode:"]);
    if (!isLocal && [metadata isKindOfClass:NSDictionary.class]) {
        NSString *localFlag = [metadata[@"is_local"] isKindOfClass:NSString.class] ? metadata[@"is_local"] : nil;
        if ([localFlag isEqualToString:@"true"] || [localFlag isEqualToString:@"1"]) {
            isLocal = YES;
        }
    }
    if (!isLocal) return nil;
    NSString *title = nil;
    if ([metadata isKindOfClass:NSDictionary.class] && [metadata[@"title"] isKindOfClass:NSString.class]) {
        title = metadata[@"title"];
    }
    if (!title.length && [track respondsToSelector:@selector(name)]) {
        id nameValue = ((id (*)(id, SEL))objc_msgSend)(track, @selector(name));
        if ([nameValue isKindOfClass:NSString.class]) title = nameValue;
    }
    NSString *artist = nil;
    if ([metadata isKindOfClass:NSDictionary.class] && [metadata[@"artist_name"] isKindOfClass:NSString.class]) {
        artist = metadata[@"artist_name"];
    } else if ([track respondsToSelector:@selector(artistName)]) {
        id artistValue = ((id (*)(id, SEL))objc_msgSend)(track, @selector(artistName));
        if ([artistValue isKindOfClass:NSString.class]) artist = artistValue;
    }
    NSString *album = ([metadata isKindOfClass:NSDictionary.class] && [metadata[@"album_title"] isKindOfClass:NSString.class]) ? metadata[@"album_title"] : nil;
    long long durationMs = 0;
    if ([metadata isKindOfClass:NSDictionary.class] && [metadata[@"duration"] respondsToSelector:@selector(longLongValue)]) {
        durationMs = [metadata[@"duration"] longLongValue];
    }
    NSString *key = [[SGRLocalCanvasStore sharedStore] trackKeyForTitle:title artist:artist album:album durationMillis:durationMs isLocalFile:YES];
    if (key.length) return key;
    return uri.length ? [NSString stringWithFormat:@"local_uri_%@", uri] : @"local_track_fallback";
}

#pragma mark - where each of Spotify's rows goes

typedef NS_ENUM(NSInteger, SGRPlayerMenuPlace) {
    SGRPlaceMore, // under More, the default for a number not known here
    SGRPlaceTile, // the row of three across the top
    SGRPlaceMain, // the first group of rows
    SGRPlaceFeedback, // with More
    SGRPlaceDestructive, // last, in red
};

typedef struct {
    const char *identifier;
    SGRPlayerMenuPlace place;
    const char *symbol;
} SGRPlayerMenuKnownRow;

static const SGRPlayerMenuKnownRow kKnown[] = {
    {"19", SGRPlaceTile, "text.badge.plus"}, // Add to playlist
    {"11", SGRPlaceTile, "text.line.last.and.arrowtriangle.forward"}, // Add to Queue
    {"9", SGRPlaceTile, "square.and.arrow.up"}, // Share
    {"59", SGRPlaceFeedback, "hand.thumbsdown"}, // Exclude track from your taste profile
    {"27", SGRPlaceDestructive, "minus.circle"}, // Remove from this playlist
    {"28", SGRPlaceMore, "quote.bubble"}, // Lyrics • On/Off: the redesign shows its own
    {"34", SGRPlaceMore, "list.bullet"}, // Go to Queue: the footer has the queue glyph
};

static const SGRPlayerMenuKnownRow *knownRow(NSString *identifier) {
    for (size_t i = 0; i < sizeof(kKnown) / sizeof(kKnown[0]); i++) {
        if ([identifier isEqualToString:@(kKnown[i].identifier)]) return &kKnown[i];
    }
    return NULL;
}

static UIImage *symbol(NSString *name) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightRegular];
    return name ? [UIImage systemImageNamed:name withConfiguration:config] : nil;
}

#pragma mark - the player's ⋯

@interface SGRPlayerMoreTapWatcher : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SGRPlayerMoreTapWatcher
- (void)tapped:(id)sender {
    UIView *button = [sender isKindOfClass:UIGestureRecognizer.class] ? ((UIGestureRecognizer *)sender).view : sender;
    sgr_moreButton = button;
    sgr_moreTappedAt = CACurrentMediaTime();
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    #pragma unused(recognizer, other)
    return YES;
}
@end

void SGRPlayerMenuWatchMoreButton(UIView *button) {
    if (!sgr_menuOn || !button || objc_getAssociatedObject(button, &kWatchedKey)) return;
    static SGRPlayerMoreTapWatcher *watcher;
    if (!watcher) watcher = [SGRPlayerMoreTapWatcher new];
    objc_setAssociatedObject(button, &kWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([button isKindOfClass:UIControl.class]) {
        [(UIControl *)button addTarget:watcher action:@selector(tapped:) forControlEvents:UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered];
    }
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:watcher action:@selector(tapped:)];
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    tap.delegate = watcher;
    [button addGestureRecognizer:tap];
}

#pragma mark - Spotify's rows, read

@interface SGRPlayerMenuSpotifyRow : NSObject
@property (nonatomic, strong) NSIndexPath *indexPath;
@property (nonatomic, copy) NSString *identifier, *title, *subtitle;
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) BOOL disabled;
@end

@implementation SGRPlayerMenuSpotifyRow @end

static UITableView *tableIn(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (!root || depth > 6) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = tableIn(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static NSInteger rowCount(UITableView *table) {
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    return rows;
}

// The ListRow of a cell: the control that carries the item's number.
static UIControl *listRowIn(UITableViewCell *cell) {
    __block UIControl *found = nil;
    SGForEachView(cell.contentView, ^(UIView *v) {
        if (!found && [v isKindOfClass:UIControl.class] && v.accessibilityIdentifier.length) found = (UIControl *)v;
    });
    return found;
}

static BOOL shown(UIView *view, UIView *within) {
    for (UIView *v = view; v && v != within; v = v.superview) {
        if (v.hidden || v.alpha < 0.01) return NO;
    }
    return YES;
}

static SGRPlayerMenuSpotifyRow *readRow(UITableViewCell *cell, NSIndexPath *indexPath) {
    UIControl *control = listRowIn(cell);
    if (!control) return nil;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    __block UIImageView *glyph = nil;
    SGForEachView(control, ^(UIView *v) {
        if ([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length && shown(v, control)) [labels addObject:(UILabel *)v];
        if (!glyph && [v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image && v.bounds.size.width <= 40 && shown(v, control)) glyph = (UIImageView *)v;
    });
    if (!labels.count) return nil;
    [labels sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
        CGPoint pa = [a convertPoint:CGPointZero toView:control], pb = [b convertPoint:CGPointZero toView:control];
        if (fabs(pa.y - pb.y) > 1) return pa.y < pb.y ? NSOrderedAscending : NSOrderedDescending;
        return pa.x < pb.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    SGRPlayerMenuSpotifyRow *row = [SGRPlayerMenuSpotifyRow new];
    row.indexPath = indexPath;
    row.identifier = control.accessibilityIdentifier;
    row.title = labels[0].text;
    if (labels.count > 1) row.subtitle = labels[1].text;
    // "Lyrics • Off" is one label of Spotify's: its state goes under the words, the way the Music app puts it.
    NSRange dot = [row.title rangeOfString:@" • "];
    if (!row.subtitle && dot.location != NSNotFound && dot.location > 0) {
        row.subtitle = [row.title substringFromIndex:NSMaxRange(dot)];
        row.title = [row.title substringToIndex:dot.location];
    }
    row.image = glyph.image;
    row.disabled = !control.enabled || !shown(control, cell);
    return row;
}

static void withEveryCell(UITableView *table, void (^block)(void)) {
    CGRect saved = table.bounds;
    [table layoutIfNeeded];
    UIEdgeInsets insets = table.adjustedContentInset;
    BOOL grown = NO;
    for (int round = 0; round < 3; round++) {
        NSInteger sections = table.numberOfSections;
        CGFloat content = table.contentSize.height;
        if (sections) content = MAX(content, CGRectGetMaxY([table rectForSection:sections - 1]));
        CGRect wanted = CGRectMake(saved.origin.x, -insets.top, saved.size.width, MAX(content + insets.top + insets.bottom, saved.size.height));
        if (CGRectEqualToRect(table.bounds, wanted)) break;
        table.bounds = wanted;
        grown = YES;
        [table layoutIfNeeded];
    }
    block();
    if (grown) {
        table.bounds = saved;
        [table layoutIfNeeded];
    }
}

static NSArray<SGRPlayerMenuSpotifyRow *> *readRows(UITableView *table, BOOL *complete) {
    NSInteger count = rowCount(table);
    *complete = NO;
    if (!count) return @[];
    NSMutableArray<SGRPlayerMenuSpotifyRow *> *rows = [NSMutableArray array];
    __block NSInteger cells = 0;
    withEveryCell(table, ^{
        for (NSInteger section = 0; section < table.numberOfSections; section++) {
            for (NSInteger item = 0; item < [table numberOfRowsInSection:section]; item++) {
                NSIndexPath *indexPath = [NSIndexPath indexPathForRow:item inSection:section];
                UITableViewCell *cell = [table cellForRowAtIndexPath:indexPath];
                if (cell) cells++;
                SGRPlayerMenuSpotifyRow *row = cell ? readRow(cell, indexPath) : nil;
                if (row) [rows addObject:row];
            }
        }
    });
    *complete = cells == count;
    if (!*complete) {
        static int logged;
        if (logged++ < 3) SGLog(@"redesign player menu: %ld of the table's %ld rows had a cell to read", (long)cells, (long)count);
    }
    return rows;
}

static NSString *signatureOf(NSArray<SGRPlayerMenuSpotifyRow *> *rows) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (SGRPlayerMenuSpotifyRow *row in rows) [parts addObject:[NSString stringWithFormat:@"%@=%@|%@|%d", row.identifier, row.title, row.subtitle ?: @"", row.disabled]];
    return [parts componentsJoinedByString:@", "];
}

// Every number once, with its words and where it went, so kKnown can grow from the log.
static void logNumbers(NSArray<SGRPlayerMenuSpotifyRow *> *rows) {
    static NSMutableSet<NSString *> *seen;
    if (!seen) seen = [NSMutableSet set];
    NSMutableArray<NSString *> *fresh = [NSMutableArray array];
    for (SGRPlayerMenuSpotifyRow *row in rows) {
        if ([seen containsObject:row.identifier]) continue;
        [seen addObject:row.identifier];
        [fresh addObject:[NSString stringWithFormat:@"%@ \"%@\"%@", row.identifier, row.title, knownRow(row.identifier) ? @"" : @" (under More)"]];
    }
    if (fresh.count) SGLog(@"redesign player menu: Spotify's rows %@", [fresh componentsJoinedByString:@", "]);
}

#pragma mark - the rows of the last menu

static NSArray<SGRPlayerMenuSpotifyRow *> *sgr_lastRows;
static NSString *sgr_lastSignature;

static NSArray<SGRPlayerMenuSpotifyRow *> *lastRows(void) {
    if (sgr_lastRows) return sgr_lastRows;
    NSData *data = [NSUserDefaults.standardUserDefaults dataForKey:kLastRowsKey];
    if (!data) return nil;
    NSSet *classes = [NSSet setWithObjects:NSArray.class, NSDictionary.class, NSString.class, NSNumber.class, UIImage.class, nil];
    id stored = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil];
    NSMutableArray<SGRPlayerMenuSpotifyRow *> *rows = [NSMutableArray array];
    for (NSDictionary *entry in [stored isKindOfClass:NSArray.class] ? stored : @[]) {
        if (![entry isKindOfClass:NSDictionary.class] || ![entry[@"id"] isKindOfClass:NSString.class] || ![entry[@"title"] isKindOfClass:NSString.class]) continue;
        SGRPlayerMenuSpotifyRow *row = [SGRPlayerMenuSpotifyRow new];
        row.identifier = entry[@"id"];
        row.title = entry[@"title"];
        row.subtitle = [entry[@"subtitle"] isKindOfClass:NSString.class] ? entry[@"subtitle"] : nil;
        row.image = [entry[@"image"] isKindOfClass:UIImage.class] ? entry[@"image"] : nil;
        row.disabled = [entry[@"disabled"] boolValue];
        [rows addObject:row];
    }
    sgr_lastRows = rows.count ? rows : nil;
    sgr_lastSignature = sgr_lastRows ? signatureOf(sgr_lastRows) : nil;
    return sgr_lastRows;
}

// Kept only when they differ from what is kept. A row the card draws with a glyph of its own keeps no picture.
static void keepRows(NSArray<SGRPlayerMenuSpotifyRow *> *rows, NSString *signature) {
    if ([signature isEqualToString:sgr_lastSignature]) return;
    sgr_lastRows = rows;
    sgr_lastSignature = signature;
    NSMutableArray *stored = [NSMutableArray array], *bare = [NSMutableArray array];
    for (SGRPlayerMenuSpotifyRow *row in rows) {
        NSMutableDictionary *entry = [@{@"id": row.identifier, @"title": row.title, @"disabled": @(row.disabled)} mutableCopy];
        if (row.subtitle) entry[@"subtitle"] = row.subtitle;
        [bare addObject:[entry copy]];
        if (row.image && !knownRow(row.identifier)) entry[@"image"] = row.image;
        [stored addObject:entry];
    }
    // A picture that does not archive costs the pictures, not the rows.
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:stored requiringSecureCoding:YES error:nil] ?: [NSKeyedArchiver archivedDataWithRootObject:bare requiringSecureCoding:YES error:nil];
    if (data) [NSUserDefaults.standardUserDefaults setObject:data forKey:kLastRowsKey];
}

#pragma mark - the takeover of one sheet

@interface SGRPlayerMenuTakeover : NSObject
@property (nonatomic, weak) UIViewController *menu;
@property (nonatomic, weak) UIViewController *sheet; // the presented container the menu is in
@property (nonatomic, strong) SGRPlayerMenuCard *card;
@property (nonatomic, strong) UIControl *catcher; // under the card: the dimming, and a tap outside
@property (nonatomic, weak) UIView *button;
@property (nonatomic, copy) NSString *signature;
@property (nonatomic) BOOL hasRows, complete, revealed, closing, grown;
// Showing the last menu's rows until Spotify's are in; a row tapped meanwhile, fired once they are.
@property (nonatomic) BOOL provisional;
@property (nonatomic, copy) NSString *pendingIdentifier;
@property (nonatomic) NSTimeInterval pendingAt;
// Spotify's rows as last read, by number, for a row of the card made from the last menu's to fire.
@property (nonatomic, copy) NSDictionary<NSString *, SGRPlayerMenuSpotifyRow *> *rowsByIdentifier;
@property (nonatomic) NSTimeInterval tappedAt;
@property (nonatomic, strong) NSTimer *poll;
@property (nonatomic, strong) id speedObserver;
@end

@implementation SGRPlayerMenuTakeover
- (void)dealloc {
    if (_speedObserver) [NSNotificationCenter.defaultCenter removeObserver:_speedObserver];
    [_poll invalidate];
}

- (void)catcherTapped {
    UIViewController *sheet = self.sheet;
    SGLog(@"redesign player menu: a tap outside the card closes it");
    [sheet dismissViewControllerAnimated:YES completion:nil];
}
@end

static void fire(SGRPlayerMenuTakeover *t, SGRPlayerMenuSpotifyRow *row);

static UIViewController *presentedSheet(UIViewController *menu) {
    UIViewController *top = menu;
    while (top.parentViewController) top = top.parentViewController;
    return top.presentingViewController ? top : nil;
}

static UIView *sheetViewOf(UIViewController *sheet) {
    return sheet.presentationController.presentedView ?: sheet.viewIfLoaded;
}

static UIView *dimmingIn(UIView *container) {
    return SGRFindByIdentifier(container, @"Components.UI.SheetPresentation.Dimming", &kDimmingKey);
}

static void hideSystemDimming(UIView *container) {
    static Class dimmingClass;
    if (!dimmingClass) dimmingClass = NSClassFromString(@"UIDimmingView");
    UIWindow *window = container.window;
    if (!dimmingClass || !window) return;
    NSHashTable *hidden = objc_getAssociatedObject(container, &kHiddenDimmingsKey);
    NSMutableArray<UIView *> *level = [window.subviews mutableCopy];
    for (int depth = 0; depth < 3 && level.count; depth++) {
        NSMutableArray<UIView *> *next = [NSMutableArray array];
        for (UIView *view in level) {
            if ([view isKindOfClass:dimmingClass]) {
                if (view.hidden) continue;
                view.hidden = YES;
                if (view.superview != container) {
                    if (!hidden) {
                        hidden = [NSHashTable weakObjectsHashTable];
                        objc_setAssociatedObject(container, &kHiddenDimmingsKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    [hidden addObject:view];
                }
            } else {
                [next addObjectsFromArray:view.subviews];
            }
        }
        level = next;
    }
}

static void showSystemDimming(UIView *container) {
    NSHashTable *hidden = objc_getAssociatedObject(container, &kHiddenDimmingsKey);
    for (UIView *view in hidden) view.hidden = NO;
    objc_setAssociatedObject(container, &kHiddenDimmingsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void hidePresentation(UIView *sheet, UIView *container) {
    CALayer *mask = objc_getAssociatedObject(sheet, &kMaskKey);
    if (sheet && !mask) {
        mask = [CALayer layer];
        mask.frame = CGRectMake(0, 0, 1, 1);
        mask.backgroundColor = UIColor.clearColor.CGColor;
        objc_setAssociatedObject(sheet, &kMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(sheet, &kSavedMaskKey, sheet.layer.mask ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (sheet.layer.mask != mask) sheet.layer.mask = mask;
    if (!sheet.hidden) sheet.hidden = YES;
    if (sheet.userInteractionEnabled) sheet.userInteractionEnabled = NO;
    sheet.accessibilityElementsHidden = YES;
    UIView *dimming = dimmingIn(container);
    if (dimming && !dimming.hidden) dimming.hidden = YES;
    hideSystemDimming(container);
}

static void showPresentation(UIView *sheet, UIView *container) {
    dimmingIn(container).hidden = NO;
    showSystemDimming(container);
    id saved = objc_getAssociatedObject(sheet, &kSavedMaskKey);
    sheet.alpha = 0;
    sheet.hidden = NO;
    sheet.layer.mask = saved == NSNull.null ? nil : saved;
    objc_setAssociatedObject(sheet, &kSavedMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(sheet, &kMaskKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    sheet.userInteractionEnabled = YES;
    sheet.accessibilityElementsHidden = NO;
    [UIView animateWithDuration:0.25 animations:^{ sheet.alpha = 1; }];
}

static void hideSheet(SGRPlayerMenuTakeover *t, UIView *container) {
    hidePresentation(sheetViewOf(t.sheet), container);
}

static void placeCard(SGRPlayerMenuTakeover *t, UIView *container) {
    if (!t.revealed) hideSheet(t, container);
    UIView *button = t.button;
    CGRect anchor = button.window && button.window == container.window ? [button convertRect:button.bounds toView:container] : CGRectNull;
    CGFloat width = SGRPlayerMenuWidth, right, top;
    if (!CGRectIsNull(anchor)) {
        right = CGRectGetMaxX(anchor) - 2;
        top = CGRectGetMinY(anchor) + 2;
    } else {
        right = container.bounds.size.width - SGRSideMargin;
        top = container.safeAreaInsets.top + SGRGrid;
    }
    CGFloat x = MAX(SGRSideMargin, right - width);
    CGFloat bottom = container.bounds.size.height - MAX(container.safeAreaInsets.bottom, SGRSideMargin) - SGRGrid;
    t.card.maxHeight = MAX(120, bottom - top);
    CGFloat height = MIN(t.card.preferredHeight, t.card.maxHeight);
    // Bounds and centre, not the frame: the card may be mid-growth, under a transform.
    t.card.bounds = CGRectMake(0, 0, width, height);
    t.card.center = CGPointMake(x + width / 2, top + height / 2);
    t.catcher.frame = container.bounds;
}

static CGPoint anchorInCard(SGRPlayerMenuTakeover *t) {
    UIView *button = t.button;
    if (!button.window) return CGPointMake(t.card.bounds.size.width - SGRGlassCircleSize / 2, SGRGlassCircleSize / 2);
    return [button convertPoint:CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds)) toView:t.card];
}

static void closeCard(SGRPlayerMenuTakeover *t) {
    if (t.closing) return;
    t.closing = YES;
    SGRPlayerMenuCard *card = t.card;
    UIControl *catcher = t.catcher;
    catcher.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.22 animations:^{ catcher.alpha = 0; } completion:^(BOOL finished) {
        #pragma unused(finished)
        [catcher removeFromSuperview];
    }];
    [card shrinkAway:^{ [card removeFromSuperview]; }];
}

// Spotify's sheet as Spotify draws it, and the card gone.
static void reveal(SGRPlayerMenuTakeover *t, NSString *why) {
    if (t.revealed || t.closing) return;
    t.revealed = YES;
    SGLog(@"redesign player menu: Spotify's sheet shown, %@", why);
    objc_setAssociatedObject(t.sheet, &kClaimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    showPresentation(sheetViewOf(t.sheet), t.sheet.presentationController.containerView);
    closeCard(t);
    t.closing = NO;
}

static void hold(SGRPlayerMenuTakeover *t, SGRPlayerMenuSpotifyRow *row) {
    NSTimeInterval at = CACurrentMediaTime();
    t.pendingIdentifier = row.identifier;
    t.pendingAt = at;
    SGLog(@"redesign player menu: \"%@\" (%@) tapped %.2f s after the ⋯, before Spotify's rows are in, held", row.title, row.identifier, at - t.tappedAt);
    __weak SGRPlayerMenuTakeover *weak = t;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRowsWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRPlayerMenuTakeover *strong = weak;
        if (!strong || !strong.pendingIdentifier || strong.pendingAt != at) return;
        reveal(strong, [NSString stringWithFormat:@"a row was tapped and Spotify's rows are still not in %.0f s later", kRowsWait]);
    });
}

#pragma mark building the card

FOUNDATION_EXPORT id SGLandscapeRegisteredPlayer(void) __attribute__((weak_import));

@interface SGRPlayerQueueController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSMutableArray<SPTPlayerTrack *> *tracks;
@property (nonatomic, strong) SPTPlayerTrack *currentTrack;
@property (nonatomic, strong) id player;
@end

FOUNDATION_EXPORT BOOL SGRPresentTaurusQueueFromPresenter(UIViewController *presenter);
@property (nonatomic, strong) SPTPlayerTrack *currentTrack;
@property (nonatomic, weak) id player;
@property (nonatomic, strong) CAGradientLayer *backdropGradient;
@property (nonatomic, strong) UIView *headerCard;
@property (nonatomic, strong) UIView *modePillRow;
@property (nonatomic, strong) UIView *playbackDock;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UISlider *volumeSlider;
@property (nonatomic, strong) UILabel *mixingLabel;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *selectToggleButton;
@property (nonatomic, assign) BOOL shuffleEnabled;
@property (nonatomic, assign) NSInteger repeatMode;
@property (nonatomic, assign) BOOL autoQueueEnabled;
@property (nonatomic, assign) BOOL infinityEnabled;
@property (nonatomic, assign) BOOL sleepTimerEnabled;
@end

@implementation SGRPlayerQueueController
- (UIButton *)makeModePillWithTitle:(NSString *)title systemImage:(NSString *)symbolName tag:(NSInteger)tag active:(BOOL)active {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.tag = tag;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = title;
    config.image = [UIImage systemImageNamed:symbolName];
    config.imagePlacement = NSDirectionalRectEdgeTop;
    config.imagePadding = 4;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.baseForegroundColor = active ? UIColor.blackColor : UIColor.whiteColor;
    config.baseBackgroundColor = active ? [UIColor colorWithRed:0.30 green:0.86 blue:0.56 alpha:1] : [UIColor colorWithWhite:1 alpha:0.08];
    button.configuration = config;
    [button addTarget:self action:@selector(modePillTapped:) forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _backdropGradient.frame = self.view.bounds;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationController.navigationBarHidden = YES;
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.view.backgroundColor = [UIColor colorWithRed:0.11 green:0.17 blue:0.25 alpha:1];

    CAGradientLayer *grad = [CAGradientLayer layer];
    grad.colors = @[
        (id)[UIColor colorWithRed:0.25 green:0.35 blue:0.48 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.14 green:0.20 blue:0.29 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.07 green:0.10 blue:0.15 alpha:1].CGColor
    ];
    grad.locations = @[@0.0, @0.55, @1.0];
    grad.frame = self.view.bounds;
    [self.view.layer insertSublayer:grad atIndex:0];
    _backdropGradient = grad;

    UIView *grabber = [[UIView alloc] init];
    grabber.translatesAutoresizingMaskIntoConstraints = NO;
    grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.35];
    grabber.layer.cornerRadius = 2.5;
    [self.view addSubview:grabber];

    _headerCard = [[UIView alloc] init];
    _headerCard.translatesAutoresizingMaskIntoConstraints = NO;
    _headerCard.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    _headerCard.layer.cornerRadius = 16;
    [self.view addSubview:_headerCard];

    UIImageView *artworkView = [[UIImageView alloc] init];
    artworkView.translatesAutoresizingMaskIntoConstraints = NO;
    artworkView.contentMode = UIViewContentModeScaleAspectFill;
    artworkView.clipsToBounds = YES;
    artworkView.layer.cornerRadius = 8;
    artworkView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    artworkView.image = [UIImage systemImageNamed:@"music.note"];
    artworkView.tintColor = [UIColor colorWithWhite:1 alpha:0.7];
    [_headerCard addSubview:artworkView];

    UIStackView *titleStack = [[UIStackView alloc] init];
    titleStack.axis = UILayoutConstraintAxisVertical;
    titleStack.spacing = 2;
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *nowPlayingLabel = [[UILabel alloc] init];
    nowPlayingLabel.textColor = UIColor.whiteColor;
    nowPlayingLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    nowPlayingLabel.text = self.currentTrack.trackTitle.length ? self.currentTrack.trackTitle : @"Nothing Playing";
    [titleStack addArrangedSubview:nowPlayingLabel];

    UILabel *artistLabel = [[UILabel alloc] init];
    artistLabel.textColor = [UIColor colorWithWhite:1 alpha:0.65];
    artistLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    artistLabel.text = @"Queue";
    [titleStack addArrangedSubview:artistLabel];
    [_headerCard addSubview:titleStack];

    UIButton *favoriteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    favoriteButton.translatesAutoresizingMaskIntoConstraints = NO;
    [favoriteButton setImage:[UIImage systemImageNamed:@"star"] forState:UIControlStateNormal];
    favoriteButton.tintColor = UIColor.whiteColor;
    [_headerCard addSubview:favoriteButton];

    UIButton *moreButton = [UIButton buttonWithType:UIButtonTypeSystem];
    moreButton.translatesAutoresizingMaskIntoConstraints = NO;
    [moreButton setImage:[UIImage systemImageNamed:@"ellipsis"] forState:UIControlStateNormal];
    moreButton.tintColor = UIColor.whiteColor;
    [_headerCard addSubview:moreButton];

    UIStackView *pillStack = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self makeModePillWithTitle:@"Shuffle" systemImage:@"shuffle" tag:0 active:self.shuffleEnabled],
        [self makeModePillWithTitle:@"Repeat" systemImage:@"repeat" tag:1 active:self.repeatMode != 0],
        [self makeModePillWithTitle:@"Infinity" systemImage:@"infinity" tag:3 active:self.infinityEnabled],
        [self makeModePillWithTitle:@"AutoPlay" systemImage:@"sparkles" tag:2 active:self.autoQueueEnabled]
    ]];
    pillStack.axis = UILayoutConstraintAxisHorizontal;
    pillStack.distribution = UIStackViewDistributionFillEqually;
    pillStack.spacing = 8;
    pillStack.translatesAutoresizingMaskIntoConstraints = NO;
    _modePillRow = pillStack;
    [self.view addSubview:_modePillRow];

    _selectToggleButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_selectToggleButton setTitle:@"Clear" forState:UIControlStateNormal];
    [_selectToggleButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [_selectToggleButton addTarget:self action:@selector(clearQueueTracks) forControlEvents:UIControlEventTouchUpInside];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    _table.backgroundColor = UIColor.clearColor;
    _table.dataSource = self;
    _table.delegate = self;
    _table.dragDelegate = self;
    _table.dropDelegate = self;
    _table.dragInteractionEnabled = YES;
    _table.editing = YES;
    _table.allowsSelectionDuringEditing = YES;
    _table.separatorColor = [UIColor colorWithWhite:1 alpha:0.10];
    _table.rowHeight = 62;
    if (@available(iOS 15.0, *)) _table.sectionHeaderTopPadding = 6;
    [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"queueTrack"];
    [self.view addSubview:_table];

    UIView *autoPlayFooter = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 56)];
    autoPlayFooter.backgroundColor = UIColor.clearColor;
    UILabel *autoPlayLabel = [[UILabel alloc] init];
    autoPlayLabel.translatesAutoresizingMaskIntoConstraints = NO;
    autoPlayLabel.text = @"AutoPlay";
    autoPlayLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    autoPlayLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [autoPlayFooter addSubview:autoPlayLabel];
    [NSLayoutConstraint activateConstraints:@[
        [autoPlayLabel.leadingAnchor constraintEqualToAnchor:autoPlayFooter.leadingAnchor constant:16],
        [autoPlayLabel.centerYAnchor constraintEqualToAnchor:autoPlayFooter.centerYAnchor]
    ]];
    _table.tableFooterView = autoPlayFooter;

    _playbackDock = [[UIView alloc] init];
    _playbackDock.translatesAutoresizingMaskIntoConstraints = NO;
    _playbackDock.backgroundColor = [UIColor colorWithRed:0.08 green:0.12 blue:0.18 alpha:0.94];
    [self.view addSubview:_playbackDock];

    _progressSlider = [[UISlider alloc] init];
    _progressSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _progressSlider.tintColor = UIColor.whiteColor;
    [_playbackDock addSubview:_progressSlider];

    _elapsedLabel = [[UILabel alloc] init];
    _elapsedLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _elapsedLabel.text = @"0:00";
    _elapsedLabel.textColor = [UIColor colorWithWhite:1 alpha:0.65];
    _elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    [_playbackDock addSubview:_elapsedLabel];

    _mixingLabel = [[UILabel alloc] init];
    _mixingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _mixingLabel.text = @"Mixing";
    _mixingLabel.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    _mixingLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    [_playbackDock addSubview:_mixingLabel];

    _remainingLabel = [[UILabel alloc] init];
    _remainingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _remainingLabel.text = @"-0:00";
    _remainingLabel.textColor = [UIColor colorWithWhite:1 alpha:0.65];
    _remainingLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    [_playbackDock addSubview:_remainingLabel];

    UIButton *prevButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [prevButton setImage:[UIImage systemImageNamed:@"backward.fill"] forState:UIControlStateNormal];
    prevButton.tintColor = UIColor.whiteColor;

    _playPauseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_playPauseButton setImage:[UIImage systemImageNamed:@"pause.fill"] forState:UIControlStateNormal];
    _playPauseButton.tintColor = UIColor.whiteColor;

    UIButton *nextButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [nextButton setImage:[UIImage systemImageNamed:@"forward.fill"] forState:UIControlStateNormal];
    nextButton.tintColor = UIColor.whiteColor;

    UIStackView *transportRow = [[UIStackView alloc] initWithArrangedSubviews:@[prevButton, _playPauseButton, nextButton]];
    transportRow.axis = UILayoutConstraintAxisHorizontal;
    transportRow.distribution = UIStackViewDistributionEqualSpacing;
    transportRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_playbackDock addSubview:transportRow];

    UIImageView *volLow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.fill"]];
    volLow.tintColor = [UIColor colorWithWhite:1 alpha:0.7];
    volLow.translatesAutoresizingMaskIntoConstraints = NO;

    _volumeSlider = [[UISlider alloc] init];
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeSlider.value = 0.7;
    _volumeSlider.tintColor = UIColor.whiteColor;

    UIImageView *volHigh = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"speaker.3.fill"]];
    volHigh.tintColor = [UIColor colorWithWhite:1 alpha:0.7];
    volHigh.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *volumeRow = [[UIStackView alloc] initWithArrangedSubviews:@[volLow, _volumeSlider, volHigh]];
    volumeRow.axis = UILayoutConstraintAxisHorizontal;
    volumeRow.alignment = UIStackViewAlignmentCenter;
    volumeRow.spacing = 10;
    volumeRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_playbackDock addSubview:volumeRow];

    UIButton *lyricsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [lyricsBtn setImage:[UIImage systemImageNamed:@"quote.bubble"] forState:UIControlStateNormal];
    lyricsBtn.tintColor = [UIColor colorWithWhite:1 alpha:0.75];

    UIButton *routeBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [routeBtn setImage:[UIImage systemImageNamed:@"hifispeaker"] forState:UIControlStateNormal];
    routeBtn.tintColor = [UIColor colorWithWhite:1 alpha:0.75];

    UIButton *queueBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [queueBtn setImage:[UIImage systemImageNamed:@"list.bullet"] forState:UIControlStateNormal];
    queueBtn.tintColor = UIColor.whiteColor;

    UIStackView *footerRow = [[UIStackView alloc] initWithArrangedSubviews:@[lyricsBtn, routeBtn, queueBtn]];
    footerRow.axis = UILayoutConstraintAxisHorizontal;
    footerRow.distribution = UIStackViewDistributionEqualSpacing;
    footerRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_playbackDock addSubview:footerRow];

    [NSLayoutConstraint activateConstraints:@[
        [grabber.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [grabber.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [grabber.widthAnchor constraintEqualToConstant:36],
        [grabber.heightAnchor constraintEqualToConstant:5],

        [_headerCard.topAnchor constraintEqualToAnchor:grabber.bottomAnchor constant:12],
        [_headerCard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_headerCard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [_headerCard.heightAnchor constraintEqualToConstant:68],

        [artworkView.leadingAnchor constraintEqualToAnchor:_headerCard.leadingAnchor constant:10],
        [artworkView.centerYAnchor constraintEqualToAnchor:_headerCard.centerYAnchor],
        [artworkView.widthAnchor constraintEqualToConstant:48],
        [artworkView.heightAnchor constraintEqualToConstant:48],

        [titleStack.leadingAnchor constraintEqualToAnchor:artworkView.trailingAnchor constant:12],
        [titleStack.trailingAnchor constraintEqualToAnchor:favoriteButton.leadingAnchor constant:-10],
        [titleStack.centerYAnchor constraintEqualToAnchor:_headerCard.centerYAnchor],

        [favoriteButton.trailingAnchor constraintEqualToAnchor:moreButton.leadingAnchor constant:-12],
        [favoriteButton.centerYAnchor constraintEqualToAnchor:_headerCard.centerYAnchor],
        [moreButton.trailingAnchor constraintEqualToAnchor:_headerCard.trailingAnchor constant:-14],
        [moreButton.centerYAnchor constraintEqualToAnchor:_headerCard.centerYAnchor],

        [_modePillRow.topAnchor constraintEqualToAnchor:_headerCard.bottomAnchor constant:12],
        [_modePillRow.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_modePillRow.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],

        [_table.topAnchor constraintEqualToAnchor:_modePillRow.bottomAnchor constant:8],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:_playbackDock.topAnchor],

        [_playbackDock.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_playbackDock.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_playbackDock.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],

        [_progressSlider.topAnchor constraintEqualToAnchor:_playbackDock.topAnchor constant:10],
        [_progressSlider.leadingAnchor constraintEqualToAnchor:_playbackDock.leadingAnchor constant:16],
        [_progressSlider.trailingAnchor constraintEqualToAnchor:_playbackDock.trailingAnchor constant:-16],

        [_elapsedLabel.topAnchor constraintEqualToAnchor:_progressSlider.bottomAnchor constant:4],
        [_elapsedLabel.leadingAnchor constraintEqualToAnchor:_progressSlider.leadingAnchor],
        [_mixingLabel.centerYAnchor constraintEqualToAnchor:_elapsedLabel.centerYAnchor],
        [_mixingLabel.centerXAnchor constraintEqualToAnchor:_playbackDock.centerXAnchor],
        [_remainingLabel.topAnchor constraintEqualToAnchor:_progressSlider.bottomAnchor constant:4],
        [_remainingLabel.trailingAnchor constraintEqualToAnchor:_progressSlider.trailingAnchor],

        [transportRow.topAnchor constraintEqualToAnchor:_elapsedLabel.bottomAnchor constant:10],
        [transportRow.leadingAnchor constraintEqualToAnchor:_playbackDock.leadingAnchor constant:44],
        [transportRow.trailingAnchor constraintEqualToAnchor:_playbackDock.trailingAnchor constant:-44],

        [volumeRow.topAnchor constraintEqualToAnchor:transportRow.bottomAnchor constant:12],
        [volumeRow.leadingAnchor constraintEqualToAnchor:_playbackDock.leadingAnchor constant:16],
        [volumeRow.trailingAnchor constraintEqualToAnchor:_playbackDock.trailingAnchor constant:-16],

        [footerRow.topAnchor constraintEqualToAnchor:volumeRow.bottomAnchor constant:12],
        [footerRow.leadingAnchor constraintEqualToAnchor:_playbackDock.leadingAnchor constant:48],
        [footerRow.trailingAnchor constraintEqualToAnchor:_playbackDock.trailingAnchor constant:-48],
        [footerRow.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8]
    ]];
}
- (void)toggleQueueEditing {
    BOOL editing = !self.table.isEditing;
    [self.table setEditing:editing animated:YES];
    [_selectToggleButton setTitle:(editing ? @"Done" : @"Select") forState:UIControlStateNormal];
}
- (void)modePillTapped:(UIButton *)sender {
    switch (sender.tag) {
        case 0: self.shuffleEnabled = !self.shuffleEnabled; break;
        case 1: self.repeatMode = (self.repeatMode + 1) % 3; break;
        case 2: self.autoQueueEnabled = !self.autoQueueEnabled; break;
        case 3: self.infinityEnabled = !self.infinityEnabled; break;
        default: break;
    }
}
- (void)clearQueueTracks {
    [self.tracks removeAllObjects];
    [self.table reloadData];
}
- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)indexPath {
    #pragma unused(tableView, session)
    if (indexPath.section != 0 || indexPath.row >= self.tracks.count) return @[];
    NSItemProvider *provider = [[NSItemProvider alloc] initWithObject:self.tracks[indexPath.row].trackTitle ?: @""];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:provider];
    item.localObject = self.tracks[indexPath.row];
    return @[item];
}
- (void)tableView:(UITableView *)tableView performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    #pragma unused(tableView)
    NSIndexPath *destination = coordinator.destinationIndexPath;
    if (!destination || destination.section != 0) return;
    for (id<UITableViewDropItem> item in coordinator.items) {
        NSIndexPath *source = item.sourceIndexPath;
        if (!source || source.section != 0 || source.row >= self.tracks.count) continue;
        SPTPlayerTrack *track = self.tracks[source.row];
        [self.tracks removeObjectAtIndex:source.row];
        NSUInteger targetRow = MIN((NSUInteger)destination.row, self.tracks.count);
        [self.tracks insertObject:track atIndex:targetRow];
        [self.table reloadData];
    }
}
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    #pragma unused(tableView)
    return indexPath.section == 0;
}
- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    #pragma unused(tableView)
    if (sourceIndexPath.section != 0 || destinationIndexPath.section != 0) return;
    if (sourceIndexPath.row >= self.tracks.count) return;
    SPTPlayerTrack *track = self.tracks[sourceIndexPath.row];
    [self.tracks removeObjectAtIndex:sourceIndexPath.row];
    NSUInteger targetRow = MIN((NSUInteger)destinationIndexPath.row, self.tracks.count);
    [self.tracks insertObject:track atIndex:targetRow];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    #pragma unused(tableView)
    return 1;
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    #pragma unused(tableView, section)
    return self.tracks.count;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    #pragma unused(section)
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 36)];
    header.backgroundColor = UIColor.clearColor;

    UILabel *titleLabel = [[UILabel alloc] init];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    titleLabel.text = @"Queue";
    titleLabel.textColor = UIColor.whiteColor;
    titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    [header addSubview:titleLabel];

    UIButton *clearButton = [UIButton buttonWithType:UIButtonTypeSystem];
    clearButton.translatesAutoresizingMaskIntoConstraints = NO;
    [clearButton setTitle:@"Clear" forState:UIControlStateNormal];
    [clearButton setTitleColor:[UIColor colorWithRed:0.30 green:0.86 blue:0.56 alpha:1] forState:UIControlStateNormal];
    clearButton.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [clearButton addTarget:self action:@selector(clearQueueTracks) forControlEvents:UIControlEventTouchUpInside];
    [header addSubview:clearButton];

    [NSLayoutConstraint activateConstraints:@[
        [titleLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],
        [titleLabel.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
        [clearButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],
        [clearButton.centerYAnchor constraintEqualToAnchor:header.centerYAnchor]
    ]];
    return header;
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    #pragma unused(tableView, section)
    return 36;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"queueTrack" forIndexPath:indexPath];
    SPTPlayerTrack *track = self.tracks[indexPath.row];
    cell.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
    cell.textLabel.textColor = UIColor.whiteColor;
    cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    cell.textLabel.text = track.trackTitle.length ? track.trackTitle : @"Unknown track";
    cell.imageView.image = [UIImage systemImageNamed:@"music.note"];
    cell.imageView.tintColor = [UIColor colorWithRed:0.30 green:0.86 blue:0.56 alpha:1];
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 0 || indexPath.row >= self.tracks.count) return;
    SPTPlayerTrack *track = self.tracks[indexPath.row];
    SEL selector = NSSelectorFromString(@"skipToNextTrackWithOptions:track:");
    if (![self.player respondsToSelector:selector]) {
        SGLog(@"player queue: Spotify player cannot jump to a queued track");
        return;
    }
    ((id (*)(id, SEL, id, id))objc_msgSend)(self.player, selector, nil, track);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

static UIViewController *SGActiveTopPresenter(UIViewController *preferred) {
    UIViewController *presenter = preferred.presentingViewController;
    if (presenter) return presenter;
    UIWindow *window = preferred.view.window;
    if (!window) {
        for (UIWindowScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (scene.activationState == UISceneActivationStateForegroundActive) {
                for (UIWindow *candidate in scene.windows) {
                    if (candidate.isKeyWindow) { window = candidate; break; }
                }
            }
            if (window) break;
        }
    }
    UIViewController *top = window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

static BOOL SGRBuildAndPresentQueue(UIViewController *presenter) {
    if (!presenter) return NO;
    SPTPlayerState *state = SGPlayerState();
    id player = SGLandscapeRegisteredPlayer ? SGLandscapeRegisteredPlayer() : nil;
    if (!state || !player) {
        SGLog(@"player queue: state or registered player unavailable");
        return NO;
    }
    NSMutableArray<SPTPlayerTrack *> *upcoming = [NSMutableArray array];
    id future = [state respondsToSelector:@selector(future)] ? state.future : nil;
    Class trackClass = objc_getClass("SPTPlayerTrack");
    for (id value in [future isKindOfClass:NSArray.class] ? future : @[]) {
        if (trackClass && [value isKindOfClass:trackClass] && ((SPTPlayerTrack *)value).trackTitle.length) {
            [upcoming addObject:value];
        }
    }
    SGRPlayerQueueController *queue = [SGRPlayerQueueController new];
    queue.currentTrack = state.track;
    queue.tracks = upcoming;
    queue.player = player;
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:queue];
    navigation.modalPresentationStyle = UIModalPresentationPageSheet;
    [presenter presentViewController:navigation animated:YES completion:nil];
    return YES;
}

BOOL SGRPresentTaurusQueueFromPresenter(UIViewController *presenter) {
    UIViewController *target = SGActiveTopPresenter(presenter);
    if (!target) {
        SGLog(@"player queue: footer presenter unavailable");
        return NO;
    }
    return SGRBuildAndPresentQueue(target);
}

static void presentTaurusQueue(SGRPlayerMenuTakeover *takeover) {
    SPTPlayerState *state = SGPlayerState();
    id player = SGLandscapeRegisteredPlayer ? SGLandscapeRegisteredPlayer() : nil;
    if (!state || !player) {
        SGLog(@"player queue: state or registered player unavailable; restoring Spotify's queue menu");
        reveal(takeover, @"the custom queue controller could not get the active player");
        return;
    }
    UIViewController *sheet = takeover.sheet;
    UIViewController *presenter = SGActiveTopPresenter(sheet);
    if (!presenter) {
        SGLog(@"player queue: presenter unavailable; restoring Spotify's menu");
        reveal(takeover, @"the queue presenter was unavailable; restoring Spotify's menu");
        return;
    }
    closeCard(takeover);
    [sheet dismissViewControllerAnimated:NO completion:^{
        if (!SGRBuildAndPresentQueue(presenter)) {
            SGLog(@"player queue: failed to present after dismissing menu sheet");
        }
    }];
}

static SGRPlayerMenuItem *itemFor(SGRPlayerMenuTakeover *t, SGRPlayerMenuSpotifyRow *row, const SGRPlayerMenuKnownRow *known) {
    __weak SGRPlayerMenuTakeover *weak = t;
    UIImage *image = (known ? symbol(@(known->symbol)) : nil) ?: row.image;
    NSString *identifier = row.identifier;
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:row.title image:image action:^{
        SGRPlayerMenuTakeover *strong = weak;
        if (!strong) return;
        if (strong.provisional) {
            hold(strong, row);
            return;
        }
        if ([identifier isEqualToString:@"34"]) {
            presentTaurusQueue(strong);
            return;
        }
        fire(strong, strong.rowsByIdentifier[identifier] ?: row);
    }];
    item.subtitle = row.subtitle;
    item.disabled = row.disabled;
    item.key = row.identifier;
    item.destructive = known && known->place == SGRPlaceDestructive;
    return item;
}

static SGRPlayerMenuItem *speedAndPitchItem(void) {
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Speed, pitch and reverb" image:symbol(@"slider.horizontal.3") action:nil];
    item.key = @"spotifyglass.speedPitch";
    item.subtitle = SGSpeedPitchSummary();
    item.makeExpansion = ^UIView *{ return SGSpeedPitchPanelMake(); };
    item.expansionHeight = SGSpeedPitchPanelHeight();
    return item;
}

static SGRPlayerMenuItem *lockScreenStyleItem(SGRPlayerMenuTakeover *takeover) {
    __weak SGRPlayerMenuTakeover *weak = takeover;
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Lock Screen Style" image:symbol(@"star") action:nil];
    item.key = @"spotifyglass.lockScreenStyle";
    NSString *current = SGLockScreenCurrentStarView() ?: @"default";
    item.subtitle = SGLockScreenStarViewName(current);
    NSMutableArray<SGRPlayerMenuItem *> *choices = [NSMutableArray array];
    for (NSString *view in SGLockScreenAvailableStarViews()) {
        SGRPlayerMenuItem *choice = [SGRPlayerMenuItem itemWithTitle:SGLockScreenStarViewName(view) image:nil action:^{
            SGLockScreenStarSelectView(view);
            [weak.card setSubtitle:SGLockScreenStarViewName(view) forKey:@"spotifyglass.lockScreenStyle"];
        }];
        choice.key = [@"spotifyglass.lockScreenStyle." stringByAppendingString:view];
        [choices addObject:choice];
    }
    item.children = choices;
    return item;
}

static SGRPlayerMenuItem *backgroundStyleItem(SGRPlayerMenuTakeover *takeover) {
    NSArray<NSString *> *names = SGRPlayerBackgroundNames();
    SGRPlayerBackgroundKind current = SGRPlayerBackground();
    __weak SGRPlayerMenuTakeover *weak = takeover;
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Background Style" image:symbol(@"circle.lefthalf.filled") action:nil];
    item.key = @"spotifyglass.playerBackground";
    item.subtitle = names[(NSUInteger)current];
    NSMutableArray<SGRPlayerMenuItem *> *choices = [NSMutableArray arrayWithCapacity:names.count];
    for (NSUInteger index = 0; index < names.count; index++) {
        SGRPlayerBackgroundKind kind = (SGRPlayerBackgroundKind)index;
        SGRPlayerMenuItem *choice = [SGRPlayerMenuItem itemWithTitle:names[index] image:nil action:^{
            SGRPlayerMenuSetBackground(kind);
            [weak.card setSubtitle:SGRPlayerBackgroundNames()[(NSUInteger)kind] forKey:@"spotifyglass.playerBackground"];
        }];
        choice.key = [NSString stringWithFormat:@"spotifyglass.playerBackground.%lu", (unsigned long)index];
        [choices addObject:choice];
    }
    item.children = choices;
    return item;
}

static SGRPlayerMenuItem *lyricsBlurItem(SGRPlayerMenuTakeover *takeover) {
    __weak SGRPlayerMenuTakeover *weak = takeover;
    BOOL enabled = SGRPlayerMotionLyricsBlurEnabled();
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Lyrics Background Blur" image:symbol(@"drop.halffull") action:nil];
    item.key = @"spotifyglass.playerLyricsBlur";
    item.subtitle = enabled ? @"On" : @"Off";
    item.disabled = !SGKaraokePlayingTrack().length;
    NSMutableArray<SGRPlayerMenuItem *> *choices = [NSMutableArray arrayWithCapacity:2];
    for (NSNumber *value in @[@YES, @NO]) {
        BOOL choiceEnabled = value.boolValue;
        NSString *title = choiceEnabled ? @"On" : @"Off";
        SGRPlayerMenuItem *choice = [SGRPlayerMenuItem itemWithTitle:title image:nil action:^{
            if (!SGKaraokePlayingTrack().length) {
                SGLog(@"redesign player menu: cannot change lyrics blur without a playing track");
                return;
            }
            SGRPlayerMotionSetLyricsBlurEnabled(choiceEnabled);
            [weak.card setSubtitle:title forKey:@"spotifyglass.playerLyricsBlur"];
        }];
        choice.key = [@"spotifyglass.playerLyricsBlur." stringByAppendingString:title.lowercaseString];
        [choices addObject:choice];
    }
    item.children = choices;
    return item;
}

static SGRPlayerMenuItem *lyricsSourceItem(SGRPlayerMenuTakeover *takeover) {
    __weak SGRPlayerMenuTakeover *weak = takeover;
    NSArray<SGLyricsProvider *> *providers = SGLyricsAllProviders();
    NSString *track = SGKaraokePlayingTrack();
    NSString *selectedKey = SGLyricsProviderForTrack(track);
    SGLyricsProvider *selectedProvider = SGLyricsProviderFor(selectedKey);
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Lyrics Source" image:symbol(@"text.quote") action:nil];
    item.key = @"spotifyglass.playerLyricsSource";
    item.subtitle = selectedProvider.name ?: @"Automatic";
    item.disabled = !track.length;
    NSMutableArray<SGRPlayerMenuItem *> *choices = [NSMutableArray arrayWithCapacity:providers.count + 1];
    SGRPlayerMenuItem *automatic = [SGRPlayerMenuItem itemWithTitle:@"Automatic" image:nil action:^{
        NSString *currentTrack = SGKaraokePlayingTrack();
        if (!currentTrack.length) {
            SGLog(@"redesign player menu: cannot change lyrics source without a playing track");
            return;
        }
        SGKaraokeSetProviderForTrack(currentTrack, nil);
        SGRPlayerLyricsChanged();
        [weak.card setSubtitle:@"Automatic" forKey:@"spotifyglass.playerLyricsSource"];
    }];
    automatic.key = @"spotifyglass.playerLyricsSource.automatic";
    [choices addObject:automatic];

    for (SGLyricsProvider *provider in providers) {
        NSString *providerKey = provider.key;
        NSString *providerName = provider.name;
        SGRPlayerMenuItem *choice = [SGRPlayerMenuItem itemWithTitle:providerName image:nil action:^{
            NSString *currentTrack = SGKaraokePlayingTrack();
            if (!currentTrack.length) {
                SGLog(@"redesign player menu: cannot change lyrics source without a playing track");
                return;
            }
            SGKaraokeSetProviderForTrack(currentTrack, providerKey);
            SGRPlayerLyricsChanged();
            [weak.card setSubtitle:providerName forKey:@"spotifyglass.playerLyricsSource"];
        }];
        choice.key = [@"spotifyglass.playerLyricsSource." stringByAppendingString:providerKey];
        [choices addObject:choice];
    }
    item.children = choices;
    return item;
}

static SGRPlayerMenuItem *editInfoItem(SGRPlayerMenuTakeover *takeover) {
    // Capture the track represented by this menu so a later track change cannot redirect the edit.
    SPTPlayerTrack *track = SGPlayerState().track;
    NSString *uri = SGURIString(track.URI);
    if (![uri hasPrefix:@"spotify:track:"] && !SGLocalFileIs(uri)) return nil;
    NSDictionary *metadata = SGTrackOriginalMetadata(track) ?: track.metadata;
    NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
    __weak SGRPlayerMenuTakeover *weak = takeover;
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Edit info" image:symbol(@"pencil") action:^{
        SGRPlayerMenuTakeover *strong = weak;
        UIViewController *sheet = strong.sheet;
        UIViewController *presenter = sheet.presentingViewController;
        if (!strong || !sheet || !presenter) {
            SGLog(@"redesign player menu: cannot open Edit info without its presenting player");
            return;
        }
        closeCard(strong);
        [sheet dismissViewControllerAnimated:NO completion:^{
            SGTrackPresentEditor(presenter, uri, albumURI, metadata);
        }];
    }];
    item.key = @"spotifyglass.editInfo";
    return item;
}

static SGRPlayerMenuItem *localCanvasItem(SGRPlayerMenuTakeover *takeover) {
    NSString *trackKey = SGRLocalCanvasKeyForCurrentTrack();
    SGLog(@"redesign player menu: localCanvasItem trackKey=%@", trackKey ?: @"<nil>");
    if (!trackKey.length) return nil;
    BOOL hasExisting = ([[SGRLocalCanvasStore sharedStore] videoURLForTrackKey:trackKey] != nil);
    __weak SGRPlayerMenuTakeover *weak = takeover;
    if (!hasExisting) {
        SGRPlayerMenuItem *importItem = [SGRPlayerMenuItem itemWithTitle:@"Import Local Canvas" image:symbol(@"film") action:^{
            SGRPlayerMenuTakeover *strong = weak;
            UIViewController *sheet = strong.sheet;
            UIViewController *presenter = sheet.presentingViewController;
            if (!strong || !sheet || !presenter) return;
            closeCard(strong);
            [sheet dismissViewControllerAnimated:NO completion:^{
                SGRPresentLocalCanvasPicker(presenter, trackKey);
            }];
        }];
        importItem.key = @"spotifyglass.localCanvas";
        return importItem;
    }

    SGRPlayerMenuItem *parent = [SGRPlayerMenuItem itemWithTitle:@"Local Canvas" image:symbol(@"film.fill") action:nil];
    parent.key = @"spotifyglass.localCanvas";
    parent.subtitle = @"Active";
    SGRPlayerMenuItem *replaceChoice = [SGRPlayerMenuItem itemWithTitle:@"Replace Video" image:nil action:^{
        SGRPlayerMenuTakeover *strong = weak;
        UIViewController *sheet = strong.sheet;
        UIViewController *presenter = sheet.presentingViewController;
        if (!strong || !sheet || !presenter) return;
        closeCard(strong);
        [sheet dismissViewControllerAnimated:NO completion:^{
            SGRPresentLocalCanvasPicker(presenter, trackKey);
        }];
    }];
    replaceChoice.key = @"spotifyglass.localCanvas.replace";
    SGRPlayerMenuItem *removeChoice = [SGRPlayerMenuItem itemWithTitle:@"Remove Video" image:nil action:^{
        SGRPlayerMenuTakeover *strong = weak;
        [[SGRLocalCanvasStore sharedStore] removeVideoForTrackKey:trackKey error:nil];
        SGRRefreshActiveLocalCanvas();
        if (strong.sheet) {
            closeCard(strong);
            [strong.sheet dismissViewControllerAnimated:YES completion:nil];
        }
    }];
    removeChoice.key = @"spotifyglass.localCanvas.remove";
    removeChoice.destructive = YES;
    parent.children = @[replaceChoice, removeChoice];
    return parent;
}

static SGRPlayerMenuItem *losslessDownloadItem(SGRPlayerMenuTakeover *takeover) {
    __weak SGRPlayerMenuTakeover *weak = takeover;
    SPTPlayerTrack *track = SGPlayerState().track;
    NSString *title = track.trackTitle;
    SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"Download lossless" image:symbol(@"arrow.down.circle") action:^{
        SGRPlayerMenuTakeover *strong = weak;
        SPTPlayerState *state = SGPlayerState();
        NSString *trackTitle = state.track.trackTitle;
        NSString *artist = state.track.artistName;
        double duration = state.duration;
        if (!trackTitle.length) return;

        SGShownTrack *shown = SGShownTrackNow();
        NSString *uri = shown.current ? shown.uri : SGURIString(state.track.URI);
        NSString *album = shown.current ? shown.album : nil;

        void (^launchWithCover)(UIImage *) = ^(UIImage *cover) {
            [[SGLosslessSoulseekManager sharedManager] startDownloadForTitle:trackTitle
                                                                    artist:artist
                                                                     album:album
                                                                       uri:uri
                                                                  duration:duration
                                                                  coverImg:cover];
            if (strong.sheet) {
                closeCard(strong);
                [strong.sheet dismissViewControllerAnimated:YES completion:nil];
            }
        };

        if (shown.current) {
            SGShownTrackArtwork(shown, launchWithCover);
        } else {
            launchWithCover(nil);
        }
    }];
    item.key = @"spotifyglass.downloadLossless";
    item.disabled = !title.length;
    return item;
}

static NSArray<SGRPlayerMenuSection *> *sectionsFor(SGRPlayerMenuTakeover *t, NSArray<SGRPlayerMenuSpotifyRow *> *rows) {
    NSMutableArray<SGRPlayerMenuItem *> *tiles = [NSMutableArray array], *main = [NSMutableArray array], *feedback = [NSMutableArray array], *more = [NSMutableArray array], *destructive = [NSMutableArray array];
    for (SGRPlayerMenuSpotifyRow *row in rows) {
        const SGRPlayerMenuKnownRow *known = knownRow(row.identifier);
        SGRPlayerMenuItem *item = itemFor(t, row, known);
        switch (known ? known->place : SGRPlaceMore) {
            case SGRPlaceTile: [tiles addObject:item]; break;
            case SGRPlaceMain: [main addObject:item]; break;
            case SGRPlaceFeedback: [feedback addObject:item]; break;
            case SGRPlaceDestructive: [destructive addObject:item]; break;
            case SGRPlaceMore: [more addObject:item]; break;
        }
    }
    // Tiles in the Music app's order, Share last.
    [tiles sortUsingComparator:^NSComparisonResult(SGRPlayerMenuItem *a, SGRPlayerMenuItem *b) {
        return knownRow(a.key) < knownRow(b.key) ? NSOrderedAscending : NSOrderedDescending;
    }];
    // More than three tiles never happens with kKnown as it is; the rest would be rows.
    while (tiles.count > 3) {
        [main insertObject:tiles.lastObject atIndex:0];
        [tiles removeLastObject];
    }
    [main addObject:speedAndPitchItem()];
    [main addObject:lockScreenStyleItem(t)];
    [main addObject:backgroundStyleItem(t)];
    [main addObject:losslessDownloadItem(t)];
    [main addObject:lyricsBlurItem(t)];
    [main addObject:lyricsSourceItem(t)];
    SGRPlayerMenuItem *localCanvas = localCanvasItem(t);
    if (localCanvas) [main addObject:localCanvas];
    SGRPlayerMenuItem *editInfo = editInfoItem(t);
    if (editInfo) [main addObject:editInfo];
    if (more.count == 1) {
        [feedback addObject:more.firstObject];
    } else if (more.count) {
        SGRPlayerMenuItem *item = [SGRPlayerMenuItem itemWithTitle:@"More" image:symbol(@"ellipsis.circle") action:nil];
        item.key = @"spotifyglass.more";
        item.children = more;
        [feedback addObject:item];
    }
    return @[
        [SGRPlayerMenuSection sectionWithItems:tiles tiles:YES],
        [SGRPlayerMenuSection sectionWithItems:main tiles:NO],
        [SGRPlayerMenuSection sectionWithItems:feedback tiles:NO],
        [SGRPlayerMenuSection sectionWithItems:destructive tiles:NO]
    ];
}

#pragma mark firing a row

static void fire(SGRPlayerMenuTakeover *t, SGRPlayerMenuSpotifyRow *row) {
    // Restore Spotify's real sheet before invoking its private row action. Firing an action
    // against a masked presentation can leave the player on a black screen when it presents
    // another controller (for example Save to Your Library).
    reveal(t, @"handing the selected action back to Spotify");
    UITableView *table = tableIn(t.menu.viewIfLoaded, 0);
    __block BOOL fired = NO;
    if (table) {
        withEveryCell(table, ^{
            UITableViewCell *cell = row.indexPath ? [table cellForRowAtIndexPath:row.indexPath] : nil;
            UIControl *control = cell ? listRowIn(cell) : nil;
            if (![control.accessibilityIdentifier isEqualToString:row.identifier]) {
                control = nil;
                for (UITableViewCell *visible in table.visibleCells) {
                    UIControl *candidate = listRowIn(visible);
                    if ([candidate.accessibilityIdentifier isEqualToString:row.identifier]) control = candidate;
                }
            }
            if (!control) return;
            SGLog(@"redesign player menu: \"%@\" (%@) fired", row.title, row.identifier);
            SGRActivate(control);
            fired = YES;
        });
    }
    if (!fired) SGLog(@"redesign player menu: \"%@\" (%@) remains available in Spotify's sheet", row.title, row.identifier);
}

#pragma mark the pass

static void pass(SGRPlayerMenuTakeover *t) {
    if (t.revealed || t.closing) return;
    UIViewController *menu = t.menu;
    if (!t.sheet) t.sheet = presentedSheet(menu);
    UIView *container = t.sheet.presentationController.containerView;
    if (!container) return;
    hideSheet(t, container);
    if (!t.card) {
        t.catcher = [UIControl new];
        t.catcher.backgroundColor = [UIColor colorWithWhite:0 alpha:kDimming];
        t.catcher.alpha = 0;
        t.catcher.isAccessibilityElement = NO;
        [t.catcher addTarget:t action:@selector(catcherTapped) forControlEvents:UIControlEventTouchDown];
        t.card = [[SGRPlayerMenuCard alloc] initWithFrame:CGRectZero];
        __weak SGRPlayerMenuTakeover *weak = t;
        t.card.sizeChanged = ^(SGRPlayerMenuCard *card) {
            SGRPlayerMenuTakeover *strong = weak;
            UIView *host = card.superview;
            if (strong && host) placeCard(strong, host);
        };
        t.card.onEscape = ^{ [weak catcherTapped]; };
        NSArray<SGRPlayerMenuSpotifyRow *> *last = lastRows();
        if (last.count) {
            t.provisional = YES;
            t.signature = signatureOf(last);
            [t.card showSections:sectionsFor(t, last)];
        } else {
            [t.card showLoading];
        }
    }
    if (t.catcher.superview != container) [container addSubview:t.catcher];
    if (t.card.superview != container) [container addSubview:t.card];
    if (container.subviews.lastObject != t.card) {
        [container bringSubviewToFront:t.catcher];
        [container bringSubviewToFront:t.card];
    }
    UITableView *table = tableIn(menu.viewIfLoaded, 0);
    BOOL complete = NO;
    NSArray<SGRPlayerMenuSpotifyRow *> *rows = table ? readRows(table, &complete) : @[];
    BOOL changed = NO;
    if (rows.count) {
        BOOL first = !t.hasRows;
        t.hasRows = YES;
        t.provisional = NO;
        NSMutableDictionary<NSString *, SGRPlayerMenuSpotifyRow *> *byIdentifier = [NSMutableDictionary dictionary];
        for (SGRPlayerMenuSpotifyRow *row in rows) byIdentifier[row.identifier] = row;
        t.rowsByIdentifier = byIdentifier;
        NSString *signature = signatureOf(rows);
        t.complete = complete;
        if (first) {
            SGLog(@"redesign player menu: Spotify's rows in %.2f s after the tap, %@%@", CACurrentMediaTime() - t.tappedAt, [signature isEqualToString:t.signature] ? @"the last menu's" : t.signature ? @"not the last menu's" : @"none shown before", complete ? @"" : @" (not all of them read yet)");
        }
        if (complete) {
            [t.poll invalidate];
            keepRows(rows, signature);
        }
        SGRPlayerMenuSpotifyRow *pending = t.pendingIdentifier ? byIdentifier[t.pendingIdentifier] : nil;
        if (pending || complete) t.pendingIdentifier = nil;
        if (pending) {
            fire(t, pending);
            if (t.closing || t.revealed) return;
        }
        changed = ![signature isEqualToString:t.signature];
        if (changed) {
            t.signature = signature;
            logNumbers(rows);
            [t.card showSections:sectionsFor(t, rows)];
        }
    }
    if (!t.grown) {
        t.grown = YES;
        placeCard(t, container);
        [t.card layoutIfNeeded];
        [UIView animateWithDuration:0.2 animations:^{ t.catcher.alpha = 1; }];
        [t.card growFrom:anchorInCard(t)];
    } else if (changed) {
        [t.card layoutIfNeeded];
        SGRAnimate(SGRMotionLayout, ^{
            placeCard(t, container);
            [t.card layoutIfNeeded];
        }, nil);
    } else {
        placeCard(t, container);
    }
}

static BOOL moreTappedRecently(void) {
    return sgr_moreTappedAt && CACurrentMediaTime() - sgr_moreTappedAt < kMenuAfterTap;
}

// Whether `controller` or one of its children is Spotify's context menu.
static BOOL holdsContextMenu(UIViewController *controller, int depth) {
    if ([NSStringFromClass(controller.class) containsString:@"ContextMenu"]) return YES;
    if (depth > 5) return NO;
    for (UIViewController *child in controller.childViewControllers) {
        if (holdsContextMenu(child, depth + 1)) return YES;
    }
    return NO;
}

static SGRPlayerMenuTakeover *takeoverFor(UIViewController *menu) {
    id existing = objc_getAssociatedObject(menu, &kTakeoverKey);
    if (existing) return existing == NSNull.null ? nil : existing;
    BOOL claimed = [objc_getAssociatedObject(presentedSheet(menu), &kClaimKey) boolValue];
    if (!moreTappedRecently() && !claimed) {
        objc_setAssociatedObject(menu, &kTakeoverKey, NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }
    SGRPlayerMenuTakeover *t = [SGRPlayerMenuTakeover new];
    t.tappedAt = sgr_moreTappedAt ?: CACurrentMediaTime();
    sgr_moreTappedAt = 0;
    t.menu = menu;
    t.button = sgr_moreButton;
    UIViewController *sheet = presentedSheet(menu);
    if (sheet) objc_setAssociatedObject(sheet, &kTakenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(menu, &kTakeoverKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak SGRPlayerMenuTakeover *weak = t;
    t.speedObserver = [NSNotificationCenter.defaultCenter addObserverForName:SGSpeedPitchChangedNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        [weak.card setSubtitle:note.userInfo[@"summary"] forKey:@"spotifyglass.speedPitch"];
        // Pitch following speed folds its slider away, and the panel with it.
        [weak.card setExpansionHeight:SGSpeedPitchPanelHeight() forKey:@"spotifyglass.speedPitch"];
    }];
    t.poll = [NSTimer timerWithTimeInterval:kRowsPoll repeats:YES block:^(NSTimer *timer) {
        SGRPlayerMenuTakeover *strong = weak;
        if (!strong || strong.complete || strong.closing || strong.revealed) {
            [timer invalidate];
            return;
        }
        UITableView *table = tableIn(strong.menu.viewIfLoaded, 0);
        if (table && rowCount(table) > 0) pass(strong);
    }];
    [NSRunLoop.mainRunLoop addTimer:t.poll forMode:NSRunLoopCommonModes];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRowsWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRPlayerMenuTakeover *strong = weak;
        if (!strong || strong.hasRows || strong.closing || strong.revealed) return;
        UITableView *table = tableIn(strong.menu.viewIfLoaded, 0);
        if (table && rowCount(table) > 0) {
            reveal(strong, [NSString stringWithFormat:@"the table has %ld rows and none could be read", (long)rowCount(table)]);
            return;
        }
        reveal(strong, @"Spotify's menu rows did not load before the timeout");
    });
    SGLog(@"redesign player menu: the ⋯'s sheet taken over");
    return t;
}

#pragma mark - what darkens the screen as the menu opens

static NSString *darkness(UIColor *color) {
    CGFloat white = 1, alpha = 0;
    if (!color || ![color getWhite:&white alpha:&alpha]) {
        CGFloat r, g, b;
        if (![color getRed:&r green:&g blue:&b alpha:&alpha]) return nil;
        white = (r + g + b) / 3;
    }
    return alpha >= 0.3 && white < 0.15 ? [NSString stringWithFormat:@"%.2f@%.2f", white, alpha] : nil;
}

static void findDark(UIView *view, UIView *window, CGFloat alpha, int depth, NSMutableArray<NSString *> *out) {
    if (view.hidden || view.alpha < 0.01 || depth > 40 || out.count > 20) return;
    alpha *= view.alpha;
    CGRect frame = [view convertRect:view.bounds toView:window];
    CGRect screen = CGRectIntersection(frame, window.bounds);
    BOOL covers = !CGRectIsNull(screen) && screen.size.width * screen.size.height > 0.6 * window.bounds.size.width * window.bounds.size.height;
    if (!covers) return;
    NSString *dark = darkness(view.backgroundColor) ?: (view.layer.backgroundColor ? darkness([UIColor colorWithCGColor:view.layer.backgroundColor]) : nil);
    if (dark && alpha > 0.05) {
        [out addObject:[NSString stringWithFormat:@"%@%@ bg %@ alpha %.2f", NSStringFromClass(view.class), view.accessibilityIdentifier.length ? [@" id=" stringByAppendingString:view.accessibilityIdentifier] : @"", dark, alpha]];
    }
    for (UIView *child in view.subviews) findDark(child, window, alpha, depth + 1, out);
}

static void logDarkness(UIView *anyView) {
    static int menus;
    if (menus++ >= 2) return;
    for (NSNumber *after in @[@0, @0.02, @0.05, @0.1, @0.2, @0.4]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(after.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindowScene *scene = anyView.window.windowScene;
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            for (UIWindow *window in scene.windows) {
                if (window.hidden) continue;
                NSMutableArray<NSString *> *dark = [NSMutableArray array];
                findDark(window, window, 1, 0, dark);
                [lines addObject:[NSString stringWithFormat:@"%@ level %.0f: %@", NSStringFromClass(window.class), window.windowLevel, dark.count ? [dark componentsJoinedByString:@"; "] : @"nothing dark over it"]];
            }
            SGLog(@"redesign player menu: %.2f s after the sheet began: %@", after.doubleValue, [lines componentsJoinedByString:@" | "]);
        });
    }
}

%hook _TtC22NavigationUI_SheetImpl27SheetPresentationController
- (void)presentationTransitionWillBegin {
    %orig;
    UIPresentationController *presentation = (UIPresentationController *)self;
    UIViewController *sheet = presentation.presentedViewController;
    if (!moreTappedRecently() || !holdsContextMenu(sheet, 0)) return;
    objc_setAssociatedObject(sheet, &kClaimKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    hidePresentation(presentation.presentedView, presentation.containerView);
    logDarkness(presentation.containerView ?: presentation.presentingViewController.view);
    // A claimed sheet whose menu is never taken over would stay out of sight with nothing in its place.
    __weak UIPresentationController *weak = presentation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kClaimWait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIPresentationController *strong = weak;
        UIViewController *presented = strong.presentedViewController;
        if (!presented || objc_getAssociatedObject(presented, &kTakenKey) || ![objc_getAssociatedObject(presented, &kClaimKey) boolValue]) return;
        SGLog(@"redesign player menu: no menu taken over in the ⋯'s sheet within %.0f s, the sheet shown", kClaimWait);
        objc_setAssociatedObject(presented, &kClaimKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        showPresentation(strong.presentedView, strong.containerView);
    });
}

- (void)containerViewDidLayoutSubviews {
    %orig;
    UIPresentationController *presentation = (UIPresentationController *)self;
    if ([objc_getAssociatedObject(presentation.presentedViewController, &kClaimKey) boolValue]) {
        hidePresentation(presentation.presentedView, presentation.containerView);
    }
}
%end

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    SGRPlayerMenuTakeover *t = takeoverFor((UIViewController *)self);
    if (t) pass(t);
}

- (void)viewDidLayoutSubviews {
    %orig;
    SGRPlayerMenuTakeover *t = takeoverFor((UIViewController *)self);
    if (t) pass(t);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    SGRPlayerMenuTakeover *t = objc_getAssociatedObject(self, &kTakeoverKey);
    if ([t isKindOfClass:SGRPlayerMenuTakeover.class]) pass(t);
}

// The sheet going away takes the card with it; a page of Spotify's pushed over the menu shows the sheet.
- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    SGRPlayerMenuTakeover *t = objc_getAssociatedObject(self, &kTakeoverKey);
    if (![t isKindOfClass:SGRPlayerMenuTakeover.class]) return;
    UINavigationController *navigation = ((UIViewController *)self).navigationController;
    UIViewController *sheet = t.sheet;
    BOOL leaving = !sheet.presentingViewController || sheet.isBeingDismissed || sheet.presentingViewController.isBeingDismissed;
    if (!leaving && navigation.viewControllers.count > 1) reveal(t, @"Spotify opened a page of its own on it");
    else closeCard(t);
}
%end

extern void SGToggleElementInspector(void);

%hook UIWindow
- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event {
    %orig;
    if (motion == UIEventSubtypeMotionShake) {
        SGToggleElementInspector();
    }
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    sgr_menuOn = YES;
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController", @"_TtC22NavigationUI_SheetImpl27SheetPresentationController"]);
}
