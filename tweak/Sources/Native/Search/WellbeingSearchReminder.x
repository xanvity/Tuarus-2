#import "Core/SGCore.h"

#import <UIKit/UIKit.h>

static const void *kSGReminderAttachedKey = &kSGReminderAttachedKey;
static const void *kSGReminderLastQueryKey = &kSGReminderLastQueryKey;

static NSArray<NSString *> *SGWellbeingPhrases(void) {
    static NSArray<NSString *> *phrases;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        phrases = @[
            @"kill me", @"i want to die", @"i want to end my life",
            @"end my life", @"i wish i was dead", @"i wish i were dead",
            @"better off dead", @"don't want to live", @"do not want to live",
            @"don't want to exist", @"i don't want to exist",
            @"suicide", @"suicidal", @"hurt myself", @"want to hurt myself",
            @"harm myself", @"self harm", @"self-harm", @"cut myself",
            @"unalive myself", @"no reason to live", @"not worth living",
            @"there's no point anymore", @"nothing matters",
            @"i can't go on", @"i can't keep going", @"i can't take it anymore",
            @"i'm done with everything", @"i wish i could disappear",
            @"i want everything to stop"
        ];
    });
    return phrases;
}

static NSString *SGNormalizedSearchText(NSString *text) {
    NSString *value = [[text ?: @"" lowercaseString]
        stringByFoldingWithOptions:(NSDiacriticInsensitiveSearch | NSWidthInsensitiveSearch)
        locale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    value = [value stringByReplacingOccurrencesOfString:@"â" withString:@"'"];
    return [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL SGContainsWellbeingPhrase(NSString *query) {
    NSString *text = SGNormalizedSearchText(query);
    if (text.length < 4) return NO;
    for (NSString *phrase in SGWellbeingPhrases()) {
        NSString *pattern = [NSString stringWithFormat:@"(^|[^a-z0-9])%@([^a-z0-9]|$)", [NSRegularExpression escapedPatternForString:phrase]];
        NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:nil];
        if ([regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) return YES;
    }
    return NO;
}

// The field must belong to Spotify's full-screen Search controller. This excludes
// the Library tab and Taurus settings even if they contain their own search fields.
static BOOL SGIsSpotifySearchField(UITextField *field) {
    if (!field || !field.window) return NO;

    // Prefer the owning controller when Spotify exposes a recognizable Search controller.
    UIResponder *responder = field;
    for (NSUInteger depth = 0; responder && depth < 40; depth++, responder = responder.nextResponder) {
        if (![responder isKindOfClass:UIViewController.class]) continue;
        NSString *className = NSStringFromClass(responder.class);
        if ([className rangeOfString:@"Library" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
        if ([className rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }

    // Spotify has used different controller wrappers across app versions. Fall back to
    // the actual field/view hierarchy instead of silently rejecting an otherwise valid
    // full-screen Search field because its controller class was renamed.
    UIView *view = field;
    for (NSUInteger depth = 0; view && depth < 30; depth++, view = view.superview) {
        NSString *className = NSStringFromClass(view.class);
        if ([className rangeOfString:@"Library" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
        if ([className rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }

    NSArray<NSString *> *accessibilityHints = @[
        field.placeholder ?: @"",
        field.accessibilityLabel ?: @"",
        field.accessibilityIdentifier ?: @""
    ];
    for (NSString *hint in accessibilityHints) {
        if ([hint rangeOfString:@"search" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static UIViewController *SGVisiblePresenter(UITextField *field) {
    UIResponder *responder = field;
    UIViewController *searchController = nil;
    for (NSUInteger depth = 0; responder && depth < 40; depth++, responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) {
            UIViewController *controller = (UIViewController *)responder;
            NSString *name = NSStringFromClass(controller.class);
            if ([name rangeOfString:@"Library" options:NSCaseInsensitiveSearch].location != NSNotFound) return nil;
            if ([name rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                searchController = controller;
                break;
            }
        }
    }
    UIViewController *presenter = searchController;
    while (presenter.presentedViewController && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    return presenter;
}

static void SGShowWellbeingReminder(UITextField *field, NSString *query) {
    if (!SGIsSpotifySearchField(field)) return;
    NSString *last = objc_getAssociatedObject(field, kSGReminderLastQueryKey);
    if ([last isEqualToString:query]) return;

    UIViewController *presenter = SGVisiblePresenter(field);
    if (!presenter || presenter.isBeingDismissed || presenter.presentedViewController) return;
    objc_setAssociatedObject(field, kSGReminderLastQueryKey, query, OBJC_ASSOCIATION_COPY_NONATOMIC);

    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"A reminder, just in case"
        message:@"If youâre ever feeling down, just know people care about you. They might not always show it, but they really do.\n\nYou donât have to handle a hard moment on your own. If you can, reach out to someone you trust.\n\nIn the U.S., call or text 988 any time to reach the Suicide & Crisis Lifeline."
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"I'm okay" style:UIAlertActionStyleDefault handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Call 988" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSURL *url = [NSURL URLWithString:@"tel:988"];
        if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Text 988" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSURL *url = [NSURL URLWithString:@"sms:988"];
        if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

static void SGSearchTextChanged(UITextField *field) {
    if (!SGIsSpotifySearchField(field)) return;
    NSString *query = field.text ?: @"";
    if (!SGContainsWellbeingPhrase(query)) {
        objc_setAssociatedObject(field, kSGReminderLastQueryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSString *capturedQuery = [query copy];
    __weak UITextField *weakField = field;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UITextField *strongField = weakField;
        if (!strongField || !SGIsSpotifySearchField(strongField) ||
            ![strongField.text isEqualToString:capturedQuery] ||
            !SGContainsWellbeingPhrase(strongField.text)) return;
        SGShowWellbeingReminder(strongField, capturedQuery);
    });
}

static void SGAttachSearchReminder(UITextField *field) {
    if (!field || [objc_getAssociatedObject(field, kSGReminderAttachedKey) boolValue]) return;
    objc_setAssociatedObject(field, kSGReminderAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [field addTarget:field action:@selector(sg_wellbeingSearchChanged:) forControlEvents:UIControlEventEditingChanged];
}

%hook UITextField
- (BOOL)becomeFirstResponder {
    BOOL result = %orig;
    if (result) SGAttachSearchReminder(self);
    return result;
}
- (void)didMoveToWindow {
    %orig;
    if (self.window && self.isFirstResponder) SGAttachSearchReminder(self);
}
%new
- (void)sg_wellbeingSearchChanged:(UITextField *)sender {
    SGSearchTextChanged(sender);
}
%end

%ctor {
    %init;
}
