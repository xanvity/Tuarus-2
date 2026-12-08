#import <math.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "PlayerTitleColor.h"

NSNotificationName const SGPlayerTitleColorDidChangeNotification = @"spotifyglass.playerTitleColor.didChange";

static UIColor *sgTitleColor(void) {
    NSInteger rgb = SGInt(SGKeyPlayerTitleColor, 0xFFFFFF);
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1];
}

@interface SGPlayerTitleColorPicker : NSObject <UIColorPickerViewControllerDelegate>
@end
@implementation SGPlayerTitleColorPicker
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [picker.selectedColor getRed:&r green:&g blue:&b alpha:&a];
    NSInteger rgb = ((NSInteger)lround(r * 255) << 16) | ((NSInteger)lround(g * 255) << 8) | (NSInteger)lround(b * 255);
    SGSetInt(SGKeyPlayerTitleColor, rgb);
    [[NSNotificationCenter defaultCenter] postNotificationName:SGPlayerTitleColorDidChangeNotification object:nil];
}
@end

UIViewController *SGPlayerTitleColorSettingsPage(void) {
    SGModRow *pick = SGActionRow(@"Choose title color", @"Pick any solid color for the Now Playing title", ^{
        static SGPlayerTitleColorPicker *delegate;
        if (!delegate) delegate = [SGPlayerTitleColorPicker new];
        UIColorPickerViewController *picker = [UIColorPickerViewController new];
        picker.supportsAlpha = NO;
        picker.selectedColor = sgTitleColor();
        picker.delegate = delegate;
        [SGTopController() presentViewController:picker animated:YES completion:nil];
    });
    SGModRow *mode = SGChoiceRow(@"Color effect", nil, SGKeyPlayerTitleColorMode, @[@"Solid", @"Rainbow", @"Taurus accent"], 0);
    mode.chosen = ^(NSInteger index) {
        [[NSNotificationCenter defaultCenter] postNotificationName:SGPlayerTitleColorDidChangeNotification object:nil];
    };
    return [[SGModPage alloc] initWithTitle:@"Player title color"
        intro:@"Change the track title in the Now Playing player. The artist and other app text are left unchanged."
        sections:@[SGSection(nil, @[pick, mode])]
        footer:@"Rainbow uses an animated spectrum. Taurus accent follows the selected Taurus Themes palette. Solid uses the color selected above."];
}
