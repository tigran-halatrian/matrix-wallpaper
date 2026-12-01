#import <ScreenSaver/ScreenSaver.h>
#import <os/log.h>
#import "MatrixSettings.h"

@interface MWMatrixScreenSaverView : ScreenSaverView {
    MWRainView *_rainView;
    MWPreferences *_preferences;
    MWSettingsController *_settings;
    NSTimeInterval _lastTime;
}
@end

@implementation MWMatrixScreenSaverView
- (instancetype)initWithFrame:(NSRect)frame isPreview:(BOOL)preview {
    if ((self = [super initWithFrame:frame isPreview:preview])) {
        _preferences = MWPreferences.sharedPreferences;
        _rainView = [[MWRainView alloc] initWithFrame:self.bounds];
        _rainView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self addSubview:_rainView];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(preferencesChanged:)
            name:MWPreferencesChanged object:_preferences];
        [self applyPreferences];
    }
    return self;
}
- (void)applyPreferences {
    NSDictionary *profile = [_preferences appearanceForSaver:YES];
    [_rainView setAppearance:profile];
    self.animationTimeInterval = 1.0 / [profile[@"fps"] doubleValue];
    os_log_info(OS_LOG_DEFAULT, "Matrix saver settings: font %.0f, inherited %d",
        [profile[@"fontSize"] doubleValue], [_preferences boolForKey:@"saverUsesWallpaper"]);
}
- (void)preferencesChanged:(NSNotification *)notification { (void)notification; [self applyPreferences]; }
- (void)startAnimation {
    [_preferences reload]; [self applyPreferences];
    _lastTime = NSProcessInfo.processInfo.systemUptime;
    [_rainView resetClock];
    [super startAnimation];
    os_log_info(OS_LOG_DEFAULT, "Matrix saver started (font %.0f, inherited %d)",
        [[_preferences appearanceForSaver:YES][@"fontSize"] doubleValue],
        [_preferences boolForKey:@"saverUsesWallpaper"]);
}
- (void)stopAnimation { [super stopAnimation]; _lastTime = 0; [_rainView resetClock]; }
- (void)animateOneFrame {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_lastTime > 0) [_rainView advanceBy:now - _lastTime];
    _lastTime = now;
}
- (BOOL)hasConfigureSheet { return YES; }
- (NSWindow *)configureSheet {
    if (!_settings) _settings = [[MWSettingsController alloc] initForScreenSaverSheet:YES];
    [_settings prepareForPresentation];
    return _settings.window;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end
