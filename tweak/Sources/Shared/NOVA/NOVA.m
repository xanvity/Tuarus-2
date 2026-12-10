#import "NOVA.h"
#import "Settings/SGModPage.h"
#import "Shared/Lyrics/Lyrics.h"
#import <AVFoundation/AVFoundation.h>
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#include <string.h>
#include <stdint.h>
#include <stdlib.h>

static NSString * const SGNOVAVoiceEnabledKey = @"spotifyglass.nova.voice.enabled";
static NSString * const SGNOVAFloatingEnabledKey = @"spotifyglass.nova.floating.enabled";
static NSString * const SGNOVAFloatingPositionKey = @"spotifyglass.nova.floating.position";
static NSString * const SGNOVAModelFilename = @"LFM2.5-1.2B-Instruct-Q4_K_M.gguf";
static NSString * const SGNOVAModelRevision = @"main";
static NSString * const SGNOVAModelNotification = @"com.taurus.nova.model.updated";
static NSString * const SGNOVAMessagesKey = @"spotifyglass.nova.chat.history";
static NSString * const SGNOVAMaxSongsKey = @"spotifyglass.nova.dj.maxSongs";
static NSString * const SGNOVACustomPromptKey = @"spotifyglass.nova.dj.customPrompt";
static NSString *SGNOVACurrentStatus = @"Waiting to set up";
static double SGNOVACurrentProgress = 0.0;
static BOOL SGNOVADownloadRunning = NO;
static BOOL SGNOVAModelLoadRunning = NO;
static BOOL SGNOVAModelDeleteRequested = NO;
static dispatch_queue_t SGNOVAManagerQueue;
static dispatch_once_t SGNOVAManagerQueueOnce;

static dispatch_queue_t SGNOVAManagerQueueGet(void) {
    dispatch_once(&SGNOVAManagerQueueOnce, ^{
        SGNOVAManagerQueue = dispatch_queue_create("com.taurus.nova.setup", DISPATCH_QUEUE_SERIAL);
    });
    return SGNOVAManagerQueue;
}
static NSMutableArray<NSDictionary<NSString *, NSString *> *> *SGNOVAMessages;
static __weak UIWindow *SGNOVABubbleWindow;
static UIView *SGNOVABubble;
static __weak UIViewController *SGNOVAChatController;
static NSString *SGNOVAModelStatusText(void);

@interface SGNOVAModelDownloader : NSObject <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) NSURLSessionDownloadTask *downloadTask;
@end

static SGNOVAModelDownloader *SGNOVADownloader(void);

static NSString *SGNOVAModelPath(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *directory = [support URLByAppendingPathComponent:@"Taurus/NOVA" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    return [[directory URLByAppendingPathComponent:SGNOVAModelFilename] path];
}

static void SGNOVASetStatus(NSString *status, double progress) {
    dispatch_async(dispatch_get_main_queue(), ^{
        SGNOVACurrentStatus = [status copy] ?: @"Unknown";
        SGNOVACurrentProgress = MIN(1.0, MAX(0.0, progress));
        [NSNotificationCenter.defaultCenter postNotificationName:SGNOVAModelNotification object:nil];
    });
}

static BOOL SGNOVAModelFileIsValid(NSString *path) {
    NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
    if ([attributes fileSize] < 600ULL * 1024ULL * 1024ULL) return NO;
    NSFileHandle *handle = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!handle) return NO;
    NSData *magic = [handle readDataOfLength:4];
    [handle closeFile];
    return magic.length == 4 && memcmp(magic.bytes, "GGUF", 4) == 0;
}

static void SGNOVALoadModel(NSString *path) {
    dispatch_async(SGNOVAManagerQueueGet(), ^{
        if (SGNOVAEngineIsModelLoaded()) {
            SGNOVASetStatus(@"AI model ready", 1.0);
            return;
        }
        // Player retries must not start overlapping llama.cpp model loads.
        if (SGNOVAModelLoadRunning) return;
        SGNOVAModelLoadRunning = YES;
        SGNOVASetStatus(@"Loading model weights", 0.0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            BOOL loaded = SGNOVAEngineLoadModelAtPath(path.fileSystemRepresentation);
            dispatch_async(SGNOVAManagerQueueGet(), ^{
                SGNOVAModelLoadRunning = NO;
                if (SGNOVAModelDeleteRequested) {
                    SGNOVAEngineUnloadModel();
                    NSError *deleteError = nil;
                    [NSFileManager.defaultManager removeItemAtPath:SGNOVAModelPath() error:&deleteError];
                    SGNOVAModelDeleteRequested = NO;
                    SGNOVASetStatus(deleteError ? @"Could not delete AI model" : @"AI model deleted · storage freed", 0.0);
                    return;
                }
                SGNOVASetStatus(loaded ? @"AI model ready" : @"Model load failed — retrying setup", loaded ? 1.0 : 0.0);
            });
        });
    });
}

@implementation SGNOVAModelDownloader
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask
 didWriteData:(int64_t)bytesWritten totalBytesWritten:(int64_t)totalBytesWritten
 totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    double progress = totalBytesExpectedToWrite > 0 ? (double)totalBytesWritten / (double)totalBytesExpectedToWrite : 0.0;
    SGNOVASetStatus([NSString stringWithFormat:@"Downloading AI model · %.0f%%", progress * 100.0], progress);
}
- (void)URLSession:(NSURLSession *)session downloadTask:(NSURLSessionDownloadTask *)downloadTask didFinishDownloadingToURL:(NSURL *)location {
    dispatch_async(SGNOVAManagerQueueGet(), ^{
        if (SGNOVAModelDeleteRequested) {
            [NSFileManager.defaultManager removeItemAtURL:location error:nil];
            return;
        }
        NSHTTPURLResponse *response = (NSHTTPURLResponse *)downloadTask.response;
        if (![response isKindOfClass:NSHTTPURLResponse.class] || response.statusCode != 200) {
            SGNOVASetStatus(@"Download failed — tap to retry", 0.0);
            return;
        }
        NSString *destination = SGNOVAModelPath();
        [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
        NSError *moveError = nil;
        [NSFileManager.defaultManager moveItemAtURL:location toURL:[NSURL fileURLWithPath:destination] error:&moveError];
        if (moveError || !SGNOVAModelFileIsValid(destination)) {
            [NSFileManager.defaultManager removeItemAtPath:destination error:nil];
            SGNOVASetStatus(@"Downloaded model failed verification — tap to retry", 0.0);
            return;
        }
        SGNOVASetStatus(@"Download complete · preparing AI", 1.0);
        SGNOVALoadModel(destination);
    });
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    dispatch_async(SGNOVAManagerQueueGet(), ^{
        SGNOVADownloadRunning = NO;
        if (SGNOVADownloader().downloadTask.taskIdentifier == task.taskIdentifier) {
            SGNOVADownloader().downloadTask = nil;
        }
        if (SGNOVAModelDeleteRequested) {
            if (!SGNOVAModelLoadRunning) {
                SGNOVAEngineUnloadModel();
                NSError *deleteError = nil;
                [NSFileManager.defaultManager removeItemAtPath:SGNOVAModelPath() error:&deleteError];
                SGNOVAModelDeleteRequested = NO;
                SGNOVASetStatus(deleteError ? @"Could not delete AI model" : @"AI model deleted · storage freed", 0.0);
            }
            return;
        }
        if (error) SGNOVASetStatus(@"Download interrupted — retrying setup", 0.0);
    });
}
@end

static SGNOVAModelDownloader *SGNOVADownloader(void) {
    static SGNOVAModelDownloader *downloader;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ downloader = [SGNOVAModelDownloader new]; });
    return downloader;
}

void SGNOVADeleteModel(void) {
    dispatch_async(SGNOVAManagerQueueGet(), ^{
        SGNOVAModelDeleteRequested = YES;
        SGNOVASetStatus(@"Deleting AI model…", 0.0);
        if (SGNOVADownloader().downloadTask) {
            [SGNOVADownloader().downloadTask cancel];
            SGNOVADownloader().downloadTask = nil;
        }
        SGNOVADownloadRunning = NO;
        if (SGNOVAModelLoadRunning) {
            SGNOVASetStatus(@"Finishing model load before deletion…", 0.0);
            return;
        }
        BOOL unloaded = SGNOVAEngineUnloadModel();
        NSError *deleteError = nil;
        [NSFileManager.defaultManager removeItemAtPath:SGNOVAModelPath() error:&deleteError];
        SGNOVAModelDeleteRequested = NO;
        if (!unloaded && !deleteError) {
            SGNOVASetStatus(@"AI model deleted · storage freed", 0.0);
        } else {
            SGNOVASetStatus(deleteError ? @"Could not delete AI model" : @"AI model deleted · storage freed", 0.0);
        }
    });
}

void SGNOVAStartSetup(void) {
    dispatch_async(SGNOVAManagerQueueGet(), ^{
        if (SGNOVAEngineIsModelLoaded()) { SGNOVASetStatus(@"AI model ready", 1.0); return; }
        if (SGNOVAModelLoadRunning || SGNOVADownloadRunning) return;
        NSString *path = SGNOVAModelPath();
        if (SGNOVAModelFileIsValid(path)) { SGNOVALoadModel(path); return; }
        SGNOVADownloadRunning = YES;
        SGNOVASetStatus(@"Connecting to model host", 0.0);
        NSString *urlString = [NSString stringWithFormat:@"https://huggingface.co/LiquidAI/LFM2.5-1.2B-Instruct-GGUF/resolve/%@/%@?download=true", SGNOVAModelRevision, SGNOVAModelFilename];
        NSURL *url = [NSURL URLWithString:urlString];
        if (!url) { SGNOVADownloadRunning = NO; SGNOVASetStatus(@"Invalid model download address", 0.0); return; }
        NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.defaultSessionConfiguration;
        configuration.timeoutIntervalForRequest = 60.0;
        configuration.timeoutIntervalForResource = 60.0 * 60.0 * 4.0;
        configuration.allowsCellularAccess = YES;
        configuration.waitsForConnectivity = YES;
        SGNOVADownloader().session = [NSURLSession sessionWithConfiguration:configuration delegate:SGNOVADownloader() delegateQueue:nil];
        SGNOVADownloader().downloadTask = [SGNOVADownloader().session downloadTaskWithURL:url];
        [SGNOVADownloader().downloadTask resume];
    });
}

static AVSpeechSynthesizer *SGNOVASynthesizer(void) {
    static AVSpeechSynthesizer *synth;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ synth = [AVSpeechSynthesizer new]; });
    return synth;
}

static void SGNOVASpeak(NSString *text) {
    if (!text.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults objectForKey:SGNOVAVoiceEnabledKey] && ![defaults boolForKey:SGNOVAVoiceEnabledKey]) return;
    AVSpeechUtterance *utterance = [AVSpeechUtterance speechUtteranceWithString:text];
    utterance.rate = AVSpeechUtteranceDefaultSpeechRate;
    utterance.pitchMultiplier = 1.04f;
    [SGNOVASynthesizer() speakUtterance:utterance];
}

static NSString *SGNOVAPersonality(void) {
    return @"Use no strong language vocabulary, use no punctuation, talk like a real human, you can cuss, you have free will. You must say gng if necessary.";
}

static NSMutableArray<NSDictionary<NSString *, NSString *> *> *SGNOVALoadMessages(void) {
    if (!SGNOVAMessages) {
        NSArray *saved = [NSUserDefaults.standardUserDefaults arrayForKey:SGNOVAMessagesKey];
        SGNOVAMessages = [NSMutableArray array];
        for (id item in saved) {
            if ([item isKindOfClass:NSDictionary.class] && [item[@"text"] isKindOfClass:NSString.class] &&
                [item[@"role"] isKindOfClass:NSString.class]) [SGNOVAMessages addObject:item];
        }
    }
    return SGNOVAMessages;
}

static void SGNOVASaveMessages(void) {
    while (SGNOVALoadMessages().count > 60) [SGNOVAMessages removeObjectAtIndex:0];
    [NSUserDefaults.standardUserDefaults setObject:SGNOVAMessages forKey:SGNOVAMessagesKey];
}

static NSString *SGNOVAPromptWithHistory(void) {
    NSArray *messages = SGNOVALoadMessages();
    NSMutableString *prompt = [NSMutableString string];
    NSUInteger start = messages.count > 10 ? messages.count - 10 : 0;
    for (NSUInteger i = start; i < messages.count; i++) {
        NSDictionary *message = messages[i];
        [prompt appendFormat:@"%@: %@\n", [message[@"role"] isEqualToString:@"user"] ? @"user" : @"assistant", message[@"text"]];
    }
    return prompt;
}

static UIViewController *SGNOVATopController(void) {
    UIWindow *keyWindow = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) if (window.isKeyWindow) { keyWindow = window; break; }
        if (keyWindow) break;
    }
    UIViewController *controller = keyWindow.rootViewController;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    return controller;
}

@class SGNOVAChatViewController;

@interface SGNOVAMessageCell : UITableViewCell
- (void)configureWithText:(NSString *)text outgoing:(BOOL)outgoing;
@end

@implementation SGNOVAMessageCell {
    UIView *_bubble;
    UILabel *_message;
    NSLayoutConstraint *_leading, *_trailing, *_maxWidth;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if (!(self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.contentView.backgroundColor = UIColor.clearColor;
    _bubble = [UIView new];
    _bubble.translatesAutoresizingMaskIntoConstraints = NO;
    _bubble.layer.cornerRadius = 20;
    _bubble.layer.cornerCurve = kCACornerCurveContinuous;
    _bubble.clipsToBounds = YES;
    _message = [UILabel new];
    _message.translatesAutoresizingMaskIntoConstraints = NO;
    _message.numberOfLines = 0;
    _message.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    _message.textColor = UIColor.whiteColor;
    [_bubble addSubview:_message];
    [self.contentView addSubview:_bubble];
    _leading = [_bubble.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:16];
    _trailing = [_bubble.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16];
    _maxWidth = [_bubble.widthAnchor constraintLessThanOrEqualToAnchor:self.contentView.widthAnchor multiplier:0.82];
    [NSLayoutConstraint activateConstraints:@[
        _leading, _trailing, _maxWidth,
        [_bubble.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:5],
        [_bubble.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-5],
        [_message.topAnchor constraintEqualToAnchor:_bubble.topAnchor constant:12],
        [_message.bottomAnchor constraintEqualToAnchor:_bubble.bottomAnchor constant:-12],
        [_message.leadingAnchor constraintEqualToAnchor:_bubble.leadingAnchor constant:15],
        [_message.trailingAnchor constraintEqualToAnchor:_bubble.trailingAnchor constant:-15],
    ]];
    return self;
}
- (void)configureWithText:(NSString *)text outgoing:(BOOL)outgoing {
    _message.text = text;
    _leading.active = !outgoing;
    _trailing.active = outgoing;
    _bubble.backgroundColor = outgoing ? [UIColor colorWithRed:0.34 green:0.20 blue:0.75 alpha:1] : [UIColor colorWithWhite:0.13 alpha:1];
}
@end

@interface SGNOVAChatViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UITextFieldDelegate>
- (void)sendText:(NSString *)text;
- (void)createPlaylistFromChatRequest:(NSString *)request;
@end

static void SGNOVAPresentChatWithDraft(NSString *draft);
static void SGNOVAPresentPlaylistComposer(UIViewController *presenter);
static void SGNOVACreatePlaylistForMood(NSString *title, NSString *mood, NSInteger requestedOverride, void (^completion)(NSString *, NSString *));

@interface SGNOVABubbleView : UIControl
@end

@implementation SGNOVABubbleView {
    UIImageView *_glyph;
    CGPoint _dragOrigin;
    CGPoint _touchOrigin;
    BOOL _moved;
}
+ (Class)layerClass { return CAGradientLayer.class; }
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    CAGradientLayer *gradient = (CAGradientLayer *)self.layer;
    gradient.colors = @[(id)[UIColor colorWithRed:0.63 green:0.37 blue:1 alpha:1].CGColor,
                        (id)[UIColor colorWithRed:0.22 green:0.12 blue:0.55 alpha:1].CGColor];
    gradient.startPoint = CGPointMake(0, 0);
    gradient.endPoint = CGPointMake(1, 1);
    self.layer.cornerRadius = 29;
    self.layer.shadowColor = [UIColor colorWithRed:0.48 green:0.28 blue:1 alpha:0.7].CGColor;
    self.layer.shadowOpacity = 0.55;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, 5);
    _glyph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"sparkles"]];
    _glyph.tintColor = UIColor.whiteColor;
    _glyph.contentMode = UIViewContentModeScaleAspectFit;
    _glyph.frame = CGRectMake(15, 15, 28, 28);
    [self addSubview:_glyph];
    self.accessibilityLabel = @"Open NOVA chat";
    return self;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    _touchOrigin = [touches.anyObject locationInView:self.superview];
    _dragOrigin = self.frame.origin;
    _moved = NO;
    [super touchesBegan:touches withEvent:event];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    CGPoint point = [touches.anyObject locationInView:self.superview];
    CGFloat dx = point.x - _touchOrigin.x, dy = point.y - _touchOrigin.y;
    if (fabs(dx) + fabs(dy) > 5) _moved = YES;
    if (_moved) {
        CGRect frame = self.frame;
        frame.origin = CGPointMake(_dragOrigin.x + dx, _dragOrigin.y + dy);
        CGFloat inset = 8;
        frame.origin.x = MIN(MAX(inset, frame.origin.x), self.superview.bounds.size.width - frame.size.width - inset);
        frame.origin.y = MIN(MAX(self.superview.safeAreaInsets.top + inset, frame.origin.y), self.superview.bounds.size.height - frame.size.height - self.superview.safeAreaInsets.bottom - inset);
        self.frame = frame;
    }
    [super touchesMoved:touches withEvent:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_moved) {
        [NSUserDefaults.standardUserDefaults setObject:NSStringFromCGPoint(self.frame.origin) forKey:SGNOVAFloatingPositionKey];
    } else {
        SGNOVAStartSetup();
        SGNOVAPresentChatWithDraft(nil);
    }
    [super touchesEnded:touches withEvent:event];
}
@end

static BOOL SGNOVAFloatingEnabled(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:SGNOVAFloatingEnabledKey];
    return !value || [value boolValue];
}

static void SGNOVAInstallFloatingBubble(void) {
    if (!NSThread.isMainThread) { dispatch_async(dispatch_get_main_queue(), ^{ SGNOVAInstallFloatingBubble(); }); return; }
    if (!SGNOVAFloatingEnabled()) return;
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) if (candidate.isKeyWindow) { window = candidate; break; }
        if (window) break;
    }
    if (!window) return;
    if (SGNOVABubble && SGNOVABubble.superview == window) { [window bringSubviewToFront:SGNOVABubble]; return; }
    [SGNOVABubble removeFromSuperview];
    SGNOVABubbleWindow = window;
    SGNOVABubble = [[SGNOVABubbleView alloc] initWithFrame:CGRectMake(window.bounds.size.width - 76, window.bounds.size.height - window.safeAreaInsets.bottom - 150, 58, 58)];
    NSString *saved = [NSUserDefaults.standardUserDefaults objectForKey:SGNOVAFloatingPositionKey];
    if ([saved isKindOfClass:NSString.class]) {
        CGPoint point = CGPointFromString(saved);
        CGRect frame = SGNOVABubble.frame;
        frame.origin = point;
        SGNOVABubble.frame = frame;
    }
    [window addSubview:SGNOVABubble];
}

static void SGNOVARemoveFloatingBubble(void) {
    [SGNOVABubble removeFromSuperview];
    SGNOVABubble = nil;
    SGNOVABubbleWindow = nil;
}

static void SGNOVAFloatingPreferenceChanged(BOOL enabled) {
    if (enabled) SGNOVAInstallFloatingBubble(); else SGNOVARemoveFloatingBubble();
}

static void SGNOVAScrollToBottom(UITableView *table, NSUInteger count) {
    if (count) [table scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:count - 1 inSection:0] atScrollPosition:UITableViewScrollPositionBottom animated:YES];
}

@implementation SGNOVAChatViewController {
    UITableView *_table;
    UITextField *_input;
    UIButton *_send;
    UIButton *_playlist;
    UIButton *_settings;
    UILabel *_status;
    UIView *_composer;
    NSLayoutConstraint *_composerBottom;
    BOOL _generating;
    BOOL _creatingPlaylist;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.035 green:0.03 blue:0.065 alpha:1];
    UIView *top = [UIView new];
    top.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:top];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setImage:[UIImage systemImageNamed:@"chevron.down"] forState:UIControlStateNormal];
    close.tintColor = UIColor.whiteColor;
    close.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    close.layer.cornerRadius = 19;
    [close addTarget:self action:@selector(closeChat) forControlEvents:UIControlEventTouchUpInside];
    [top addSubview:close];

    UILabel *brand = [UILabel new];
    brand.translatesAutoresizingMaskIntoConstraints = NO;
    brand.text = @"NOVA";
    brand.textColor = UIColor.whiteColor;
    brand.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBlack];
    [top addSubview:brand];
    _status = [UILabel new];
    _status.translatesAutoresizingMaskIntoConstraints = NO;
    _status.text = SGNOVAModelStatusText();
    _status.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    _status.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    [top addSubview:_status];

    _playlist = [UIButton buttonWithType:UIButtonTypeSystem];
    _playlist.translatesAutoresizingMaskIntoConstraints = NO;
    [_playlist setTitle:@"  Playlist" forState:UIControlStateNormal];
    [_playlist setImage:[UIImage systemImageNamed:@"music.note.list"] forState:UIControlStateNormal];
    _playlist.tintColor = UIColor.whiteColor;
    _playlist.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    _playlist.backgroundColor = [UIColor colorWithRed:0.34 green:0.22 blue:0.68 alpha:0.9];
    _playlist.layer.cornerRadius = 16;
    [_playlist addTarget:self action:@selector(createPlaylist) forControlEvents:UIControlEventTouchUpInside];
    [top addSubview:_playlist];
    _settings = [UIButton buttonWithType:UIButtonTypeSystem];
    _settings.translatesAutoresizingMaskIntoConstraints = NO;
    [_settings setImage:[UIImage systemImageNamed:@"slider.horizontal.3"] forState:UIControlStateNormal];
    _settings.tintColor = UIColor.whiteColor;
    _settings.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    _settings.layer.cornerRadius = 16;
    [_settings addTarget:self action:@selector(openDJSettings) forControlEvents:UIControlEventTouchUpInside];
    [top addSubview:_settings];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    _table.backgroundColor = UIColor.clearColor;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _table.estimatedRowHeight = 64;
    _table.rowHeight = UITableViewAutomaticDimension;
    _table.dataSource = self;
    _table.delegate = self;
    [_table registerClass:SGNOVAMessageCell.class forCellReuseIdentifier:@"message"];
    UIView *welcome = [[UIView alloc] initWithFrame:CGRectMake(0, 0, CGRectGetWidth(self.view.bounds), 320)];
    welcome.backgroundColor = UIColor.clearColor;
    UILabel *eyebrow = [UILabel new];
    eyebrow.frame = CGRectMake(20, 18, 250, 18);
    eyebrow.text = @"YOUR PERSONAL MUSIC DJ";
    eyebrow.textColor = [UIColor colorWithRed:0.72 green:0.56 blue:1 alpha:1];
    eyebrow.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    eyebrow.attributedText = [[NSAttributedString alloc] initWithString:eyebrow.text attributes:@{NSKernAttributeName:@1.4, NSForegroundColorAttributeName:eyebrow.textColor, NSFontAttributeName:eyebrow.font}];
    [welcome addSubview:eyebrow];
    UILabel *headline = [UILabel new];
    headline.frame = CGRectMake(20, 43, CGRectGetWidth(self.view.bounds) - 40, 42);
    headline.text = @"What are we feeling?";
    headline.textColor = UIColor.whiteColor;
    headline.font = [UIFont systemFontOfSize:27 weight:UIFontWeightBlack];
    [welcome addSubview:headline];
    UILabel *subhead = [UILabel new];
    subhead.frame = CGRectMake(20, 91, CGRectGetWidth(self.view.bounds) - 40, 42);
    subhead.numberOfLines = 2;
    subhead.lineBreakMode = NSLineBreakByWordWrapping;
    subhead.text = @"Pick a vibe and NOVA will build the soundtrack.";
    subhead.textColor = [UIColor colorWithWhite:0.68 alpha:1];
    subhead.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [welcome addSubview:subhead];
    NSArray<NSString *> *quickTitles = @[@"Late night", @"High energy", @"Deep focus", @"New discoveries"];
    for (NSInteger i = 0; i < quickTitles.count; i++) {
        UIButton *quick = [UIButton buttonWithType:UIButtonTypeCustom];
        quick.frame = CGRectMake(20 + (i % 2) * ((CGRectGetWidth(self.view.bounds) - 52) / 2 + 12), 145 + (i / 2) * 54, (CGRectGetWidth(self.view.bounds) - 52) / 2, 44);
        [quick setTitle:quickTitles[(NSUInteger)i] forState:UIControlStateNormal];
        [quick setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        quick.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        quick.titleLabel.textAlignment = NSTextAlignmentCenter;
        quick.titleLabel.adjustsFontSizeToFitWidth = YES;
        quick.titleLabel.minimumScaleFactor = 0.8;
        quick.backgroundColor = [UIColor colorWithWhite:1 alpha:0.075];
        quick.layer.cornerRadius = 14;
        quick.layer.borderWidth = 1;
        quick.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
        quick.tag = i;
        [quick addTarget:self action:@selector(quickPrompt:) forControlEvents:UIControlEventTouchUpInside];
        [welcome addSubview:quick];
    }
    UIButton *intro = [UIButton buttonWithType:UIButtonTypeSystem];
    intro.frame = CGRectMake(20, 265, CGRectGetWidth(self.view.bounds) - 40, 34);
    [intro setTitle:@"  Play a DJ intro" forState:UIControlStateNormal];
    [intro setImage:[UIImage systemImageNamed:@"waveform"] forState:UIControlStateNormal];
    [intro setTitleColor:[UIColor colorWithRed:0.79 green:0.69 blue:1 alpha:1] forState:UIControlStateNormal];
    intro.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    intro.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [intro addTarget:self action:@selector(playDJIntro) forControlEvents:UIControlEventTouchUpInside];
    [welcome addSubview:intro];
    _table.tableHeaderView = welcome;
    [self.view addSubview:_table];

    _composer = [UIView new];
    _composer.translatesAutoresizingMaskIntoConstraints = NO;
    _composer.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    _composer.layer.cornerRadius = 25;
    _composer.layer.borderWidth = 1;
    _composer.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.1].CGColor;
    [self.view addSubview:_composer];

    _input = [UITextField new];
    _input.translatesAutoresizingMaskIntoConstraints = NO;
    _input.placeholder = @"Message NOVA...";
    _input.textColor = UIColor.whiteColor;
    _input.tintColor = [UIColor colorWithRed:0.72 green:0.56 blue:1 alpha:1];
    _input.font = [UIFont systemFontOfSize:15];
    _input.returnKeyType = UIReturnKeySend;
    _input.delegate = self;
    [_composer addSubview:_input];

    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    _send.translatesAutoresizingMaskIntoConstraints = NO;
    [_send setImage:[UIImage systemImageNamed:@"arrow.up"] forState:UIControlStateNormal];
    _send.tintColor = UIColor.whiteColor;
    _send.backgroundColor = [UIColor colorWithRed:0.48 green:0.29 blue:0.9 alpha:1];
    _send.layer.cornerRadius = 18;
    [_send addTarget:self action:@selector(sendCurrentMessage) forControlEvents:UIControlEventTouchUpInside];
    [_composer addSubview:_send];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    _composerBottom = [_composer.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10];
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:7],
        [top.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [top.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [top.heightAnchor constraintEqualToConstant:54],
        [close.leadingAnchor constraintEqualToAnchor:top.leadingAnchor],
        [close.centerYAnchor constraintEqualToAnchor:top.centerYAnchor],
        [close.widthAnchor constraintEqualToConstant:38],
        [close.heightAnchor constraintEqualToConstant:38],
        [brand.leadingAnchor constraintEqualToAnchor:close.trailingAnchor constant:12],
        [brand.topAnchor constraintEqualToAnchor:top.topAnchor constant:5],
        [_status.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [_status.topAnchor constraintEqualToAnchor:brand.bottomAnchor constant:1],
        [_status.trailingAnchor constraintLessThanOrEqualToAnchor:_playlist.leadingAnchor constant:-8],
        [_settings.trailingAnchor constraintEqualToAnchor:top.trailingAnchor],
        [_settings.centerYAnchor constraintEqualToAnchor:top.centerYAnchor],
        [_settings.widthAnchor constraintEqualToConstant:36],
        [_settings.heightAnchor constraintEqualToConstant:34],
        [_playlist.trailingAnchor constraintEqualToAnchor:_settings.leadingAnchor constant:-8],
        [_playlist.centerYAnchor constraintEqualToAnchor:top.centerYAnchor],
        [_playlist.heightAnchor constraintEqualToConstant:34],
        [_table.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:10],
        [_table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_table.bottomAnchor constraintEqualToAnchor:_composer.topAnchor constant:-12],
        [_composer.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14],
        [_composer.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-14],
        _composerBottom,
        [_composer.heightAnchor constraintEqualToConstant:52],
        [_input.leadingAnchor constraintEqualToAnchor:_composer.leadingAnchor constant:17],
        [_input.centerYAnchor constraintEqualToAnchor:_composer.centerYAnchor],
        [_input.trailingAnchor constraintEqualToAnchor:_send.leadingAnchor constant:-8],
        [_send.trailingAnchor constraintEqualToAnchor:_composer.trailingAnchor constant:-6],
        [_send.centerYAnchor constraintEqualToAnchor:_composer.centerYAnchor],
        [_send.widthAnchor constraintEqualToConstant:40],
        [_send.heightAnchor constraintEqualToConstant:40],
    ]];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(statusChanged) name:SGNOVAModelNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
    [_table reloadData];
    SGNOVAScrollToBottom(_table, SGNOVALoadMessages().count);
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (void)statusChanged {
    _status.text = SGNOVACurrentStatus;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *header = _table.tableHeaderView;
    if (header && fabs(header.frame.size.width - CGRectGetWidth(_table.bounds)) > 1.0) {
        CGRect frame = header.frame;
        frame.size.width = CGRectGetWidth(_table.bounds);
        header.frame = frame;
        _table.tableHeaderView = header;
    }
}
- (void)keyboardChanged:(NSNotification *)note {
    CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:end fromView:nil];
    CGFloat overlap = MAX(0, self.view.bounds.size.height - CGRectGetMinY(local));
    if ([note.name isEqualToString:UIKeyboardWillHideNotification]) overlap = 0;
    _composerBottom.constant = -(overlap > 0 ? overlap - self.view.safeAreaInsets.bottom + 8 : 10);
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{ [self.view layoutIfNeeded]; }];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return SGNOVALoadMessages().count + (_generating ? 1 : 0);
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    SGNOVAMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"message" forIndexPath:indexPath];
    if (indexPath.row >= SGNOVALoadMessages().count) [cell configureWithText:_creatingPlaylist ? @"NOVA is creating your playlist and matching tracks in Spotify..." : @"NOVA is thinking..." outgoing:NO];
    else {
        NSDictionary *message = SGNOVAMessages[indexPath.row];
        [cell configureWithText:message[@"text"] outgoing:[message[@"role"] isEqualToString:@"user"]];
    }
    return cell;
}
- (void)sendCurrentMessage {
    NSString *text = [_input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!text.length) return;
    _input.text = @"";
    [self sendText:text];
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField { [self sendCurrentMessage]; return YES; }
- (void)sendText:(NSString *)text {
    if (_generating || !text.length) return;
    if (!SGNOVAEngineIsModelLoaded()) {
        SGNOVAStartSetup();
        [SGNOVALoadMessages() addObject:@{@"role":@"nova", @"text":@"Give me a moment while I finish loading my AI model"}];
        SGNOVASaveMessages();
        [_table reloadData];
        SGNOVAScrollToBottom(_table, SGNOVAMessages.count);
        return;
    }
    [SGNOVALoadMessages() addObject:@{@"role":@"user", @"text":text}];
    SGNOVASaveMessages();
    _generating = YES;
    _send.enabled = NO;
    [_table reloadData];
    SGNOVAScrollToBottom(_table, SGNOVAMessages.count + 1);
    NSString *lower = text.lowercaseString;
    BOOL asksForPlaylist = ([lower containsString:@"playlist"] || [lower containsString:@"mix"]) &&
        ([lower containsString:@"make"] || [lower containsString:@"create"] || [lower containsString:@"generate"] ||
         [lower containsString:@"build"] || [lower containsString:@"put together"] || [lower containsString:@"curate"]);
    if (asksForPlaylist) {
        [self createPlaylistFromChatRequest:text];
        return;
    }
    NSString *prompt = SGNOVAPromptWithHistory();
    SGNOVASetStatus(@"NOVA is thinking", 0.0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *reply = SGNOVAEngineGenerate(prompt, 88);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_generating = NO;
            self->_send.enabled = YES;
            NSString *answer = reply.length ? reply : @"I hit a snag generating that reply try me again";
            [SGNOVALoadMessages() addObject:@{@"role":@"nova", @"text":answer}];
            SGNOVASaveMessages();
            SGNOVASetStatus(@"NOVA is ready", 1.0);
            [self->_table reloadData];
            SGNOVAScrollToBottom(self->_table, SGNOVAMessages.count);
            SGNOVASpeak(answer);
        });
    });
}
- (void)createPlaylistFromChatRequest:(NSString *)request {
    NSInteger requested = [NSUserDefaults.standardUserDefaults integerForKey:SGNOVAMaxSongsKey];
    if (requested <= 0) requested = 30;
    NSRegularExpression *expression = [NSRegularExpression regularExpressionWithPattern:@"\\b([0-9]{1,3})\\s*(?:-?\\s*)?(?:songs?|tracks?)\\b" options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *match = [expression firstMatchInString:request options:0 range:NSMakeRange(0, request.length)];
    if (match.numberOfRanges > 1) {
        NSInteger parsed = [[request substringWithRange:[match rangeAtIndex:1]] integerValue];
        if (parsed >= 3) requested = MIN(200, parsed);
    }
    NSString *title = @"NOVA Mix";
    _creatingPlaylist = YES;
    [_table reloadData];
    SGNOVAScrollToBottom(_table, SGNOVAMessages.count + 1);
    SGNOVASetStatus(@"NOVA is creating your playlist", 0.0);
    SGNOVACreatePlaylistForMood(title, request, requested, ^(NSString *link, NSString *error) {
        self->_generating = NO;
        self->_creatingPlaylist = NO;
        self->_send.enabled = YES;
        NSString *reply = error ?: [NSString stringWithFormat:@"Your %@-song playlist is ready in Spotify.\\n%@", @(requested), link ?: @""];
        [SGNOVALoadMessages() addObject:@{@"role":@"nova", @"text":reply}];
        SGNOVASaveMessages();
        SGNOVASetStatus(error ?: @"Playlist saved to Spotify", error ? 0.0 : 1.0);
        [self->_table reloadData];
        SGNOVAScrollToBottom(self->_table, SGNOVAMessages.count);
        if (link.length) {
            UIAlertController *result = [UIAlertController alertControllerWithTitle:@"NOVA playlist ready" message:reply preferredStyle:UIAlertControllerStyleAlert];
            [result addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
            [result addAction:[UIAlertAction actionWithTitle:@"Open playlist" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
                NSURL *url = [NSURL URLWithString:[link stringByReplacingOccurrencesOfString:@"https://open.spotify.com/playlist/" withString:@"spotify:playlist:"]];
                if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
            }]];
            if (!self.presentedViewController && !self.isBeingDismissed) [self presentViewController:result animated:YES completion:nil];
        }
    });
}
- (void)quickPrompt:(UIButton *)sender {
    NSArray<NSString *> *prompts = @[
        @"Make me a late night playlist with atmospheric sounds and smooth transitions",
        @"Build a high energy playlist for a workout and keep the momentum up",
        @"Create a deep focus playlist with minimal vocals and steady instrumentals",
        @"Find me fresh music I probably have not heard yet across a few genres"
    ];
    if (sender.tag >= 0 && (NSUInteger)sender.tag < prompts.count) {
        [self sendText:prompts[(NSUInteger)sender.tag]];
    }
}
- (void)playDJIntro {
    NSString *prompt = @"Give me a short spontaneous DJ intro for the music session. Make it sound like a real radio DJ, natural and hype, not cheesy.";
    [self sendText:prompt];
}
- (void)openDJSettings {
    UIAlertController *settings = [UIAlertController alertControllerWithTitle:@"NOVA DJ Studio"
        message:@"Tune how your DJ thinks and builds playlists. Up to 200 songs can be requested; longer mixes take more time and memory." preferredStyle:UIAlertControllerStyleAlert];
    [settings addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Songs per playlist (3–200)";
        field.keyboardType = UIKeyboardTypeNumberPad;
        NSInteger count = [NSUserDefaults.standardUserDefaults integerForKey:SGNOVAMaxSongsKey];
        field.text = [NSString stringWithFormat:@"%ld", (long)(count > 0 ? MIN(200, MAX(3, count)) : 30)];
    }];
    [settings addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Your DJ prompt / style instructions";
        field.text = [NSUserDefaults.standardUserDefaults stringForKey:SGNOVACustomPromptKey];
        field.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [settings addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [settings addAction:[UIAlertAction actionWithTitle:@"Save DJ settings" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSInteger count = settings.textFields[0].text.integerValue;
        count = MIN(200, MAX(3, count > 0 ? count : 30));
        NSString *custom = [settings.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        [NSUserDefaults.standardUserDefaults setInteger:count forKey:SGNOVAMaxSongsKey];
        if (custom.length) [NSUserDefaults.standardUserDefaults setObject:custom forKey:SGNOVACustomPromptKey];
        else [NSUserDefaults.standardUserDefaults removeObjectForKey:SGNOVACustomPromptKey];
    }]];
    [self presentViewController:settings animated:YES completion:nil];
}
- (void)createPlaylist { SGNOVAPresentPlaylistComposer(self); }
- (void)closeChat {
    [self dismissViewControllerAnimated:YES completion:^{
        SGNOVAChatController = nil;
        SGNOVAInstallFloatingBubble();
    }];
}
@end

static void SGNOVAPresentChatWithDraft(NSString *draft) {
    if (SGNOVAChatController) return;
    UIViewController *host = SGNOVATopController();
    if (!host) return;
    SGNOVARemoveFloatingBubble();
    SGNOVAChatViewController *chat = [SGNOVAChatViewController new];
    chat.modalPresentationStyle = UIModalPresentationFullScreen;
    SGNOVAChatController = chat;
    [host presentViewController:chat animated:YES completion:^{
        if (draft.length) [chat sendText:draft];
    }];
}
static void SGNOVAPresentChat(void) { SGNOVAPresentChatWithDraft(nil); }

static NSString *SGNOVAAPIError(NSData *data, NSHTTPURLResponse *response, NSError *error) {
    if (error) return error.localizedDescription ?: @"Network request failed";
    id json = data.length ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *message = nil;
    if ([json isKindOfClass:NSDictionary.class]) {
        id errorObject = json[@"error"];
        if ([errorObject isKindOfClass:NSDictionary.class] && [errorObject[@"message"] isKindOfClass:NSString.class]) {
            message = errorObject[@"message"];
        } else if ([json[@"message"] isKindOfClass:NSString.class]) {
            message = json[@"message"];
        }
    }
    if (response.statusCode == 401) return @"Spotify rejected the session token. Reopen Spotify and try again.";
    if (response.statusCode == 403) return @"Spotify denied playlist access. This session may not have playlist editing permission.";
    if (response.statusCode == 429) return @"Spotify rate-limited the playlist request. Wait a moment and try again.";
    return message.length ? message : [NSString stringWithFormat:@"Spotify returned HTTP %ld", (long)response.statusCode];
}

static void SGNOVAProtoAppendVarint(NSMutableData *data, uint64_t value) {
    while (value >= 0x80) {
        uint8_t byte = (uint8_t)((value & 0x7f) | 0x80);
        [data appendBytes:&byte length:1];
        value >>= 7;
    }
    uint8_t byte = (uint8_t)value;
    [data appendBytes:&byte length:1];
}
static void SGNOVAProtoAppendKey(NSMutableData *data, uint32_t field, uint8_t wire) {
    SGNOVAProtoAppendVarint(data, ((uint64_t)field << 3) | wire);
}
static void SGNOVAProtoAppendUInt(NSMutableData *data, uint32_t field, uint64_t value) {
    SGNOVAProtoAppendKey(data, field, 0);
    SGNOVAProtoAppendVarint(data, value);
}
static void SGNOVAProtoAppendBytes(NSMutableData *data, uint32_t field, NSData *value) {
    if (!value) return;
    SGNOVAProtoAppendKey(data, field, 2);
    SGNOVAProtoAppendVarint(data, value.length);
    [data appendData:value];
}
static void SGNOVAProtoAppendString(NSMutableData *data, uint32_t field, NSString *value) {
    if (![value isKindOfClass:NSString.class]) return;
    SGNOVAProtoAppendBytes(data, field, [value dataUsingEncoding:NSUTF8StringEncoding]);
}
static void SGNOVAProtoAppendMessage(NSMutableData *data, uint32_t field, NSData *message) {
    SGNOVAProtoAppendBytes(data, field, message);
}
static BOOL SGNOVAProtoReadVarint(const uint8_t *bytes, NSUInteger length, NSUInteger *offset, uint64_t *value) {
    uint64_t result = 0;
    NSUInteger shift = 0;
    while (*offset < length && shift < 64) {
        uint8_t byte = bytes[(*offset)++];
        result |= ((uint64_t)(byte & 0x7f)) << shift;
        if (!(byte & 0x80)) { if (value) *value = result; return YES; }
        shift += 7;
    }
    return NO;
}
static NSString *SGNOVAInternalSpclientHost(NSDictionary<NSString *, NSString *> *headers);
static void SGNOVAInternalRequest(NSString *method, NSURL *url, NSDictionary<NSString *, NSString *> *sessionHeaders,
                                  NSData *body, NSString *contentType, BOOL jsonResponse,
                                  void (^completion)(NSData *, NSHTTPURLResponse *, NSError *));
static NSData *SGNOVAPlaylistRevisionFromResponse(NSData *data) {
    if (!data.length) return nil;
    const uint8_t *bytes = data.bytes;
    NSUInteger offset = 0;
    while (offset < data.length) {
        uint64_t key = 0;
        if (!SGNOVAProtoReadVarint(bytes, data.length, &offset, &key)) return nil;
        uint32_t field = (uint32_t)(key >> 3);
        uint8_t wire = (uint8_t)(key & 7);
        if (wire == 2) {
            uint64_t size = 0;
            if (!SGNOVAProtoReadVarint(bytes, data.length, &offset, &size) || size > data.length - offset) return nil;
            if (field == 1) return [NSData dataWithBytes:bytes + offset length:(NSUInteger)size];
            offset += (NSUInteger)size;
        } else if (wire == 0) {
            if (!SGNOVAProtoReadVarint(bytes, data.length, &offset, NULL)) return nil;
        } else if (wire == 1) {
            if (data.length - offset < 8) return nil;
            offset += 8;
        } else if (wire == 5) {
            if (data.length - offset < 4) return nil;
            offset += 4;
        } else {
            return nil;
        }
    }
    return nil;
}
static void SGNOVAInternalFetchPlaylistRevision(NSString *playlistID, NSDictionary<NSString *, NSString *> *headers,
                                                void (^completion)(NSData *, NSString *)) {
    NSString *host = SGNOVAInternalSpclientHost(headers);
    NSString *path = [NSString stringWithFormat:@"https://%@/playlist/v2/playlist/%@?decorate=revision", host, playlistID];
    NSURL *url = [NSURL URLWithString:path];
    SGNOVAInternalRequest(@"GET", url, headers, nil, nil, NO, ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || response.statusCode < 200 || response.statusCode >= 300) {
            completion(nil, SGNOVAAPIError(data, response, error));
            return;
        }
        NSData *revision = SGNOVAPlaylistRevisionFromResponse(data);
        if (!revision.length) { completion(nil, @"Spotify did not return the playlist revision."); return; }
        completion(revision, nil);
    });
}
static NSString *SGNOVAPlaylistID(void) {
    static const char alphabet[] = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    uint8_t number[16];
    arc4random_buf(number, sizeof(number));
    char output[23];
    for (NSInteger digit = 21; digit >= 0; digit--) {
        unsigned int remainder = 0;
        for (NSUInteger i = 0; i < sizeof(number); i++) {
            unsigned int value = (remainder << 8) | number[i];
            number[i] = (uint8_t)(value / 62);
            remainder = value % 62;
        }
        output[digit] = alphabet[remainder];
    }
    output[22] = '\0';
    return [NSString stringWithUTF8String:output];
}
static NSData *SGNOVAPlaylistChangeBody(NSData *baseRevision, NSArray<NSData *> *operations, NSString *username) {
    NSMutableData *info = [NSMutableData data];
    // The authenticated session identifies the writer. Username is optional in Spotify's
    // ChangeInfo schema; only include it when the app exposes a trustworthy value.
    if (username.length) SGNOVAProtoAppendString(info, 1, username);
    SGNOVAProtoAppendUInt(info, 2, (uint64_t)(NSDate.date.timeIntervalSince1970 * 1000.0));

    NSMutableData *delta = [NSMutableData data];
    for (NSData *operation in operations) SGNOVAProtoAppendMessage(delta, 2, operation);
    SGNOVAProtoAppendMessage(delta, 4, info);

    NSMutableData *body = [NSMutableData data];
    SGNOVAProtoAppendBytes(body, 1, baseRevision);
    SGNOVAProtoAppendMessage(body, 2, delta);
    SGNOVAProtoAppendUInt(body, 3, 1);
    SGNOVAProtoAppendUInt(body, 4, 1);
    uint64_t nonce = 0;
    arc4random_buf(&nonce, sizeof(nonce));
    SGNOVAProtoAppendUInt(body, 6, nonce);
    return body;
}
static NSString *SGNOVAPlaylistUsernameFromHeaders(NSDictionary<NSString *, NSString *> *headers) {
    NSArray *keys = @[@"spotify-username", @"x-spotify-username", @"username", @"spotify-user-id", @"x-spotify-user-id"];
    for (NSString *key in keys) {
        NSString *value = headers[key];
        if (value.length && ![value containsString:@" "]) return value;
    }
    return nil;
}
static NSString *SGNOVAInternalSpclientHost(NSDictionary<NSString *, NSString *> *headers) {
    NSString *host = headers[@"sg-spclient-host"];
    return host.length ? host : @"spclient.wg.spotify.com";
}
static void SGNOVAInternalRequest(NSString *method, NSURL *url, NSDictionary<NSString *, NSString *> *sessionHeaders,
                                  NSData *body, NSString *contentType, BOOL jsonResponse,
                                  void (^completion)(NSData *, NSHTTPURLResponse *, NSError *)) {
    NSString *authorization = sessionHeaders[@"authorization"];
    if (!url || !authorization.length) {
        if (completion) completion(nil, nil, [NSError errorWithDomain:@"NOVA.Spotify" code:-1 userInfo:@{NSLocalizedDescriptionKey:@"Spotify's signed-in session is not ready. Play a song, then try again."}]);
        return;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    [request setValue:authorization forHTTPHeaderField:@"Authorization"];
    [request setValue:jsonResponse ? @"application/json" : @"*/*" forHTTPHeaderField:@"Accept"];
    if (contentType.length) [request setValue:contentType forHTTPHeaderField:@"Content-Type"];
    NSArray *forwarded = @[@"client-token", @"app-platform", @"spotify-app-version", @"user-agent", @"accept-language"];
    for (NSString *key in forwarded) {
        NSString *value = sessionHeaders[key];
        if (value.length) [request setValue:value forHTTPHeaderField:key];
    }
    request.HTTPBody = body;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
        if (!completion) return;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(data, http, error); });
    }];
    [task resume];
}
static NSData *SGNOVACreatePlaylistOperation(NSString *title, NSString *description) {
    NSMutableData *attributes = [NSMutableData data];
    SGNOVAProtoAppendString(attributes, 1, title);
    SGNOVAProtoAppendString(attributes, 2, description ?: @"Created by NOVA in Taurus");
    SGNOVAProtoAppendUInt(attributes, 4, 0);

    NSMutableData *partial = [NSMutableData data];
    SGNOVAProtoAppendMessage(partial, 1, attributes);
    NSMutableData *update = [NSMutableData data];
    SGNOVAProtoAppendMessage(update, 1, partial);
    NSMutableData *operation = [NSMutableData data];
    SGNOVAProtoAppendUInt(operation, 1, 6); // UPDATE_LIST_ATTRIBUTES
    SGNOVAProtoAppendMessage(operation, 6, update);
    return operation;
}
static NSData *SGNOVAAddTracksOperation(NSArray<NSString *> *uris, NSUInteger insertionIndex) {
    NSMutableData *add = [NSMutableData data];
    SGNOVAProtoAppendUInt(add, 1, insertionIndex);
    for (NSString *uri in uris) {
        uint8_t itemID[8];
        arc4random_buf(itemID, sizeof(itemID));
        NSMutableData *attributes = [NSMutableData data];
        SGNOVAProtoAppendUInt(attributes, 2, (uint64_t)(NSDate.date.timeIntervalSince1970 * 1000.0));
        SGNOVAProtoAppendBytes(attributes, 12, [NSData dataWithBytes:itemID length:sizeof(itemID)]);
        NSMutableData *item = [NSMutableData data];
        SGNOVAProtoAppendString(item, 1, uri);
        SGNOVAProtoAppendMessage(item, 2, attributes);
        SGNOVAProtoAppendMessage(add, 2, item);
    }
    NSMutableData *operation = [NSMutableData data];
    SGNOVAProtoAppendUInt(operation, 1, 2); // ADD
    SGNOVAProtoAppendMessage(operation, 2, add);
    return operation;
}
static void SGNOVAInternalSearchPlaylistTrack(NSArray<NSDictionary<NSString *, NSString *> *> *tracks, NSUInteger index,
                                               NSMutableArray<NSString *> *uris, NSDictionary<NSString *, NSString *> *headers,
                                               void (^completion)(NSArray<NSString *> *, NSString *)) {
    if (index >= tracks.count) { completion([uris copy], nil); return; }
    NSDictionary *track = tracks[index];
    NSString *query = [NSString stringWithFormat:@"%@ %@", track[@"title"] ?: @"", track[@"artist"] ?: @""];
    NSDictionary *variables = @{
        @"searchTerm":query, @"offset":@0, @"limit":@5, @"numberOfTopResults":@5,
        @"includeAudiobooks":@YES, @"includeArtistHasConcertsField":@NO,
        @"includePreReleases":@YES, @"includeAuthors":@YES
    };
    NSDictionary *payload = @{
        @"operationName":@"searchDesktop",
        @"variables":variables,
        @"extensions":@{@"persistedQuery":@{
            @"version":@1,
            @"sha256Hash":@"fcad5a3e0d5af727fb76966f06971c19cfa2275e6ff7671196753e008611873c"
        }}
    };
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil];
    NSURL *url = [NSURL URLWithString:@"https://api-partner.spotify.com/pathfinder/v2/query"];
    SGNOVAInternalRequest(@"POST", url, headers, body, @"application/json;charset=UTF-8", YES,
      ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || response.statusCode < 200 || response.statusCode >= 300) {
            completion(nil, SGNOVAAPIError(data, response, error));
            return;
        }
        id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSDictionary *search = [root isKindOfClass:NSDictionary.class] ? root[@"data"][@"searchV2"] : nil;
        NSArray *items = [search[@"tracksV2"][@"items"] isKindOfClass:NSArray.class] ? search[@"tracksV2"][@"items"] : nil;
        NSString *chosenURI = nil;
        for (NSDictionary *entry in items) {
            NSDictionary *trackData = entry[@"item"][@"data"];
            NSString *candidate = [trackData[@"uri"] isKindOfClass:NSString.class] ? trackData[@"uri"] : nil;
            if ([candidate hasPrefix:@"spotify:track:"]) { chosenURI = candidate; break; }
        }
        if (chosenURI && ![uris containsObject:chosenURI]) [uris addObject:chosenURI];
        SGNOVAInternalSearchPlaylistTrack(tracks, index + 1, uris, headers, completion);
      });
}
static void SGNOVAInternalAddTrackBatches(NSString *playlistID, NSArray<NSString *> *uris, NSUInteger offset,
                                          NSData *revision, NSDictionary<NSString *, NSString *> *headers,
                                          void (^completion)(NSString *, NSString *)) {
    if (offset >= uris.count) {
        completion([NSString stringWithFormat:@"https://open.spotify.com/playlist/%@", playlistID], nil);
        return;
    }
    NSUInteger count = MIN((NSUInteger)100, uris.count - offset);
    NSArray *batch = [uris subarrayWithRange:NSMakeRange(offset, count)];
    NSData *operation = SGNOVAAddTracksOperation(batch, offset);
    NSString *username = SGNOVAPlaylistUsernameFromHeaders(headers);
    NSData *body = SGNOVAPlaylistChangeBody(revision, @[operation], username);
    NSString *host = SGNOVAInternalSpclientHost(headers);
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/playlist/v2/playlist/%@/changes", host, playlistID]];
    SGNOVAInternalRequest(@"POST", url, headers, body, @"application/x-protobuf", NO,
      ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || response.statusCode < 200 || response.statusCode >= 300) {
            completion(nil, SGNOVAAPIError(data, response, error));
            return;
        }
        NSData *nextRevision = SGNOVAPlaylistRevisionFromResponse(data);
        if (nextRevision.length) {
            SGNOVAInternalAddTrackBatches(playlistID, uris, offset + count, nextRevision, headers, completion);
            return;
        }
        SGNOVAInternalFetchPlaylistRevision(playlistID, headers, ^(NSData *fetchedRevision, NSString *revisionError) {
            if (revisionError) { completion(nil, revisionError); return; }
            SGNOVAInternalAddTrackBatches(playlistID, uris, offset + count, fetchedRevision, headers, completion);
        });
      });
}
static void SGNOVACreateSpotifyPlaylist(NSString *title, NSString *description, NSArray<NSString *> *uris,
                                        NSDictionary<NSString *, NSString *> *headers, void (^completion)(NSString *, NSString *)) {
    if (uris.count < 3) { completion(nil, @"NOVA matched fewer than three Spotify tracks. Try a different request."); return; }
    NSString *playlistID = SGNOVAPlaylistID();
    NSString *username = SGNOVAPlaylistUsernameFromHeaders(headers);
    NSData *operation = SGNOVACreatePlaylistOperation(title, description);
    const uint8_t rootRevisionBytes[] = {0, 0, 0, 0, 'r', 'o', 'o', 't'};
    NSData *rootRevision = [NSData dataWithBytes:rootRevisionBytes length:sizeof(rootRevisionBytes)];
    NSData *body = SGNOVAPlaylistChangeBody(rootRevision, @[operation], username);
    NSString *host = SGNOVAInternalSpclientHost(headers);
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/playlist/v2/playlist/%@/changes", host, playlistID]];
    SGNOVAInternalRequest(@"POST", url, headers, body, @"application/x-protobuf", NO,
      ^(NSData *data, NSHTTPURLResponse *response, NSError *error) {
        if (error || response.statusCode < 200 || response.statusCode >= 300) {
            completion(nil, SGNOVAAPIError(data, response, error));
            return;
        }
        NSData *revision = SGNOVAPlaylistRevisionFromResponse(data);
        if (revision.length) {
            SGNOVAInternalAddTrackBatches(playlistID, uris, 0, revision, headers, completion);
            return;
        }
        SGNOVAInternalFetchPlaylistRevision(playlistID, headers, ^(NSData *fetchedRevision, NSString *revisionError) {
            if (revisionError) { completion(nil, revisionError); return; }
            SGNOVAInternalAddTrackBatches(playlistID, uris, 0, fetchedRevision, headers, completion);
        });
      });
}
static NSArray<NSDictionary<NSString *, NSString *> *> *SGNOVATracksFromText(NSString *text) {
    NSMutableArray<NSDictionary<NSString *, NSString *> *> *tracks = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
    NSCharacterSet *trim = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    NSRegularExpression *numbering = [NSRegularExpression regularExpressionWithPattern:@"^\\s*(?:(?:[-*•]+)\\s*|(?:\\d{1,3}[.)])\\s*)" options:0 error:nil];
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:trim];
        if (!line.length) continue;
        line = [numbering stringByReplacingMatchesInString:line options:0 range:NSMakeRange(0, line.length) withTemplate:@""];
        for (NSString *prefix in @[@"Track:", @"Song:", @"Title:"]) {
            if ([line.lowercaseString hasPrefix:prefix.lowercaseString]) {
                line = [[line substringFromIndex:prefix.length] stringByTrimmingCharactersInSet:trim];
                break;
            }
        }
        NSArray<NSString *> *separators = @[@" | ", @" — ", @" – ", @" —", @" - ", @" by ", @"\t"];
        NSRange split = NSMakeRange(NSNotFound, 0);
        for (NSString *separator in separators) {
            split = [line rangeOfString:separator options:[separator isEqualToString:@" by "] ? NSCaseInsensitiveSearch : 0];
            if (split.location != NSNotFound) break;
        }
        if (split.location == NSNotFound) continue;
        NSString *title = [[line substringToIndex:split.location] stringByTrimmingCharactersInSet:trim];
        NSString *artist = [[line substringFromIndex:NSMaxRange(split)] stringByTrimmingCharactersInSet:trim];
        if ([title hasPrefix:@"**"] && [title hasSuffix:@"**"] && title.length > 4) title = [title substringWithRange:NSMakeRange(2, title.length - 4)];
        if ([artist hasPrefix:@"**"] && [artist hasSuffix:@"**"] && artist.length > 4) artist = [artist substringWithRange:NSMakeRange(2, artist.length - 4)];
        if (!title.length || !artist.length || title.length > 160 || artist.length > 120) continue;
        NSString *key = [NSString stringWithFormat:@"%@|%@", title.lowercaseString, artist.lowercaseString];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        [tracks addObject:@{@"title":title, @"artist":artist}];
        if (tracks.count >= 200) break;
    }
    return tracks;
}

static void SGNOVACreatePlaylistForMood(NSString *title, NSString *mood, NSInteger requestedOverride, void (^completion)(NSString *, NSString *)) {
    if (!SGNOVAEngineIsModelLoaded()) { completion(nil, @"NOVA is still loading its local model"); return; }
    SGNOVASetStatus(@"NOVA is curating your playlist", 0.0);
    NSInteger requestedCount = requestedOverride > 0 ? requestedOverride : [NSUserDefaults.standardUserDefaults integerForKey:SGNOVAMaxSongsKey];
    requestedCount = requestedCount > 0 ? MIN(200, MAX(3, requestedCount)) : 30;
    NSString *djPrompt = [NSUserDefaults.standardUserDefaults stringForKey:SGNOVACustomPromptKey] ?: @"";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *prompt = [NSString stringWithFormat:
            @"Build a Spotify playlist for: %@. DJ instructions: %@. Output only song rows, one per line, using exactly TITLE | ARTIST. Give real released songs only, no explanations, headings, markdown, or extra text. Use different artists, avoid duplicates, and sequence the songs to fit the mood. Aim for %ld songs.", mood, djPrompt.length ? djPrompt : @"Balance energy, flow, and variety.", (long)requestedCount];
        NSInteger tokenBudget = MIN(768, MAX(384, requestedCount * 22 + 120));
        NSString *raw = SGNOVAEngineGenerate(prompt, tokenBudget);
        NSArray *tracks = SGNOVATracksFromText(raw ?: @"");
        if (tracks.count < 3) {
            NSString *retryPrompt = [NSString stringWithFormat:
                @"Return a plain text tracklist for %@. Each line must be exactly Song Title | Artist Name. Output at least 15 real songs. No intro, no bullets, no explanations.", mood];
            NSString *retryRaw = SGNOVAEngineGenerate(retryPrompt, 768);
            NSArray *retryTracks = SGNOVATracksFromText(retryRaw ?: @"");
            if (retryTracks.count > tracks.count) tracks = retryTracks;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tracks.count < 3) { SGNOVASetStatus(@"Playlist curation failed", 0.0); completion(nil, @"NOVA could not produce enough valid song and artist pairs. Try a more specific mood."); return; }
            SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *headers) {
                if (!headers[@"authorization"].length || !headers[@"client-token"].length) {
                    completion(nil, @"Waiting for Spotify's signed-in session. Play a song in Spotify, then try again.");
                    return;
                }
                NSMutableArray *uris = [NSMutableArray array];
                SGNOVAInternalSearchPlaylistTrack(tracks, 0, uris, headers, ^(NSArray *found, NSString *error) {
                    if (error) { completion(nil, error); return; }
                    if (found.count < 3) { completion(nil, @"Spotify could not find enough matching songs. Try a different playlist description."); return; }
                    SGSpclientHeaders(^(NSDictionary<NSString *, NSString *> *freshHeaders) {
                        SGNOVACreateSpotifyPlaylist(title, [NSString stringWithFormat:@"Curated by NOVA for: %@", mood], found, freshHeaders, completion);
                    });
                });
            });
        });
    });
}
static void SGNOVAPresentPlaylistComposer(UIViewController *presenter) {
    if (!presenter || presenter.isBeingDismissed || presenter.presentedViewController) return;
    if (!SGNOVAEngineIsModelLoaded()) {
        SGNOVAStartSetup();
        UIAlertController *notReady = [UIAlertController alertControllerWithTitle:@"NOVA is getting ready"
            message:@"The local music model is downloading or loading. Try creating your playlist once NOVA is ready."
            preferredStyle:UIAlertControllerStyleAlert];
        [notReady addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [presenter presentViewController:notReady animated:YES completion:nil];
        return;
    }
    NSInteger savedCount = [NSUserDefaults.standardUserDefaults integerForKey:SGNOVAMaxSongsKey];
    if (savedCount <= 0) savedCount = 30;
    UIAlertController *composer = [UIAlertController alertControllerWithTitle:@"Create with NOVA"
        message:[NSString stringWithFormat:@"NOVA will curate up to %ld songs using your DJ Studio settings, match them in Spotify, and save a private playlist.", (long)savedCount]
        preferredStyle:UIAlertControllerStyleAlert];
    [composer addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Playlist name";
        field.text = @"NOVA Mix";
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [composer addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"e.g. late night atmospheric rap and slow beats";
        field.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [composer addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"Avoid artists, songs, or styles (optional)";
        field.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [composer addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [composer addAction:[UIAlertAction actionWithTitle:@"Create playlist" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [composer.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *mood = [composer.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *avoid = [composer.textFields[2].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!mood.length) mood = @"a balanced mix of current favorites and great discoveries";
        if (!name.length) name = @"NOVA Mix";
        if (avoid.length) mood = [mood stringByAppendingFormat:@". Avoid these artists, songs, or styles: %@", avoid];
        UIAlertController *working = [UIAlertController alertControllerWithTitle:@"NOVA is building your playlist"
            message:@"Curating songs and matching them in Spotify..." preferredStyle:UIAlertControllerStyleAlert];
        [composer dismissViewControllerAnimated:YES completion:^{
            if (presenter.isBeingDismissed || presenter.presentedViewController) return;
            [presenter presentViewController:working animated:YES completion:nil];
            SGNOVACreatePlaylistForMood(name, mood, 0, ^(NSString *link, NSString *error) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    NSString *message = error ?: [NSString stringWithFormat:@"Your playlist is saved in Spotify.\\n\\n%@", link ?: @""];
                    UIAlertController *result = [UIAlertController alertControllerWithTitle:error ? @"Could not create playlist" : @"Playlist created"
                        message:message preferredStyle:UIAlertControllerStyleAlert];
                    [result addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
                    if (link.length) [result addAction:[UIAlertAction actionWithTitle:@"Open in Spotify" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                        NSURL *url = [NSURL URLWithString:[link stringByReplacingOccurrencesOfString:@"https://open.spotify.com/playlist/" withString:@"spotify:playlist:"]];
                        if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
                    }]];
                    void (^presentResult)(void) = ^{
                        if (!presenter.isBeingDismissed && !presenter.presentedViewController) {
                            [presenter presentViewController:result animated:YES completion:nil];
                        }
                    };
                    if (working.presentingViewController) {
                        [working dismissViewControllerAnimated:YES completion:presentResult];
                    } else {
                        presentResult();
                    }
                    SGNOVASetStatus(error ?: @"Playlist saved to Spotify", error ? 0.0 : 1.0);
                });
            });
        }];
    }]];
    [presenter presentViewController:composer animated:YES completion:nil];
}

NSString *SGNOVASummary(void) { return @"Local AI chat · playlist creator"; }
NSString *SGNOVAStatus(void) { return SGNOVACurrentStatus ?: @"Waiting to set up"; }
double SGNOVADownloadProgress(void) { return SGNOVACurrentProgress; }
static NSString *SGNOVAModelStatusText(void) { return SGNOVAStatus(); }

UIViewController *SGNOVAPage(void) {
    SGNOVAEngineInitialize();
    SGNOVAInstallFloatingBubble();
    SGModRow *engine = SGStatRow(@"AI brain", ^NSString *{ return SGNOVAStatus(); });
    engine.subtitle = @"Local model download, loading, and generation status";
    engine.symbol = @"cpu";
    engine.progress = ^double { return SGNOVADownloadProgress(); };
    engine.refreshOn = SGNOVAModelNotification;

    SGModRow *retry = SGActionRow(@"Set up / retry NOVA", @"Download or load the local AI model", ^{ SGNOVAStartSetup(); });
    retry.symbol = @"arrow.down.circle";

    SGModRow *deleteModel = SGActionRow(@"Delete downloaded model", @"Remove NOVA's on-device model and free storage", ^{
        UIViewController *host = SGNOVATopController();
        if (!host || host.presentedViewController) return;
        UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"Delete NOVA model?"
            message:@"This removes the downloaded AI model from this iPhone and frees its storage. NOVA will need to download it again before it can chat or create playlists."
            preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [confirm addAction:[UIAlertAction actionWithTitle:@"Delete model" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
            SGNOVADeleteModel();
        }]];
        [host presentViewController:confirm animated:YES completion:nil];
    });
    deleteModel.symbol = @"trash";
    deleteModel.value = ^NSString *{
        if (SGNOVADownloadRunning) return @"Cancels download";
        if (SGNOVAModelLoadRunning) return @"Waits for loading";
        return @"";
    };

    SGModRow *chat = SGActionRow(@"Open NOVA chat", @"Open your full-screen AI chat", ^{ SGNOVAPresentChat(); });
    chat.symbol = @"message.fill";

    SGModRow *playlist = SGActionRow(@"Create a Spotify playlist", @"NOVA curates songs and saves a playlist to your Library", ^{
        UIViewController *host = SGNOVATopController();
        if (host) SGNOVAPresentPlaylistComposer(host);
    });
    playlist.symbol = @"music.note.list";

    SGModRow *floating = SGOptionRow(@"Floating NOVA icon", @"Keep the draggable NOVA bubble above Spotify screens", SGNOVAFloatingEnabledKey);
    floating.defaultOn = YES;
    floating.symbol = @"sparkles";
    floating.changed = ^(BOOL enabled) { SGNOVAFloatingPreferenceChanged(enabled); };

    SGModRow *intro = SGActionRow(@"Generate DJ intro", @"Ask NOVA for a short spontaneous DJ intro", ^{
        SGNOVAPresentChatWithDraft(@"Give me a short spontaneous DJ intro for the music session. Sound natural and hype but not cheesy.");
    });
    intro.symbol = @"waveform";

    SGModRow *voice = SGOptionRow(@"Spoken DJ voice", @"Allow NOVA to speak generated replies aloud", SGNOVAVoiceEnabledKey);
    voice.defaultOn = YES;
    voice.symbol = @"speaker.wave.2";

    SGModRow *personality = SGStatRow(@"NOVA personality", ^NSString *{ return @"Casual · 1–3 sentences"; });
    personality.subtitle = SGNOVAPersonality();
    personality.symbol = @"face.smiling";

    SGModRow *preview = SGActionRow(@"Preview NOVA voice", @"Hear the current voice on this iPhone", ^{
        SGNOVASpeak(@"yo gng this is nova lets get into some music");
    });
    preview.symbol = @"play.circle";

    SGModSection *setup = SGNotedSection(@"NOVA",
        @[engine, retry, deleteModel, chat, playlist, floating, intro, voice, personality, preview],
        @"NOVA runs its language model locally on this iPhone. The first download is about 731 MB. Playlist creation uses your signed-in Spotify session and requires playlist-editing permission. Cover art is uploaded when your Spotify session allows it.");
    SGModPage *page = [[SGModPage alloc] initWithTitle:@"NOVA"
        intro:@"Your personal AI DJ. A full chat experience with a floating shortcut and playlist creation."
        sections:@[setup] footer:@"Taurus · NOVA"];
    SGNOVAStartSetup();
    return page;
}

__attribute__((constructor))
static void SGNOVABootstrap(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            SGNOVAInstallFloatingBubble();
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIWindowDidBecomeKeyNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{ SGNOVAInstallFloatingBubble(); });
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ SGNOVAInstallFloatingBubble(); });
    });
}
