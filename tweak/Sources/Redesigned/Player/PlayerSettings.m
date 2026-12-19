#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRFluid.h"
#import "Redesigned/NowPlayingBar/NowPlayingBar.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/Player/SGLastTrack.h"
#import "Redesigned/Playlist/PlaylistMotion.h"
#import "Player.h"

static const CGFloat kCardAspect = 0.5, kCardMinHeight = 168, kCardMaxHeight = 220;
static const CGFloat kCardRadius = 26;
static const CGFloat kCardPadding = 16, kCoverSide = 64;

#define SGKeyVisualizerStyle @"spotifyglass.taurus.visualizer.style"
#define SGNotificationVisualizerStyleDidChange @"com.spotifyglass.taurus.visualizer.styleDidChange"
#define SGNotificationLiveVisualsDidChange @"com.spotifyglass.taurus.liveVisuals.didChange"
#define SGKeyLaserStyle @"spotifyglass.taurus.laser.style"
#define SGNotificationLaserStyleDidChange @"com.spotifyglass.taurus.laser.styleDidChange"
#define SGRKeyConcertFireworksEnabled @"spotifyglass.taurus.aiConcert.fireworks.enabled"
#define SGRKeyConcertFireworksFrequency @"spotifyglass.taurus.aiConcert.fireworks.frequency"
#define SGRKeyConcertFireworksIntensity @"spotifyglass.taurus.aiConcert.fireworks.intensity"
#define SGRKeyConcertFireworksFinale @"spotifyglass.taurus.aiConcert.fireworks.finale"
#define SGRKeyConcertFireworksAudioEnabled @"spotifyglass.taurus.aiConcert.fireworks.audio"

static NSString *SGRVisualizerStyleValue(void) {
  NSString *style = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyVisualizerStyle];
  return style.length > 0 ? style : @"Hills";
}

static void SGRSetVisualizerStyleValue(NSString *style) {
  NSString *clean = style.length > 0 ? style : @"Hills";
  [NSUserDefaults.standardUserDefaults setObject:clean forKey:SGKeyVisualizerStyle];
  [NSNotificationCenter.defaultCenter postNotificationName:SGNotificationVisualizerStyleDidChange object:clean];
  SGRPlayerVisualiserUpdate();
}

@interface SGRLiveVisualsPickerController : UITableViewController
@end

@implementation SGRLiveVisualsPickerController {
  NSArray<NSString *> *_modes;
  NSArray<NSString *> *_descriptions;
}

- (instancetype)init {
  if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
  self.title = @"Live Visuals";
  _modes = @[@"Off", @"Flashing Lights", @"Laser Show", @"AI Concert"];
  _descriptions = @[
    @"Keep the player artwork unchanged",
    @"A subtle bass-reactive color glow; no rapid strobing, on a black stage",
    @"Manual laser patterns with beat-synced movement and color",
    @"NOVA plans a unique laser show for the full song."
  ];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.tableView.backgroundColor = SGPageBackground();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  #pragma unused(tableView)
  return 1;
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
  #pragma unused(tableView, indexPath)
  SGApplyLiquidGlassToCell(cell);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return (NSInteger)_modes.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return @"NOVA creates original laser artwork and a full-song cue sheet for each track. When timed lyrics are available, their timestamps and meaning guide the artwork; live BPM, kicks, snares and energy shape the choreography. Custom vector drawings morph between cues, with layered glow and moving fan beams. Taurus can save measured audio profiles to improve later arrangements. Cues follow playback position and seeks. First use may need the NOVA model download.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SGRLiveVisualsCell"];
  if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SGRLiveVisualsCell"];
  NSString *mode = _modes[indexPath.row];
  NSString *selected = [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyPlayerLiveVisuals] ?: @"Off";
  cell.backgroundColor = UIColor.clearColor;
   cell.contentView.backgroundColor = UIColor.clearColor;
  cell.textLabel.text = mode;
  cell.textLabel.textColor = UIColor.whiteColor;
  cell.detailTextLabel.text = _descriptions[indexPath.row];
  cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
  cell.accessoryType = [selected isEqualToString:mode] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  cell.tintColor = SGGreen() ?: UIColor.systemGreenColor;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  NSString *mode = _modes[indexPath.row];
  [NSUserDefaults.standardUserDefaults setObject:mode forKey:SGRKeyPlayerLiveVisuals];
  [NSNotificationCenter.defaultCenter postNotificationName:SGNotificationLiveVisualsDidChange object:mode];
  SGRPlayerVisualiserUpdate();
  [tableView reloadData];
  [self.navigationController popViewControllerAnimated:YES];
}

@end

@interface SGRLaserStylePickerController : UITableViewController
@end

@implementation SGRLaserStylePickerController {
  NSArray<NSString *> *_styles;
  NSArray<NSString *> *_descriptions;
}

- (instancetype)init {
  if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
  self.title = @"Laser animation";
  _styles = @[@"Tunnel", @"Prism", @"Fan", @"Orbit"];
  _descriptions = @[
    @"Layered perspective rings with radial beams",
    @"Six-sided prism lines that rotate around the center",
    @"A sweeping fan of curved laser beams",
    @"Elliptical orbital rings and radial spokes"
  ];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.tableView.backgroundColor = SGPageBackground();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  #pragma unused(tableView)
  return 1;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
  #pragma unused(tableView, indexPath)
  SGApplyLiquidGlassToCell(cell);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return (NSInteger)_styles.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return @"Laser movement follows the detected rhythm of the song. Faster detected beats move the animation faster; kick and snare hits pulse the beams.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SGRLaserStyleCell"];
  if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SGRLaserStyleCell"];
  NSString *style = _styles[indexPath.row];
  NSString *selected = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyLaserStyle] ?: @"Tunnel";
  cell.backgroundColor = UIColor.clearColor;
   cell.contentView.backgroundColor = UIColor.clearColor;
  cell.textLabel.text = style;
  cell.textLabel.textColor = UIColor.whiteColor;
  cell.detailTextLabel.text = _descriptions[indexPath.row];
  cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
  cell.accessoryType = [selected isEqualToString:style] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  cell.tintColor = SGGreen() ?: UIColor.systemGreenColor;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  NSString *style = _styles[indexPath.row];
  [NSUserDefaults.standardUserDefaults setObject:style forKey:SGKeyLaserStyle];
  [NSNotificationCenter.defaultCenter postNotificationName:SGNotificationLaserStyleDidChange object:style];
  SGRPlayerVisualiserUpdate();
  [tableView reloadData];
  [self.navigationController popViewControllerAnimated:YES];
}

@end

@interface SGRVisualizerStylePickerController : UITableViewController
@end

@implementation SGRVisualizerStylePickerController {
  NSArray<NSString *> *_styles;
  NSArray<NSString *> *_descriptions;
}

- (instancetype)init {
  if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
  self.title = @"Visualizer style";
  _styles = @[ @"Hills", @"Nebula", @"Bars", @"Halo", @"Orbit" ];
  _descriptions = @[
    @"Soft audio-reactive hills",
    @"Layered animated nebula",
    @"Audio-reactive bars",
    @"Pulsing concentric rings",
    @"Radial orbit visualiser"
  ];
  return self;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.tableView.backgroundColor = SGPageBackground();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
  #pragma unused(tableView)
  return 1;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
  #pragma unused(tableView, indexPath)
  SGApplyLiquidGlassToCell(cell);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return (NSInteger)_styles.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
  #pragma unused(tableView, section)
  return @"Choose the shape used when the Visualiser background is selected.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
  UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SGRVisStyleCell"];
  if (!cell) {
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"SGRVisStyleCell"];
  }
  NSString *style = _styles[indexPath.row];
  BOOL selected = [SGRVisualizerStyleValue() isEqualToString:style];
  cell.backgroundColor = UIColor.clearColor;
   cell.contentView.backgroundColor = UIColor.clearColor;
  cell.textLabel.text = style;
  cell.textLabel.textColor = UIColor.whiteColor;
  cell.detailTextLabel.text = _descriptions[indexPath.row];
  cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
  cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
  cell.tintColor = SGGreen() ?: UIColor.systemGreenColor;
  return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  SGRSetVisualizerStyleValue(_styles[indexPath.row]);
  [tableView reloadData];
  [self.navigationController popViewControllerAnimated:YES];
}

@end

static NSArray<NSString *> *backgroundNotes(void) {
  return @[
    @"The cover, blurred and held still.",
    @"The cover's colors, drifting slowly.",
    @"The cover itself, blurred and slowly turning. It rests while a song is paused.",
    @"The song's Canvas or the album's moving cover, else Fluid. The player's ⋯ menu switches between all six backgrounds.",
    @"The song's sound as gentle hills in the cover's colors, over Fluid held still. They settle while a song is paused.",
    @"The cover fades into progressively stronger blur over a dark tint sampled from its lower edge.",
  ];
}

@interface SGRPlayerShowcase : UIView <SGPlayerStateObserver>
- (void)reloadTrack;
- (void)reloadBackgroundAnimated:(BOOL)animated;
- (void)refreshBackgroundOpacity;
@end

@implementation SGRPlayerShowcase {
  SGRArtworkField *_field;
  UIView *_motion, *_visualiser;
  UIImageView *_cover;
  SGMarqueeLabel *_title, *_artist;
  UIView *_progress, *_progressFill;
  CGFloat _position;
  NSString *_artworkOf;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  self.clipsToBounds = YES;
  self.layer.cornerRadius = kCardRadius;
  self.layer.cornerCurve = kCACornerCurveContinuous;
  self.backgroundColor = SGRNeutralField();
  self.userInteractionEnabled = NO;
  self.isAccessibilityElement = YES;
  self.accessibilityTraits = UIAccessibilityTraitImage;
  self.accessibilityLabel = @"Player preview";

  _field = [[SGRArtworkField alloc] initWithFrame:frame];
  _field.showsBackdrop = YES;
  [self addSubview:_field];

  _cover = [UIImageView new];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _cover.layer.cornerRadius = 8;
  _cover.layer.cornerCurve = kCACornerCurveContinuous;
  _cover.tintColor = SGRTertiary();
  _cover.backgroundColor = SGRSolidGlassFill();
  _cover.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightRegular];
  [self addSubview:_cover];

  _title = [SGMarqueeLabel new];
  _title.textColor = SGRPrimary();
  _title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
  _title.isAccessibilityElement = NO;
  [self addSubview:_title];
  _artist = [SGMarqueeLabel new];
  _artist.textColor = SGRSecondary();
  _artist.font = [UIFont systemFontOfSize:15];
  _artist.isAccessibilityElement = NO;
  [self addSubview:_artist];

  _progress = [UIView new];
  _progress.backgroundColor = [UIColor colorWithWhite:1 alpha:0.2];
  _progress.clipsToBounds = YES;
  _progressFill = [UIView new];
  _progressFill.backgroundColor = SGRPrimary();
  [_progress addSubview:_progressFill];
  [self addSubview:_progress];

  SGAddPlayerStateObserver(self);
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(artworkChanged) name:SGRNowPlayingArtworkDidChangeNotification object:nil];
  [self reloadTrack];
  [self reloadBackgroundAnimated:NO];
  return self;
}

- (void)dealloc {
  [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
  [self reloadTrack];
}

- (void)artworkChanged {
  NSString *identity = nil;
  UIImage *image = SGRNowPlayingArtwork(NULL, &identity);
  if (image) [self showArtwork:image identity:identity];
}

- (void)showArtwork:(UIImage *)image identity:(NSString *)identity {
  static UIImage *placeholder;
  static UIColor *tint;
  if (!image && (!placeholder || ![tint isEqual:SGGreen()])) {
    tint = SGGreen();
    placeholder = SGPlaceholderArtwork(tint);
  }
  _cover.image = image ?: placeholder;
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  [_field setArtwork:_cover.image identity:image ? identity : @"placeholder" animated:self.window != nil];
}

- (void)reloadTrack {
  SPTPlayerState *state = SGPlayerState();
  SGShownTrack *shown = SGShownTrackNow();
  _title.text = shown.title ?: @"Not Playing";
  _artist.text = shown.artist ?: @"";
  _position = shown.current && state.duration > 0 ? MIN(1, MAX(0, state.position / state.duration)) : 0;
  _field.motionHeld = state.isPaused || _motion != nil || _visualiser != nil;
  if (shown.current && SGRNowPlayingArtwork(NULL, NULL)) {
    [self artworkChanged];
  } else if (!shown.current && shown.artworkURL) {
    NSString *uri = shown.uri;
    if (![_artworkOf isEqualToString:uri]) [self showArtwork:nil identity:nil];
    _artworkOf = uri;
    __weak SGRPlayerShowcase *weakSelf = self;
    SGShownTrackArtwork(shown, ^(UIImage *image) {
      SGRPlayerShowcase *showcase = weakSelf;
      SGShownTrack *now = SGShownTrackNow();
      if (image && !now.current && [now.uri isEqualToString:uri]) [showcase showArtwork:image identity:[@"last:" stringByAppendingString:uri]];
    });
  } else {
    _artworkOf = nil;
    [self showArtwork:nil identity:nil];
  }
  [self setNeedsLayout];
}

- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (self.window && !_motion && SGRPlayerBackground() == SGRPlayerBackgroundAnimated) [self reloadBackgroundAnimated:NO];
}

- (void)reloadBackgroundAnimated:(BOOL)animated {
  SGRPlayerBackgroundKind kind = SGRPlayerBackground();
  __weak SGRPlayerShowcase *weakSelf = self;
  void (^arrived)(void) = !self.window ? nil : ^{
    SGRPlayerShowcase *showcase = weakSelf;
    if (!showcase) return;
    if (showcase.window && !showcase->_motion && SGRPlayerBackground() == SGRPlayerBackgroundAnimated) [showcase reloadBackgroundAnimated:YES];
  };
  void (^apply)(void) = ^{
    SGRPlayerApplyBackgroundToField(self->_field, kind);
    [self->_field refreshStyleAnimated:animated];
    [self->_motion removeFromSuperview];
    self->_motion = kind == SGRPlayerBackgroundAnimated ? SGRPlayerMotionPreview(arrived) : nil;
    if (self->_motion) [self insertSubview:self->_motion aboveSubview:self->_field];
    [self->_visualiser removeFromSuperview];
    SGRPlayerBackgroundKind effectiveKind = kind == SGRPlayerBackgroundAnimated
        ? SGRPlayerAnimatedFallback() : kind;
    self->_visualiser = effectiveKind == SGRPlayerBackgroundVisualiser && !self->_motion
        ? SGRPlayerVisualiserPreview() : nil;
    if (self->_visualiser) [self insertSubview:self->_visualiser aboveSubview:self->_field];
    self->_field.motionHeld = SGPlayerState().isPaused || self->_motion != nil || self->_visualiser != nil;
  };
  self.accessibilityValue = [SGRPlayerBackgroundNames()[(NSUInteger)kind] stringByAppendingString:@" background"];
  if (animated && self.window) {
    [UIView transitionWithView:self duration:SGRCrossfade options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionAllowAnimatedContent
        animations:apply completion:nil];
  } else {
    apply();
  }
  [self setNeedsLayout];
}

- (void)refreshBackgroundOpacity {
  SGRPlayerApplyBackgroundToField(_field, SGRPlayerBackground());
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect bounds = self.bounds;
  CGFloat w = bounds.size.width, h = bounds.size.height;
  _field.frame = bounds;
  _field.backdropHeight = h;
  _motion.frame = bounds;
  _visualiser.frame = bounds;

  _cover.frame = CGRectMake(kCardPadding, h - kCardPadding - kCoverSide, kCoverSide, kCoverSide);
  CGFloat x = CGRectGetMaxX(_cover.frame) + 12, width = w - kCardPadding - x;
  CGFloat line = 4, titleHeight = ceil(_title.font.lineHeight), artistHeight = ceil(_artist.font.lineHeight);
  CGFloat bottom = CGRectGetMaxY(_cover.frame);
  _progress.frame = CGRectMake(x, bottom - line - 2, width, line);
  _progress.layer.cornerRadius = line / 2;
  _progressFill.frame = CGRectMake(0, 0, round(width * _position), line);
  CGFloat textBottom = CGRectGetMinY(_progress.frame) - 10;
  _artist.frame = CGRectMake(x, textBottom - artistHeight, width, artistHeight);
  _title.frame = CGRectMake(x, CGRectGetMinY(_artist.frame) - titleHeight, width, titleHeight);
}

@end

#pragma mark - the page

@interface SGRPlayerPage : SGModPage
@property (nonatomic, strong) SGRPlayerShowcase *showcase;
@property (nonatomic, strong) UISegmentedControl *backgrounds;
@end

@implementation SGRPlayerPage {
  UIView *_header;
  UILabel *_note;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  _header = [UIView new];
  [_header addSubview:self.showcase];
  [_header addSubview:self.backgrounds];
  _note = [UILabel new];
  _note.font = SGSubtitleFont();
  _note.textColor = SGGrey();
  _note.numberOfLines = 0;
  [_header addSubview:_note];
  [self showNote];
  self.tableView.tableHeaderView = _header;
}

- (void)showNote {
  _note.text = backgroundNotes()[(NSUInteger)SGRPlayerBackground()];
  [self.view setNeedsLayout];
}

- (void)viewWillLayoutSubviews {
  [super viewWillLayoutSubviews];
  UITableView *table = self.tableView;
  _note.font = SGSubtitleFont();
  CGFloat width = table.bounds.size.width, inset = table.layoutMargins.left;
  CGFloat cardWidth = width - 2 * inset;
  CGFloat cardHeight = round(MIN(kCardMaxHeight, MAX(kCardMinHeight, cardWidth * kCardAspect)));
  self.showcase.frame = CGRectMake(inset, 16, cardWidth, cardHeight);
  CGFloat controlHeight = MAX(32, ceil([self.backgrounds sizeThatFits:CGSizeMake(cardWidth, CGFLOAT_MAX)].height));
  self.backgrounds.frame = CGRectMake(inset, CGRectGetMaxY(self.showcase.frame) + 12, cardWidth, controlHeight);

  CGFloat noteWidth = cardWidth - 2 * 4, room = 0;
  UILabel *measure = [UILabel new];
  measure.font = _note.font;
  measure.numberOfLines = 0;
  for (NSString *text in backgroundNotes()) {
    measure.text = text;
    room = MAX(room, ceil([measure sizeThatFits:CGSizeMake(noteWidth, CGFLOAT_MAX)].height));
  }
  CGFloat noteHeight = ceil([_note sizeThatFits:CGSizeMake(noteWidth, CGFLOAT_MAX)].height);
  CGFloat noteTop = CGRectGetMaxY(self.backgrounds.frame) + 8;
  _note.frame = CGRectMake(inset + 4, noteTop, noteWidth, noteHeight);
  CGSize size = CGSizeMake(width, noteTop + room);
  if (CGSizeEqualToSize(_header.bounds.size, size)) return;
  _header.frame = (CGRect){CGPointZero, size};
  table.tableHeaderView = _header;
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  self.backgrounds.selectedSegmentIndex = SGRPlayerBackground();
  [self showNote];
  [self.showcase reloadTrack];
  [self.showcase reloadBackgroundAnimated:NO];
}

- (void)backgroundPicked {
  SGRPlayerMenuSetBackground((SGRPlayerBackgroundKind)self.backgrounds.selectedSegmentIndex);
  [self.showcase reloadBackgroundAnimated:YES];
  [self showNote];
  [self refreshVisibility];
}

@end

static SGModRow *fluidSlider(NSString *title, SGRFluidSetting setting, NSString *unit) {
  SGRFluidLimits l = SGRFluidLimitsOf(setting);
  return SGSliderRow(title, nil, l.least, l.most, l.step, ^double { return SGRFluidValue(setting); },
      ^(double value) { SGRSetFluidValue(setting, lround(value)); },
      ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%@", value, unit]; });
}

static SGModRow *opacitySlider(NSString *title, NSString *key, BOOL (^visible)(void),
    void (^changed)(void)) {
  SGModRow *row = SGSliderRow(title, nil, 0, 100, 5, ^double { return SGInt(key, 100); },
      ^(double value) {
        SGSetInt(key, lround(value));
        if (changed) changed();
      },
      ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f%%", value]; });
  row.visible = visible;
  return row;
}

UIViewController *SGRPlayerSettingsPage(NSArray *more) {
  SGRPlayerVolumeOn();
  SGRPlayerShowcase *showcase = [[SGRPlayerShowcase alloc] initWithFrame:CGRectMake(0, 0, 320, kCardMinHeight)];
  UISegmentedControl *backgrounds = [[UISegmentedControl alloc] initWithItems:SGRPlayerBackgroundNames()];
  backgrounds.selectedSegmentIndex = SGRPlayerBackground();
  backgrounds.accessibilityLabel = @"Background";
  backgrounds.apportionsSegmentWidthsByContent = YES;

  SGModRow *lowData = SGOptionRow(@"Download in Low Data Mode", @"Up to about 7 MB a song", SGKeyMotionLowData);
  lowData.visible = ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundAnimated; };
  SGModRow *sources = SGMotionSourcesRow();
  sources.visible = lowData.visible;
  SGModRow *playlistMotion = SGSwitchRow(@"Animated playlist covers",
      @"Show the playing track's Canvas or supported animated artwork in playlist headers",
      SGKeyPlaylistAnimatedCover);
  playlistMotion.changed = ^(BOOL enabled) {
    (void)enabled;
    [[NSNotificationCenter defaultCenter] postNotificationName:SGPlaylistMotionDidChangeNotification object:nil];
  };

  __block __weak UITableViewController *weakPage;
  __weak SGRPlayerShowcase *weakShowcase = showcase;
  void (^refreshBlurOpacity)(void) = ^{
    [[NSNotificationCenter defaultCenter] postNotificationName:SGRPlayerBlurOpacityDidChangeNotification object:nil];
  };
  void (^refreshArtworkOpacity)(void) = ^{
    SGRPlayerApplyBackgroundToField(SGRPlayerField(), SGRPlayerBackground());
    [weakShowcase refreshBackgroundOpacity];
  };
  BOOL (^stillOrFill)(void) = ^BOOL {
    SGRPlayerBackgroundKind kind = SGRPlayerBackground();
    if (kind == SGRPlayerBackgroundAnimated) kind = SGRPlayerAnimatedFallback();
    return kind == SGRPlayerBackgroundStill || kind == SGRPlayerBackgroundFill;
  };
  BOOL (^fluidBackdrop)(void) = ^BOOL {
    SGRPlayerBackgroundKind kind = SGRPlayerBackground();
    if (kind == SGRPlayerBackgroundAnimated) kind = SGRPlayerAnimatedFallback();
    return kind == SGRPlayerBackgroundFluid || kind == SGRPlayerBackgroundVisualiser;
  };
  SGModRow *animatedFallback = SGChoiceRow(@"Animated fallback",
      @"Background shown when Canvas is unavailable or cannot play",
      SGRKeyPlayerAnimatedFallback,
      @[@"Still", @"Colors", @"Fluid", @"Visualiser", @"Fill"], 4);
  animatedFallback.visible = lowData.visible;
  animatedFallback.chosen = ^(NSInteger index) {
    (void)index;
    SGRArtworkField *field = SGRPlayerField();
    SGRPlayerApplyBackgroundToField(field, SGRPlayerBackground());
    [field refreshStyleAnimated:YES];
    SGRPlayerMotionCoverLaidOut();
    SGRPlayerVisualiserUpdate();
    SGRPlayerHoldField();
    [weakShowcase reloadBackgroundAnimated:NO];
    [weakPage.tableView reloadData];
  };
  NSArray<SGLyricsProvider *> *providers = SGLyricsAllProviders();
  NSMutableArray<NSString *> *lyricsSourceNames = [NSMutableArray arrayWithObject:@"Automatic"];
  for (SGLyricsProvider *provider in providers) [lyricsSourceNames addObject:provider.name];
  SGModRow *lyricsBlur = SGMenuRow(@"Lyrics background blur", @[@"On", @"Off"], ^NSString *{
    return SGRPlayerMotionLyricsBlurEnabled() ? @"On" : @"Off";
  }, ^(NSInteger index) {
    SGRPlayerMotionSetLyricsBlurEnabled(index == 0);
  });
  lyricsBlur.visible = ^BOOL { return SGKaraokePlayingTrack().length > 0; };
  SGModRow *lyricsSource = SGMenuRow(@"Lyrics source", lyricsSourceNames, ^NSString *{
    NSString *key = SGLyricsProviderForTrack(SGKaraokePlayingTrack());
    SGLyricsProvider *provider = SGLyricsProviderFor(key);
    return provider.name ?: @"Automatic";
  }, ^(NSInteger index) {
    NSString *track = SGKaraokePlayingTrack();
    if (!track.length) {
      SGLog(@"redesign player: cannot change lyrics source without a playing track");
      return;
    }
    NSString *key = nil;
    if (index > 0 && (NSUInteger)index <= providers.count) key = providers[(NSUInteger)index - 1].key;
    SGKaraokeSetProviderForTrack(track, key);
    SGRPlayerLyricsChanged();
    [weakPage.tableView reloadData];
  });
  lyricsSource.visible = lyricsBlur.visible;

  SGModRow *visualizerStyle = SGPageRow(@"Visualizer style", ^UIViewController *{
    return [[SGRVisualizerStylePickerController alloc] init];
  });
  visualizerStyle.value = ^NSString *{
    return SGRVisualizerStyleValue();
  };
  visualizerStyle.refreshOn = SGNotificationVisualizerStyleDidChange;
  visualizerStyle.visible = ^BOOL {
    SGRPlayerBackgroundKind kind = SGRPlayerBackground();
    if (kind == SGRPlayerBackgroundAnimated) kind = SGRPlayerAnimatedFallback();
    return kind == SGRPlayerBackgroundVisualiser;
  };

  SGModRow *liveVisuals = SGPageRow(@"Live Visuals", ^UIViewController *{
    return [[SGRLiveVisualsPickerController alloc] init];
  });
  liveVisuals.value = ^NSString *{
    return [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyPlayerLiveVisuals] ?: @"Off";
  };
  liveVisuals.refreshOn = SGNotificationLiveVisualsDidChange;
  liveVisuals.visible = ^BOOL { return YES; };

  [[NSUserDefaults standardUserDefaults] registerDefaults:@{
    SGRKeyConcertFireworksEnabled: @YES,
    SGRKeyConcertFireworksFrequency: @"Balanced",
    SGRKeyConcertFireworksIntensity: @"Powerful",
    SGRKeyConcertFireworksFinale: @YES,
    SGRKeyConcertFireworksAudioEnabled: @YES
  }];
  BOOL (^aiConcertSelected)(void) = ^BOOL {
    return [[NSUserDefaults.standardUserDefaults stringForKey:SGRKeyPlayerLiveVisuals] isEqualToString:@"AI Concert"];
  };
  SGModRow *fireworksEnabled = SGSwitchRow(@"Fireworks", @"Add occasional AI-choreographed particle bursts behind the laser artwork", SGRKeyConcertFireworksEnabled);
  fireworksEnabled.visible = aiConcertSelected;
  SGModRow *fireworksFrequency = SGMenuRow(@"Firework frequency", @[@"Rare", @"Balanced", @"Frequent"], ^NSString *{
    return [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyConcertFireworksFrequency] ?: @"Balanced";
  }, ^(NSInteger index) {
    NSArray *values = @[@"Rare", @"Balanced", @"Frequent"];
    if (index >= 0 && (NSUInteger)index < values.count) [NSUserDefaults.standardUserDefaults setObject:values[(NSUInteger)index] forKey:SGRKeyConcertFireworksFrequency];
  });
  fireworksFrequency.visible = aiConcertSelected;
  SGModRow *fireworksIntensity = SGMenuRow(@"Firework intensity", @[@"Subtle", @"Powerful", @"Maximum"], ^NSString *{
    return [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyConcertFireworksIntensity] ?: @"Powerful";
  }, ^(NSInteger index) {
    NSArray *values = @[@"Subtle", @"Powerful", @"Maximum"];
    if (index >= 0 && (NSUInteger)index < values.count) [NSUserDefaults.standardUserDefaults setObject:values[(NSUInteger)index] forKey:SGRKeyConcertFireworksIntensity];
  });
  fireworksIntensity.visible = aiConcertSelected;
  SGModRow *fireworksFinale = SGSwitchRow(@"Finale fireworks", @"Reserve a coordinated burst for the final part of the song", SGRKeyConcertFireworksFinale);
  fireworksFinale.visible = aiConcertSelected;
  SGModRow *fireworksAudio = SGSwitchRow(@"Firework explosion audio", @"Play a deep, bass-heavy explosion synchronized with each visual burst", SGRKeyConcertFireworksAudioEnabled);
  fireworksAudio.visible = aiConcertSelected;

  SGModRow *laserStyle = SGPageRow(@"Laser animation", ^UIViewController *{
    return [[SGRLaserStylePickerController alloc] init];
  });
  laserStyle.value = ^NSString *{
    return [NSUserDefaults.standardUserDefaults stringForKey:SGKeyLaserStyle] ?: @"Tunnel";
  };
  laserStyle.refreshOn = SGNotificationLaserStyleDidChange;
  laserStyle.visible = ^BOOL {
    return [[NSUserDefaults.standardUserDefaults stringForKey:SGRKeyPlayerLiveVisuals] isEqualToString:@"Laser Show"];
  };

  SGModRow *reset = SGActionRow(@"Reset", nil, ^{
    SGRResetFluidSettings();
    SGRSetVisualizerStyleValue(@"Hills");
    [weakPage.tableView reloadData];
  });
  reset.color = SGRed();
  NSArray<SGModRow *> *fluid = @[
    fluidSlider(@"Speed", SGRFluidSpeed, @"%"), fluidSlider(@"Warp", SGRFluidWarp, @"%"), fluidSlider(@"Blur", SGRFluidBlur, @""),
    fluidSlider(@"Saturation", SGRFluidSaturation, @"%"), fluidSlider(@"Brightness", SGRFluidBrightness, @"%"), reset,
  ];
  for (SGModRow *row in fluid) row.visible = fluidBackdrop;

  NSArray<SGModRow *> *blur = @[
    opacitySlider(@"Blurred artwork opacity", SGRKeyPlayerBackdropOpacity, stillOrFill, refreshArtworkOpacity),
    opacitySlider(@"Fill artwork opacity", SGRKeyPlayerFillOpacity,
        ^BOOL {
          SGRPlayerBackgroundKind kind = SGRPlayerBackground();
          if (kind == SGRPlayerBackgroundAnimated) kind = SGRPlayerAnimatedFallback();
          return kind == SGRPlayerBackgroundFill;
        }, refreshArtworkOpacity),
    opacitySlider(@"Fluid artwork opacity", SGRKeyPlayerFluidOpacity, fluidBackdrop, refreshArtworkOpacity),
    opacitySlider(@"Canvas blur opacity", SGRKeyPlayerCanvasBlurOpacity,
        ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundAnimated; }, refreshBlurOpacity),
    opacitySlider(@"Lyrics blur opacity", SGRKeyPlayerLyricsBlurOpacity,
        ^BOOL { return SGRPlayerBackground() == SGRPlayerBackgroundAnimated; }, refreshBlurOpacity),
    opacitySlider(@"Visualiser lyrics blur opacity", SGRKeyPlayerVisualiserBlurOpacity,
        ^BOOL {
          SGRPlayerBackgroundKind kind = SGRPlayerBackground();
          if (kind == SGRPlayerBackgroundAnimated) kind = SGRPlayerAnimatedFallback();
          return kind == SGRPlayerBackgroundVisualiser;
        }, refreshBlurOpacity),
  ];

  SGModRow *landscapeLyrics = SGSwitchRow(@"Landscape lyrics",
      @"Allow the lyrics screen to rotate into the two-column landscape layout", SGRKeyLandscapeLyrics);
  landscapeLyrics.changed = ^(BOOL enabled) {
    (void)enabled;
    SGRPlayerLyricsOrientationChanged();
  };

  NSMutableArray<SGModSection *> *sections = [NSMutableArray arrayWithObjects:
    SGNotedSection(@"This song", @[lyricsBlur, lyricsSource],
        @"Lyrics blur and source are remembered separately for each song."),
    SGSection(nil, @[animatedFallback, sources, lowData]),
    SGNotedSection(@"Playlist artwork", @[playlistMotion],
        @"Uses the playing track's looping Canvas first, then supported animated album artwork. Tracks without a motion source keep their normal cover."),
    SGNotedSection(@"Live Visuals", @[liveVisuals, laserStyle],
        @"Flashing Lights, Laser Show and AI Concert use a black stage, hide the album cover, and remain independent of the selected Background. AI Concert changes its visual scene and movement from live bass, kick, snare, tempo and intensity analysis. Lyrics and controls stay visible."),
    SGNotedSection(@"AI Concert Fireworks", @[fireworksEnabled, fireworksFrequency, fireworksIntensity, fireworksFinale, fireworksAudio],
        @"Fireworks use Core Animation particles with an original synthesized explosion sound synchronized to each burst. They stay behind the main laser artwork and respect Reduce Motion."),
    SGNotedSection(@"Visualizer", @[visualizerStyle],
        @"Hills, Nebula, Bars, Halo and Orbit are the player's audio-reactive visualizer styles. Hills is the lightest option."),
    SGNotedSection(nil, fluid, @"Brightness above 100% can make white text harder to read. A paused song holds the "
        @"background still. Animated and Visualiser use these where they show Fluid."),
    SGNotedSection(@"Background opacity", blur, @"Lower opacity makes each background layer more transparent. "
        @"Canvas and lyrics sliders reduce blur strength directly; at 0% the blur is fully transparent."),
    SGNotedSection(@"Controls", @[
        SGSwitchRow(@"Allow auto-lock while player is open", @"When off, keep the screen awake while the player is open",
            SGRKeyPlayerAllowAutoLock),
        SGSwitchRow(@"Auto-hide portrait controls", @"Bring them back with a tap after a few seconds",
            SGRKeyLyricsAutoHide),
        landscapeLyrics,
        SGSwitchRow(@"Auto-hide landscape controls", @"Bring them back with a tap after a few seconds",
            SGRKeyLyricsLandscapeAutoHide),
        SGOptionRow(@"Show Sing button", @"Karaoke control in the player lyrics", SGRKeyPlayerKaraokeButton),
        SGOptionRow(@"Show Translate button", @"Pronunciation and translation in the player lyrics", SGRKeyPlayerTranslateButton),
        SGOptionRow(@"Show volume slider", @"Off by default", SGRKeyPlayerVolume),
        SGOptionRow(@"Match time slider", @"Align its width and track with song progress", SGRKeyPlayerVolumeMatchSlider),
        SGOptionRow(@"Follow the cover", nil, SGRKeyPlayerFollowsCover)],
        @"The volume slider controls this iPhone, or the speaker while Spotify plays on another device. "
        @"Follow the cover paints the like, shuffle and repeat in the color of the song playing."),
    SGNotedSection(@"Mini player", SGRNowPlayingBarRows(),
        @"Apple Music style moves the now playing bar in between two tabs as you scroll down. "
        @"The device button and moving background settings apply after you restart Spotify."), nil];
  [sections addObjectsFromArray:more];
  NSString *footer = @"From the player's ⋯ menu, any background takes effect immediately. The background and opacity settings apply live; volume controls apply after you restart Spotify.";
  SGRPlayerPage *page = [[SGRPlayerPage alloc] initWithTitle:@"Player" intro:nil sections:sections footer:footer];
  weakPage = page;
  page.showcase = showcase;
  page.backgrounds = backgrounds;
  [backgrounds addTarget:page action:@selector(backgroundPicked) forControlEvents:UIControlEventValueChanged];
  return page;
}