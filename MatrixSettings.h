#import "MatrixCore.h"
@interface MWSettingsController : NSWindowController <NSWindowDelegate>
- (instancetype)initForScreenSaverSheet:(BOOL)sheet;
- (instancetype)initForScreenSaverSheet:(BOOL)sheet preferences:(MWPreferences *)preferences;
- (void)prepareForPresentation;
- (void)finishSheet:(id)sender;
@end
