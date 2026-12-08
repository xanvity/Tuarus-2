#import "Pages.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AudioEffects/AudioEffectsPage.h"
#import "Shared/Downloads/Downloads.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/GameMode/GameMode.h"
#import "Shared/PlayerEffects/PlayerEffects.h"
#import "Shared/PlayerTitleColor/PlayerTitleColor.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/NOVA/NOVA.h"
#import "Shared/AirPlay/AirPlay.h"
#import "Redesigned/Playlist/PlaylistMotion.h"

typedef UIViewController * _Nonnull (^SGCustomizationPageFactory)(void);

@interface SGTaurusCustomizationCenter : SGPage
@property(nonatomic,copy) NSArray<NSArray<NSDictionary *> *> *items;
@property(nonatomic,copy) NSArray<NSString *> *sectionNames;
@end

@implementation SGTaurusCustomizationCenter

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = @"Customization Center";
    UIColor *purple = [UIColor colorWithRed:0.55 green:0.42 blue:1 alpha:1];
    UIColor *cyan = [UIColor colorWithRed:0.20 green:0.72 blue:0.95 alpha:1];
    UIColor *green = SGGreen();

    _sectionNames = @[@"THEMES & CREATION", @"FEATURE LIBRARY", @"MOTION & PLAYER", @"DOWNLOADS & DEVICES"];
    _items = @[
        @[
            @{@"title":@"Theme Gallery", @"detail":@"Browse and apply the built-in Taurus collections", @"symbol":@"paintpalette.fill", @"accent":purple, @"factory":^UIViewController *{ return SGTaurusThemesPage(); }},
            @{@"title":@"Theme Studio", @"detail":@"Create, edit, import and export custom theme packs", @"symbol":@"wand.and.stars", @"accent":green, @"factory":^UIViewController *{ return SGThemeStudioPage(); }},
            @{@"title":@"My Downloads", @"detail":@"Manage imported Taurus theme packages", @"symbol":@"arrow.down.to.line", @"accent":cyan, @"factory":^UIViewController *{ return SGCustomizationDownloadsPage(); }},
            @{@"title":@"Appearance Studio", @"detail":@"Customize accent colors and interface appearance", @"symbol":@"slider.horizontal.3", @"accent":cyan, @"factory":^UIViewController *{ return SGAppearanceSettingsPage(); }},
        ],
        @[
            @{@"title":@"Extension Library", @"detail":@"Open and configure Taurus feature modules", @"symbol":@"puzzlepiece.extension.fill", @"accent":purple, @"factory":^UIViewController *{ return SGExtensionLibraryPage(); }},
            @{@"title":@"NOVA AI DJ", @"detail":@"AI music discovery and playlist creation", @"symbol":@"sparkles", @"accent":purple, @"factory":^UIViewController *{ return SGNOVAPage(); }},
            @{@"title":@"Lyrics", @"detail":@"Lyrics display and source settings", @"symbol":@"quote.bubble.fill", @"accent":green, @"factory":^UIViewController *{ return SGLyricsSettingsPage(); }},
            @{@"title":@"Audio Effects", @"detail":@"Configure audio processing and sound enhancements", @"symbol":@"waveform", @"accent":cyan, @"factory":^UIViewController *{ return SGDSPSettingsPage(); }},
            @{@"title":@"Game Mode", @"detail":@"Configure Game Mode audio behavior", @"symbol":@"gamecontroller.fill", @"accent":purple, @"factory":^UIViewController *{ return SGGameModeSettingsPage(); }},
            @{@"title":@"Listening Statistics", @"detail":@"Explore your listening history and statistics", @"symbol":@"chart.bar.fill", @"accent":cyan, @"factory":^UIViewController *{ return SGListeningStatsPage(); }},
        ],
        @[
            @{@"title":@"Player Effects", @"detail":@"Customize player visuals and effects", @"symbol":@"sparkles.rectangle.stack", @"accent":purple, @"factory":^UIViewController *{ return SGPlayerEffectsSettingsPage(); }},
            @{@"title":@"Player Title Colors", @"detail":@"Configure custom and animated title colors", @"symbol":@"textformat", @"accent":green, @"factory":^UIViewController *{ return SGPlayerTitleColorSettingsPage(); }},
            @{@"title":@"Animated Playlist Covers", @"detail":@"Configure playlist cover motion", @"symbol":@"photo.artframe", @"accent":cyan, @"factory":^UIViewController *{ return SGPlaylistMotionSettingsPage(); }},
            @{@"title":@"Mix Studio", @"detail":@"Configure Taurus AutoMix", @"symbol":@"waveform.path", @"accent":purple, @"factory":^UIViewController *{ return SGAutoMixSettingsPage(); }},
        ],
        @[
            @{@"title":@"Downloads Settings", @"detail":@"Configure Taurus download behavior", @"symbol":@"arrow.down.circle.fill", @"accent":green, @"factory":^UIViewController *{ return SGDownloadsSettingsPage(); }},
            @{@"title":@"TV & AirPlay", @"detail":@"Configure supported external playback routes", @"symbol":@"airplayvideo", @"accent":cyan, @"factory":^UIViewController *{ return SGAirPlaySettingsPage(); }},
            @{@"title":@"3D Album Universe", @"detail":@"Open the interactive album environment", @"symbol":@"cube.transparent", @"accent":purple, @"factory":^UIViewController *{ return SGAlbumUniversePage(); }},
        ],
    ];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 82;
    self.tableView.sectionHeaderHeight = 38;
    self.tableView.sectionFooterHeight = 8;
    self.tableView.contentInset = UIEdgeInsetsMake(8, 0, 22, 0);
    self.tableView.estimatedRowHeight = 82;

    UIView *hero = SGTaurusSettingsHero(@"Make Spotify yours.", @"Themes, feature modules, motion and creative tools — in one Taurus workspace.", @"square.grid.2x2.fill");
    hero.frame = CGRectMake(0, 0, CGRectGetWidth(self.tableView.bounds), 164);
    hero.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView = hero;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.items.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.items[section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sectionNames[section];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return SGSectionHeader(tableView, self.sectionNames[section]);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return SGSectionHeaderHeight;
}

- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return 8.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"SGTaurusCustomizationCard";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];

    NSDictionary *item = self.items[indexPath.section][indexPath.row];
    SGFillCell(cell, item[@"title"], item[@"detail"], UIColor.whiteColor, item[@"symbol"]);
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    SGApplyTaurusFeatureCard(cell, item[@"accent"]);
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *item = self.items[indexPath.section][indexPath.row];
    id factoryObject = item[@"factory"];
    SGCustomizationPageFactory factory = (SGCustomizationPageFactory)factoryObject;
    if (!factory) return;
    UIViewController *page = factory();
    if (page) SGShowPage(self, page);
}

@end

UIViewController *SGTaurusCustomizationCenterPage(void) {
    return [[SGTaurusCustomizationCenter alloc] init];
}
