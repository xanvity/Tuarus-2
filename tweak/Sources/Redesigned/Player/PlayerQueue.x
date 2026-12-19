// Taurus 2 queue — native Spotify queue data, native-feeling Apple Music layout.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "Headers/SPTPlayer.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SleepTimer.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRTokens.h"

extern id SGLandscapeRegisteredPlayer(void);

static char kSGRQueueGestureKey, kSGRQueueTargetKey;
static void SGROpenQueue(void);

static UIColor *SGRQAccent(void) {
    return [UIColor colorWithRed:0.20 green:0.82 blue:0.43 alpha:1.0];
}

static NSString *SGRQTitle(SPTPlayerTrack *track) {
    NSString *value = track.trackTitle;
    return [value isKindOfClass:NSString.class] && value.length ? value : @"Unknown Track";
}

static NSString *SGRQArtist(SPTPlayerTrack *track) {
    NSString *value = track.artistName;
    return [value isKindOfClass:NSString.class] && value.length ? value : @"Unknown Artist";
}

static NSInteger SGRQSource(SPTPlayerTrack *track) {
    NSString *provider = [track.provider isKindOfClass:NSString.class] ? track.provider : @"";
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : @{};
    if ([provider isEqualToString:@"queue"] || [metadata[@"is_queued"] boolValue]) return 1;
    if ([provider isEqualToString:@"autoplay"] || [metadata[@"autoplay.is_autoplay"] boolValue]) return 2;
    return 0;
}

static NSString *SGRQUID(SPTPlayerTrack *track) {
    @try {
        id value = [track valueForKey:@"UID"];
        return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
    } @catch (__unused NSException *exception) {
        return nil;
    }
}

static BOOL SGRQIsRealTrack(id value) {
    if (![value isKindOfClass:NSClassFromString(@"SPTPlayerTrack")]) return NO;
    NSString *uri = SGURIString([value valueForKey:@"URI"]);
    if (!uri.length) return NO;
    return ![uri hasPrefix:@"spotify:delimiter"] && ![uri hasPrefix:@"spotify:meta:"];
}

@interface SPTPlayerQueue : NSObject
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *nextTracks;
@property (nonatomic, copy) NSString *revision;
@end

@interface NSObject (SGRQueuePrivateAPI)
- (void)fetchQueue:(void (^)(SPTPlayerQueue *queue))completion on:(dispatch_queue_t)queue;
- (id)setQueue:(SPTPlayerQueue *)queue;
@end

@interface SGRQueueCell : UITableViewCell
@property (nonatomic, strong) UIImageView *cover;
@property (nonatomic, strong) UILabel *trackTitle;
@property (nonatomic, strong) UILabel *artist;
@property (nonatomic, strong) UIImageView *reorderHandle;
@property (nonatomic, copy) NSString *representedURI;
@end

@implementation SGRQueueCell@end

@implementation SGRQueueCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleDefault;
    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.layer.cornerRadius = 5;
    _cover.backgroundColor = UIColor.tertiarySystemFillColor;
    [self.contentView addSubview:_cover];
    _trackTitle = [UILabel new];
    _trackTitle.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    _trackTitle.textColor = SGRPrimary();
    _trackTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_trackTitle];
    _artist = [UILabel new];
    _artist.font = [UIFont systemFontOfSize:13];
    _artist.textColor = SGRSecondary();
    _artist.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_artist];
    _reorderHandle = [UIImageView new];
    _reorderHandle.image = [UIImage systemImageNamed:@"line.3.horizontal"];
    _reorderHandle.tintColor = SGRSecondary();
    _reorderHandle.contentMode = UIViewContentModeScaleAspectFit;
    _reorderHandle.hidden = YES;
    [self.contentView addSubview:_reorderHandle];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.contentView.bounds.size.height;
    CGFloat left = 22;
    self.cover.frame = CGRectMake(left, (h - 44) / 2, 44, 44);
    CGFloat textX = left + 56;
    CGFloat right = self.reorderHandle.hidden ? 18 : 54;
    self.trackTitle.frame = CGRectMake(textX, 11, MAX(40, self.contentView.bounds.size.width - textX - right), 23);
    self.artist.frame = CGRectMake(textX, 34, MAX(40, self.contentView.bounds.size.width - textX - right), 19);
    self.reorderHandle.frame = CGRectMake(self.contentView.bounds.size.width - 42, (h - 22) / 2, 22, 22);
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.representedURI = nil;
    self.cover.image = [UIImage systemImageNamed:@"music.note"];
    self.reorderHandle.hidden = YES;
}
@end

@interface SGRQueueSheet@end

@interface SGRQueueSheet : UIViewController <SGPlayerStateObserver, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UILabel *heading;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIButton *clearButton;
@property (nonatomic, strong) UILabel *currentSection;
@property (nonatomic, strong) UIImageView *currentArtwork;
@property (nonatomic, strong) UILabel *currentTitle;
@property (nonatomic, strong) UILabel *currentArtist;
@property (nonatomic, strong) UIImageView *currentPlayback;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UILabel *queueCountLabel;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *tracks;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *historyTracks;
@property (nonatomic, copy) NSArray<NSArray<SPTPlayerTrack *> *> *trackGroups;
@property (nonatomic, copy) NSArray<NSString *> *groupTitles;
@property (nonatomic, strong) NSMutableSet<NSString *> *editableUIDs;
@property (nonatomic, assign) BOOL closing;
@property (nonatomic, assign) BOOL queueWriteInFlight;
@property (nonatomic, strong) UILongPressGestureRecognizer *reorderGesture;
@end

@implementation SGRQueueSheet@end

@implementation SGRQueueSheet

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tracks = @[];
    self.historyTracks = @[];
    self.trackGroups = @[];
    self.groupTitles = @[];
    self.editableUIDs = [NSMutableSet set];
    self.view.backgroundColor = UIColor.blackColor;
    self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    self.heading = [UILabel new];
    self.heading.text = @"Queue";
    self.heading.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.heading.textColor = SGRPrimary();
    self.heading.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.heading];

    self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.closeButton setImage:[UIImage systemImageNamed:@"chevron.down"] forState:UIControlStateNormal];
    self.closeButton.tintColor = SGRPrimary();
    self.closeButton.accessibilityLabel = @"Close Queue";
    [self.closeButton addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.closeButton];

    self.clearButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.clearButton setTitle:@"Clear" forState:UIControlStateNormal];
    self.clearButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [self.clearButton setTitleColor:SGRQAccent() forState:UIControlStateNormal];
    [self.clearButton addTarget:self action:@selector(clearQueue) forControlEvents:UIControlEventTouchUpInside];
    self.clearButton.hidden = YES;
    [self.view addSubview:self.clearButton];

    self.currentSection = [UILabel new];
    self.currentSection.text = @"Now Playing";
    self.currentSection.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.currentSection.textColor = SGRSecondary();
    [self.view addSubview:self.currentSection];

    self.currentArtwork = [UIImageView new];
    self.currentArtwork.contentMode = UIViewContentModeScaleAspectFill;
    self.currentArtwork.clipsToBounds = YES;
    self.currentArtwork.layer.cornerRadius = 5;
    self.currentArtwork.backgroundColor = UIColor.tertiarySystemFillColor;
    [self.view addSubview:self.currentArtwork];

    self.currentTitle = [UILabel new];
    self.currentTitle.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.currentTitle.textColor = SGRPrimary();
    self.currentTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:self.currentTitle];

    self.currentArtist = [UILabel new];
    self.currentArtist.font = [UIFont systemFontOfSize:13];
    self.currentArtist.textColor = SGRSecondary();
    self.currentArtist.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.view addSubview:self.currentArtist];

    self.currentPlayback = [UIImageView new];
    self.currentPlayback.image = [UIImage systemImageNamed:@"waveform"];
    self.currentPlayback.tintColor = SGRQAccent();
    self.currentPlayback.contentMode = UIViewContentModeScaleAspectFit;
    self.currentPlayback.accessibilityElementsHidden = YES;
    [self.view addSubview:self.currentPlayback];

    self.separator = [UIView new];
    self.separator.backgroundColor = SGRHairline();
    [self.view addSubview:self.separator];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.separatorColor = SGRHairline();
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 78, 0, 22);
    self.tableView.rowHeight = 68;
    self.tableView.estimatedRowHeight = 68;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.alwaysBounceVertical = YES;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.tableView registerClass:SGRQueueCell.class forCellReuseIdentifier:@"QueueTrack"];
    [self.view addSubview:self.tableView];

    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 42)];
    self.queueCountLabel = [UILabel new];
    self.queueCountLabel.font = [UIFont systemFontOfSize:13];
    self.queueCountLabel.textColor = SGRSecondary();
    self.queueCountLabel.textAlignment = NSTextAlignmentCenter;
    self.queueCountLabel.frame = CGRectMake(22, 8, footer.bounds.size.width - 44, 24);
    [footer addSubview:self.queueCountLabel];
    self.tableView.tableFooterView = footer;

    self.reorderGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleReorderGesture:)];
    self.reorderGesture.minimumPressDuration = 0.25;
    self.reorderGesture.cancelsTouchesInView = NO;
    [self.tableView addGestureRecognizer:self.reorderGesture];

    [self rebuild];
    [self refreshEditableUIDs];
    SGAddPlayerStateObserver(self);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat top = self.view.safeAreaInsets.top;
    CGFloat bottom = self.view.safeAreaInsets.bottom;
    self.closeButton.frame = CGRectMake(12, top + 4, 44, 44);
    self.heading.frame = CGRectMake(64, top + 8, w - 128, 36);
    self.clearButton.frame = CGRectMake(w - 72, top + 4, 60, 44);
    self.currentSection.frame = CGRectMake(22, top + 58, w - 44, 18);
    self.currentArtwork.frame = CGRectMake(22, top + 84, 52, 52);
    self.currentTitle.frame = CGRectMake(86, top + 84, w - 144, 24);
    self.currentArtist.frame = CGRectMake(86, top + 108, w - 144, 20);
    self.currentPlayback.frame = CGRectMake(w - 42, top + 98, 22, 22);
    self.separator.frame = CGRectMake(22, top + 151, w - 44, 0.5);
    CGFloat tableTop = top + 160;
    self.tableView.frame = CGRectMake(0, tableTop, w, MAX(80, h - tableTop - bottom));
    UIView *footer = self.tableView.tableFooterView;
    if (footer) {
        footer.frame = CGRectMake(0, 0, w, 42);
        self.queueCountLabel.frame = CGRectMake(22, 8, w - 44, 24);
        self.tableView.tableFooterView = footer;
    }
}

- (void)playerStateDidChange:- (void)playerStateDidChange:(SPTPlayerState *)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isViewLoaded && !self.closing) {
            [self rebuild];
            [self refreshEditableUIDs];
        }
    });
}

- (void)rebuild {
    SPTPlayerState *state = SGPlayerState();
    if (!state) return;
    self.currentTitle.text = SGRQTitle(state.track);
    self.currentArtist.text = SGRQArtist(state.track);
    NSString *currentURI = SGURIString(state.track.URI);
    NSString *artURI = nil;
    UIImage *art = SGRNowPlayingArtwork(&artURI, NULL);
    self.currentArtwork.image = [artURI isEqualToString:currentURI] ? art : [UIImage systemImageNamed:@"music.note"];
    self.currentArtwork.tintColor = UIColor.secondaryLabelColor;

    NSMutableArray<SPTPlayerTrack *> *future = [NSMutableArray array];
    NSMutableArray<SPTPlayerTrack *> *playingNext = [NSMutableArray array];
    NSMutableArray<SPTPlayerTrack *> *autoplay = [NSMutableArray array];
    for (id item in ([state.future isKindOfClass:NSArray.class] ? state.future : @[])) {
        if (!SGRQIsRealTrack(item)) continue;
        SPTPlayerTrack *track = item;
        [future addObject:track];
        if (SGRQSource(track) == 2) [autoplay addObject:track];
        else [playingNext addObject:track];
    }
    self.tracks = future;
    NSMutableArray *groups = [NSMutableArray array];
    NSMutableArray *titles = [NSMutableArray array];
    if (playingNext.count) {
        [groups addObject:[playingNext copy]];
        [titles addObject:@"Playing Next"];
    }
    if (autoplay.count) {
        [groups addObject:[autoplay copy]];
        [titles addObject:@"Autoplay"];
    }
    self.trackGroups = groups;
    self.groupTitles = titles;

    NSMutableArray<SPTPlayerTrack *> *history = [NSMutableArray array];
    NSString *current = currentURI ?: @"";
    for (id item in ([state.reverse isKindOfClass:NSArray.class] ? state.reverse : @[])) {
        if (!SGRQIsRealTrack(item)) continue;
        SPTPlayerTrack *track = item;
        NSString *uri = SGURIString(track.URI);
        if (uri.length && ![uri isEqualToString:current]) [history addObject:track];
    }
    self.historyTracks = history;
    self.queueCountLabel.text = future.count == 1 ? @"1 Song" : [NSString stringWithFormat:@"%lu Songs", (unsigned long)future.count];
    [self.tableView reloadData];
    [self updateClearButton];
}

- (void)updateClearButton {
    self.clearButton.hidden = self.editableUIDs.count == 0;
    self.clearButton.enabled = self.editableUIDs.count > 0 && !self.queueWriteInFlight;
    self.clearButton.alpha = self.clearButton.enabled ? 1.0 : 0.45;
}

- (void)clearQueue {
    if (!self.editableUIDs.count || self.queueWriteInFlight) return;
    [self mutateQueueRemovingUIDs:[self.editableUIDs copy]];
}

- (void)handleReorderGesture:(UILongPressGestureRecognizer *)gesture {
    CGPoint point = [gesture locationInView:self.tableView];
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            if (point.x < self.tableView.bounds.size.width - 58) return;
            NSIndexPath *indexPath = [self.tableView indexPathForRowAtPoint:point];
            if (!indexPath || ![self tableView:self.tableView canMoveRowAtIndexPath:indexPath]) return;
            [self.tableView beginInteractiveMovementForRowAtIndexPath:indexPath];
            break;
        }
        case UIGestureRecognizerStateChanged:
            [self.tableView updateInteractiveMovementTargetPosition:point];
            break;
        case UIGestureRecognizerStateEnded:
            [self.tableView endInteractiveMovement];
            break;
        default:
            [self.tableView cancelInteractiveMovement];
            break;
    }
}

- (void)refreshEditableUIDs- (void)refreshEditableUIDs {
    id player = SGLandscapeRegisteredPlayer();
    if (!player || ![player respondsToSelector:@selector(fetchQueue:on:)]) return;
    __weak typeof(self) weakSelf = self;
    @try {
        [player fetchQueue:^(SPTPlayerQueue *queue) {
            typeof(self) self = weakSelf;
            if (!self || !queue) return;
            NSMutableSet *uids = [NSMutableSet set];
            for (id track in queue.nextTracks) {
                NSString *uid = SGRQUID(track);
                if (uid) [uids addObject:uid];
            }
            self.editableUIDs = uids;
            [self updateClearButton];
            [self.tableView reloadData];
        } on:dispatch_get_main_queue()];
    } @catch (__unused NSException *exception) {}
}

- (BOOL)isEditableTrack:(SPTPlayerTrack *)track {
    NSString *uid = SGRQUID(track);
    return uid.length && [self.editableUIDs containsObject:uid];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    NSUInteger sections = self.trackGroups.count + (self.historyTracks.count ? 1 : 0);
    return MAX(1, sections);
}

- (BOOL)isHistorySection:(NSInteger)section {
    return self.historyTracks.count > 0 && section == self.trackGroups.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if ([self isHistorySection:section]) return self.historyTracks.count;
    if (section < self.trackGroups.count) return self.trackGroups[(NSUInteger)section].count;
    return self.trackGroups.count || self.historyTracks.count ? 0 : 1;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (section >= self.groupTitles.count && ![self isHistorySection:section]) return nil;
    UITableViewHeaderFooterView *header = [tableView dequeueReusableHeaderFooterViewWithIdentifier:@"QueueSectionHeader"];
    if (!header) header = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:@"QueueSectionHeader"];
    header.contentView.backgroundColor = UIColor.blackColor;
    UILabel *label = [header.contentView viewWithTag:7001];
    if (!label) {
        label = [UILabel new];
        label.tag = 7001;
        label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        label.textColor = SGRPrimary();
        [header.contentView addSubview:label];
    }
    label.frame = CGRectMake(22, 8, tableView.bounds.size.width - 44, 26);
    label.text = [self isHistorySection:section] ? @"Recently Played" : self.groupTitles[(NSUInteger)section];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return (section < self.groupTitles.count || [self isHistorySection:section]) ? 40 : 0.01;
}

- (SPTPlayerTrack *)trackAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isHistorySection:indexPath.section]) {
        return indexPath.row < self.historyTracks.count ? self.historyTracks[(NSUInteger)indexPath.row] : nil;
    }
    if (indexPath.section >= self.trackGroups.count) return nil;
    NSArray *group = self.trackGroups[(NSUInteger)indexPath.section];
    return indexPath.row < group.count ? group[(NSUInteger)indexPath.row] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.trackGroups.count && !self.historyTracks.count) {
        UITableViewCell *empty = [tableView dequeueReusableCellWithIdentifier:@"QueueEmpty"];
        if (!empty) empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"QueueEmpty"];
        empty.backgroundColor = UIColor.clearColor;
        empty.contentView.backgroundColor = UIColor.clearColor;
        empty.textLabel.text = @"Nothing Up Next";
        empty.textLabel.textColor = SGRSecondary();
        empty.textLabel.font = [UIFont systemFontOfSize:14];
        empty.selectionStyle = UITableViewCellSelectionStyleNone;
        return empty;
    }
    SGRQueueCell *cell = [tableView dequeueReusableCellWithIdentifier:@"QueueTrack" forIndexPath:indexPath];
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    if (!track) return cell;
    NSString *uri = SGURIString(track.URI);
    cell.representedURI = uri;
    cell.trackTitle.text = SGRQTitle(track);
    cell.artist.text = SGRQArtist(track);
    cell.cover.image = [UIImage systemImageNamed:@"music.note"];
    cell.cover.tintColor = SGRSecondary();
    BOOL editable = ![self isHistorySection:indexPath.section] && [self isEditableTrack:track];
    cell.reorderHandle.hidden = !editable;
    cell.selectionStyle = [self isHistorySection:indexPath.section] ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
    __weak SGRQueueCell *weakCell = cell;
    SGRLoadTrackArtwork(track, ^(UIImage *image) {
        if (image && [weakCell.representedURI isEqualToString:uri]) weakCell.cover.image = image;
    });
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isHistorySection:indexPath.section]) return NO;
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    return track && [self isEditableTrack:track];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isHistorySection:indexPath.section]) return NO;
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    return track && [self isEditableTrack:track];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    if (!track || [self isHistorySection:indexPath.section]) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        return;
    }
    id player = SGLandscapeRegisteredPlayer();
    if ([player respondsToSelector:@selector(skipToNextTrackWithOptions:track:)]) {
        [player skipToNextTrackWithOptions:nil track:track];
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath toProposedIndexPath:(NSIndexPath *)proposedIndexPath {
    if (sourceIndexPath.section != proposedIndexPath.section || sourceIndexPath.section >= self.trackGroups.count) return sourceIndexPath;
    NSArray *group = self.trackGroups[(NSUInteger)sourceIndexPath.section];
    if (proposedIndexPath.row < group.count && [self isEditableTrack:group[(NSUInteger)proposedIndexPath.row]]) return proposedIndexPath;
    return sourceIndexPath;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (sourceIndexPath.section != destinationIndexPath.section || sourceIndexPath.section >= self.trackGroups.count) return;
    NSMutableArray *ordered = [self.trackGroups[(NSUInteger)sourceIndexPath.section] mutableCopy];
    if (sourceIndexPath.row >= ordered.count || destinationIndexPath.row >= ordered.count) return;
    SPTPlayerTrack *moving = ordered[sourceIndexPath.row];
    [ordered removeObjectAtIndex:sourceIndexPath.row];
    [ordered insertObject:moving atIndex:destinationIndexPath.row];
    NSMutableArray *groups = [self.trackGroups mutableCopy];
    groups[(NSUInteger)sourceIndexPath.section] = ordered;
    self.trackGroups = groups;
    SPTPlayerTrack *nextEditable = nil;
    for (NSUInteger i = destinationIndexPath.row + 1; i < ordered.count; i++) {
        SPTPlayerTrack *candidate = ordered[i];
        if ([self isEditableTrack:candidate]) { nextEditable = candidate; break; }
    }
    [self persistMoveOfTrack:moving beforeTrack:nextEditable];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSString *uid = SGRQUID([self trackAtIndexPath:indexPath]);
    if (uid) [self mutateQueueRemovingUIDs:[NSSet setWithObject:uid]];
}

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)sourceIndexPath toProposedIndexPath:(NSIndexPath *)proposedIndexPath {
    if (proposedIndexPath.section != sourceIndexPath.section || sourceIndexPath.section >= self.trackGroups.count) return sourceIndexPath;
    NSArray *group = self.trackGroups[(NSUInteger)sourceIndexPath.section];
    if (proposedIndexPath.row < group.count && [self isEditableTrack:group[(NSUInteger)proposedIndexPath.row]]) return proposedIndexPath;
    return sourceIndexPath;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)sourceIndexPath toIndexPath:(NSIndexPath *)destinationIndexPath {
    if (sourceIndexPath.section != destinationIndexPath.section || sourceIndexPath.section >= self.trackGroups.count) return;
    NSMutableArray *ordered = [self.trackGroups[(NSUInteger)sourceIndexPath.section] mutableCopy];
    if (sourceIndexPath.row >= ordered.count || destinationIndexPath.row >= ordered.count) return;
    SPTPlayerTrack *moving = ordered[sourceIndexPath.row];
    [ordered removeObjectAtIndex:sourceIndexPath.row];
    [ordered insertObject:moving atIndex:destinationIndexPath.row];
    NSMutableArray *groups = [self.trackGroups mutableCopy];
    groups[(NSUInteger)sourceIndexPath.section] = ordered;
    self.trackGroups = groups;

    SPTPlayerTrack *nextEditable = nil;
    for (NSUInteger i = destinationIndexPath.row + 1; i < ordered.count; i++) {
        SPTPlayerTrack *candidate = ordered[i];
        if ([self isEditableTrack:candidate]) { nextEditable = candidate; break; }
    }
    [self persistMoveOfTrack:moving beforeTrack:nextEditable];
}

- (void)mutateQueueRemovingUIDs:(NSSet<NSString *> *)uids {
    [self mutateQueue:@"remove" mutation:^BOOL(NSMutableArray *nextTracks) {
        NSUInteger before = nextTracks.count;
        NSIndexSet *indexes = [nextTracks indexesOfObjectsPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
            return [uids containsObject:SGRQUID(obj) ?: @""];
        }];
        [nextTracks removeObjectsAtIndexes:indexes];
        return nextTracks.count != before;
    }];
}

- (void)persistMoveOfTrack:(SPTPlayerTrack *)moving beforeTrack:(SPTPlayerTrack *)beforeTrack {
    NSString *movingUID = SGRQUID(moving);
    NSString *beforeUID = SGRQUID(beforeTrack);
    if (!movingUID.length) {
        [self refreshEditableUIDs];
        [self.tableView reloadData];
        return;
    }
    [self mutateQueue:@"reorder" mutation:^BOOL(NSMutableArray *nextTracks) {
        NSUInteger source = [nextTracks indexOfObjectPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
            return [movingUID isEqualToString:SGRQUID(obj)];
        }];
        if (source == NSNotFound) return NO;
        id item = nextTracks[source];
        [nextTracks removeObjectAtIndex:source];
        NSUInteger destination = NSNotFound;
        if (beforeUID.length) {
            destination = [nextTracks indexOfObjectPassingTest:^BOOL(id obj, NSUInteger idx, BOOL *stop) {
                return [beforeUID isEqualToString:SGRQUID(obj)];
            }];
        }
        if (destination == NSNotFound) destination = nextTracks.count;
        [nextTracks insertObject:item atIndex:destination];
        return YES;
    }];
}

- (void)mutateQueue:(NSString *)operation mutation:(BOOL (^)(NSMutableArray *nextTracks))mutation {
    if (self.queueWriteInFlight) return;
    id player = SGLandscapeRegisteredPlayer();
    if (!player || ![player respondsToSelector:@selector(fetchQueue:on:)] || ![player respondsToSelector:@selector(setQueue:)]) {
        [self showQueueError:@"Spotify queue editing is unavailable in this player session."];
        return;
    }
    self.queueWriteInFlight = YES;
    [self updateClearButton];
    __weak typeof(self) weakSelf = self;
    @try {
        [player fetchQueue:^(SPTPlayerQueue *queue) {
            typeof(self) self = weakSelf;
            if (!self) return;
            if (!queue) {
                self.queueWriteInFlight = NO;
                [self updateRemoveTitle];
                [self showQueueError:@"Spotify did not return a queue. Try again."];
                return;
            }
            @try {
                NSMutableArray *nextTracks = [queue.nextTracks mutableCopy] ?: [NSMutableArray array];
                if (!mutation(nextTracks)) {
                    self.queueWriteInFlight = NO;
                    [self updateRemoveTitle];
                    [self refreshEditableUIDs];
                    [self.tableView reloadData];
                    [self showQueueError:@"That track is no longer in the editable queue. The queue was not changed."];
                    return;
                }
                id queueCopy = [(id<NSCopying>)queue copyWithZone:nil];
                if (![queueCopy respondsToSelector:NSSelectorFromString(@"setNextTracks:")]) {
                    self.queueWriteInFlight = NO;
                    [self updateRemoveTitle];
                    [self showQueueError:@"Spotify returned a queue that cannot be edited in this version."];
                    return;
                }
                ((void (*)(id, SEL, id))objc_msgSend)(queueCopy, NSSelectorFromString(@"setNextTracks:"), nextTracks);
                SEL setWithOptions = NSSelectorFromString(@"setQueue:options:");
                Class optionsClass = NSClassFromString(@"SPTCommandOptions");
                id options = optionsClass ? [optionsClass new] : nil;
                SEL overrideSelector = NSSelectorFromString(@"setOverrideRestrictions:");
                if ([options respondsToSelector:overrideSelector]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(options, overrideSelector, YES);
                }
                if ([player respondsToSelector:setWithOptions] && options) {
                    ((id (*)(id, SEL, id, id))objc_msgSend)(player, setWithOptions, queueCopy, options);
                } else if ([player respondsToSelector:@selector(setQueue:)]) {
                    [player setQueue:queueCopy];
                } else {
                    self.queueWriteInFlight = NO;
                    [self updateRemoveTitle];
                    [self showQueueError:@"Spotify does not expose queue editing in this version."];
                    return;
                }
                self.queueWriteInFlight = NO;
                [self.selectedUIDs removeAllObjects];
                [self updateRemoveTitle];
                [self refreshEditableUIDs];
                [self rebuild];
                if (self.editingQueue) [self.tableView setEditing:YES animated:NO];
            } @catch (NSException *exception) {
                self.queueWriteInFlight = NO;
                [self updateRemoveTitle];
                [self showQueueError:@"Spotify rejected the queue change. Nothing else was changed."];
            }
        } on:dispatch_get_main_queue()];
    } @catch (__unused NSException *exception) {
        self.queueWriteInFlight = NO;
        [self updateRemoveTitle];
        [self showQueueError:@"Spotify could not read the queue. Try again."];
    }
}

- (void)showQueueError:(NSString *)message {
    if (!self.view.window || self.closing) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Queue" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)close {
    if (self.closing) return;
    self.closing = YES;
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

@interface SGRQueueTapTarget : NSObject
- (void)open:(UITapGestureRecognizer *)gesture;
@end

@implementation SGRQueueTapTarget
- (void)open:(__unused UITapGestureRecognizer *)gesture { SGROpenQueue(); }
@end

static UIViewController *SGRQTop(UIViewController *controller) {
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) {
        controller = controller.presentedViewController;
    }
    if ([controller isKindOfClass:UINavigationController.class]) {
        return SGRQTop(((UINavigationController *)controller).visibleViewController);
    }
    if ([controller isKindOfClass:UITabBarController.class]) {
        return SGRQTop(((UITabBarController *)controller).selectedViewController);
    }
    return controller;
}

static void SGROpenQueue(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) { window = candidate; break; }
        }
        if (window) break;
    }
    if (!window.rootViewController) return;
    UIViewController *top = SGRQTop(window.rootViewController);
    if (!top || top.presentedViewController) return;
    SGRQueueSheet *sheet = [SGRQueueSheet new];
    sheet.modalPresentationStyle = UIModalPresentationFullScreen;
    sheet.modalTransitionStyle = UIModalTransitionStyleCoverVertical;
    [top presentViewController:sheet animated:YES completion:nil];
}

void SGRInstallCustomQueue(UIView *button) {
    if (!button || objc_getAssociatedObject(button, &kSGRQueueGestureKey)) return;
    SGRQueueTapTarget *target = [SGRQueueTapTarget new];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:target action:@selector(open:)];
    tap.cancelsTouchesInView = YES;
    objc_setAssociatedObject(button, &kSGRQueueTargetKey, target, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, &kSGRQueueGestureKey, tap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button addGestureRecognizer:tap];
}
