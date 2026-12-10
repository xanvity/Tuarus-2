#import <UIKit/UIKit.h>

UIViewController *SGNOVAPage(void);
NSString *SGNOVASummary(void);
NSString *SGNOVAStatus(void);
double SGNOVADownloadProgress(void);
void SGNOVAStartSetup(void);

#ifdef __cplusplus
extern "C" {
#endif
BOOL SGNOVAEngineInitialize(void);
BOOL SGNOVAEngineLoadModelAtPath(const char *path);
BOOL SGNOVAEngineIsReady(void);
BOOL SGNOVAEngineIsModelLoaded(void);
BOOL SGNOVAEngineUnloadModel(void);
NSString *SGNOVAEngineGenerate(NSString *prompt, NSInteger maxTokens);
#ifdef __cplusplus
}
#endif
