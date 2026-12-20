#import "SGPageStyle.h"
#import "Core/SGCore.h"

static UIFont *sg_titleFont, *sg_subtitleFont;

UIColor *SGGrey(void) { return [UIColor colorWithWhite:0xB3 / 255.0 alpha:1]; }
UIFont *SGTitleFont(void) { return sg_titleFont ?: [UIFont systemFontOfSize:13 weight:UIFontWeightBold]; }
UIFont *SGSubtitleFont(void) { return sg_subtitleFont ?: [UIFont systemFontOfSize:11]; }

UIImageView *SGSymbolView(NSString *name, CGFloat size, UIImageSymbolWeight weight, CGFloat box) {
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = UIColor.whiteColor;
    view.contentMode = UIViewContentModeCenter;
    view.frame = CGRectMake(0, 0, box, box);
    return view;
}

// A grey note in a wrapper view, for the table header and footer.
UIView *SGNote(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = SGSubtitleFont();
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    UIView *wrapper = [UIView new];
    [wrapper addSubview:label];
    return wrapper;
}

void SGFitNote(UITableView *table, UIView *wrapper, CGFloat top, CGFloat bottom) {
    UILabel *label = wrapper.subviews.firstObject;
    CGFloat inset = table.layoutMargins.left;
    CGFloat width = table.bounds.size.width - 2 * inset;
    CGFloat height = ceil([label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    label.frame = CGRectMake(inset, top, width, height);
    CGSize size = CGSizeMake(table.bounds.size.width, top + height + bottom);
    if (CGSizeEqualToSize(wrapper.bounds.size, size)) return;
    wrapper.frame = (CGRect){wrapper.frame.origin, size};
    if (wrapper == table.tableHeaderView) table.tableHeaderView = wrapper;
    else table.tableFooterView = wrapper;
}

static CGFloat barsHeight(UIView *view) {
    UIWindow *window = view.window;
    __block CGFloat top = window.bounds.size.height;
    SGForEachView(window, ^(UIView *v) {
        NSString *name = NSStringFromClass(v.class);
        BOOL bar = [name containsString:@"NowPlaying_BarPageImpl"] || [name isEqualToString:@"_TtC23NavigationUI_TabBarImpl10TabBarView"];
        if (!bar || v.hidden || v.alpha == 0 || v.bounds.size.height == 0) return;
        top = MIN(top, SGFrameIn(v, window).origin.y);
    });
    return window.bounds.size.height - top;
}

void SGInsetForBars(UITableView *table) {
    CGFloat bottom = MAX(0, barsHeight(table) - table.safeAreaInsets.bottom);
    if (table.contentInset.bottom == bottom) return;
    UIEdgeInsets inset = table.contentInset;
    inset.bottom = bottom;
    table.contentInset = inset;
    table.verticalScrollIndicatorInsets = inset;
}

static NSString *const kAmoledKey = @"spotifyglass.amoled";
static NSString *const kAccentKey = @"spotifyglass.accent";
static NSString *const kRedesignAccentKey = @"spotifyglass.redesign.accent";

static UIColor *rgbColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:1];
}

static NSInteger themePreset(void) {
    return MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));
}

static UIColor *themeAccent(void) {
    static const uint32_t accents[] = {0x1ED760, 0x8B7CFF, 0x25C7E8, 0xF0525F, 0xFF9B55, 0x1ED760, 0xD65CFF, 0x658CFF};
    return rgbColor(accents[themePreset()]);
}

static UIColor *lookAccent(void) {
    if (themePreset() != 5) return themeAccent();
    NSInteger rgb = SGInt(SGRedesignedUI() ? kRedesignAccentKey : kAccentKey, -1);
    if (rgb < 0 || rgb > 0xFFFFFF) return themeAccent();
    return rgbColor((uint32_t)rgb);
}

static BOOL lookBlack(void) {
    return SGFlag(kAmoledKey, NO);
}

UIColor *SGGreen(void) { return SGCustomBackgroundAccent() ?: lookAccent(); }
UIColor *SGAccentMark(void) { return SGGreen(); }
UIColor *SGOnAccent(void) {
    CGFloat r, g, b, a;
    if (![SGGreen() getRed:&r green:&g blue:&b alpha:&a]) return UIColor.whiteColor;
    CGFloat luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return luma > 0.6 ? UIColor.blackColor : UIColor.whiteColor;
}
UIColor *SGRed(void) { return [UIColor colorWithRed:0xF1 / 255.0 green:0x5E / 255.0 blue:0x6B / 255.0 alpha:1]; }
UIColor *SGDiscordColor(void) { return [UIColor colorWithRed:0x58 / 255.0 green:0x65 / 255.0 blue:0xF2 / 255.0 alpha:1]; }
UIColor *SGPageBackground(void) {
    if (lookBlack()) return UIColor.blackColor;
    NSInteger preset = themePreset();
    if (preset == 5) {
        NSInteger custom = SGInt(@"spotifyglass.theme.custom.background", 0x101010);
        if (custom >= 0 && custom <= 0xFFFFFF) return rgbColor((uint32_t)custom);
    }
    static const uint32_t backgrounds[] = {0x101410, 0x0C0B18, 0x07141B, 0x160D10, 0x17100A, 0x101010, 0x12091B, 0x080D1A};
    return rgbColor(backgrounds[preset]);
}
// Raise the custom surface slightly above its chosen canvas while preserving its hue.
UIColor *SGCardBackground(void) {
    UIColor *customAccent = SGCustomBackgroundAccent();
    if (customAccent) {
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [customAccent getRed:&r green:&g blue:&b alpha:&a];
        return [UIColor colorWithRed:r * 0.12 green:g * 0.12 blue:b * 0.12 alpha:0.88];
    }
    if (lookBlack()) return [UIColor colorWithWhite:0x1C / 255.0 alpha:1];
    NSInteger preset = themePreset();
    if (preset == 5) {
        NSInteger custom = SGInt(@"spotifyglass.theme.custom.background", 0x101010);
        if (custom < 0 || custom > 0xFFFFFF) custom = 0x101010;
        uint32_t rgb = (uint32_t)custom;
        CGFloat lift = 18.0 / 255.0;
        return [UIColor colorWithRed:MIN(1, ((rgb >> 16) & 255) / 255.0 + lift)
                               green:MIN(1, ((rgb >> 8) & 255) / 255.0 + lift)
                                blue:MIN(1, (rgb & 255) / 255.0 + lift) alpha:1];
    }
    static const uint32_t cards[] = {0x1B241C, 0x1A1729, 0x102630, 0x2A171B, 0x2B1D12, 0x242424, 0x241332, 0x121D34};
    return rgbColor(cards[preset]);
}

UIImage *SGTileImage(NSString *symbol) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightRegular];
    return [[UIImage systemImageNamed:symbol withConfiguration:config] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

// Keep the shared page cells deliberately native: no per-row glow, gradient or glass overlay.
void SGApplyLiquidGlassToCell(UITableViewCell *cell) {
    if (!cell) return;
    UIBackgroundConfiguration *background = [UIBackgroundConfiguration listGroupedCellConfiguration];
    background.backgroundColor = SGCardBackground();
    cell.backgroundConfiguration = background;
    cell.backgroundView = nil;
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.separatorInset = UIEdgeInsetsMake(0, 16, 0, 16);
}

const CGFloat SGSectionHeaderHeight = 38;
const CGFloat SGSectionGap = 20;

void SGFillCell(UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbolName) {
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = title;
    content.secondaryText = subtitle;
    content.textProperties.font = SGTitleFont();
    content.textProperties.color = color ?: UIColor.whiteColor;
    content.secondaryTextProperties.font = SGSubtitleFont();
    content.secondaryTextProperties.color = SGGrey();
    content.textToSecondaryTextVerticalPadding = 0;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
    if (symbolName) {
        content.image = [UIImage systemImageNamed:symbolName withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular]];
        content.imageProperties.tintColor = color ?: UIColor.whiteColor;
        content.imageToTextPadding = 14;
    }
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
}

static UIImage *SGChromaSectionIcon(void) {
    static UIImage *icon;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSString *> *paths = @[
            @"/var/jb/Library/MobileSubstrate/DynamicLibraries/chroma.png",
            @"/Library/MobileSubstrate/DynamicLibraries/chroma.png",
        ];
        for (NSString *path in paths) {
            icon = [UIImage imageWithContentsOfFile:path];
            if (icon) break;
        }
    });
    return icon;
}

UIView *SGSectionHeader(UITableView *table, NSString *title) {
    UILabel *label = [UILabel new];
    label.text = title;
    label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    label.textColor = SGGrey();
    CGFloat leading = 16;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, SGSectionHeaderHeight)];
    if ([title caseInsensitiveCompare:@"CHROMA"] == NSOrderedSame) {
        UIImage *icon = SGChromaSectionIcon();
        if (icon) {
            UIImageView *mark = [[UIImageView alloc] initWithImage:icon];
            mark.contentMode = UIViewContentModeScaleAspectFill;
            mark.clipsToBounds = YES;
            mark.layer.cornerRadius = 5;
            mark.frame = CGRectMake(16, 9, 20, 20);
            [header addSubview:mark];
            leading = 44;
        }
    }
    label.frame = CGRectMake(leading, 14, table.bounds.size.width - leading - 16, 18);
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:label];
    return header;
}

static const CGFloat kFooterTop = 8, kFooterBottom = 4;

static CGFloat footerTextHeight(UITableView *table, NSString *text) {
    // An inset grouped table narrows its footers by its side margins, and the label wraps at that width.
    CGFloat inset = table.style == UITableViewStyleInsetGrouped ? table.layoutMargins.left + table.layoutMargins.right : 0;
    CGFloat width = MAX(table.bounds.size.width - inset - 32, 100);
    return ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                   options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName: SGSubtitleFont()}
                                   context:nil].size.height);
}

UIView *SGSectionFooter(UITableView *table, NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = SGSubtitleFont();
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    label.frame = CGRectMake(16, kFooterTop, table.bounds.size.width - 32, footerTextHeight(table, text));
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, SGSectionFooterHeight(table, text))];
    [footer addSubview:label];
    return footer;
}

CGFloat SGSectionFooterHeight(UITableView *table, NSString *text) {
    return kFooterTop + footerTextHeight(table, text) + kFooterBottom;
}

UITableViewCell *SGDequeueCell(UITableView *table, NSString *identifier) {
    return [table dequeueReusableCellWithIdentifier:identifier]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
}

static CGFloat brightness(UIColor *color) {
    CGFloat white = 0;
    [color getWhite:&white alpha:NULL];
    return white;
}

// Spotify's list labels carry its typeface: 13pt titles and 11pt grey subtitles.
void SGAdoptFonts(UIView *list, UIView *row) {
    if (sg_titleFont && sg_subtitleFont) return;
    SGForEachView(list, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || SGIsInside(v, row)) return;
        UILabel *label = (UILabel *)v;
        if (label.text.length < 2) return;
        CGFloat size = label.font.pointSize, white = brightness(label.textColor);
        if (size == 13 && !sg_titleFont) sg_titleFont = label.font;
        if (size == 11 && !sg_subtitleFont && white > 0.3 && white < 0.95) sg_subtitleFont = label.font;
    });
}

UIViewController *SGTopController(void) {
    UIViewController *top = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden) continue;
            if (!top || window.isKeyWindow) top = window.rootViewController;
        }
    }
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

NSString *const SGRepoURL = @"https://github.com/samj-exe/taurus";
NSString *const SGDiscordURL = @"https://discord.gg/NsY79sGXny";

void SGOpenURL(NSString *url) {
    NSURL *target = url ? [NSURL URLWithString:url] : nil;
    if (!target) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:target options:@{} completionHandler:nil];
    });
}

void SGPresentDark(UIViewController *vc) {
    if (vc) vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
