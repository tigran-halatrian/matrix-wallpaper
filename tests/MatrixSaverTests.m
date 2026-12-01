#import <Cocoa/Cocoa.h>
#import <ScreenSaver/ScreenSaver.h>
#import "MatrixSettings.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); abort(); }
}
static NSData *Snapshot(NSView *view, NSString *path) {
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    NSData *image = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (path) Check([image writeToFile:path atomically:YES], @"write saver preview");
    return image;
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Check(argc >= 2, @"saver bundle argument");
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
        NSBundle *bundle = [NSBundle bundleWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSError *error;
        Check([bundle loadAndReturnError:&error], error.description ?: @"load saver bundle");
        Class cls = bundle.principalClass;
        Check([cls isSubclassOfClass:ScreenSaverView.class], @"screen saver principal class");
        __weak NSView *released;
        @autoreleasepool {
            ScreenSaverView *view = [[cls alloc] initWithFrame:NSMakeRect(0, 0, 720, 432) isPreview:YES];
            released = view;
            NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskBorderless
                backing:NSBackingStoreBuffered defer:NO];
            window.releasedWhenClosed = NO;
            window.contentView = view;
            Check(view.hasConfigureSheet, @"native saver configuration sheet is available");
            NSWindow *sheet = view.configureSheet;
            Check(sheet != nil && sheet.contentView.subviews.count >= 20, @"configuration controls exist");
            MWSettingsController *settings = (MWSettingsController *)sheet.windowController;
            [settings finishSheet:nil];
            [view startAnimation];
            [NSThread sleepForTimeInterval:0.15]; [view animateOneFrame];
            NSData *first = Snapshot(view, argc > 2 ? [NSString stringWithUTF8String:argv[2]] : nil);
            [NSThread sleepForTimeInterval:0.15]; [view animateOneFrame];
            Check(![first isEqual:Snapshot(view, nil)], @"saver frames animate");
            [view setFrameSize:NSMakeSize(432, 720)];
            Check(NSEqualSizes(view.subviews.firstObject.frame.size, view.bounds.size), @"saver renderer follows display size");
            [view stopAnimation];
            [window close]; window.contentView = nil;
        }
        Check(!released, @"screen saver and its controls are released after closing");
        puts("PASS: signed saver loads, native settings sheet, animation, resize, ownership");
    }
    return EXIT_SUCCESS;
}
