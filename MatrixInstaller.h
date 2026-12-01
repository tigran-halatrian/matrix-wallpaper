#import <Cocoa/Cocoa.h>
// Returns YES when a downloaded copy handled installation (including cancellation).
BOOL MWHandleInstallation(NSArray<NSString *> *arguments);
BOOL MWInstallForUser(NSURL *application, NSURL *saver, NSURL *home,
                      BOOL manageServices, NSError **error);
