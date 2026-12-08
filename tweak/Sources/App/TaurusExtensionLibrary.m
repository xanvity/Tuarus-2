#import <UIKit/UIKit.h>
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

typedef UIViewController * _Nonnull (^SGExtensionFactory)(void);
@interface SGExtensionLibraryController : SGPage
@property(nonatomic,copy) NSArray<NSDictionary *> *modules;
@end
@implementation SGExtensionLibraryController
- (instancetype)init {
    if(!(self=[super initWithStyle:UITableViewStyleInsetGrouped]))return nil;
    self.title=@"Extension Library";
    UIColor *green=SGGreen(),*blue=[UIColor colorWithRed:0.24 green:0.68 blue:0.96 alpha:1],*violet=[UIColor colorWithRed:0.58 green:0.42 blue:1 alpha:1];
    _modules=@[
      @{@"name":@"NOVA AI DJ",@"detail":@"AI music discovery and playlist generation",@"symbol":@"sparkles",@"color":violet,@"factory":^UIViewController *{return SGNOVAPage();}},
      @{@"name":@"Audio Effects",@"detail":@"Equalizer, spatial and audio processing tools",@"symbol":@"waveform",@"color":blue,@"factory":^UIViewController *{return SGDSPSettingsPage();}},
      @{@"name":@"Lyrics",@"detail":@"Lyrics sources and synchronized display settings",@"symbol":@"quote.bubble.fill",@"color":green,@"factory":^UIViewController *{return SGLyricsSettingsPage();}},
      @{@"name":@"AutoMix",@"detail":@"Automatic transitions and no-repeat mix behavior",@"symbol":@"waveform.path",@"color":violet,@"factory":^UIViewController *{return SGAutoMixSettingsPage();}},
      @{@"name":@"Game Mode",@"detail":@"Audio mixing and game-session behavior",@"symbol":@"gamecontroller.fill",@"color":blue,@"factory":^UIViewController *{return SGGameModeSettingsPage();}},
      @{@"name":@"Player Effects",@"detail":@"Player visual effects and motion settings",@"symbol":@"sparkles.rectangle.stack",@"color":violet,@"factory":^UIViewController *{return SGPlayerEffectsSettingsPage();}},
      @{@"name":@"Title Color Studio",@"detail":@"Custom and animated now-playing title colors",@"symbol":@"textformat",@"color":green,@"factory":^UIViewController *{return SGPlayerTitleColorSettingsPage();}},
      @{@"name":@"Playlist Motion",@"detail":@"Animated playlist cover settings",@"symbol":@"photo.artframe",@"color":blue,@"factory":^UIViewController *{return SGPlaylistMotionSettingsPage();}},
      @{@"name":@"Listening Stats",@"detail":@"Personal listening statistics and history",@"symbol":@"chart.bar.fill",@"color":violet,@"factory":^UIViewController *{return SGListeningStatsPage();}},
      @{@"name":@"TV & AirPlay",@"detail":@"External playback and route controls",@"symbol":@"airplayvideo",@"color":blue,@"factory":^UIViewController *{return SGAirPlaySettingsPage();}},
      @{@"name":@"Downloads",@"detail":@"Taurus download settings",@"symbol":@"arrow.down.circle.fill",@"color":green,@"factory":^UIViewController *{return SGDownloadsSettingsPage();}}
    ];
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor=SGPageBackground();
    self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight=82;
    self.tableView.contentInset=UIEdgeInsetsMake(8,0,22,0);
    UIView *hero=SGTaurusSettingsHero(@"Taurus extensions.",@"Native feature modules included in Taurus 2. Open a module to configure it.",@"puzzlepiece.extension.fill");
    hero.frame=CGRectMake(18,0,MAX(0,self.tableView.bounds.size.width-36),158);
    hero.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView=hero;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView{return 1;}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{return self.modules.count;}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section{return SGSectionHeader(tableView,@"BUILT-IN MODULES");}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section{return SGSectionHeaderHeight;}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section{return 8;}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier=@"SGExtensionModuleCard";
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:identifier];
    if(!cell)cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    NSDictionary *module=self.modules[indexPath.row];
    SGFillCell(cell,module[@"name"],module[@"detail"],UIColor.whiteColor,module[@"symbol"]);
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    SGApplyTaurusFeatureCard(cell,module[@"color"]);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    id factoryObject=self.modules[indexPath.row][@"factory"];
    SGExtensionFactory factory=(SGExtensionFactory)factoryObject;
    if(!factory)return;
    UIViewController *page=factory();
    if(page)SGShowPage(self,page);
}
@end
UIViewController *SGExtensionLibraryPage(void){return [[SGExtensionLibraryController alloc]initWithStyle:UITableViewStyleInsetGrouped];}
