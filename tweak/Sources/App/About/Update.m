// GitLab Releases for Taurus 2. This project owns its release history.
#import "Core/SGCore.h"
#import "About.h"
#import "Settings/SGPageStyle.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const kTaurus2ReleasesURL = @"https://gitlab.com/api/v4/projects/89550765/releases?per_page=20";
NSString *const SGUpdateCheckedNotification = @"spotifyglass.update.checked.notification";

static NSString *const kLatestRelease = @"spotifyglass.update.taurus.latest";
static NSString *const kReleaseHistory = @"spotifyglass.update.taurus.history";

static BOOL sg_running;

@implementation SGUpdateRelease
@end

// "0.14.1" against "0.15": the numbers position by position, a missing one counting zero.
static BOOL isNewer(NSString *candidate, NSString *current) {
    NSArray<NSString *> *left = [candidate componentsSeparatedByString:@"."];
    NSArray<NSString *> *right = [current componentsSeparatedByString:@"."];
    for (NSUInteger i = 0; i < MAX(left.count, right.count); i++) {
        NSInteger a = i < left.count ? left[i].integerValue : 0;
        NSInteger b = i < right.count ? right[i].integerValue : 0;
        if (a != b) return a > b;
    }
    return NO;
}

static NSString *stringOr(id value, NSString *fallback) {
    return [value isKindOfClass:NSString.class] ? value : fallback;
}

static SGUpdateRelease *releaseFromDictionary(NSDictionary *stored) {
    NSString *version = stringOr(stored[@"version"], nil);
    if (!version.length) return nil;
    SGUpdateRelease *release = [SGUpdateRelease new];
    release.version = version;
    release.url = stringOr(stored[@"url"], nil);
    release.name = stringOr(stored[@"name"], nil);
    release.notes = stringOr(stored[@"notes"], @"");
    release.publishedAt = stringOr(stored[@"published_at"], nil);
    return release;
}

#pragma mark - latest release

SGUpdateRelease *SGUpdateNewestRelease(void) {
    NSDictionary *stored = [NSUserDefaults.standardUserDefaults dictionaryForKey:kLatestRelease];
    return [stored isKindOfClass:NSDictionary.class] ? releaseFromDictionary(stored) : nil;
}

NSArray<SGUpdateRelease *> *SGUpdateReleases(void) {
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:kReleaseHistory];
    NSMutableArray<SGUpdateRelease *> *releases = [NSMutableArray array];
    for (id item in stored) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        SGUpdateRelease *release = releaseFromDictionary(item);
        if (release) [releases addObject:release];
    }
    if (!releases.count) {
        SGUpdateRelease *latest = SGUpdateNewestRelease();
        if (latest) [releases addObject:latest];
    }
    return releases;
}

NSString *SGUpdateVersion(void) {
    NSString *version = SGUpdateNewestRelease().version;
    return version.length && isNewer(version, @(SG_VERSION)) ? version : nil;
}

#pragma mark - release parsing

// Keep stable releases only, sort by semantic version rather than API ordering.
static NSArray<NSDictionary *> *stableReleasesFrom(NSData *data) {
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![json isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSDictionary *> *releases = [NSMutableArray array];
    for (id item in (NSArray *)json) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *release = item;
        if ([release[@"draft"] boolValue] || [release[@"prerelease"] boolValue]) continue;
        NSString *tag = stringOr(release[@"tag_name"], nil);
        if (!tag.length) continue;
        NSString *version = [tag hasPrefix:@"v"] ? [tag substringFromIndex:1] : tag;
        [releases addObject:@{
            @"version": version,
            @"name": stringOr(release[@"name"], [@"Taurus " stringByAppendingString:version]),
            @"notes": stringOr(release[@"description"], @""),
            @"published_at": stringOr(release[@"released_at"], stringOr(release[@"created_at"], @"")),
            @"url": [NSString stringWithFormat:@"https://gitlab.com/useriscoolb/taurus-3/-/releases/%@", [version stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet] ?: version]
        }];
    }
    [releases sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if (isNewer(a[@"version"], b[@"version"])) return NSOrderedAscending;
        if (isNewer(b[@"version"], a[@"version"])) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return releases;
}

#pragma mark - check

static void ask(NSString *url, void (^done)(NSArray<NSDictionary *> *releases, NSInteger status, NSError *error)) {
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 10;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:10];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    NSURLSessionDataTask *task = [[NSURLSession sessionWithConfiguration:configuration]
        dataTaskWithRequest:request
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        done(status == 200 ? stableReleasesFrom(data) : nil, status, error);
    }];
    [task resume];
}

void SGCheckForUpdate(void) {
    if (sg_running) return;
    NSUserDefaults *store = NSUserDefaults.standardUserDefaults;
    sg_running = YES;
    void (^finish)(NSArray<NSDictionary *> *, NSInteger, NSError *) = ^(NSArray<NSDictionary *> *releases, NSInteger status, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            sg_running = NO;
            if (!releases) {
                SGLog(@"update check failed: HTTP %ld, %@", (long)status,
                      error.localizedDescription ?: @"no release in the reply");
            } else {
                [store setObject:releases forKey:kReleaseHistory];
                NSDictionary *latest = releases.firstObject ?: @{};
                [store setObject:latest forKey:kLatestRelease];
                SGLog(@"update check: the newest is %@, this build is %s", latest[@"version"] ?: @"none", SG_VERSION);
            }
            [NSNotificationCenter.defaultCenter postNotificationName:SGUpdateCheckedNotification object:nil];
        });
    };
    SGLog(@"update check: asking Taurus 2 GitLab Releases");
    ask(kTaurus2ReleasesURL, finish);
}

#pragma mark - Updates page

@interface SGUpdatesPageController : UITableViewController
@end

@implementation SGUpdatesPageController {
    UIView *_hero;
    UILabel *_versionLabel;
    UILabel *_statusLabel;
    CAShapeLayer *_timelineLayer;
    NSArray<SGUpdateRelease *> *_releases;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = @"Updates";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = [UIColor colorWithWhite:0.035 alpha:1];
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.08];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 112;
    [self buildHero];
    self.tableView.tableHeaderView = _hero;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshReleases)
        name:SGUpdateCheckedNotification object:nil];
    _releases = SGUpdateReleases();
    [self updateHero];
    // Refresh on every visit so newly published Taurus 2 releases appear even when an older cache exists.
    SGCheckForUpdate();
}

- (void)buildHero {
    CGFloat width = self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    _hero = [[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 184)];
    _hero.backgroundColor = UIColor.clearColor;

    UIView *surface = [[UIView alloc] initWithFrame:CGRectMake(16, 12, width - 32, 156)];
    surface.backgroundColor = [UIColor colorWithWhite:0.085 alpha:1];
    surface.layer.cornerRadius = 18;
    surface.layer.borderWidth = 1;
    surface.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.075].CGColor;
    [_hero addSubview:surface];

    UILabel *eyebrow = [[UILabel alloc] initWithFrame:CGRectMake(18, 18, width - 68, 16)];
    eyebrow.text = @"TAURUS 2  /  RELEASES";
    eyebrow.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    eyebrow.textColor = [UIColor colorWithRed:0.28 green:0.86 blue:0.49 alpha:1];
    [surface addSubview:eyebrow];

    _versionLabel = [[UILabel alloc] initWithFrame:CGRectMake(18, 42, width - 68, 38)];
    _versionLabel.font = [UIFont systemFontOfSize:30 weight:UIFontWeightSemibold];
    _versionLabel.textColor = UIColor.whiteColor;
    [surface addSubview:_versionLabel];

    _statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(19, 88, width - 70, 34)];
    _statusLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    _statusLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1];
    _statusLabel.numberOfLines = 2;
    [surface addSubview:_statusLabel];

    _timelineLayer = [CAShapeLayer layer];
    _timelineLayer.frame = CGRectMake(18, 139, width - 68, 2);
    _timelineLayer.strokeColor = [UIColor colorWithRed:0.20 green:0.76 blue:0.40 alpha:0.9].CGColor;
    _timelineLayer.fillColor = UIColor.clearColor.CGColor;
    _timelineLayer.lineWidth = 2;
    _timelineLayer.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, width - 68, 2) cornerRadius:1].CGPath;
    _timelineLayer.strokeEnd = 0;
    [surface.layer addSublayer:_timelineLayer];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (fabs(_hero.bounds.size.width - width) > 1) {
        _hero.frame = CGRectMake(0, 0, width, 184);
        UIView *surface = _hero.subviews.firstObject;
        surface.frame = CGRectMake(16, 12, width - 32, 156);
        for (NSUInteger index = 0; index < surface.subviews.count; index++) {
            UIView *subview = surface.subviews[index];
            CGRect frame = subview.frame;
            frame.size.width = width - (index == 2 ? 70 : 68);
            subview.frame = frame;
        }
        _timelineLayer.frame = CGRectMake(18, 139, width - 68, 2);
        _timelineLayer.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, width - 68, 2) cornerRadius:1].CGPath;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_timelineLayer removeAllAnimations];
    CABasicAnimation *draw = [CABasicAnimation animationWithKeyPath:@"strokeEnd"];
    draw.fromValue = @0;
    draw.toValue = @1;
    draw.duration = 0.85;
    draw.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    _timelineLayer.strokeEnd = 1;
    [_timelineLayer addAnimation:draw forKey:@"sg.release.timeline"];
}

- (void)refreshReleases {
    _releases = SGUpdateReleases();
    [self updateHero];
    [self.tableView reloadData];
}

- (void)updateHero {
    NSString *latest = SGUpdateNewestRelease().version;
    _versionLabel.text = [NSString stringWithFormat:@"v%@", @(SG_VERSION)];
    if (SGUpdateVersion()) {
        _statusLabel.text = [NSString stringWithFormat:@"Version %@ is ready. You're running %@.", latest, @(SG_VERSION)];
    } else if (latest.length) {
        _statusLabel.text = [NSString stringWithFormat:@"You're up to date. Latest release: %@.", latest];
    } else {
        _statusLabel.text = @"Checking the latest stable release…";
    }
    [_versionLabel sizeToFit];
    [_statusLabel sizeToFit];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 1 : (NSInteger)_releases.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"INSTALLED" : @"RELEASE HISTORY";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *const identifier = @"SGUpdateReleaseCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
    cell.backgroundColor = [UIColor colorWithWhite:0.075 alpha:1];
    cell.textLabel.textColor = UIColor.whiteColor;
    cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.68 alpha:1];
    cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    cell.detailTextLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.numberOfLines = 0;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (indexPath.section == 0) {
        cell.textLabel.text = [NSString stringWithFormat:@"Taurus 2  ·  v%@", @(SG_VERSION)];
        cell.detailTextLabel.text = SGUpdateVersion() ? [NSString stringWithFormat:@"Update available: v%@", SGUpdateVersion()] : @"Installed on this device";
        cell.accessoryType = SGUpdateVersion() ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = SGUpdateVersion() ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    } else {
        SGUpdateRelease *release = _releases[(NSUInteger)indexPath.row];
        NSString *date = release.publishedAt.length ? [release.publishedAt stringByReplacingOccurrencesOfString:@"T" withString:@" " ] : @"";
        if (date.length >= 10) date = [date substringToIndex:10];
        cell.textLabel.text = release.name.length ? release.name : [NSString stringWithFormat:@"Taurus %@", release.version];
        cell.detailTextLabel.text = [NSString stringWithFormat:@"v%@  ·  %@\n%@", release.version, date, release.notes.length ? release.notes : @"Release notes are available on GitLab."];
        cell.accessoryType = release.url.length ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = release.url.length ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        cell.tag = 1000 + indexPath.row;
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 0) return 58;
    return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *url = nil;
    if (indexPath.section == 0) url = SGUpdateNewestRelease().url;
    else url = _releases[(NSUInteger)indexPath.row].url;
    if (url.length) SGOpenURL(url);
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

@end

UIViewController *SGUpdatesPage(void) {
    return [[SGUpdatesPageController alloc] init];
}
