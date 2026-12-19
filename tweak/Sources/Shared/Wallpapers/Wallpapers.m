#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Wallpapers.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import "Shared/CustomBackgrounds/CustomBackgrounds.h"

static NSString *const SGWallpaperFavoritesKey = @"taurus.wallpapers.favorites";
static NSString *const SGWallpaperFolderName = @"TaurusWallpapers";

@interface SGWallpaperCell : UICollectionViewCell
@property(nonatomic,strong) UIImageView *artwork;
@property(nonatomic,strong) UIView *shade;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UIImageView *favoriteIcon;
@property(nonatomic,strong) AVAssetImageGenerator *thumbnailGenerator;
@property(nonatomic,strong) NSURL *representedURL;
@property(nonatomic,strong) NSURLSessionDataTask *imageTask;
@end

@implementation SGWallpaperCell
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.contentView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.055];
    self.contentView.layer.cornerRadius = 15;
    self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    self.contentView.clipsToBounds = YES;
    _artwork = [UIImageView new];
    _artwork.contentMode = UIViewContentModeScaleAspectFill;
    _artwork.clipsToBounds = YES;
    _shade = [UIView new];
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.name = @"wallpaper.cell.gradient";
    gradient.colors = @[(id)UIColor.clearColor.CGColor, (id)[UIColor.blackColor colorWithAlphaComponent:0.82].CGColor];
    gradient.startPoint = CGPointMake(0.5, 0.25);
    gradient.endPoint = CGPointMake(0.5, 1);
    [_shade.layer addSublayer:gradient];
    _nameLabel = [UILabel new];
    _nameLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    _nameLabel.textColor = UIColor.whiteColor;
    _nameLabel.numberOfLines = 2;
    _favoriteIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"heart.fill"]];
    _favoriteIcon.tintColor = UIColor.whiteColor;
    _favoriteIcon.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_artwork];
    [self.contentView addSubview:_shade];
    [self.contentView addSubview:_nameLabel];
    [self.contentView addSubview:_favoriteIcon];
    return self;
}
- (void)prepareForReuse {
    [super prepareForReuse];
    [self.thumbnailGenerator cancelAllCGImageGeneration];
    self.thumbnailGenerator = nil;
    [self.imageTask cancel];
    self.imageTask = nil;
    self.representedURL = nil;
    self.artwork.image = nil;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.artwork.frame = self.contentView.bounds;
    self.shade.frame = self.contentView.bounds;
    CALayer *gradient = [self.shade.layer.sublayers firstObject];
    gradient.frame = self.shade.bounds;
    self.nameLabel.frame = CGRectMake(11, CGRectGetHeight(self.contentView.bounds)-42, CGRectGetWidth(self.contentView.bounds)-22, 33);
    self.favoriteIcon.frame = CGRectMake(CGRectGetWidth(self.contentView.bounds)-27, 10, 16, 16);
}
@end

@interface SGWallpapersViewController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegate, UIDocumentPickerDelegate, UISearchBarDelegate>
@end

@implementation SGWallpapersViewController {
    UICollectionView *_grid;
    UILabel *_emptyTitle;
    UILabel *_emptySubtitle;
    UIButton *_importButton;
    UISegmentedControl *_filter;
    NSMutableArray<NSURL *> *_wallpapers;
    NSSet<NSString *> *_favorites;
    NSURL *_folder;
    UIActivityIndicatorView *_loading;
    UISearchBar *_searchBar;
    UISegmentedControl *_categoryFilter;
    NSArray<NSDictionary *> *_catalogItems;
    NSMutableSet<NSString *> *_downloadingIDs;
    NSString *_searchText;
    NSString *_catalogError;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"WALLPAPERS";
    self.view.backgroundColor = SGPageBackground();
    self.view.tintColor = SGGreen();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(refreshCatalogue)];
    _favorites = [NSSet setWithArray:[[NSUserDefaults standardUserDefaults] stringArrayForKey:SGWallpaperFavoritesKey] ?: @[]];
    _catalogItems = @[];
    _downloadingIDs = [NSMutableSet set];
    _searchText = @"";
    _folder = [[[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject] URLByAppendingPathComponent:SGWallpaperFolderName isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:_folder withIntermediateDirectories:YES attributes:nil error:nil];

    UILabel *eyebrow = [UILabel new];
    eyebrow.text = @"TAURUS 2  /  CREATOR WALLPAPERS";
    eyebrow.font = [UIFont systemFontOfSize:9 weight:UIFontWeightBold];
    eyebrow.textColor = [UIColor colorWithWhite:1 alpha:0.48];
    eyebrow.attributedText = [[NSAttributedString alloc] initWithString:eyebrow.text attributes:@{NSKernAttributeName:@1.35, NSForegroundColorAttributeName:eyebrow.textColor}];

    UILabel *headline = [UILabel new];
    headline.text = @"Wallpapers";
    headline.font = [UIFont systemFontOfSize:29 weight:UIFontWeightBold];
    headline.textColor = UIColor.whiteColor;

    UILabel *detail = [UILabel new];
    detail.text = @"Moving art, made by people. No AI-generated wallpaper packs.";
    detail.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    detail.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    detail.numberOfLines = 2;

    _filter = [[UISegmentedControl alloc] initWithItems:@[@"My Library", @"Discover", @"Saved"]];
    _filter.selectedSegmentIndex = 0;
    [_filter addTarget:self action:@selector(filterChanged:) forControlEvents:UIControlEventValueChanged];

    _searchBar = [UISearchBar new];
    _searchBar.delegate = self;
    _searchBar.placeholder = @"Search wallpapers or creators";
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.backgroundColor = UIColor.clearColor;
    _searchBar.tintColor = SGGreen();

    _categoryFilter = [[UISegmentedControl alloc] initWithItems:@[@"All", @"Anime", @"Gaming", @"Nature", @"Abstract"]];
    _categoryFilter.selectedSegmentIndex = 0;
    _categoryFilter.hidden = YES;
    _searchBar.hidden = YES;
    _categoryFilter.apportionsSegmentWidthsByContent = YES;
    [_categoryFilter addTarget:self action:@selector(categoryChanged:) forControlEvents:UIControlEventValueChanged];

    _importButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_importButton setTitle:@"Import wallpaper video" forState:UIControlStateNormal];
    [_importButton setImage:[UIImage systemImageNamed:@"plus"] forState:UIControlStateNormal];
    _importButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _importButton.tintColor = UIColor.blackColor;
    _importButton.backgroundColor = SGGreen();
    _importButton.layer.cornerRadius = 12;
    UIButtonConfiguration *importConfiguration = [UIButtonConfiguration plainButtonConfiguration];
    importConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(12, 15, 12, 15);
    _importButton.configuration = importConfiguration;
    [_importButton addTarget:self action:@selector(importWallpaper) forControlEvents:UIControlEventTouchUpInside];

    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 11;
    layout.minimumLineSpacing = 13;
    layout.sectionInset = UIEdgeInsetsMake(3, 16, 28, 16);
    _grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    _grid.backgroundColor = UIColor.clearColor;
    _grid.dataSource = self;
    _grid.delegate = self;
    _grid.alwaysBounceVertical = YES;
    [_grid registerClass:SGWallpaperCell.class forCellWithReuseIdentifier:@"WallpaperCell"];

    _emptyTitle = [UILabel new];
    _emptyTitle.text = @"Your library is empty";
    _emptyTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    _emptyTitle.textColor = UIColor.whiteColor;
    _emptyTitle.textAlignment = NSTextAlignmentCenter;
    _emptySubtitle = [UILabel new];
    _emptySubtitle.text = @"Import a creator-made MP4 or MOV, or discover creator-approved wallpapers.";
    _emptySubtitle.font = [UIFont systemFontOfSize:12];
    _emptySubtitle.textColor = [UIColor colorWithWhite:1 alpha:0.5];
    _emptySubtitle.numberOfLines = 0;
    _emptySubtitle.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[eyebrow, headline, detail, _filter, _searchBar, _categoryFilter, _importButton]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 10;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    _grid.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyTitle.translatesAutoresizingMaskIntoConstraints = NO;
    _emptySubtitle.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_grid];
    [self.view addSubview:header];
    [self.view addSubview:_emptyTitle];
    [self.view addSubview:_emptySubtitle];
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:15],
        [header.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:18],
        [header.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-18],
        [_grid.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:18],
        [_grid.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_grid.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_grid.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_emptyTitle.centerXAnchor constraintEqualToAnchor:_grid.centerXAnchor],
        [_emptyTitle.centerYAnchor constraintEqualToAnchor:_grid.centerYAnchor constant:-25],
        [_emptyTitle.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:28],
        [_emptyTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-28],
        [_emptySubtitle.topAnchor constraintEqualToAnchor:_emptyTitle.bottomAnchor constant:8],
        [_emptySubtitle.centerXAnchor constraintEqualToAnchor:_grid.centerXAnchor],
        [_emptySubtitle.widthAnchor constraintLessThanOrEqualToConstant:290],
        [_emptySubtitle.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.view.leadingAnchor constant:28],
        [_emptySubtitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.view.trailingAnchor constant:-28]
    ]];
    [self reloadLibrary];
    [self loadCatalog];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UICollectionViewFlowLayout *layout = (UICollectionViewFlowLayout *)_grid.collectionViewLayout;
    CGFloat width = (CGRectGetWidth(_grid.bounds) - 43) / 2.0;
    layout.itemSize = CGSizeMake(width, width * 1.28);
}
- (void)reloadLibrary {
    NSArray<NSURL *> *files = [[NSFileManager defaultManager] contentsOfDirectoryAtURL:_folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    NSPredicate *videos = [NSPredicate predicateWithBlock:^BOOL(NSURL *url, NSDictionary *bindings) {
        NSString *ext = url.pathExtension.lowercaseString;
        return [@[@"mp4", @"mov", @"m4v"] containsObject:ext];
    }];
    _wallpapers = [[files filteredArrayUsingPredicate:videos] mutableCopy] ?: [NSMutableArray array];
    [_wallpapers sortUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
        return [b.lastPathComponent compare:a.lastPathComponent options:NSNumericSearch];
    }];
    [self updateEmptyState];
    [_grid reloadData];
}
- (NSArray<NSURL *> *)visibleWallpapers {
    return _wallpapers;
}
- (void)updateEmptyState {
    BOOL empty = (_filter.selectedSegmentIndex == 1 || _filter.selectedSegmentIndex == 2) ? ([self visibleCatalogItems].count == 0) : ([self visibleWallpapers].count == 0);
    _emptyTitle.hidden = !empty;
    _emptySubtitle.hidden = !empty;
    _emptyTitle.text = _filter.selectedSegmentIndex == 1 ? @"No favorites yet" : @"Your library is empty";
    if (_filter.selectedSegmentIndex == 1) {
        _emptyTitle.text = _catalogError.length ? @"Catalogue unavailable" : (_catalogItems.count ? @"No matching wallpapers" : @"Creator catalogue is being curated");
        _emptySubtitle.text = _catalogError.length ? _catalogError : (_catalogItems.count ? @"Try another search or category." : @"Only real creator-made work with distribution permission will appear here. No AI-generated packs.");
    } else if (_filter.selectedSegmentIndex == 2) {
        _emptyTitle.text = @"No saved wallpapers yet";
        _emptySubtitle.text = @"Save creator wallpapers and they will appear here.";
    } else {
        _emptyTitle.text = @"Your library is empty";
        _emptySubtitle.text = @"Import a creator-made MP4 or MOV, or download one from Discover.";
    }
}
- (void)filterChanged:(UISegmentedControl *)sender {
    BOOL discover = sender.selectedSegmentIndex == 1;
    if (!discover) {
        _searchText = @"";
        _searchBar.text = @"";
        _categoryFilter.selectedSegmentIndex = 0;
    }
    _searchBar.hidden = !discover;
    _categoryFilter.hidden = !discover;
    _importButton.hidden = discover;
    [self updateEmptyState];
    [_grid reloadData];
}
- (void)categoryChanged:(UISegmentedControl *)sender {
    [self updateEmptyState];
    [_grid reloadData];
}
- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    _searchText = searchText ?: @"";
    [self updateEmptyState];
    [_grid reloadData];
}
- (NSArray<NSDictionary *> *)visibleCatalogItems {
    NSString *category = @[@"All", @"Anime", @"Gaming", @"Nature", @"Abstract"][(NSUInteger)MAX(0, _categoryFilter.selectedSegmentIndex)];
    NSString *needle = _searchText.lowercaseString;
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *bindings) {
        NSString *identifier = item[@"id"] ?: @"";
        NSString *title = item[@"title"] ?: @"";
        NSString *creator = item[@"creator"] ?: @"";
        NSString *itemCategory = item[@"category"] ?: @"Other";
        BOOL saved = self->_filter.selectedSegmentIndex != 2 || [self->_favorites containsObject:identifier];
        BOOL categoryMatch = [category isEqualToString:@"All"] || [itemCategory caseInsensitiveCompare:category] == NSOrderedSame;
        BOOL searchMatch = needle.length == 0 || [title.lowercaseString containsString:needle] || [creator.lowercaseString containsString:needle] || [itemCategory.lowercaseString containsString:needle];
        return saved && categoryMatch && searchMatch;
    }];
    return [_catalogItems filteredArrayUsingPredicate:predicate];
}
- (void)refreshCatalogue {
    _catalogError = nil;
    [self updateEmptyState];
    [self loadCatalog];
}
- (void)loadCatalog {
    NSURL *url = [NSURL URLWithString:@"https://gitlab.com/useriscoolb/taurus-3/-/raw/main/wallpapers/catalog.json"];
    if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"]) return;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSString *failure = nil;
        NSArray *items = nil;
        if (error) failure = @"Check your connection and try again.";
        else if (![response isKindOfClass:NSHTTPURLResponse.class] || ((NSHTTPURLResponse *)response).statusCode != 200) failure = @"The catalogue server did not respond successfully.";
        else if (!data.length) failure = @"The catalogue returned no data.";
        else {
            id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSArray *candidate = [json isKindOfClass:NSDictionary.class] ? json[@"wallpapers"] : nil;
            if (![candidate isKindOfClass:NSArray.class]) failure = @"The wallpaper catalogue has an invalid format.";
            else {
                NSMutableArray *valid = [NSMutableArray array];
                NSSet *allowed = [NSSet setWithArray:@[@"Anime", @"Gaming", @"Nature", @"Abstract", @"Other"]];
                for (id value in candidate) {
                    if (![value isKindOfClass:NSDictionary.class]) continue;
                    NSDictionary *item = value;
                    NSString *identifier = item[@"id"], *title = item[@"title"], *creator = item[@"creator"];
                    id categoryValue = item[@"category"], licenseValue = item[@"license"], licenseURLValue = item[@"license_url"];
                    id thumbnailValue = item[@"thumbnail_url"], videoValue = item[@"video_url"];
                    if (![categoryValue isKindOfClass:NSString.class] || ![licenseValue isKindOfClass:NSString.class] ||
                        ![licenseURLValue isKindOfClass:NSString.class] || ![thumbnailValue isKindOfClass:NSString.class] ||
                        ![videoValue isKindOfClass:NSString.class]) continue;
                    NSString *category = categoryValue, *license = licenseValue;
                    NSURL *licenseURL = [NSURL URLWithString:licenseURLValue];
                    NSURL *thumb = [NSURL URLWithString:thumbnailValue];
                    NSURL *video = [NSURL URLWithString:videoValue];
                    NSString *ext = video.pathExtension.lowercaseString;
                    if (!thumb || !video || !licenseURL || ![identifier isKindOfClass:NSString.class] || !identifier.length ||
                        ![title isKindOfClass:NSString.class] || !title.length ||
                        ![creator isKindOfClass:NSString.class] || !creator.length ||
                        ![license isKindOfClass:NSString.class] || !license.length ||
                        ![licenseURL.scheme.lowercaseString isEqualToString:@"https"] ||
                        ![allowed containsObject:category ?: @""] ||
                        ![thumb.scheme.lowercaseString isEqualToString:@"https"] ||
                        ![video.scheme.lowercaseString isEqualToString:@"https"] ||
                        ![@[@"mp4", @"mov", @"m4v"] containsObject:ext ?: @""]) continue;
                    [valid addObject:item];
                }
                items = valid;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_catalogItems = items ?: @[];
            self->_catalogError = failure;
            [self updateEmptyState];
            [self->_grid reloadData];
        });
    }];
    [task resume];
}
- (void)applyWallpaperAtURL:(NSURL *)url {
    if (!url.isFileURL || ![[NSFileManager defaultManager] fileExistsAtPath:url.path]) return;
    [NSUserDefaults.standardUserDefaults setObject:url.path forKey:SGCustomBackgroundVideoKey];
    [NSUserDefaults.standardUserDefaults setBool:YES forKey:SGCustomBackgroundMatchColorsKey];
    [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
    UIAlertController *applied = [UIAlertController alertControllerWithTitle:@"Wallpaper applied" message:@"This moving wallpaper is now used by Taurus's supported Spotify backgrounds. Playback is muted and pauses when Spotify is inactive, Low Power Mode is on, or Reduce Motion is enabled." preferredStyle:UIAlertControllerStyleAlert];
    [applied addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:applied animated:YES completion:nil];
}
- (NSURL *)localURLForCatalogItem:(NSDictionary *)item {
    NSString *identifier = item[@"id"] ?: @"";
    NSURL *remote = [NSURL URLWithString:item[@"video_url"] ?: @""];
    NSString *ext = remote.pathExtension.lowercaseString;
    if (!identifier.length || ![@[@"mp4", @"mov", @"m4v"] containsObject:ext ?: @""]) return nil;
    NSURL *local = [_folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", identifier, ext]];
    return [[NSFileManager defaultManager] fileExistsAtPath:local.path] ? local : nil;
}
- (void)downloadCatalogItem:(NSDictionary *)item {
    NSString *identifier = item[@"id"] ?: @"";
    NSCharacterSet *unsafeID = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz0123456789-"] invertedSet];
    if ([identifier rangeOfCharacterFromSet:unsafeID].location != NSNotFound) return;
    NSURL *url = [NSURL URLWithString:item[@"video_url"] ?: @""];
    NSString *ext = url.pathExtension.lowercaseString;
    if (!identifier.length || !url || ![url.scheme.lowercaseString isEqualToString:@"https"] ||
        ![@[@"mp4", @"mov", @"m4v"] containsObject:ext ?: @""] ||
        [self localURLForCatalogItem:item] || [_downloadingIDs containsObject:identifier]) return;
    [_downloadingIDs addObject:identifier];
    [self updateEmptyState];
    [_grid reloadData];
    NSURLSessionDownloadTask *task = [[NSURLSession sharedSession] downloadTaskWithURL:url completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
        NSError *moveError = nil;
        NSURL *destination = nil;
        BOOL responseOK = [response isKindOfClass:NSHTTPURLResponse.class] && ((NSHTTPURLResponse *)response).statusCode == 200;
        BOOL sizeOK = !response.expectedContentLength || response.expectedContentLength <= (100LL * 1024LL * 1024LL);
        if (!error && responseOK && sizeOK && location) {
            destination = [self->_folder URLByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", identifier, ext]];
            [[NSFileManager defaultManager] removeItemAtURL:destination error:nil];
            [[NSFileManager defaultManager] moveItemAtURL:location toURL:destination error:&moveError];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self->_downloadingIDs removeObject:identifier];
            if (!error && !moveError && destination) {
                NSMutableDictionary *metadata = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:@"taurus.wallpapers.metadata"] mutableCopy] ?: [NSMutableDictionary dictionary];
                metadata[identifier] = @{@"title": item[@"title"] ?: @"Wallpaper", @"creator": item[@"creator"] ?: @"Creator", @"license": item[@"license"] ?: @""};
                [[NSUserDefaults standardUserDefaults] setObject:metadata forKey:@"taurus.wallpapers.metadata"];
                [self reloadLibrary];
                UIAlertController *done = [UIAlertController alertControllerWithTitle:@"Wallpaper downloaded" message:[NSString stringWithFormat:@"%@ by %@", item[@"title"] ?: @"Wallpaper", item[@"creator"] ?: @"the creator"] preferredStyle:UIAlertControllerStyleAlert];
                [done addAction:[UIAlertAction actionWithTitle:@"Apply to Spotify" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                    [self applyWallpaperAtURL:destination];
                }]];
                [done addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:done animated:YES completion:nil];
            } else {
                UIAlertController *failed = [UIAlertController alertControllerWithTitle:@"Download failed" message:error.localizedDescription ?: moveError.localizedDescription ?: @"The wallpaper could not be saved." preferredStyle:UIAlertControllerStyleAlert];
                [failed addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                [self presentViewController:failed animated:YES completion:nil];
            }
            [self updateEmptyState];
            [self->_grid reloadData];
        });
    }];
    [task resume];
}
- (void)importWallpaper {
    UTType *movieType = [UTType typeWithIdentifier:@"public.movie"];
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[movieType] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *source in urls) {
        BOOL scoped = [source startAccessingSecurityScopedResource];
        NSString *ext = source.pathExtension.length ? source.pathExtension.lowercaseString : @"mp4";
        if (![@[@"mp4", @"mov", @"m4v"] containsObject:ext]) {
            if (scoped) [source stopAccessingSecurityScopedResource];
            continue;
        }
        NSString *name = [NSString stringWithFormat:@"%@.%@", NSUUID.UUID.UUIDString, ext];
        NSURL *destination = [_folder URLByAppendingPathComponent:name];
        NSError *error = nil;
        [[NSFileManager defaultManager] copyItemAtURL:source toURL:destination error:&error];
        if (scoped) [source stopAccessingSecurityScopedResource];
        if (error) SGLog(@"wallpapers: import failed: %@", error);
    }
    [self reloadLibrary];
}
- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    if (_filter.selectedSegmentIndex == 1 || _filter.selectedSegmentIndex == 2) return [self visibleCatalogItems].count;
    return [self visibleWallpapers].count;
}
- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SGWallpaperCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"WallpaperCell" forIndexPath:indexPath];
    if (_filter.selectedSegmentIndex == 1 || _filter.selectedSegmentIndex == 2) {
        NSDictionary *item = [self visibleCatalogItems][indexPath.item];
        NSString *identifier = item[@"id"] ?: @"";
        cell.nameLabel.text = item[@"title"] ?: @"Untitled wallpaper";
        cell.favoriteIcon.hidden = ![_favorites containsObject:identifier];
        cell.artwork.image = nil;
        cell.artwork.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        [cell.imageTask cancel];
        cell.imageTask = nil;
        [cell.thumbnailGenerator cancelAllCGImageGeneration];
        NSURL *thumbURL = [NSURL URLWithString:item[@"thumbnail_url"] ?: @""];
        cell.representedURL = thumbURL;
        __weak SGWallpaperCell *weakCell = cell;
        cell.imageTask = [[NSURLSession sharedSession] dataTaskWithURL:thumbURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            UIImage *image = data.length ? [UIImage imageWithData:data] : nil;
            if (!image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                SGWallpaperCell *strongCell = weakCell;
                if (strongCell && [strongCell.representedURL isEqual:thumbURL]) strongCell.artwork.image = image;
            });
        }];
        [cell.imageTask resume];
        return cell;
    }
    NSURL *url = [self visibleWallpapers][indexPath.item];
    [cell.imageTask cancel];
    cell.imageTask = nil;
    [cell.thumbnailGenerator cancelAllCGImageGeneration];
    cell.representedURL = url;
    NSDictionary *metadata = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"taurus.wallpapers.metadata"];
    NSDictionary *details = metadata[[url.lastPathComponent stringByDeletingPathExtension]];
    cell.nameLabel.text = details[@"title"] ?: [url.lastPathComponent stringByDeletingPathExtension];
    cell.favoriteIcon.hidden = ![_favorites containsObject:url.lastPathComponent];
    cell.artwork.image = nil;
    cell.artwork.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    AVAssetImageGenerator *generator = [[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset URLAssetWithURL:url options:nil]];
    cell.thumbnailGenerator = generator;
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(500, 700);
    [generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:CMTimeMake(1, 2)]] completionHandler:^(CMTime requestedTime, CGImageRef image, CMTime actualTime, AVAssetImageGeneratorResult result, NSError *error) {
        if (!image) return;
        UIImage *thumbnail = [UIImage imageWithCGImage:image];
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([collectionView.indexPathsForVisibleItems containsObject:indexPath] &&
                [collectionView cellForItemAtIndexPath:indexPath] == cell &&
                [cell.representedURL isEqual:url]) {
                cell.artwork.image = thumbnail;
            }
        });
    }];
    return cell;
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    NSURL *url = nil;
    NSDictionary *item = nil;
    if (_filter.selectedSegmentIndex == 1 || _filter.selectedSegmentIndex == 2) {
        item = [self visibleCatalogItems][indexPath.item];
        url = [NSURL URLWithString:item[@"video_url"] ?: @""];
        NSString *message = [NSString stringWithFormat:@"Created by %@\nLicense: %@", item[@"creator"] ?: @"Unknown creator", item[@"license"] ?: @"Not listed"];
        UIAlertController *actions = [UIAlertController alertControllerWithTitle:item[@"title"] ?: @"Wallpaper" message:message preferredStyle:UIAlertControllerStyleActionSheet];
        [actions addAction:[UIAlertAction actionWithTitle:@"Preview" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            AVPlayerViewController *preview = [AVPlayerViewController new];
            preview.player = [AVPlayer playerWithURL:url];
            preview.player.muted = YES;
            [self presentViewController:preview animated:YES completion:^{ [preview.player play]; }];
        }]];
        NSString *identifier = item[@"id"] ?: @"";
        NSURL *localURL = [self localURLForCatalogItem:item];
        if (localURL) {
            [actions addAction:[UIAlertAction actionWithTitle:@"Apply to Spotify" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
                [self applyWallpaperAtURL:localURL];
            }]];
        }
        if (!localURL) {
            NSString *downloadTitle = [self->_downloadingIDs containsObject:identifier] ? @"Downloading…" : @"Download to Library";
            UIAlertAction *download = [UIAlertAction actionWithTitle:downloadTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                [self downloadCatalogItem:item];
            }];
            download.enabled = ![self->_downloadingIDs containsObject:identifier];
            [actions addAction:download];
        }
        [actions addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
            actions.popoverPresentationController.sourceView = collectionView;
            actions.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(collectionView.bounds), CGRectGetMidY(collectionView.bounds), 1, 1);
        }
        [self presentViewController:actions animated:YES completion:nil];
        return;
    }
    url = [self visibleWallpapers][indexPath.item];
    UIAlertController *actions = [UIAlertController alertControllerWithTitle:[url.lastPathComponent stringByDeletingPathExtension] message:@"Preview this video or use it as the moving Spotify background." preferredStyle:UIAlertControllerStyleActionSheet];
    [actions addAction:[UIAlertAction actionWithTitle:@"Preview" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        AVPlayerViewController *preview = [AVPlayerViewController new];
        preview.player = [AVPlayer playerWithURL:url];
        preview.player.muted = YES;
        [self presentViewController:preview animated:YES completion:^{ [preview.player play]; }];
    }]];
    [actions addAction:[UIAlertAction actionWithTitle:@"Apply to Spotify" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        [self applyWallpaperAtURL:url];
    }]];
    [actions addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
        actions.popoverPresentationController.sourceView = collectionView;
        actions.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(collectionView.bounds), CGRectGetMidY(collectionView.bounds), 1, 1);
    }
    [self presentViewController:actions animated:YES completion:nil];
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)collectionView contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    if (_filter.selectedSegmentIndex == 1 || _filter.selectedSegmentIndex == 2) {
        NSDictionary *item = [self visibleCatalogItems][indexPath.item];
        NSString *identifier = item[@"id"] ?: @"";
        BOOL saved = [_favorites containsObject:identifier];
        __weak typeof(self) weakSelf = self;
        return [UIContextMenuConfiguration configurationWithIdentifier:identifier previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
            UIAction *saveAction = [UIAction actionWithTitle:saved ? @"Remove from Saved" : @"Save Wallpaper" image:[UIImage systemImageNamed:saved ? @"heart.slash" : @"heart"] identifier:nil handler:^(__kindof UIAction *action) {
                SGWallpapersViewController *strongSelf = weakSelf;
                if (!strongSelf) return;
                NSMutableSet *next = [strongSelf->_favorites mutableCopy];
                if (saved) [next removeObject:identifier]; else [next addObject:identifier];
                strongSelf->_favorites = next;
                [[NSUserDefaults standardUserDefaults] setObject:next.allObjects forKey:SGWallpaperFavoritesKey];
                [strongSelf updateEmptyState];
                [strongSelf->_grid reloadData];
            }];
            NSMutableArray<UIMenuElement *> *menuItems = [NSMutableArray arrayWithObject:saveAction];
            NSURL *localURL = [weakSelf localURLForCatalogItem:item];
            if (localURL) {
                UIAction *applyAction = [UIAction actionWithTitle:@"Apply to Spotify" image:[UIImage systemImageNamed:@"play.rectangle"] identifier:nil handler:^(__kindof UIAction *action) {
                    [weakSelf applyWallpaperAtURL:localURL];
                }];
                [menuItems addObject:applyAction];
            } else {
                UIAction *downloadAction = [UIAction actionWithTitle:@"Download to Library" image:[UIImage systemImageNamed:@"arrow.down.circle"] identifier:nil handler:^(__kindof UIAction *action) {
                    [weakSelf downloadCatalogItem:item];
                }];
                [menuItems addObject:downloadAction];
            }
            return [UIMenu menuWithTitle:@"" children:menuItems];
        }];
    }
    NSURL *url = [self visibleWallpapers][indexPath.item];
    NSString *filename = url.lastPathComponent;
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:filename previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *deleteAction = [UIAction actionWithTitle:@"Delete from Device" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__kindof UIAction *action) {
            SGWallpapersViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSString *activePath = [NSUserDefaults.standardUserDefaults stringForKey:SGCustomBackgroundVideoKey];
            if ([activePath isEqualToString:url.path]) {
                [NSUserDefaults.standardUserDefaults removeObjectForKey:SGCustomBackgroundVideoKey];
                [NSNotificationCenter.defaultCenter postNotificationName:SGCustomBackgroundDidChangeNotification object:nil];
            }
            [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
            [strongSelf reloadLibrary];
        }];
        return [UIMenu menuWithTitle:@"" children:@[deleteAction]];
    }];
}
@end

UIViewController *SGWallpapersPage(void) {
    return [SGWallpapersViewController new];
}
