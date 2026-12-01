#import "MatrixSettings.h"
#import "MatrixInstaller.h"
#import "MatrixLocalization.h"
#define L(key) MWLocalized((key), [_preferences stringForKey:@"language"])
#import <os/log.h>
#import <IOKit/ps/IOPowerSources.h>
#import <IOKit/ps/IOPSKeys.h>
#include <unistd.h>

// AppKit's screen origin is bottom-left. Lower only the top edge.
// The bottom/side insets in visibleFrame belong to the Dock, above our window.
static NSRect MWDesktopFrame(NSRect frame, NSRect visibleFrame) {
    CGFloat topInset = MAX(0.0, NSMaxY(frame) - NSMaxY(visibleFrame));
    frame.size.height = MAX(1.0, frame.size.height - topInset);
    return frame;
}

@interface MWDesktopWindow : NSWindow
@end
@implementation MWDesktopWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (NSRect)constrainFrameRect:(NSRect)frame toScreen:(NSScreen *)screen {
    (void)screen;
    return frame;
}
@end

@interface MWController : NSObject <NSApplicationDelegate, NSMenuDelegate> {
    NSMutableDictionary<NSNumber *, MWDesktopWindow *> *_windows;
    NSTimer *_timer;
    NSTimeInterval _lastTime, _nextGeometryCheck;
    BOOL _sessionActive, _systemAwake, _displaysAwake, _screenLocked, _protectedDataUnavailable;
    BOOL _reconciling, _stopping, _paused;
    MWPreferences *_preferences;
    MWSettingsController *_settings;
    NSStatusItem *_statusItem;
    CFRunLoopSourceRef _powerNotifications;
}
@property BOOL showSettingsOnLaunch;
@property BOOL smokeTest;
- (void)reconcileScreens:(NSArray<NSDictionary<NSString *, id> *> *)screens;
- (void)handleEvent:(NSNotification *)notification;
- (void)updateTimer;
- (void)stop;
@end

static void MWPowerChanged(void *info) {
    [(__bridge MWController *)info updateTimer];
}

@implementation MWController
- (instancetype)init {
    if ((self = [super init])) {
        _windows = [NSMutableDictionary dictionary];
        _preferences = MWPreferences.sharedPreferences;
        _sessionActive = _systemAwake = _displaysAwake = YES;
    }
    return self;
}
- (NSArray<NSDictionary<NSString *, id> *> *)screenDescriptions {
    NSMutableArray *descriptions = [NSMutableArray array];
    if (![_preferences boolForKey:@"enabled"]) return descriptions;
    NSArray<NSScreen *> *screens = NSScreen.screens;
    for (NSScreen *screen in screens) {
        if ([_preferences boolForKey:@"primaryOnly"] && screen != screens.firstObject) continue;
        NSNumber *displayID = screen.deviceDescription[@"NSScreenNumber"];
        if (displayID) [descriptions addObject:@{
            @"id": displayID,
            @"frame": [NSValue valueWithRect:MWDesktopFrame(screen.frame, screen.visibleFrame)]
        }];
    }
    return descriptions;
}
- (void)reconcileScreens:(NSArray<NSDictionary<NSString *, id> *> *)screens {
    if (_stopping || _reconciling) return;
    _reconciling = YES;
    NSMutableSet *present = [NSMutableSet set];
    for (NSDictionary *description in screens) {
        NSNumber *displayID = description[@"id"];
        NSRect frame = [description[@"frame"] rectValue];
        [present addObject:displayID];
        MWDesktopWindow *window = _windows[displayID];
        if (!window) {
            window = [[MWDesktopWindow alloc] initWithContentRect:frame
                styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            window.level = CGWindowLevelForKey(kCGDesktopWindowLevelKey) + 1;
            window.opaque = YES;
            window.backgroundColor = NSColor.blackColor;
            window.ignoresMouseEvents = YES;
            window.hidesOnDeactivate = NO;
            window.excludedFromWindowsMenu = YES;
            window.restorable = NO;
            window.animationBehavior = NSWindowAnimationBehaviorNone;
            window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                NSWindowCollectionBehaviorStationary | NSWindowCollectionBehaviorIgnoresCycle;
            window.contentView = [[MWRainView alloc] initWithFrame:NSMakeRect(0, 0,
                frame.size.width, frame.size.height)];
            [(MWRainView *)window.contentView setAppearance:[_preferences appearanceForSaver:NO]];
            _windows[displayID] = window;
        }
        if (!NSEqualRects(window.frame, frame)) [window setFrame:frame display:YES];
        if (!window.visible) [window orderFrontRegardless];
    }
    for (NSNumber *displayID in _windows.allKeys) {
        if (![present containsObject:displayID]) {
            MWDesktopWindow *window = _windows[displayID];
            [_windows removeObjectForKey:displayID];
            [window close];
        }
    }
    _reconciling = NO;
    [self updateTimer];
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    NSNumber *onConsole = session[(__bridge NSString *)kCGSessionOnConsoleKey];
    if (onConsole) _sessionActive = onConsole.boolValue;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSString *name in @[
        MWPreferencesChanged, NSProcessInfoPowerStateDidChangeNotification,
        NSApplicationDidChangeScreenParametersNotification,
        NSWindowDidChangeOcclusionStateNotification,
        NSApplicationProtectedDataWillBecomeUnavailableNotification,
        NSApplicationProtectedDataDidBecomeAvailableNotification
    ]) [center addObserver:self selector:@selector(handleEvent:) name:name object:nil];
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *name in @[
        NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
        NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
        NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification,
        NSWorkspaceActiveSpaceDidChangeNotification
    ]) [workspace addObserver:self selector:@selector(handleEvent:) name:name object:nil];
    // Supplement public protected-data/session/display events with system lock
    // notifications. These names are not a public API contract.
    for (NSString *name in @[@"com.apple.screenIsLocked", @"com.apple.screenIsUnlocked"]) {
        [NSDistributedNotificationCenter.defaultCenter addObserver:self
            selector:@selector(handleEvent:) name:name object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    }
    [self createStatusMenu];
    _powerNotifications = IOPSNotificationCreateRunLoopSource(MWPowerChanged, (__bridge void *)self);
    if (_powerNotifications) CFRunLoopAddSource(CFRunLoopGetMain(), _powerNotifications, kCFRunLoopCommonModes);
    [self applyPreferences];
    if (self.showSettingsOnLaunch) [self showSettings:nil];
    os_log_info(OS_LOG_DEFAULT, "MatrixWallpaper started with %lu displays", (unsigned long)_windows.count);
}
- (void)handleEvent:(NSNotification *)notification {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self handleEvent:notification]; });
        return;
    }
    if (_stopping) return;
    NSString *name = notification.name;
    if ([name isEqual:MWPreferencesChanged]) { [self applyPreferences]; return; }
    if ([name isEqual:NSWorkspaceWillSleepNotification]) _systemAwake = NO;
    else if ([name isEqual:NSWorkspaceDidWakeNotification]) _systemAwake = YES;
    else if ([name isEqual:NSWorkspaceScreensDidSleepNotification]) _displaysAwake = NO;
    else if ([name isEqual:NSWorkspaceScreensDidWakeNotification]) _displaysAwake = YES;
    else if ([name isEqual:NSWorkspaceSessionDidResignActiveNotification]) _sessionActive = NO;
    else if ([name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) _sessionActive = YES;
    else if ([name isEqual:@"com.apple.screenIsLocked"]) _screenLocked = YES;
    else if ([name isEqual:@"com.apple.screenIsUnlocked"]) _screenLocked = NO;
    else if ([name isEqual:NSApplicationProtectedDataWillBecomeUnavailableNotification]) _protectedDataUnavailable = YES;
    else if ([name isEqual:NSApplicationProtectedDataDidBecomeAvailableNotification]) _protectedDataUnavailable = NO;
    if ([name isEqual:NSApplicationDidChangeScreenParametersNotification] ||
        [name isEqual:NSWorkspaceActiveSpaceDidChangeNotification] ||
        [name isEqual:NSWorkspaceDidWakeNotification] ||
        [name isEqual:NSWorkspaceScreensDidWakeNotification] ||
        [name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) {
        [self reconcileScreens:[self screenDescriptions]];
    } else {
        [self updateTimer];
    }
}
- (void)updateTimer {
    if (_stopping || _reconciling) return;
    BOOL visible = NO;
    for (NSWindow *window in _windows.allValues) {
        if (window.visible && (window.occlusionState & NSWindowOcclusionStateVisible)) {
            visible = YES;
            break;
        }
    }
    CFTypeRef powerInfo = IOPSCopyPowerSourcesInfo();
    CFStringRef source = powerInfo ? IOPSGetProvidingPowerSourceType(powerInfo) : NULL;
    BOOL battery = source && CFEqual(source, CFSTR(kIOPSBatteryPowerValue));
    if (powerInfo) CFRelease(powerInfo);
    NSInteger batteryMode = [_preferences integerForKey:@"batteryMode"];
    BOOL economical = (battery && batteryMode == 1) || NSProcessInfo.processInfo.lowPowerModeEnabled;
    NSTimeInterval interval = 1.0 / [[_preferences appearanceForSaver:NO][@"fps"] doubleValue];
    if (economical) interval = MAX(interval, 0.25);
    BOOL batteryPaused = battery && batteryMode == 2;
    if (_timer && fabs(_timer.timeInterval - interval) > 1e-6) { [_timer invalidate]; _timer = nil; }
    BOOL animate = visible && !_paused && !batteryPaused && [_preferences boolForKey:@"enabled"] && _sessionActive && _systemAwake && _displaysAwake &&
                   !_screenLocked && !_protectedDataUnavailable;
    if (!animate) {
        [_timer invalidate];
        _timer = nil;
        _lastTime = 0;
        for (NSWindow *window in _windows.allValues) [(MWRainView *)window.contentView resetClock];
    } else if (!_timer) {
        _lastTime = NSProcessInfo.processInfo.systemUptime;
        _nextGeometryCheck = _lastTime + 2.0;
        __weak MWController *weakSelf = self;
        _timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
            (void)timer;
            [weakSelf tick];
        }];
        _timer.tolerance = 0.02;
        [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    }
}
- (void)tick {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    NSTimeInterval elapsed = now - _lastTime;
    _lastTime = now;
    // Auto-hide preferences do not always send a screen notification. Recheck
    // geometry infrequently while the animation is already awake.
    if (now >= _nextGeometryCheck) {
        _nextGeometryCheck = now + 2.0;
        [self reconcileScreens:[self screenDescriptions]];
    }
    for (NSWindow *window in _windows.allValues) {
        if (window.occlusionState & NSWindowOcclusionStateVisible) {
            [(MWRainView *)window.contentView advanceBy:elapsed];
        }
    }
}
- (void)stop {
    _stopping = YES;
    [_timer invalidate];
    _timer = nil;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
    for (NSWindow *window in _windows.allValues) [window close];
    [_windows removeAllObjects];
    if (_statusItem) [NSStatusBar.systemStatusBar removeStatusItem:_statusItem];
    _statusItem = nil;
    if (_powerNotifications) {
        CFRunLoopSourceInvalidate(_powerNotifications); CFRelease(_powerNotifications); _powerNotifications = NULL;
    }
}
- (void)applyPreferences {
    if (_stopping) return;
    for (NSWindow *window in _windows.allValues) {
        [(MWRainView *)window.contentView setAppearance:[_preferences appearanceForSaver:NO]];
    }
    [self reconcileScreens:[self screenDescriptions]];
    if (!self.smokeTest) [self updateLoginAgent];
    [self menuNeedsUpdate:_statusItem.menu];
}
- (void)updateLoginAgent {
    NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/local.matrixwallpaper.plist"];
    NSMutableDictionary *agent = [[NSDictionary dictionaryWithContentsOfFile:path] mutableCopy];
    if (!agent) return;
    BOOL enabled = [_preferences boolForKey:@"launchAtLogin"];
    if ([agent[@"RunAtLoad"] boolValue] == enabled && [agent[@"KeepAlive"] boolValue] == enabled) return;
    agent[@"RunAtLoad"] = @(enabled); agent[@"KeepAlive"] = @(enabled);
    NSError *error;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:agent format:NSPropertyListXMLFormat_v1_0 options:0 error:&error];
    if (!data || ![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
        os_log_error(OS_LOG_DEFAULT, "Cannot update login agent: %{public}@", error);
    }
}
- (void)createStatusMenu {
    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _statusItem.button.title = @"01";
    _statusItem.button.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightSemibold];
    _statusItem.button.toolTip = L(@"Matrix — wallpaper and screen saver");
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Matrix"];
    menu.delegate = self;
    for (NSArray *entry in @[
        @[@"Settings…", @"showSettings:", @"settings"],
        @[@"Pause", @"togglePause:", @"pause"],
        @[@"Wallpaper enabled", @"toggleEnabled:", @"enabled"],
        @[@"macOS Screen Saver Settings…", @"openSaverSettings:", @"saver"]
    ]) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:L(entry[0]) action:NSSelectorFromString(entry[1]) keyEquivalent:@""];
        item.target = self; item.identifier = entry[2]; item.representedObject = entry[0]; [menu addItem:item];
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:L(@"Quit") action:@selector(quit:) keyEquivalent:@""];
    quit.representedObject = @"Quit"; quit.target = self; [menu addItem:quit]; _statusItem.menu = menu;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    _statusItem.button.toolTip = L(@"Matrix — wallpaper and screen saver");
    for (NSMenuItem *item in menu.itemArray) {
        if (item.representedObject) item.title = L(item.representedObject);
        if ([item.identifier isEqual:@"pause"]) item.title = _paused ? L(@"Resume") : L(@"Pause");
        if ([item.identifier isEqual:@"enabled"]) item.state = [_preferences boolForKey:@"enabled"] ? NSControlStateValueOn : NSControlStateValueOff;
    }
}
- (void)showSettings:(id)sender {
    if (!_settings) _settings = [[MWSettingsController alloc] initForScreenSaverSheet:NO];
    if (@available(macOS 14.0, *)) [NSApp activate];
    else [NSApp activateIgnoringOtherApps:YES];
    [_settings showWindow:sender];
}
- (void)togglePause:(id)sender { (void)sender; _paused = !_paused; [self updateTimer]; }
- (void)toggleEnabled:(id)sender {
    (void)sender; [_preferences setValue:@(![_preferences boolForKey:@"enabled"]) forSetting:@"enabled"];
}
- (void)openSaverSettings:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"]];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)visible {
    (void)application; (void)visible; [self showSettings:nil]; return NO;
}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)application { (void)application; return NO; }
- (void)quit:(id)sender {
    (void)sender;
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:@"/bin/launchctl"];
    task.arguments = @[@"bootout", [NSString stringWithFormat:@"gui/%u/local.matrixwallpaper", getuid()]];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    NSError *error; [task launchAndReturnError:&error];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ [NSApp terminate:nil]; });
}
- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self stop];
}
- (void)dealloc {
    [_timer invalidate];
    if (_powerNotifications) { CFRunLoopSourceInvalidate(_powerNotifications); CFRelease(_powerNotifications); }
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSDistributedNotificationCenter.defaultCenter removeObserver:self];
}
@end

#ifndef MATRIX_WALLPAPER_TESTING
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        if (MWHandleInstallation(NSProcessInfo.processInfo.arguments)) return EXIT_SUCCESS;
        // LSUIElement may already have selected Accessory. AppKit can return
        // NO when asked to set the policy it already has.
        if (app.activationPolicy != NSApplicationActivationPolicyAccessory &&
            ![app setActivationPolicy:NSApplicationActivationPolicyAccessory]) {
            os_log_error(OS_LOG_DEFAULT, "Cannot set accessory activation policy");
            return EXIT_FAILURE;
        }
        __attribute__((objc_precise_lifetime)) MWController *controller = [MWController new];
        BOOL agent = NO;
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--agent")) agent = YES;
            if (!strcmp(argv[i], "--smoke-test")) controller.smokeTest = YES;
        }
        controller.showSettingsOnLaunch = !agent;
        app.delegate = controller;
        [app run];
    }
    return EXIT_SUCCESS;
}
#endif
