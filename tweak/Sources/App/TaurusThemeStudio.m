#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>
#import "Pages.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import "Native/Appearance/Appearance.h"
#import "Redesigned/Kit/SGRAccent.h"

static NSString *const kSGThemeName = @"spotifyglass.theme.custom.name";
static NSString *const kSGThemeAccent = @"spotifyglass.theme.custom.accent";
static NSString *const kSGThemeBackground = @"spotifyglass.theme.custom.background";
static NSString *const kSGThemeCard = @"spotifyglass.theme.custom.card";
static NSString *const kSGThemePreset = @"spotifyglass.theme.preset";

static UIColor *SGColorFromHex(NSInteger hex) {
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0
                           green:((hex >> 8) & 255) / 255.0
                            blue:(hex & 255) / 255.0 alpha:1];
}
static NSInteger SGHexFromColor(UIColor *color) {
    CGFloat r=0,g=0,b=0,a=0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return 0x1ED760;
    return ((NSInteger)lrint(r*255)<<16) | ((NSInteger)lrint(g*255)<<8) | (NSInteger)lrint(b*255);
}
static NSInteger SGThemeStoredHex(NSString *key, NSInteger fallback) {
    NSInteger value=SGInt(key,(int)fallback);
    return value>=0 && value<=0xFFFFFF ? value : fallback;
}
static NSString *SGThemeHexString(NSInteger value) {
    return [NSString stringWithFormat:@"#%06lX",(long)(value & 0xFFFFFF)];
}
static NSString *SGCustomThemeName(void) {
    NSString *name=[NSUserDefaults.standardUserDefaults stringForKey:kSGThemeName];
    return name.length ? name : @"My Taurus Theme";
}
static void SGApplyCustomTheme(void) {
    NSInteger accent=SGThemeStoredHex(kSGThemeAccent,0x1ED760);
    SGSetInt(kSGThemePreset,5);
    SGSetInt(@"spotifyglass.accent",(int)accent);
    SGSetInt(@"spotifyglass.redesign.accent",(int)accent);
}
static NSDictionary *SGCurrentThemePackage(void) {
    return @{
        @"format":@"taurus-theme",
        @"version":@1,
        @"name":SGCustomThemeName(),
        @"accent":SGThemeHexString(SGThemeStoredHex(kSGThemeAccent,0x1ED760)),
        @"background":SGThemeHexString(SGThemeStoredHex(kSGThemeBackground,0x101010)),
        @"card":SGThemeHexString(SGThemeStoredHex(kSGThemeCard,0x242424))
    };
}
static BOOL SGParseThemeHex(id value, NSInteger *outValue) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *text=[value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([text hasPrefix:@"#"]) text=[text substringFromIndex:1];
    if (text.length!=6) return NO;
    NSScanner *scanner=[NSScanner scannerWithString:text];
    unsigned int hex=0;
    if (![scanner scanHexInt:&hex] || !scanner.isAtEnd || hex>0xFFFFFF) return NO;
    if (outValue) *outValue=(NSInteger)hex;
    return YES;
}
static BOOL SGInstallThemePackage(NSData *data, NSString **errorMessage) {
    if (data.length == 0 || data.length > 262144) {
        if(errorMessage)*errorMessage=@"Theme packages must be between 1 byte and 256 KB.";
        return NO;
    }
    NSError *error=nil;
    id object=[NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![object isKindOfClass:NSDictionary.class]) {
        if(errorMessage)*errorMessage=error.localizedDescription ?: @"The file is not a Taurus theme package.";
        return NO;
    }
    NSDictionary *package=object;
    NSString *name=package[@"name"];
    NSInteger accent=0,background=0,card=0;
    if (![package[@"format"] isEqual:@"taurus-theme"] ||
        [package[@"version"] integerValue]!=1 ||
        ![name isKindOfClass:NSString.class] || name.length<1 || name.length>36 ||
        !SGParseThemeHex(package[@"accent"],&accent) ||
        !SGParseThemeHex(package[@"background"],&background) ||
        !SGParseThemeHex(package[@"card"],&card)) {
        if(errorMessage)*errorMessage=@"Invalid Taurus theme package. It must contain a name, version 1, and valid accent, background and card colors.";
        return NO;
    }
    [NSUserDefaults.standardUserDefaults setObject:name forKey:kSGThemeName];
    SGSetInt(kSGThemeAccent,(int)accent);
    SGSetInt(kSGThemeBackground,(int)background);
    SGSetInt(kSGThemeCard,(int)card);
    SGApplyCustomTheme();
    return YES;
}

@interface SGThemeStudioController : SGPage <UIColorPickerViewControllerDelegate, UIDocumentPickerDelegate>
@property(nonatomic,copy) NSString *activeColorKey;
@end

@implementation SGThemeStudioController
- (instancetype)init {
    if(!(self=[super initWithStyle:UITableViewStyleInsetGrouped]))return nil;
    self.title=@"Theme Studio";
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor=SGPageBackground();
    self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight=76;
    self.tableView.contentInset=UIEdgeInsetsMake(8,0,24,0);
    UIView *hero=SGTaurusSettingsHero(@"Build your own look.",@"Create a Taurus theme, tune every surface, then share it as a portable theme pack.",@"paintbrush.pointed.fill");
    hero.frame=CGRectMake(18,0,MAX(0,self.tableView.bounds.size.width-36),158);
    hero.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView=hero;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section==0?4:2; }
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return SGSectionHeader(tableView,section==0?@"CUSTOM THEME":@"SHARE & BACKUP");
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return SGSectionHeaderHeight; }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return 8; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier=@"SGThemeStudioCard";
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:identifier];
    if(!cell)cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    NSString *title=nil,*detail=nil,*symbol=nil;
    if(indexPath.section==0) {
        NSArray *titles=@[@"Theme name",@"Accent color",@"Background color",@"Card surface color"];
        NSArray *details=@[SGCustomThemeName(),
            SGThemeHexString(SGThemeStoredHex(kSGThemeAccent,0x1ED760)),
            SGThemeHexString(SGThemeStoredHex(kSGThemeBackground,0x101010)),
            SGThemeHexString(SGThemeStoredHex(kSGThemeCard,0x242424))];
        NSArray *symbols=@[@"textformat",@"paintpalette.fill",@"rectangle.fill",@"square.stack.3d.up.fill"];
        title=titles[indexPath.row];detail=details[indexPath.row];symbol=symbols[indexPath.row];
    } else {
        title=indexPath.row==0?@"Export theme pack":@"Import theme pack";
        detail=indexPath.row==0?@"Share a portable Taurus theme JSON file":@"Install a theme package from Files";
        symbol=indexPath.row==0?@"square.and.arrow.up":@"square.and.arrow.down";
    }
    SGFillCell(cell,title,detail,UIColor.whiteColor,symbol);
    cell.accessoryType=UITableViewCellAccessoryDisclosureIndicator;
    SGApplyTaurusFeatureCard(cell,indexPath.section==0?SGGreen():[UIColor colorWithRed:0.35 green:0.72 blue:1 alpha:1]);
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(indexPath.section==1) {
        if(indexPath.row==0)[self exportTheme];
        else [self importTheme];
        return;
    }
    if(indexPath.row==0)[self renameTheme];
    else [self pickColorForKey:@[kSGThemeAccent,kSGThemeBackground,kSGThemeCard][indexPath.row-1]];
}
- (void)renameTheme {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:@"Theme name" message:@"Choose a name for this custom theme (up to 36 characters)." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field){field.text=SGCustomThemeName();field.clearButtonMode=UITextFieldViewModeWhileEditing;}];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
        NSString *name=[alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if(name.length==0 || name.length>36)return;
        [NSUserDefaults.standardUserDefaults setObject:name forKey:kSGThemeName];
        [self.tableView reloadData];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)pickColorForKey:(NSString *)key {
    self.activeColorKey=key;
    UIColorPickerViewController *picker=[UIColorPickerViewController new];
    picker.delegate=self;
    picker.supportsAlpha=NO;
    NSInteger fallback=[key isEqualToString:kSGThemeAccent]?0x1ED760:([key isEqualToString:kSGThemeBackground]?0x101010:0x242424);
    picker.selectedColor=SGColorFromHex(SGThemeStoredHex(key,fallback));
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)viewController {
    if(!self.activeColorKey)return;
    SGSetInt(self.activeColorKey,(int)SGHexFromColor(viewController.selectedColor));
    if (![NSUserDefaults.standardUserDefaults stringForKey:kSGThemeName].length) [NSUserDefaults.standardUserDefaults setObject:@"My Taurus Theme" forKey:kSGThemeName];
    SGApplyCustomTheme();
    [self.tableView reloadData];
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)viewController {
    self.activeColorKey=nil;
    SGApplyCustomTheme();
}
- (void)exportTheme {
    NSError *error=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:SGCurrentThemePackage() options:NSJSONWritingPrettyPrinted error:&error];
    if(!data){[self showMessage:error.localizedDescription ?: @"Could not export theme." title:@"Export failed"];return;}
    NSURL *url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"Taurus-Theme.json"]];
    if(![data writeToURL:url options:NSDataWritingAtomic error:&error]){[self showMessage:error.localizedDescription ?: @"Could not write theme package." title:@"Export failed"];return;}
    UIActivityViewController *share=[[UIActivityViewController alloc]initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView=self.view;
    share.popoverPresentationController.sourceRect=CGRectMake(CGRectGetMidX(self.view.bounds),CGRectGetMidY(self.view.bounds),1,1);
    [self presentViewController:share animated:YES completion:nil];
}
- (void)importTheme {
    UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeJSON] asCopy:YES];
    picker.delegate=self;
    picker.allowsMultipleSelection=NO;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url=urls.firstObject;
    if(!url)return;
    BOOL access=[url startAccessingSecurityScopedResource];
    NSError *error=nil;
    NSData *data=[NSData dataWithContentsOfURL:url options:0 error:&error];
    if(access)[url stopAccessingSecurityScopedResource];
    if(!data){[self showMessage:error.localizedDescription ?: @"Could not read that file." title:@"Import failed"];return;}
    NSString *reason=nil;
    if(!SGInstallThemePackage(data,&reason)){[self showMessage:reason ?: @"That file is not a valid Taurus theme." title:@"Import failed"];return;}
    [self.tableView reloadData];
    [self showMessage:[NSString stringWithFormat:@"%@ is now installed and active.",SGCustomThemeName()] title:@"Theme installed"];
}
- (void)showMessage:(NSString *)message title:(NSString *)title {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

@interface SGCustomizationDownloadsController : SGPage
@end
@implementation SGCustomizationDownloadsController
- (instancetype)init { if(!(self=[super initWithStyle:UITableViewStyleInsetGrouped]))return nil;self.title=@"My Downloads";return self; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor=SGPageBackground();
    self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight=82;
    UIView *hero=SGTaurusSettingsHero(@"Your theme library.",@"Imported Taurus theme packages are saved locally on this device.",@"arrow.down.to.line");
    hero.frame=CGRectMake(18,0,MAX(0,self.tableView.bounds.size.width-36),158);
    hero.autoresizingMask=UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView=hero;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }
- (BOOL)hasCustomTheme { return [NSUserDefaults.standardUserDefaults stringForKey:kSGThemeName].length > 0; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self hasCustomTheme] ? 2 : 1; }
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section { return SGSectionHeader(tableView,@"LOCAL PACKAGES"); }
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return SGSectionHeaderHeight; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier=@"SGThemeDownloadCard";
    UITableViewCell *cell=[tableView dequeueReusableCellWithIdentifier:identifier];
    if(!cell)cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    if(![self hasCustomTheme]) SGFillCell(cell,@"No custom theme packs",@"Create one in Theme Studio or import a Taurus theme JSON file",UIColor.whiteColor,@"square.and.arrow.down");
    else if(indexPath.row==0) SGFillCell(cell,SGCustomThemeName(),@"Custom theme · saved locally on this iPhone",UIColor.whiteColor,@"paintpalette.fill");
    else SGFillCell(cell,@"Remove custom theme",@"Delete its saved name and colors",SGRed(),@"trash");
    cell.accessoryType=indexPath.row==0?UITableViewCellAccessoryNone:UITableViewCellAccessoryDisclosureIndicator;
    SGApplyTaurusFeatureCard(cell,indexPath.row==0?SGGreen():SGRed());
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if(indexPath.row==0){ if(![self hasCustomTheme]) { [self showNotice:@"There are no imported or saved custom themes yet. Open Theme Studio to create one or import a package." title:@"Theme library is empty"]; return; } SGSetInt(kSGThemePreset,5);[self showNotice:@"The custom theme is active." title:@"Theme applied"];return; }
    UIAlertController *confirm=[UIAlertController alertControllerWithTitle:@"Remove custom theme?" message:@"This removes the saved custom colors and name. Built-in Taurus themes are not affected." preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"Remove" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        for(NSString *key in @[kSGThemeName,kSGThemeAccent,kSGThemeBackground,kSGThemeCard]) [NSUserDefaults.standardUserDefaults removeObjectForKey:key];
        SGSetInt(kSGThemePreset,0);
        SGSetInt(@"spotifyglass.accent",-1);
        SGSetInt(@"spotifyglass.redesign.accent",-1);
        [self.tableView reloadData];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}
- (void)showNotice:(NSString *)message title:(NSString *)title {
    UIAlertController *alert=[UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

UIViewController *SGThemeStudioPage(void) { return [[SGThemeStudioController alloc]initWithStyle:UITableViewStyleInsetGrouped]; }
UIViewController *SGCustomizationDownloadsPage(void) { return [[SGCustomizationDownloadsController alloc]initWithStyle:UITableViewStyleInsetGrouped]; }
