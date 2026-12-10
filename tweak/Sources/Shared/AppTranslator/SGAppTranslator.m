#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Shared/LyricsTranslation/LyricsTranslation.h"
#import "SGAppTranslator.h"

static NSString *const kCacheKey = @"taurus.appTranslator.cache.v1";
static NSString *const kEndpoint = @"https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-latest:generateContent";
static NSMutableSet<NSString *> *sg_inFlight;

static NSArray<NSString *> *SGLanguages(void) {
    return @[@"System language", @"English", @"Spanish", @"French", @"German", @"Italian", @"Portuguese (Brazil)", @"Japanese", @"Korean", @"Chinese (Simplified)", @"Chinese (Traditional)", @"Arabic", @"Hindi", @"Dutch", @"Turkish", @"Polish", @"Russian"];
}
static NSString *SGTargetLanguage(void) {
    NSString *choice = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppTranslatorLanguage] ?: @"System language";
    if (![choice isEqualToString:@"System language"]) return choice;
    NSString *tag = NSLocale.preferredLanguages.firstObject ?: @"en";
    return [[NSLocale localeWithLocaleIdentifier:@"en"] localizedStringForLocaleIdentifier:tag] ?: tag;
}
static NSString *SGToken(NSString *source, NSString *language) {
    return [NSString stringWithFormat:@"%@|%@", language, source];
}
static BOOL SGEligible(NSString *s) {
    if (![s isKindOfClass:NSString.class] || s.length < 2 || s.length > 64) return NO;
    if ([s containsString:@"%"] || [s containsString:@"http"] || [s containsString:@"@"]) return NO;
    if ([s rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound) return NO;
    if ([s rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound) return NO;
    return [s rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound;
}
static NSMutableArray<NSDictionary *> *sg_pending;
static BOOL sg_flushScheduled;

static void SGFlushTranslations(void) {
    NSArray<NSDictionary *> *batch = nil;
    BOOL more = NO;
    @synchronized ([NSBundle class]) {
        NSString *batchLanguage = sg_pending.firstObject[@"language"];
        NSMutableArray<NSDictionary *> *selected = [NSMutableArray array];
        for (NSDictionary *item in sg_pending) {
            if (selected.count >= 16) break;
            if ([item[@"language"] isEqualToString:batchLanguage]) [selected addObject:item];
        }
        batch = [selected copy];
        if (selected.count) [sg_pending removeObjectsInArray:selected];
        more = sg_pending.count > 0;
        sg_flushScheduled = more;
    }
    if (!batch.count) return;

    NSString *apiKey = SGGeminiAPIKey();
    if (!apiKey.length) {
        @synchronized ([NSBundle class]) {
            for (NSDictionary *item in batch) [sg_inFlight removeObject:item[@"token"]];
        }
        return;
    }
    NSMutableArray<NSString *> *sourceTexts = [NSMutableArray arrayWithCapacity:batch.count];
    for (NSDictionary *item in batch) [sourceTexts addObject:item[@"source"]];
    NSData *input = [NSJSONSerialization dataWithJSONObject:sourceTexts options:0 error:nil];
    NSString *prompt = [NSString stringWithFormat:@"Translate each short app interface label into %@. Return a JSON array of exactly %lu translated strings in the same order. Do not add explanations. Preserve product names. Labels: %@", batch.firstObject[@"language"], (unsigned long)batch.count, [[NSString alloc] initWithData:input encoding:NSUTF8StringEncoding]];
    NSDictionary *body = @{
        @"contents": @[@{@"parts": @[@{@"text":prompt}]}],
        @"generationConfig": @{
            @"temperature": @0.1,
            @"maxOutputTokens": @(MAX(128, batch.count * 24)),
            @"responseMimeType": @"application/json",
            @"responseSchema": @{@"type":@"ARRAY", @"items":@{@"type":@"STRING"}}
        }
    };
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kEndpoint]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 30;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:apiKey forHTTPHeaderField:@"x-goog-api-key"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *candidate = nil;
        if ([root isKindOfClass:NSDictionary.class] && [root[@"candidates"] isKindOfClass:NSArray.class]) candidate = [root[@"candidates"] firstObject];
        NSDictionary *content = [candidate[@"content"] isKindOfClass:NSDictionary.class] ? candidate[@"content"] : nil;
        NSArray *parts = [content[@"parts"] isKindOfClass:NSArray.class] ? content[@"parts"] : nil;
        NSString *reply = [parts.firstObject[@"text"] isKindOfClass:NSString.class] ? parts.firstObject[@"text"] : nil;
        NSArray *translated = [reply dataUsingEncoding:NSUTF8StringEncoding] ? [NSJSONSerialization JSONObjectWithData:[reply dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
        if (!error && status == 200 && [translated isKindOfClass:NSArray.class] && translated.count == batch.count) {
            @synchronized ([NSUserDefaults standardUserDefaults]) {
                NSMutableDictionary *cache = [[NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey] mutableCopy] ?: [NSMutableDictionary dictionary];
                for (NSUInteger i = 0; i < batch.count; i++) {
                    id value = translated[i];
                    if ([value isKindOfClass:NSString.class] && [value length] && [value length] <= 128) cache[batch[i][@"token"]] = [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                }
                while (cache.count > 500) [cache removeObjectForKey:cache.allKeys.firstObject];
                [NSUserDefaults.standardUserDefaults setObject:cache forKey:kCacheKey];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [NSNotificationCenter.defaultCenter postNotificationName:@"taurus.appTranslator.didTranslate" object:nil];
            });
        } else if (status == 429) {
            SGLog(@"app translator: Gemini rate limit reached");
        } else if (status && status != 200) {
            SGLog(@"app translator: Gemini returned HTTP %ld", (long)status);
        } else if (error) {
            SGLog(@"app translator: request failed (%@)", error.localizedDescription);
        }
        @synchronized ([NSBundle class]) {
            for (NSDictionary *item in batch) [sg_inFlight removeObject:item[@"token"]];
        }
        if (more) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SGFlushTranslations();
            });
        }
    }] resume];
} 

static void SGQueueTranslation(NSString *source, NSString *language, NSString *token) {
    if (!sg_inFlight) sg_inFlight = [NSMutableSet set];
    if (!sg_pending) sg_pending = [NSMutableArray array];
    BOOL schedule = NO;
    @synchronized ([NSBundle class]) {
        if (![sg_inFlight containsObject:token]) {
            [sg_inFlight addObject:token];
            [sg_pending addObject:@{@"source":source, @"language":language, @"token":token}];
        }
        if (!sg_flushScheduled && sg_pending.count) {
            sg_flushScheduled = YES;
            schedule = YES;
        }
    }
    if (schedule) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @synchronized ([NSBundle class]) { sg_flushScheduled = NO; }
            SGFlushTranslations();
        });
    }
}

static NSString *SGCachedTranslation(NSString *source) {
    NSString *language = SGTargetLanguage();
    NSString *token = SGToken(source, language);
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey];
    NSString *cached = [cache[token] isKindOfClass:NSString.class] ? cache[token] : nil;
    if (cached.length) return cached;
    if (SGGeminiKeySet()) SGQueueTranslation(source, language, token);
    return source;
}

@interface NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName;
@end
@implementation NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *original = [self sg_appTranslator_localizedStringForKey:key value:value table:tableName];
    if (self != NSBundle.mainBundle || ![NSUserDefaults.standardUserDefaults boolForKey:SGKeyAppTranslatorEnabled]) return original;
    if (![key isKindOfClass:NSString.class] || [key isEqualToString:original]) return original;
    if (!SGEligible(original)) return original;
    return SGCachedTranslation(original);
}
@end
static void SGInstallTranslatorHook(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Method original = class_getInstanceMethod(NSBundle.class, @selector(localizedStringForKey:value:table:));
        Method replacement = class_getInstanceMethod(NSBundle.class, @selector(sg_appTranslator_localizedStringForKey:value:table:));
        if (original && replacement) method_exchangeImplementations(original, replacement);
    });
}
__attribute__((constructor)) static void SGAppTranslatorInitialize(void) {
    sg_inFlight = [NSMutableSet set];
    sg_pending = [NSMutableArray array];
    SGInstallTranslatorHook();
}

UIViewController *SGTranslatorSettingsPage(void) {
    SGModRow *enabled = SGOptionRow(@"Translate app interface", @"Translate static Spotify and Taurus labels as they load", SGKeyAppTranslatorEnabled);
    enabled.symbol = @"character.bubble";
    NSArray<NSString *> *languages = SGLanguages();
    SGModRow *language = SGMenuRow(@"Target language", languages,
        ^NSString *{ return [NSUserDefaults.standardUserDefaults stringForKey:SGKeyAppTranslatorLanguage] ?: @"System language"; },
        ^(NSInteger index) {
            if (index >= 0 && index < (NSInteger)languages.count) {
                [NSUserDefaults.standardUserDefaults setObject:languages[index] forKey:SGKeyAppTranslatorLanguage];
            }
        });
    language.symbol = @"globe";
    SGModSection *section = SGSection(@"TRANSLATION", @[enabled, language, SGGeminiSharedKeyRow()]);
    return [[SGModPage alloc] initWithTitle:@"App Translator"
        intro:@"Translate supported Spotify and Taurus interface labels without changing your iPhone's system language."
        sections:@[section]
        footer:@"Uses the existing Gemini API key shared with Lyrics Translation. Static localized labels are translated in the background and cached; the original appears until a translation is ready. Formatted strings and dynamic content are left untouched. Selected interface text is sent to Google Gemini."];
}
