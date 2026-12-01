#define MATRIX_WALLPAPER_TESTING 1
#import "../MatrixWallpaper.m"

static void Check(BOOL condition, NSString *message) {
    if (!condition) {
        fprintf(stderr, "FAIL: %s\n", message.UTF8String);
        abort();
    }
}
@interface MWPreferences (TransportTests)
- (void)externalChange:(NSNotification *)notification;
@end
static void DeliverSnapshot(MWPreferences *preferences, NSDictionary *configuration) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:configuration
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    NSString *snapshot = [@"mw1:" stringByAppendingString:[data base64EncodedStringWithOptions:0]];
    [preferences externalChange:[NSNotification notificationWithName:@"test" object:snapshot]];
}

@interface MWRainView (Tests)
- (NSUInteger)testColumns;
- (uint64_t)testTicks;
@end
@implementation MWRainView (Tests)
- (NSUInteger)testColumns { return _rain.columns; }
- (uint64_t)testTicks { return _rain.ticks; }
@end

@interface MWController (Tests)
- (NSDictionary *)testWindows;
- (NSTimer *)testTimer;
- (void)testSetWindow:(MWDesktopWindow *)window;
@end
@implementation MWController (Tests)
- (NSDictionary *)testWindows { return _windows; }
- (NSTimer *)testTimer { return _timer; }
- (void)testSetWindow:(MWDesktopWindow *)window { _windows[@1] = window; }
@end

// Mock visibility only: tests must also work when the user's desktop is covered.
@interface MWVisibleTestWindow : MWDesktopWindow
@end
@implementation MWVisibleTestWindow
- (BOOL)isVisible { return YES; }
- (NSWindowOcclusionState)occlusionState { return NSWindowOcclusionStateVisible; }
@end

@interface MWTestController : MWController
@end
@implementation MWTestController
- (NSArray *)screenDescriptions {
    return @[@{@"id": @1, @"frame": [NSValue valueWithRect:NSMakeRect(0, 0, 360, 216)]}];
}
@end

static NSData *Render(MWRainView *view, NSString *previewPath) {
    size_t width = (size_t)view.bounds.size.width, height = (size_t)view.bounds.size.height;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
                                                (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    Check(context != NULL, @"bitmap context");
    CGContextTranslateCTM(context, 0, height);
    CGContextScaleCTM(context, 1, -1);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:YES];
    [view drawRect:view.bounds];
    [NSGraphicsContext restoreGraphicsState];
    NSData *pixels = [NSData dataWithBytes:CGBitmapContextGetData(context)
                                  length:CGBitmapContextGetBytesPerRow(context) * height];
    if (previewPath) {
        CGImageRef image = CGBitmapContextCreateImage(context);
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        Check([png writeToFile:previewPath atomically:YES], @"write render preview");
        CGImageRelease(image);
    }
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return pixels;
}

static void CheckViewClipping(MWRainView *view) {
    size_t width = (size_t)view.bounds.size.width + 40, height = (size_t)view.bounds.size.height + 40;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
        (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGContextSetRGBFillColor(context, .25, 0, 0, 1);
    CGContextFillRect(context, CGRectMake(0, 0, width, height));
    CGContextTranslateCTM(context, 20, height - 20); CGContextScaleCTM(context, 1, -1);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:YES];
    [view drawRect:NSInsetRect(view.bounds, -20, -20)];
    [NSGraphicsContext restoreGraphicsState];
    const uint8_t *bytes = CGBitmapContextGetData(context);
    Check(bytes[0] > 32, @"preview drawing preserves adjacent controls outside its bounds");
    CGContextRelease(context); CGColorSpaceRelease(space);
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSRect desktop = MWDesktopFrame(NSMakeRect(0, 0, 3440, 1440),
                                        NSMakeRect(0, 0, 3440, 1410));
        Check(NSEqualRects(desktop, NSMakeRect(0, 0, 3440, 1410)), @"menu inset preserves bottom edge");
        desktop = MWDesktopFrame(NSMakeRect(830, -1117, 1728, 1117),
                                  NSMakeRect(830, -1034, 1728, 1002));
        Check(NSEqualRects(desktop, NSMakeRect(830, -1117, 1728, 1085)),
              @"secondary display excludes menu, keeps area behind Dock");
        desktop = MWDesktopFrame(NSMakeRect(-1080, 20, 1080, 1920),
                                  NSMakeRect(-1000, 20, 1000, 1920));
        Check(NSEqualRects(desktop, NSMakeRect(-1080, 20, 1080, 1920)),
              @"portrait display, negative origin and side Dock");

        NSString *domain = [NSString stringWithFormat:@"local.matrixwallpaper.tests.%u", getpid()];
        NSUserDefaults *testDefaults = [[NSUserDefaults alloc] initWithSuiteName:domain];
        [testDefaults removePersistentDomainForName:domain];
        MWPreferences *preferences = [[MWPreferences alloc] initWithDefaults:testDefaults];
        Check([preferences boolForKey:@"enabled"] && [preferences boolForKey:@"saverUsesWallpaper"], @"safe default preferences");
        [preferences setAppearance:@{@"fontSize": @999, @"speed": @(NAN), @"density": @-2,
            @"color": @[@-1, @2, @"invalid"]} forSaver:NO];
        NSDictionary *validated = [preferences appearanceForSaver:NO];
        Check([validated[@"fontSize"] doubleValue] == 36 && [validated[@"density"] doubleValue] == .15 &&
              [validated[@"speed"] doubleValue] == 1, @"invalid settings are clamped or replaced");
        Check([[validated[@"color"] firstObject] doubleValue] == 0, @"color validation");
        Check([[preferences appearanceForSaver:YES] isEqual:validated], @"saver inherits wallpaper appearance");
        [preferences setValue:@NO forSetting:@"saverUsesWallpaper"];
        [preferences setAppearance:@{@"fontSize": @24} forSaver:YES];
        [preferences setAppearance:MWDefaultAppearance() forSaver:NO];
        Check([[preferences appearanceForSaver:YES][@"fontSize"] doubleValue] == 24, @"separate saver appearance");
        [preferences setValue:@YES forSetting:@"saverUsesWallpaper"];
        [preferences setValue:@NO forSetting:@"saverUsesWallpaper"];
        Check([[preferences appearanceForSaver:YES][@"fontSize"] doubleValue] == 24, @"link toggle preserves custom saver profile");
        MWPreferences *reread = [[MWPreferences alloc] initWithDefaults:testDefaults];
        Check([[reread appearanceForSaver:YES][@"fontSize"] doubleValue] == 24, @"settings survive a new preferences instance");
        MWSettingsController *panel = [[MWSettingsController alloc] initForScreenSaverSheet:NO preferences:preferences];
        NSSlider *sizeSlider;
        for (NSView *control in panel.window.contentView.subviews) {
            if ([control.accessibilityIdentifier isEqual:@"matrix.fontSize"]) sizeSlider = (NSSlider *)control;
        }
        Check(sizeSlider != nil, @"settings UI exposes font size control");
        sizeSlider.doubleValue = 22;
        [NSApp sendAction:sizeSlider.action to:sizeSlider.target from:sizeSlider];
        Check([[preferences appearanceForSaver:NO][@"fontSize"] doubleValue] == 22, @"UI control persists changes");
        DeliverSnapshot(preferences, @{@"modified": @(NSDate.date.timeIntervalSince1970 + 1),
            @"wallpaper": @{@"fontSize": @26}});
        Check([[preferences appearanceForSaver:NO][@"fontSize"] doubleValue] == 26, @"cross-process snapshot updates appearance");
        DeliverSnapshot(preferences, @{@"modified": @0, @"wallpaper": @{@"fontSize": @12}});
        Check([[preferences appearanceForSaver:NO][@"fontSize"] doubleValue] == 26, @"stale snapshot cannot overwrite newer preferences");
        [preferences externalChange:[NSNotification notificationWithName:@"test" object:@"mw1:invalid"]];
        Check([[preferences appearanceForSaver:NO][@"fontSize"] doubleValue] == 26, @"malformed snapshot is ignored");
        [panel close]; panel = nil;
        [testDefaults removePersistentDomainForName:domain]; [testDefaults synchronize];

        Check([MWLocalized(@"Brightness", @"en") isEqual:@"Brightness"] &&
              [MWLocalized(@"Brightness", @"ru") isEqual:@"Яркость"], @"English and Russian resources resolve");
        [preferences setValue:@"ru" forSetting:@"language"];
        Check([[preferences stringForKey:@"language"] isEqual:@"ru"], @"language preference persists");
        MWSettingsController *localizedPanel = [[MWSettingsController alloc] initForScreenSaverSheet:NO preferences:preferences];
        Check([localizedPanel.window.title isEqual:@"Настройки матрицы"], @"settings window opens in Russian");
        [preferences setValue:@"en" forSetting:@"language"];
        Check([localizedPanel.window.title isEqual:@"Matrix Settings"], @"settings window changes to English immediately");
        [localizedPanel close]; localizedPanel = nil;
        [preferences setValue:@"unsupported" forSetting:@"language"];
        Check([[preferences stringForKey:@"language"] isEqual:@"system"], @"unsupported language falls back to system");

        NSString *directory = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *sharedURL = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"Shared.plist"]];
        NSURL *cacheURL = [NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"Host/Cache.plist"]];
        MWPreferences *standalone = [[MWPreferences alloc] initWithDefaults:testDefaults
            sharedURL:sharedURL cacheURL:cacheURL canWriteShared:NO];
        [standalone setValue:@NO forSetting:@"saverUsesWallpaper"];
        [standalone setAppearance:@{@"fontSize": @20} forSaver:YES];
        standalone = nil;
        MWPreferences *restarted = [[MWPreferences alloc] initWithDefaults:testDefaults
            sharedURL:sharedURL cacheURL:cacheURL canWriteShared:NO];
        Check([[restarted appearanceForSaver:YES][@"fontSize"] doubleValue] == 20,
              @"standalone saver preferences survive host restart without wallpaper app");
        MWPreferences *writer = [[MWPreferences alloc] initWithDefaults:testDefaults
            sharedURL:sharedURL cacheURL:nil canWriteShared:YES];
        NSDictionary *cached = [NSDictionary dictionaryWithContentsOfURL:cacheURL];
        DeliverSnapshot(writer, cached);
        Check([[[NSDictionary dictionaryWithContentsOfURL:sharedURL] valueForKeyPath:@"saver.fontSize"] doubleValue] == 20,
              @"restarted wallpaper app persists the newest sandbox snapshot");
        [NSFileManager.defaultManager removeItemAtPath:directory error:nil];
        [testDefaults removePersistentDomainForName:domain]; [testDefaults synchronize];

        MWRain a = {.randomState = 12345}, b = {.randomState = 12345};
        MWResizeRain(&a, NSMakeSize(720, 432));
        MWResizeRain(&b, NSMakeSize(720, 432));
        for (int i = 0; i < 10; i++) MWAdvanceRain(&a, 0.12);
        for (int i = 0; i < 20; i++) MWAdvanceRain(&b, 0.06);
        Check(a.ticks == 10 && b.ticks == 10, @"elapsed time controls simulation steps");
        Check(!memcmp(a.heads, b.heads, a.columns * sizeof(NSInteger)) &&
              !memcmp(a.symbols, b.symbols, a.columns * a.rows), @"timer partition does not change simulation");
        for (int i = 0; i < 3000; i++) {
            MWAdvanceRain(&a, 0.12);
            for (NSUInteger x = 0; x < a.columns; x++) {
                Check(a.heads[x] >= -8 && a.heads[x] < (NSInteger)a.rows, @"restart bounds");
                for (NSUInteger y = 0; y < a.rows; y++) {
                    Check(a.symbols[y * a.columns + x] <= MWEmpty, @"binary symbol bounds");
                }
            }
        }
        uint64_t before = a.ticks;
        MWAdvanceRain(&a, 3600);
        Check(a.ticks - before <= 5, @"wake does not trigger an hour of catch-up");
        Check(!MWAdvanceRain(&a, NAN) && !MWAdvanceRain(&a, -1), @"invalid elapsed time ignored");
        for (int i = 0; i < 100; i++) {
            MWResizeRain(&a, NSMakeSize(i % 2 ? 432 : 720, i % 2 ? 720 : 432));
            MWAdvanceRain(&a, 0.12);
            MWResizeRain(&a, NSZeroSize);
            Check(!a.heads && !a.symbols, @"zero-size view releases model buffers");
        }
        MWDestroyRain(&a);
        MWDestroyRain(&b);

        MWRainView *view = [[MWRainView alloc] initWithFrame:NSMakeRect(0, 0, 720, 432)];
        [view advanceBy:0.24];
        uint64_t tick = view.testTicks;
        NSString *preview = argc > 1 ? [NSString stringWithUTF8String:argv[1]] : nil;
        NSData *first = Render(view, preview), *second = Render(view, nil);
        CheckViewClipping(view);
        Check([first isEqual:second] && view.testTicks == tick, @"redrawing preserves animation state and pixels");
        const uint8_t *pixels = first.bytes;
        NSUInteger greenPixels = 0;
        for (NSUInteger i = 0; i + 3 < first.length; i += 4) if (pixels[i + 1] > 32) greenPixels++;
        Check(greenPixels > 100, @"renderer produces visible glyphs");
        [view setFrameSize:NSMakeSize(360, 432)];
        Check(view.testColumns == 20, @"view resize updates grid");

        MWController *controller = [MWController new];
        __weak NSWindow *removedWindow;
        __weak NSView *removedView;
        @autoreleasepool {
            NSDictionary *screen = @{@"id": @1, @"frame": [NSValue valueWithRect:NSMakeRect(0, 0, 360, 216)]};
            [controller reconcileScreens:@[screen]];
            NSWindow *window = controller.testWindows[@1];
            Check(window.ignoresMouseEvents && !window.canBecomeKeyWindow, @"desktop window cannot take input");
            Check(window.level > CGWindowLevelForKey(kCGDesktopWindowLevelKey) &&
                  window.level < CGWindowLevelForKey(kCGDesktopIconWindowLevelKey), @"window stays between wallpaper and icons");
            Check((window.collectionBehavior & NSWindowCollectionBehaviorCanJoinAllSpaces) &&
                  (window.collectionBehavior & NSWindowCollectionBehaviorStationary), @"desktop Spaces behavior");
            removedWindow = window;
            removedView = window.contentView;
            for (int i = 0; i < 50; i++) {
                NSRect frame = NSMakeRect(-432, 0, i % 2 ? 432 : 360, i % 2 ? 720 : 216);
                [controller reconcileScreens:@[@{@"id": @1, @"frame": [NSValue valueWithRect:frame]},
                    @{@"id": @2, @"frame": [NSValue valueWithRect:NSMakeRect(0, 0, 360, 216)]}]];
                Check(controller.testWindows.count == 2 && controller.testWindows[@1] == window,
                      @"hotplug reuses existing window and adds one display");
                [controller reconcileScreens:@[screen]];
                Check(controller.testWindows.count == 1, @"unplug removes obsolete window");
            }
            [controller reconcileScreens:@[]];
        }
        Check(!removedWindow && !removedView, @"unplug releases window and view");
        [controller stop];

        MWTestController *sessions = [MWTestController new];
        MWVisibleTestWindow *visibleWindow = [[MWVisibleTestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 360, 216)
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        visibleWindow.releasedWhenClosed = NO;
        visibleWindow.contentView = [[MWRainView alloc] initWithFrame:NSMakeRect(0, 0, 360, 216)];
        [sessions testSetWindow:visibleWindow];
        [sessions updateTimer];
        Check(sessions.testTimer.valid, @"visible desktop starts timer");
        for (NSArray<NSString *> *pair in @[
            @[@"com.apple.screenIsLocked", @"com.apple.screenIsUnlocked"],
            @[NSApplicationProtectedDataWillBecomeUnavailableNotification, NSApplicationProtectedDataDidBecomeAvailableNotification],
            @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification],
            @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification],
            @[NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification]
        ]) {
            [sessions handleEvent:[NSNotification notificationWithName:pair[0] object:nil]];
            Check(!sessions.testTimer, @"sleep/lock/session event stops timer");
            [sessions handleEvent:[NSNotification notificationWithName:pair[1] object:nil]];
            Check(sessions.testTimer.valid, @"wake/unlock/session event resumes timer");
        }
        [sessions handleEvent:[NSNotification notificationWithName:@"com.apple.screenIsLocked" object:nil]];
        [sessions handleEvent:[NSNotification notificationWithName:NSWorkspaceScreensDidWakeNotification object:nil]];
        Check(!sessions.testTimer, @"display wake cannot override screen lock");
        [sessions handleEvent:[NSNotification notificationWithName:NSApplicationProtectedDataWillBecomeUnavailableNotification object:nil]];
        [sessions handleEvent:[NSNotification notificationWithName:NSApplicationProtectedDataDidBecomeAvailableNotification object:nil]];
        Check(!sessions.testTimer, @"protected data availability cannot override screen lock");
        __weak MWController *releasedController = sessions;
        [sessions stop];
        sessions = nil;
        Check(!releasedController, @"timer does not retain controller");
        puts("PASS: preferences validation/persistence/inheritance, settings UI, geometry, elapsed time, drawing, hotplug ownership, pause/resume");
    }
    return EXIT_SUCCESS;
}
