#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "spotifyglass-Swift.h"
#import "SGAppTranslator.h"

static NSString *const kCacheKey = @"taurus.appTranslator.cache.v2";
static NSMutableSet<NSString *> *sg_inFlight;
static NSMutableArray<NSDictionary *> *sg_pending;
static NSMutableSet<NSString *> *sg_knownSources;
static BOOL sg_flushScheduled;
static BOOL sg_applyingTranslatedText;
static NSString *const kTranslatorStatusKey = @"taurus.appTranslator.status";
static char kSGTranslatorOriginalTextKey;

static NSArray<NSString *> *SGLanguages(void) {
    return @[@"System language", @"English", @"Spanish", @"French", @"German", @"Italian",
             @"Portuguese (Brazil)", @"Japanese", @"Korean", @"Chinese (Simplified)",
             @"Chinese (Traditional)", @"Arabic", @"Hindi", @"Dutch", @"Turkish", @"Polish", @"Russian"];
}

static NSString *SGTagForLanguage(NSString *choice) {
    static NSDictionary<NSString *, NSString *> *tags;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tags = @{
            @"English": @"en", @"Spanish": @"es", @"French": @"fr", @"German": @"de",
            @"Italian": @"it", @"Portuguese (Brazil)": @"pt-BR", @"Japanese": @"ja",
            @"Korean": @"ko", @"Chinese (Simplified)": @"zh-Hans",
            @"Chinese (Traditional)": @"zh-Hant", @"Arabic": @"ar", @"Hindi": @"hi",
            @"Dutch": @"nl", @"Turkish": @"tr", @"Polish": @"pl", @"Russian": @"ru"
        };
    });
    if (![choice isKindOfClass:NSString.class] || !choice.length || [choice isEqualToString:@"System language"])
        return NSLocale.preferredLanguages.firstObject ?: @"en";
    return tags[choice] ?: @"en";
}

static NSString *SGTargetLanguage(void) {
    NSString *choice = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppTranslatorLanguage] ?: @"System language";
    return SGTagForLanguage(choice);
}

static NSString *SGToken(NSString *source, NSString *language) {
    return [NSString stringWithFormat:@"%@|%@", language, source];
}

static BOOL SGEligible(NSString *s) {
    if (![s isKindOfClass:NSString.class] || s.length < 2 || s.length > 96) return NO;
    if ([s containsString:@"%"] || [s containsString:@"http"] || [s containsString:@"@"]) return NO;
    if ([s rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return NO;
    return [s rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
}

static void SGRefreshVisibleLabels(void) {
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey] ?: @{};
    NSString *language = SGTargetLanguage();
    NSArray<NSString *> *sources;
    @synchronized ([NSBundle class]) { sources = sg_knownSources.allObjects ?: @[]; }

    // Walk each active scene iteratively. This avoids a recursive block retain cycle
    // and uses UIWindowScene.windows instead of deprecated UIApplication.windows.
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *windowScene = (UIWindowScene *)scene;
        for (UIWindow *window in windowScene.windows) {
            NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
            while (stack.count) {
                UIView *view = stack.lastObject;
                [stack removeLastObject];

                if ([view isKindOfClass:UILabel.class]) {
                    UILabel *label = (UILabel *)view;
                    NSString *text = objc_getAssociatedObject(label, &kSGTranslatorOriginalTextKey) ?: label.text;
                    if (text.length && [sources containsObject:text]) {
                        NSString *translated = cache[SGToken(text, language)];
                        if (translated.length) {
                            objc_setAssociatedObject(label, &kSGTranslatorOriginalTextKey, text, OBJC_ASSOCIATION_COPY_NONATOMIC);
                            if (![label.text isEqualToString:translated]) {
                                sg_applyingTranslatedText = YES;
                                label.text = translated;
                                sg_applyingTranslatedText = NO;
                            }
                        } else if (![label.text isEqualToString:text]) {
                            sg_applyingTranslatedText = YES;
                            label.text = text;
                            sg_applyingTranslatedText = NO;
                        }
                    }
                } else if ([view isKindOfClass:UIButton.class]) {
                    UIButton *button = (UIButton *)view;
                    for (NSNumber *state in @[@(UIControlStateNormal), @(UIControlStateHighlighted),
                                              @(UIControlStateSelected), @(UIControlStateDisabled)]) {
                        UIControlState value = state.unsignedIntegerValue;
                        NSString *text = [button titleForState:value];
                        if (text.length && [sources containsObject:text]) {
                            NSString *translated = cache[SGToken(text, language)];
                            if (translated.length) [button setTitle:translated forState:value];
                        }
                    }
                } else if ([view isKindOfClass:UITextField.class]) {
                    UITextField *field = (UITextField *)view;
                    NSString *text = field.placeholder;
                    if (text.length && [sources containsObject:text]) {
                        NSString *translated = cache[SGToken(text, language)];
                        if (translated.length) field.placeholder = translated;
                    }
                }

                [stack addObjectsFromArray:view.subviews];
            }
        }
    }
}

static void SGFinishBatch(NSArray<NSDictionary *> *batch, NSArray<NSString *> *translated, NSString *error) {
    if (translated.count == batch.count) {
        [NSUserDefaults.standardUserDefaults setObject:@"Translation ready" forKey:kTranslatorStatusKey];
        @synchronized ([NSUserDefaults standardUserDefaults]) {
            NSMutableDictionary *cache = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey] mutableCopy] ?: [NSMutableDictionary dictionary];
            for (NSUInteger i = 0; i < batch.count; i++) {
                NSString *value = [translated[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (value.length && value.length <= 256) cache[batch[i][@"token"]] = value;
            }
            while (cache.count > 1200) [cache removeObjectForKey:cache.allKeys.firstObject];
            [NSUserDefaults.standardUserDefaults setObject:cache forKey:kCacheKey];
        }
    } else if (error.length) {
        [NSUserDefaults.standardUserDefaults setObject:error forKey:kTranslatorStatusKey];
        SGLog(@"app translator: on-device translation unavailable: %@", error);
        dispatch_async(dispatch_get_main_queue(), ^{
            [NSNotificationCenter.defaultCenter postNotificationName:@"taurus.appTranslator.didTranslate" object:nil];
        });
    }

    @synchronized ([NSBundle class]) {
        for (NSDictionary *item in batch) [sg_inFlight removeObject:item[@"token"]];
    }
    if (translated.count == batch.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SGRefreshVisibleLabels();
            [NSNotificationCenter.defaultCenter postNotificationName:@"taurus.appTranslator.didTranslate" object:nil];
        });
    }
}

static void SGFlushTranslations(void) {
    NSArray<NSDictionary *> *batch = nil;
    @synchronized ([NSBundle class]) {
        if (!sg_pending.count) { sg_flushScheduled = NO; return; }
        NSString *language = sg_pending.firstObject[@"language"];
        NSMutableArray *selected = [NSMutableArray array];
        for (NSDictionary *item in sg_pending) {
            if (selected.count >= 16) break;
            if ([item[@"language"] isEqualToString:language]) [selected addObject:item];
        }
        batch = [selected copy];
        [sg_pending removeObjectsInArray:selected];
        sg_flushScheduled = NO;
    }
    if (!batch.count) return;

    NSMutableArray<NSString *> *texts = [NSMutableArray arrayWithCapacity:batch.count];
    for (NSDictionary *item in batch) [texts addObject:item[@"source"]];

    NSString *sourceTag = NSBundle.mainBundle.preferredLocalizations.firstObject ?: @"en";
    NSString *sourceBase = [[sourceTag componentsSeparatedByString:@"-"] firstObject].lowercaseString;
    NSString *targetBase = [[[batch.firstObject[@"language"] componentsSeparatedByString:@"-"] firstObject] lowercaseString];
    if (sourceBase.length && [sourceBase isEqualToString:targetBase]) {
        SGFinishBatch(batch, texts, nil);
        BOOL schedule = NO;
        @synchronized ([NSBundle class]) {
            if (sg_pending.count && !sg_flushScheduled) { sg_flushScheduled = YES; schedule = YES; }
        }
        if (schedule) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                                     dispatch_get_main_queue(), ^{ SGFlushTranslations(); });
        return;
    }
    [NSUserDefaults.standardUserDefaults setObject:@"Preparing Apple's language models…" forKey:kTranslatorStatusKey];
    [SGInterfaceTranslationBridge translate:texts sourceTag:sourceTag targetTag:batch.firstObject[@"language"]
        done:^(NSArray<NSString *> *translated, NSString *error) {
            SGFinishBatch(batch, translated, error);
            BOOL schedule = NO;
            @synchronized ([NSBundle class]) {
                if (sg_pending.count && !sg_flushScheduled) { sg_flushScheduled = YES; schedule = YES; }
            }
            if (schedule) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ SGFlushTranslations(); });
            }
        }];
}

static void SGQueueTranslation(NSString *source, NSString *language, NSString *token) {
    BOOL schedule = NO;
    @synchronized ([NSBundle class]) {
        if (![sg_inFlight containsObject:token]) {
            [sg_inFlight addObject:token];
            [sg_pending addObject:@{@"source":source, @"language":language, @"token":token}];
            [sg_knownSources addObject:source];
        }
        if (!sg_flushScheduled && sg_pending.count) { sg_flushScheduled = YES; schedule = YES; }
    }
    if (schedule) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ SGFlushTranslations(); });
    }
}

static NSString *SGCachedTranslation(NSString *source) {
    NSString *language = SGTargetLanguage();
    NSString *token = SGToken(source, language);
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey];
    NSString *cached = [cache[token] isKindOfClass:NSString.class] ? cache[token] : nil;
    if (cached.length) return cached;
    SGQueueTranslation(source, language, token);
    return source;
}

@interface UILabel (SGAppTranslatorCapture)
- (void)sg_appTranslator_setText:(NSString *)text;
@end

@implementation UILabel (SGAppTranslatorCapture)
- (void)sg_appTranslator_setText:(NSString *)text {
    [self sg_appTranslator_setText:text];
    if (sg_applyingTranslatedText || ![NSUserDefaults.standardUserDefaults boolForKey:SGKeyAppTranslatorEnabled] || !SGEligible(text)) return;

    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey] ?: @{};
    if ([[cache allValues] containsObject:text]) {
        for (NSString *token in cache) {
            if ([cache[token] isEqualToString:text]) {
                NSRange separator = [token rangeOfString:@"|"];
                if (separator.location != NSNotFound && separator.location + 1 < token.length) {
                    NSString *source = [token substringFromIndex:separator.location + 1];
                    objc_setAssociatedObject(self, &kSGTranslatorOriginalTextKey, source, OBJC_ASSOCIATION_COPY_NONATOMIC);
                }
                break;
            }
        }
        return;
    }

    // Keep live media and user-created names untouched. Static labels elsewhere in
    // Spotify's UIKit hierarchy can now be collected even when they bypass NSBundle.
    NSArray<NSString *> *excluded = @[@"player", @"nowplaying", @"now-playing", @"track",
        @"artist", @"album", @"episode", @"podcast", @"playlist", @"search",
        @"profile", @"avatar", @"creator", @"metadata", @"localfile", @"local-file"];
    for (UIView *view = self; view; view = view.superview) {
        NSString *className = NSStringFromClass(view.class).lowercaseString;
        NSString *identifier = view.accessibilityIdentifier.lowercaseString ?: @"";
        for (NSString *token in excluded) {
            if ([className containsString:token] || [identifier containsString:token]) return;
        }
    }

    NSString *language = SGTargetLanguage();
    SGQueueTranslation(text, language, SGToken(text, language));
}
@end

@interface NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName;
@end

@implementation NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *original = [self sg_appTranslator_localizedStringForKey:key value:value table:tableName];
    NSString *mainPath = NSBundle.mainBundle.bundleURL.standardizedURL.path;
    NSString *bundlePath = self.bundleURL.standardizedURL.path;
    BOOL belongsToSpotify = [self isEqual:NSBundle.mainBundle] ||
        (mainPath.length && bundlePath.length > mainPath.length &&
         [bundlePath hasPrefix:[mainPath stringByAppendingString:@"/"]]);
    if (!belongsToSpotify || ![NSUserDefaults.standardUserDefaults boolForKey:SGKeyAppTranslatorEnabled]) return original;
    if (![key isKindOfClass:NSString.class] || [key isEqualToString:original] || !SGEligible(original)) return original;
    return SGCachedTranslation(original);
}
@end

static void SGRequeueKnownSources(void) {
    NSArray<NSString *> *sources;
    @synchronized ([NSBundle class]) { sources = sg_knownSources.allObjects ?: @[]; }
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey] ?: @{};
    NSString *language = SGTargetLanguage();
    BOOL needsTranslation = NO;
    for (NSString *source in sources) {
        if (!SGEligible(source)) continue;
        if (!cache[SGToken(source, language)]) needsTranslation = YES;
        SGCachedTranslation(source);
    }
    [NSUserDefaults.standardUserDefaults setObject:(needsTranslation ? @"Preparing Apple's language models…" :
        (sources.count ? @"Translation ready" : @"Waiting for Spotify interface text"))
        forKey:kTranslatorStatusKey];
    dispatch_async(dispatch_get_main_queue(), ^{
        SGRefreshVisibleLabels();
        [NSNotificationCenter.defaultCenter postNotificationName:@"taurus.appTranslator.didTranslate" object:nil];
    });
}

static void SGInstallTranslatorHook(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(NSBundle.class, @selector(localizedStringForKey:value:table:));
        Method replacement = class_getInstanceMethod(NSBundle.class, @selector(sg_appTranslator_localizedStringForKey:value:table:));
        if (original && replacement) method_exchangeImplementations(original, replacement);

        Method labelOriginal = class_getInstanceMethod(UILabel.class, @selector(setText:));
        Method labelReplacement = class_getInstanceMethod(UILabel.class, @selector(sg_appTranslator_setText:));
        if (labelOriginal && labelReplacement) method_exchangeImplementations(labelOriginal, labelReplacement);
    });
}

__attribute__((constructor)) static void SGAppTranslatorInitialize(void) {
    sg_inFlight = [NSMutableSet set];
    sg_pending = [NSMutableArray array];
    sg_knownSources = [NSMutableSet set];
    SGInstallTranslatorHook();
}

UIViewController *SGTranslatorSettingsPage(void) {
    SGModRow *enabled = SGOptionRow(@"Translate app interface",
        @"Translate Spotify and Taurus interface text on this iPhone", SGKeyAppTranslatorEnabled);
    enabled.symbol = @"character.bubble";
    enabled.changed = ^(BOOL on) {
        if (on) SGRequeueKnownSources();
        else [NSUserDefaults.standardUserDefaults setObject:@"Off" forKey:kTranslatorStatusKey];
    };

    NSArray<NSString *> *languages = SGLanguages();
    SGModRow *language = SGMenuRow(@"App language", languages,
        ^NSString *{ return [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppTranslatorLanguage] ?: @"System language"; },
        ^(NSInteger index) {
            if (index >= 0 && index < (NSInteger)languages.count) {
                [NSUserDefaults.standardUserDefaults setObject:languages[index] forKey:SGKeyAppTranslatorLanguage];
                [NSUserDefaults.standardUserDefaults setObject:@"Language changed. Preparing translations…" forKey:kTranslatorStatusKey];
                SGLog(@"app translator: language set to %@", languages[index]);
                SGRequeueKnownSources();
            }
        });
    language.symbol = @"globe";

    SGModRow *status = SGStatRow(@"Translation status", ^NSString *{
        return [NSUserDefaults.standardUserDefaults stringForKey:kTranslatorStatusKey] ?: @"Waiting for interface text";
    });
    status.symbol = @"info.circle";
    status.refreshOn = @"taurus.appTranslator.didTranslate";

    SGModSection *section = SGSection(@"LANGUAGE", @[enabled, language, status]);
    return [[SGModPage alloc] initWithTitle:@"App Translator"
        intro:@"Change Spotify's interface language without changing your iPhone language."
        sections:@[section]
        footer:@"Uses Apple's on-device Translation framework. No Gemini key, API key, external translation account, or Taurus translation server is used. Translation availability depends on iOS 26 and Apple's supported language downloads. Song titles, artist names, and other dynamic content are left unchanged."];
}
