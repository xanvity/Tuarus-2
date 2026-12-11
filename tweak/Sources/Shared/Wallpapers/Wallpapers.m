#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Wallpapers.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"

static NSString *const SGWallpaperFavoritesKey = @"taurus.wallpapers.favorites";
static NSString *const SGWallpaperFolderName = @"TaurusWallpapers";

@interface SGWallpaperCell : UICollectionViewCell
@property(nonatomic,strong) UIImageView *artwork;
@property(nonatomic,strong) UIView *shade;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UIImageView *favoriteIcon;
@property(nonatomic,strong) AVAssetImageGenerator *thumbnailGenerator;
@property(nonatomic,strong) NSURL *representedURL;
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

@interface SGWallpapersViewController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegate, UIDocumentPickerDelegate>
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
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"WALLPAPERS";
    self.view.backgroundColor = SGPageBackground();
    self.view.tintColor = SGGreen();
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    _favorites = [NSSet setWithArray:[[NSUserDefaults standardUserDefaults] stringArrayForKey:SGWallpaperFavoritesKey] ?: @[]];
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

    _filter = [[UISegmentedControl alloc] initWithItems:@[@"Library", @"Favorites"]];
    _filter.selectedSegmentIndex = 0;
    [_filter addTarget:self action:@selector(filterChanged:) forControlEvents:UIControlEventValueChanged];

    _importButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_importButton setTitle:@"Import wallpaper video" forState:UIControlStateNormal];
    [_importButton setImage:[UIImage systemImageNamed:@"plus"] forState:UIControlStateNormal];
    _importButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    _importButton.tintColor = UIColor.blackColor;
    _importButton.backgroundColor = SGGreen();
    _importButton.layer.cornerRadius = 12;
    _importButton.contentEdgeInsets = UIEdgeInsetsMake(12, 15, 12, 15);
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
    _emptySubtitle.text = @"Import a creator-made MP4 or MOV to preview it here. Wallpapers stay on this device.";
    _emptySubtitle.font = [UIFont systemFontOfSize:12];
    _emptySubtitle.textColor = [UIColor colorWithWhite:1 alpha:0.5];
    _emptySubtitle.numberOfLines = 0;
    _emptySubtitle.textAlignment = NSTextAlignmentCenter;

    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[eyebrow, headline, detail, _filter, _importButton]];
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
    if (_filter.selectedSegmentIndex == 1) {
        return [_wallpapers filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSURL *url, NSDictionary *bindings) {
            return [self->_favorites containsObject:url.lastPathComponent];
        }]];
    }
    return _wallpapers;
}
- (void)updateEmptyState {
    BOOL empty = [self visibleWallpapers].count == 0;
    _emptyTitle.hidden = !empty;
    _emptySubtitle.hidden = !empty;
    _emptyTitle.text = _filter.selectedSegmentIndex == 1 ? @"No favorites yet" : @"Your library is empty";
    _emptySubtitle.text = _filter.selectedSegmentIndex == 1 ? @"Save wallpapers as favorites and they will appear here." : @"Import a creator-made MP4 or MOV to preview it here. Wallpapers stay on this device.";
}
- (void)filterChanged:(UISegmentedControl *)sender {
    [self updateEmptyState];
    [_grid reloadData];
}
- (void)importWallpaper {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTType.movie, UTType.video] asCopy:YES];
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
    return [self visibleWallpapers].count;
}
- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SGWallpaperCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"WallpaperCell" forIndexPath:indexPath];
    NSURL *url = [self visibleWallpapers][indexPath.item];
    [cell.thumbnailGenerator cancelAllCGImageGeneration];
    cell.representedURL = url;
    cell.nameLabel.text = [url.lastPathComponent stringByDeletingPathExtension];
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
    NSURL *url = [self visibleWallpapers][indexPath.item];
    AVPlayerViewController *preview = [AVPlayerViewController new];
    preview.player = [AVPlayer playerWithURL:url];
    preview.player.muted = YES;
    [self presentViewController:preview animated:YES completion:^{ [preview.player play]; }];
}
- (UIContextMenuConfiguration *)collectionView:(UICollectionView *)collectionView contextMenuConfigurationForItemAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point API_AVAILABLE(ios(13.0)) {
    NSURL *url = [self visibleWallpapers][indexPath.item];
    NSString *filename = url.lastPathComponent;
    BOOL favorite = [_favorites containsObject:filename];
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:filename previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
        UIAction *favoriteAction = [UIAction actionWithTitle:favorite ? @"Remove from Favorites" : @"Add to Favorites" image:[UIImage systemImageNamed:favorite ? @"heart.slash" : @"heart"] identifier:nil handler:^(__kindof UIAction *action) {
            SGWallpapersViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSMutableSet *next = [strongSelf->_favorites mutableCopy];
            if (favorite) [next removeObject:filename]; else [next addObject:filename];
            strongSelf->_favorites = next;
            [[NSUserDefaults standardUserDefaults] setObject:next.allObjects forKey:SGWallpaperFavoritesKey];
            [strongSelf updateEmptyState];
            [strongSelf->_grid reloadData];
        }];
        UIAction *deleteAction = [UIAction actionWithTitle:@"Delete from Device" image:[UIImage systemImageNamed:@"trash"] identifier:nil attributes:UIMenuElementAttributesDestructive handler:^(__kindof UIAction *action) {
            SGWallpapersViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
            NSMutableSet *next = [strongSelf->_favorites mutableCopy];
            [next removeObject:filename];
            strongSelf->_favorites = next;
            [[NSUserDefaults standardUserDefaults] setObject:next.allObjects forKey:SGWallpaperFavoritesKey];
            [strongSelf reloadLibrary];
        }];
        return [UIMenu menuWithTitle:@"" children:@[favoriteAction, deleteAction]];
    }];
}
@end

UIViewController *SGWallpapersPage(void) {
    return [SGWallpapersViewController new];
}
