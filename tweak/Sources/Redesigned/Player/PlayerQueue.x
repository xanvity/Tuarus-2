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
@property (nonatomic, copy) NSString *representedURI;
@end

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
    _cover.layer.cornerRadius = SGRRadiusThumb;
    _cover.backgroundColor = UIColor.tertiarySystemFillColor;
    [self.contentView addSubview:_cover];

    _trackTitle = [UILabel new];
    _trackTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _trackTitle.textColor = SGRPrimary();
    _trackTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_trackTitle];

    _artist = [UILabel new];
    _artist.font = [UIFont systemFontOfSize:13];
    _artist.textColor = SGRSecondary();
    _artist.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_artist];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = self.contentView.bounds.size.height;
    CGFloat left = self.isEditing ? 48 : 20;
    self.cover.frame = CGRectMake(left, (h - 48) / 2, 48, 48);
    CGFloat textX = left + 60;
    CGFloat right = self.showsReorderControl ? 42 : 18;
    self.trackTitle.frame = CGRectMake(textX, 12, MAX(40, self.contentView.bounds.size.width - textX - right), 22);
    self.artist.frame = CGRectMake(textX, 35, MAX(40, self.contentView.bounds.size.width - textX - right), 19);
}
- (void)prepareForReuse {
    [super prepareForReuse];
    self.representedURI = nil;
    self.cover.image = [UIImage systemImageNamed:@"music.note"];
}
@end

@interface SGRQueueSheet : UIViewController <SGPlayerStateObserver, UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIView *grabber;
@property (nonatomic, strong) UILabel *heading;
@property (nonatomic, strong) UIButton *editButton;
@property (nonatomic, strong) UILabel *currentSection;
@property (nonatomic, strong) UIImageView *currentArtwork;
@property (nonatomic, strong) UILabel *currentTitle;
@property (nonatomic, strong) UILabel *currentArtist;
@property (nonatomic, strong) UIButton *currentPlayback;
@property (nonatomic, strong) UIView *separator;
@property (nonatomic, strong) UILabel *upNextHeading;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UIView *bottomBar;
@property (nonatomic, strong) UISlider *progressSlider;
@property (nonatomic, strong) UILabel *elapsedLabel;
@property (nonatomic, strong) UILabel *remainingLabel;
@property (nonatomic, strong) UIButton *previousButton;
@property (nonatomic, strong) UIButton *playPauseButton;
@property (nonatomic, strong) UIButton *nextButton;
@property (nonatomic, strong) UIView *transportBar;
@property (nonatomic, strong) UIButton *shuffleButton;
@property (nonatomic, strong) UIButton *repeatButton;
@property (nonatomic, strong) UIButton *timerButton;
@property (nonatomic, strong) UIView *editBar;
@property (nonatomic, strong) UIButton *removeButton;
@property (nonatomic, copy) NSArray<SPTPlayerTrack *> *tracks;
@property (nonatomic, copy) NSArray<NSArray<SPTPlayerTrack *> *> *trackGroups;
@property (nonatomic, copy) NSArray<NSString *> *groupTitles;
@property (nonatomic, strong) NSMutableSet<NSString *> *editableUIDs;
@property (nonatomic, strong) NSMutableSet<NSString *> *selectedUIDs;
@property (nonatomic, assign) BOOL editingQueue;
@property (nonatomic, assign) BOOL closing;
@property (nonatomic, assign) BOOL queueWriteInFlight;
@end

@implementation SGRQueueSheet

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tracks = @[];
    self.trackGroups = @[];
    self.groupTitles = @[];
    self.editableUIDs = [NSMutableSet set];
    self.selectedUIDs = [NSMutableSet set];
    self.view.backgroundColor = SGRNeutralField();
    self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    self.panel = [UIView new];
    self.panel.backgroundColor = SGRNeutralField();
    self.panel.layer.cornerRadius = 0;
    self.panel.clipsToBounds = NO;
    [self.view addSubview:self.panel];

    self.grabber = [[UIView alloc] initWithFrame:CGRectZero];
    self.grabber.backgroundColor = UIColor.tertiaryLabelColor;
    self.grabber.layer.cornerRadius = 2;
    self.grabber.hidden = YES; // The system sheet supplies the native grabber.
    self.grabber.userInteractionEnabled = NO;
    [self.panel addSubview:self.grabber];

    self.heading = [UILabel new];
    self.heading.text = @"Queue";
    self.heading.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    self.heading.textColor = SGRPrimary();
    [self.panel addSubview:self.heading];

    self.editButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.editButton setTitle:@"Edit" forState:UIControlStateNormal];
    self.editButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [self.editButton addTarget:self action:@selector(toggleEditing) forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:self.editButton];

    self.currentSection = [UILabel new];
    self.currentSection.text = @"Currently Playing";
    self.currentSection.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    self.currentSection.textColor = SGRSecondary();
    [self.panel addSubview:self.currentSection];

    self.currentArtwork = [UIImageView new];
    self.currentArtwork.contentMode = UIViewContentModeScaleAspectFill;
    self.currentArtwork.clipsToBounds = YES;
    self.currentArtwork.layer.cornerRadius = SGRRadiusThumb;
    self.currentArtwork.backgroundColor = UIColor.tertiarySystemFillColor;
    [self.panel addSubview:self.currentArtwork];

    self.currentTitle = [UILabel new];
    self.currentTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.currentTitle.textColor = SGRPrimary();
    self.currentTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.panel addSubview:self.currentTitle];

    self.currentArtist = [UILabel new];
    self.currentArtist.font = [UIFont systemFontOfSize:13];
    self.currentArtist.textColor = SGRSecondary();
    self.currentArtist.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.panel addSubview:self.currentArtist];

    self.currentPlayback = [UIButton buttonWithType:UIButtonTypeSystem];
    self.currentPlayback.tintColor = SGRPrimary();
    [self.currentPlayback addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
    [self.panel addSubview:self.currentPlayback];

    self.separator = [UIView new];
    self.separator.backgroundColor = SGRHairline();
    [self.panel addSubview:self.separator];

    self.upNextHeading = [UILabel new];
    self.upNextHeading.text = @"Up Next";
    self.upNextHeading.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    self.upNextHeading.textColor = SGRPrimary();
    [self.panel addSubview:self.upNextHeading];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.separatorColor = SGRHairline();
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 80, 0, 22);
    self.tableView.rowHeight = 68;
    self.tableView.estimatedRowHeight = 68;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.alwaysBounceVertical = YES;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.tableView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.tableView registerClass:SGRQueueCell.class forCellReuseIdentifier:@"QueueTrack"];
    [self.panel addSubview:self.tableView];

    self.bottomBar = [UIView new];
    self.bottomBar.backgroundColor = self.panel.backgroundColor;
    [self.panel addSubview:self.bottomBar];

    self.shuffleButton = [self optionButton:@"Shuffle" symbol:@"shuffle" action:@selector(toggleShuffle)];
    self.repeatButton = [self optionButton:@"Repeat" symbol:@"repeat" action:@selector(toggleRepeat)];
    self.timerButton = [self optionButton:@"Sleep Timer" symbol:@"timer" action:@selector(showTimer)];
    [self.bottomBar addSubview:self.shuffleButton];
    [self.bottomBar addSubview:self.repeatButton];
    [self.bottomBar addSubview:self.timerButton];

    self.transportBar = [UIView new];
    self.transportBar.backgroundColor = self.panel.backgroundColor;
    [self.panel addSubview:self.transportBar];

    self.progressSlider = [UISlider new];
    self.progressSlider.minimumValue = 0;
    self.progressSlider.maximumValue = 1;
    self.progressSlider.minimumTrackTintColor = SGRPrimary();
    self.progressSlider.maximumTrackTintColor = [SGRPrimary() colorWithAlphaComponent:0.22];
    [self.progressSlider addTarget:self action:@selector(updateSeekPreview:) forControlEvents:UIControlEventValueChanged];
    [self.progressSlider addTarget:self action:@selector(commitSeek:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [self.transportBar addSubview:self.progressSlider];

    self.elapsedLabel = [UILabel new];
    self.elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.elapsedLabel.textColor = SGRSecondary();
    [self.transportBar addSubview:self.elapsedLabel];

    self.remainingLabel = [UILabel new];
    self.remainingLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
    self.remainingLabel.textColor = SGRSecondary();
    self.remainingLabel.textAlignment = NSTextAlignmentRight;
    [self.transportBar addSubview:self.remainingLabel];

    self.previousButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.previousButton setImage:[UIImage systemImageNamed:@"backward.end.fill"] forState:UIControlStateNormal];
    [self.previousButton addTarget:self action:@selector(skipPrevious) forControlEvents:UIControlEventTouchUpInside];
    [self.transportBar addSubview:self.previousButton];

    self.playPauseButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.playPauseButton.tintColor = SGRPrimary();
    [self.playPauseButton addTarget:self action:@selector(togglePlayback) forControlEvents:UIControlEventTouchUpInside];
    [self.transportBar addSubview:self.playPauseButton];

    self.nextButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.nextButton setImage:[UIImage systemImageNamed:@"forward.end.fill"] forState:UIControlStateNormal];
    [self.nextButton addTarget:self action:@selector(skipNext) forControlEvents:UIControlEventTouchUpInside];
    [self.transportBar addSubview:self.nextButton];

    self.editBar = [UIView new];
    self.editBar.backgroundColor = self.panel.backgroundColor;
    self.editBar.hidden = YES;
    [self.panel addSubview:self.editBar];

    self.removeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.removeButton setTitle:@"Remove" forState:UIControlStateNormal];
    self.removeButton.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [self.removeButton setTitleColor:UIColor.systemRedColor forState:UIControlStateNormal];
    [self.removeButton addTarget:self action:@selector(removeSelectedTracks) forControlEvents:UIControlEventTouchUpInside];
    [self.editBar addSubview:self.removeButton];

    [self rebuild];
    [self refreshEditableUIDs];
    SGAddPlayerStateObserver(self);
}

- (UIButton *)optionButton:(NSString *)title symbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    [button setTitle:[@"  " stringByAppendingString:title] forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    button.tintColor = SGRPrimary();
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat panelHeight = h;
    CGFloat topInset = self.view.safeAreaInsets.top;
    CGFloat bottomInset = self.view.safeAreaInsets.bottom;
    self.panel.frame = self.view.bounds;

    self.grabber.frame = CGRectMake((w - 36) / 2, 9, 36, 4);
    self.heading.frame = CGRectMake(22, topInset + 24, w - 112, 34);
    self.editButton.frame = CGRectMake(w - 78, topInset + 20, 56, 40);

    self.currentSection.frame = CGRectMake(22, topInset + 59, w - 44, 18);
    self.currentArtwork.frame = CGRectMake(22, topInset + 82, 56, 56);
    self.currentTitle.frame = CGRectMake(90, topInset + 84, w - 158, 23);
    self.currentArtist.frame = CGRectMake(90, topInset + 108, w - 158, 20);
    self.currentPlayback.frame = CGRectMake(w - 58, topInset + 92, 36, 36);

    self.separator.frame = CGRectMake(22, topInset + 148, w - 44, 0.5);
    self.upNextHeading.frame = CGRectMake(22, topInset + 205, w - 44, 26);

    CGFloat editHeight = self.editingQueue ? 64 : 0;
    self.bottomBar.frame = CGRectMake(22, topInset + 154, w - 44, 42);
    CGFloat optionWidth = (w - 44) / 3.0;
    self.shuffleButton.frame = CGRectMake(0, 0, optionWidth - 5, 40);
    self.repeatButton.frame = CGRectMake(optionWidth, 0, optionWidth - 5, 40);
    self.timerButton.frame = CGRectMake(optionWidth * 2, 0, optionWidth - 5, 40);

    CGFloat transportHeight = 126;
    self.transportBar.frame = CGRectMake(22, panelHeight - transportHeight - bottomInset, w - 44, transportHeight);
    self.progressSlider.frame = CGRectMake(0, 0, w - 44, 24);
    self.elapsedLabel.frame = CGRectMake(0, 23, 80, 18);
    self.remainingLabel.frame = CGRectMake(w - 124, 23, 80, 18);
    CGFloat center = (w - 44) / 2;
    self.previousButton.frame = CGRectMake(center - 94, 58, 48, 48);
    self.playPauseButton.frame = CGRectMake(center - 28, 54, 56, 56);
    self.nextButton.frame = CGRectMake(center + 46, 58, 48, 48);

    self.editBar.frame = CGRectMake(0, panelHeight - transportHeight - 64 - bottomInset, w, 64);
    self.removeButton.frame = CGRectMake(22, 8, w - 44, 48);
    CGFloat tableTop = topInset + 204;
    CGFloat tableBottom = panelHeight - transportHeight - bottomInset - editHeight;
    self.tableView.frame = CGRectMake(0, tableTop, w, MAX(80, tableBottom - tableTop));
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.isViewLoaded && !self.closing && !self.editingQueue) [self rebuild];
    });
}

- (void)rebuild {
    SPTPlayerState *state = SGPlayerState();
    if (!state) return;

    self.currentTitle.text = SGRQTitle(state.track);
    self.currentArtist.text = SGRQArtist(state.track);
    [self.currentPlayback setImage:[UIImage systemImageNamed:state.isPaused ? @"play.fill" : @"pause.fill"] forState:UIControlStateNormal];
    [self.playPauseButton setImage:[UIImage systemImageNamed:state.isPaused ? @"play.fill" : @"pause.fill"] forState:UIControlStateNormal];
    self.playPauseButton.accessibilityLabel = state.isPaused ? @"Play" : @"Pause";
    double duration = MAX(0, state.duration);
    double position = MIN(duration, MAX(0, state.position));
    self.progressSlider.value = duration > 0 ? (float)(position / duration) : 0;
    self.elapsedLabel.text = [self timeString:position];
    self.remainingLabel.text = duration > 0 ? [NSString stringWithFormat:@"-%@", [self timeString:duration - position]] : @"--:--";

    NSString *currentURI = SGURIString(state.track.URI);
    NSString *artURI = nil;
    UIImage *art = SGRNowPlayingArtwork(&artURI, NULL);
    self.currentArtwork.image = [artURI isEqualToString:currentURI] ? art : [UIImage systemImageNamed:@"music.note"];
    self.currentArtwork.tintColor = UIColor.secondaryLabelColor;

    NSMutableArray *future = [NSMutableArray array];
    for (id item in ([state.future isKindOfClass:NSArray.class] ? state.future : @[])) {
        if (SGRQIsRealTrack(item)) [future addObject:item];
    }
    self.tracks = future;

    NSMutableArray *groups = [NSMutableArray array];
    NSMutableArray *titles = [NSMutableArray array];
    NSMutableArray *run = nil;
    NSInteger runSource = -1;
    for (SPTPlayerTrack *track in future) {
        NSInteger source = SGRQSource(track);
        if (run.count && source != runSource) {
            [groups addObject:[run copy]];
            [titles addObject:runSource == 1 ? @"Playing Next" : runSource == 2 ? @"Autoplay" : @"Continue Playing"];
            run = nil;
        }
        if (!run) run = [NSMutableArray array];
        runSource = source;
        [run addObject:track];
    }
    if (run.count) {
        [groups addObject:[run copy]];
        [titles addObject:runSource == 1 ? @"Playing Next" : runSource == 2 ? @"Autoplay" : @"Continue Playing"];
    }
    self.trackGroups = groups;
    self.groupTitles = titles;
    [self.tableView reloadData];

    self.shuffleButton.tintColor = state.options.shufflingContext ? SGRQAccent() : UIColor.labelColor;
    BOOL repeating = state.options.repeatingContext || state.options.repeatingTrack;
    self.repeatButton.tintColor = repeating ? SGRQAccent() : UIColor.labelColor;
    [self.repeatButton setImage:[UIImage systemImageNamed:state.options.repeatingTrack ? @"repeat.1" : @"repeat"] forState:UIControlStateNormal];
    self.timerButton.tintColor = (SGSleepTimerCurrentMode() != SGSleepTimerOff || state.sleepTimer) ? SGRQAccent() : UIColor.labelColor;
}

- (void)refreshEditableUIDs {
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
            if (!self.editingQueue) [self.tableView reloadData];
        } on:dispatch_get_main_queue()];
    } @catch (__unused NSException *exception) {}
}

- (BOOL)isEditableTrack:(SPTPlayerTrack *)track {
    NSString *uid = SGRQUID(track);
    return uid.length && [self.editableUIDs containsObject:uid];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.trackGroups.count ? self.trackGroups.count : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.trackGroups.count ? self.trackGroups[(NSUInteger)section].count : 1;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (!self.trackGroups.count || section >= self.groupTitles.count) return nil;
    UITableViewHeaderFooterView *header = [tableView dequeueReusableHeaderFooterViewWithIdentifier:@"QueueSectionHeader"];
    if (!header) header = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:@"QueueSectionHeader"];
    UILabel *label = [header.contentView viewWithTag:7001];
    if (!label) {
        label = [UILabel new];
        label.tag = 7001;
        label.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        label.textColor = SGRPrimary();
        [header.contentView addSubview:label];
    }
    label.frame = CGRectMake(22, 9, tableView.bounds.size.width - 44, 27);
    label.text = self.groupTitles[section];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return self.trackGroups.count ? 42 : 8;
}

- (SPTPlayerTrack *)trackAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section >= self.trackGroups.count) return nil;
    NSArray *group = self.trackGroups[(NSUInteger)indexPath.section];
    return indexPath.row < group.count ? group[(NSUInteger)indexPath.row] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.trackGroups.count) {
        UITableViewCell *empty = [tableView dequeueReusableCellWithIdentifier:@"QueueEmpty"];
        if (!empty) empty = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"QueueEmpty"];
        empty.backgroundColor = UIColor.clearColor;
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
    cell.showsReorderControl = self.editingQueue && [self isEditableTrack:track];

    if (self.editingQueue) {
        NSString *uid = SGRQUID(track);
        cell.accessoryType = uid && [self.selectedUIDs containsObject:uid] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.selectionStyle = [self isEditableTrack:track] ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    } else {
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    }

    __weak SGRQueueCell *weakCell = cell;
    SGRLoadTrackArtwork(track, ^(UIImage *image) {
        if (image && [weakCell.representedURI isEqualToString:uri]) weakCell.cover.image = image;
    });
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    return track && [self isEditableTrack:track];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    return track && [self isEditableTrack:track];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    SPTPlayerTrack *track = [self trackAtIndexPath:indexPath];
    if (!track) return;
    if (self.editingQueue) {
        if (![self isEditableTrack:track]) {
            [tableView deselectRowAtIndexPath:indexPath animated:YES];
            return;
        }
        NSString *uid = SGRQUID(track);
        if ([self.selectedUIDs containsObject:uid]) [self.selectedUIDs removeObject:uid];
        else [self.selectedUIDs addObject:uid];
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        [self updateRemoveTitle];
        return;
    }
    id player = SGLandscapeRegisteredPlayer();
    if ([player respondsToSelector:@selector(skipToNextTrackWithOptions:track:)]) {
        [player skipToNextTrackWithOptions:nil track:track];
    }
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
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

- (void)toggleEditing {
    self.editingQueue = !self.editingQueue;
    [self.selectedUIDs removeAllObjects];
    [self.editButton setTitle:self.editingQueue ? @"Done" : @"Edit" forState:UIControlStateNormal];
    self.bottomBar.hidden = self.editingQueue;
    self.editBar.hidden = !self.editingQueue;
    self.tableView.allowsMultipleSelectionDuringEditing = self.editingQueue;
    [self.tableView setEditing:self.editingQueue animated:YES];
    [self updateRemoveTitle];
    [self.view setNeedsLayout];
    [self.view layoutIfNeeded];
    [self.tableView reloadData];
}

- (void)updateRemoveTitle {
    NSUInteger count = self.selectedUIDs.count;
    NSString *title = count ? [NSString stringWithFormat:@"Remove (%lu)", (unsigned long)count] : @"Remove";
    [self.removeButton setTitle:title forState:UIControlStateNormal];
    self.removeButton.enabled = count > 0 && !self.queueWriteInFlight;
    self.removeButton.alpha = self.removeButton.enabled ? 1 : 0.45;
}

- (void)removeSelectedTracks {
    if (!self.selectedUIDs.count || self.queueWriteInFlight) return;
    [self mutateQueueRemovingUIDs:[self.selectedUIDs copy]];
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
    [self updateRemoveTitle];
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

- (NSString *)timeString:(double)seconds {
    NSInteger total = MAX(0, (NSInteger)seconds);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

- (void)updateSeekPreview:(UISlider *)slider {
    SPTPlayerState *state = SGPlayerState();
    double duration = state ? MAX(0, state.duration) : 0;
    double position = duration * slider.value;
    self.elapsedLabel.text = [self timeString:position];
    self.remainingLabel.text = duration > 0 ? [NSString stringWithFormat:@"-%@", [self timeString:duration - position]] : @"--:--";
}

- (void)commitSeek:(UISlider *)slider {
    SPTPlayerState *state = SGPlayerState();
    id player = SGLandscapeRegisteredPlayer();
    if (!state || ![player respondsToSelector:@selector(seekTo:)]) return;
    ((void (*)(id, SEL, double))objc_msgSend)(player, @selector(seekTo:), state.duration * slider.value);
}

- (void)skipPrevious {
    id player = SGLandscapeRegisteredPlayer();
    if ([player respondsToSelector:@selector(skipToPreviousTrackWithOptions:)]) {
        ((id (*)(id, SEL, id))objc_msgSend)(player, @selector(skipToPreviousTrackWithOptions:), nil);
    }
}

- (void)skipNext {
    id player = SGLandscapeRegisteredPlayer();
    if ([player respondsToSelector:@selector(skipToNextTrack)]) {
        ((void (*)(id, SEL))objc_msgSend)(player, @selector(skipToNextTrack));
    }
}

- (void)togglePlayback {
    id player = SGLandscapeRegisteredPlayer();
    SPTPlayerState *state = SGPlayerState();
    if (state.isPaused && [player respondsToSelector:@selector(resume:)]) [player resume:nil];
    else if ([player respondsToSelector:@selector(pause:)]) [player pause:nil];
}

- (void)toggleShuffle {
    id player = SGLandscapeRegisteredPlayer();
    SPTPlayerState *state = SGPlayerState();
    if ([player respondsToSelector:@selector(setShufflingContext:)]) {
        [player setShufflingContext:!state.options.shufflingContext];
    }
}

- (void)toggleRepeat {
    id player = SGLandscapeRegisteredPlayer();
    SPTPlayerState *state = SGPlayerState();
    if (![player respondsToSelector:@selector(setRepeatingContext:)] || ![player respondsToSelector:@selector(setRepeatingTrack:)]) return;
    if (state.options.repeatingTrack) [player setRepeatingTrack:NO];
    else if (state.options.repeatingContext) {
        [player setRepeatingContext:NO];
        [player setRepeatingTrack:YES];
    } else {
        [player setRepeatingContext:YES];
    }
}

- (void)showTimer {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Sleep Timer" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"15 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerAtTime, 900); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"30 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerAtTime, 1800); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"45 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerAtTime, 2700); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"60 minutes" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerAtTime, 3600); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"End of track" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerEndOfTrack, 0); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Turn Off" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) { SGSetSleepTimer(SGSleepTimerOff, 0); [self rebuild]; }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.timerButton;
    alert.popoverPresentationController.sourceRect = self.timerButton.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)drag:(UIPanGestureRecognizer *)gesture {
    CGFloat y = [gesture translationInView:self.view].y;
    if (gesture.state == UIGestureRecognizerStateChanged && y > 0) {
        self.panel.transform = CGAffineTransformMakeTranslation(0, y);
    } else if (gesture.state == UIGestureRecognizerStateEnded) {
        if (y > 110) [self close];
        else [UIView animateWithDuration:0.18 animations:^{ self.panel.transform = CGAffineTransformIdentity; }];
    }
}

- (void)close {
    if (self.closing) return;
    self.closing = YES;
    [UIView animateWithDuration:0.16 animations:^{ self.view.alpha = 0; } completion:^(__unused BOOL finished) {
        [self dismissViewControllerAnimated:NO completion:nil];
    }];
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
