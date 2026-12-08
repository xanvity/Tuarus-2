#import <Foundation/Foundation.h>

void SGDriverSingSetEnabled(BOOL enabled);
BOOL SGIsDebugBuild(void);
NSString *SGScreenTree(void);
void SGDumpScreen(NSString *reason);
void SGInspectElementPresent(void);
NSString *SGRPlayerVisualiserDiagnostics(void);

// Persisted settings navigation and lifecycle breadcrumbs plus uncaught Objective-C exception capture.
void SGDiagnosticsRecordPage(NSString *page);
void SGDiagnosticsRecordPageEvent(NSString *page, NSString *event);
NSString *SGDiagnosticsLastCrash(void);
void SGDiagnosticsClearCrash(void);
