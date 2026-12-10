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
static void SGRequestTranslation(NSString *source, NSString *language, NSString *token) {
    NSString *key = SGGeminiAPIKey();
    if (!key.length) {
        @synchronized (sg_inFlight) { [sg_inFlight removeObject:token]; }
        return;
    }
    NSString *prompt = [NSString stringWithFormat:@"Translate this short app interface label into %@. Return only the translated label, with no quotes or explanation. Preserve product names. Text: %@", language, source];
    NSDictionary *body = @{@"contents": @[@{@"parts": @[@{@"text": prompt}]}],
                           @"generationConfig": @{@"temperature": @0.1, @"maxOutputTokens": @128}};
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:kEndpoint]];
    request.HTTPMethod = @"POST";
    request.timeoutInterval = 20;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSDictionary *candidate = nil;
        if ([root isKindOfClass:NSDictionary.class] && [root[@"candidates"] isKindOfClass:NSArray.class]) candidate = [root[@"candidates"] firstObject];
        NSDictionary *content = [candidate[@"content"] isKindOfClass:NSDictionary.class] ? candidate[@"content"] : nil;
        NSArray *parts = [content[@"parts"] isKindOfClass:NSArray.class] ? content[@"parts"] : nil;
        id raw = parts.firstObject[@"text"];
        NSString *translated = [raw isKindOfClass:NSString.class] ? [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
        if (!error && status == 200 && translated.length && translated.length <= 128) {
            NSMutableDictionary *cache = [NSUserDefaults.standardUserDefaults.dictionaryForKey(kCacheKey) mutableCopy] ?: [NSMutableDictionary dictionary];
            @synchronized (cache) {
                cache[token] = translated;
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
        @synchronized (sg_inFlight) { [sg_inFlight removeObject:token]; }
    }] resume];
}
static NSString *SGCachedTranslation(NSString *source) {
    NSString *language = SGTargetLanguage();
    NSString *token = SGToken(source, language);
    NSDictionary *cache = [NSUserDefaults.standardUserDefaults dictionaryForKey:kCacheKey];
    NSString *cached = [cache[token] isKindOfClass:NSString.class] ? cache[token] : nil;
    if (cached.length) return cached;
    if (SGGeminiKeySet()) {
        if (!sg_inFlight) sg_inFlight = [NSMutableSet set];
        BOOL start = NO;
        @synchronized (sg_inFlight) {
            if (![sg_inFlight containsObject:token]) {
                [sg_inFlight addObject:token];
                start = YES;
            }
        }
        if (start) SGRequestTranslation(source, language, token);
    }
    return source;
}

@interface NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName;
@end
@implementation NSBundle (SGAppTranslator)
- (NSString *)sg_appTranslator_localizedStringForKey:(NSString *)key value:(NSString *)value table:(NSString *)tableName {
    NSString *original = [self sg_appTranslator_localizedStringForKey:key value:value table:tableName];
    if (self != NSBundle.mainBundle || ![NSUserDefaults.standardUserDefaults boolForKey:SGKeyAppTranslatorEnabled]) return original;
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
