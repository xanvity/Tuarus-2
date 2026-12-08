#import <Foundation/Foundation.h>

void SGDriverSingSetEnabled(BOOL enabled);
BOOL SGIsDebugBuild(void);
NSString *SGScreenTree(void);
void SGDumpScreen(NSString *reason);
void SGInspectElementPresent(void);
NSString *SGRPlayerVisualiserDiagnostics(void);

// Crash reports capture uncaught Objective-C exceptions and the last Taurus settings page.
void SGDiagnosticsRecordPage(NSString *page);
NSString *SGDiagnosticsLastCrash(void);
void SGDiagnosticsClearCrash(void);
