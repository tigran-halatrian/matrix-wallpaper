#import "MatrixInstaller.h"

static void Check(BOOL condition, NSString *message) {
    if (!condition) { fprintf(stderr, "FAIL: %s\n", message.UTF8String); abort(); }
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        Check(argc == 3, @"app and saver arguments");
        NSURL *app = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        NSURL *saver = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        NSURL *home = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"Matrix installer test ' " stringByAppendingString:NSUUID.UUID.UUIDString]] isDirectory:YES];
        NSFileManager *files = NSFileManager.defaultManager;
        NSError *error;
        @try {
            Check(MWInstallForUser(app, saver, home, NO, &error), error.localizedDescription ?: @"fresh install");
            NSURL *installed = [home URLByAppendingPathComponent:@"Applications/MatrixWallpaper.app"];
            NSURL *installedSaver = [home URLByAppendingPathComponent:@"Library/Screen Savers/Matrix.saver"];
            NSURL *agent = [home URLByAppendingPathComponent:@"Library/LaunchAgents/local.matrixwallpaper.plist"];
            NSMutableDictionary *config = [[NSDictionary dictionaryWithContentsOfURL:agent] mutableCopy];
            Check([config[@"Label"] isEqual:@"local.matrixwallpaper"], @"login agent label");
            Check([config[@"ProgramArguments"][0] isEqual:[installed URLByAppendingPathComponent:@"Contents/MacOS/MatrixWallpaper"].path], @"paths with spaces and apostrophes survive installation");
            Check([files fileExistsAtPath:installedSaver.path], @"screen saver is installed");
            config[@"RunAtLoad"] = @NO; config[@"KeepAlive"] = @NO;
            Check([config writeToURL:agent atomically:YES], @"save login preference");
            NSURL *settings = [home URLByAppendingPathComponent:@"Library/Application Support/MatrixWallpaper/Settings.plist"];
            NSData *original = [@"settings must be preserved" dataUsingEncoding:NSUTF8StringEncoding];
            Check([original writeToURL:settings atomically:YES], @"save existing preferences");
            Check(MWInstallForUser(app, saver, home, NO, &error), error.localizedDescription ?: @"upgrade");
            Check(![[NSDictionary dictionaryWithContentsOfURL:agent][@"RunAtLoad"] boolValue], @"upgrade preserves disabled login startup");
            Check([[NSData dataWithContentsOfURL:settings] isEqual:original], @"upgrade preserves preferences");
            NSURL *marker = [installed URLByAppendingPathComponent:@"previous-install-marker"];
            Check([original writeToURL:marker atomically:YES], @"create rollback marker");
            NSData *previousAgent = [NSData dataWithContentsOfURL:agent];
            setenv("MW_INSTALLER_FAIL_COMMIT", "1", 1);
            Check(!MWInstallForUser(app, saver, home, NO, &error), @"commit failure is reported");
            unsetenv("MW_INSTALLER_FAIL_COMMIT");
            Check([[NSData dataWithContentsOfURL:marker] isEqual:original], @"failed upgrade restores the previous app");
            Check([[NSData dataWithContentsOfURL:agent] isEqual:previousAgent], @"failed upgrade preserves the previous agent");
            Check([[NSData dataWithContentsOfURL:settings] isEqual:original], @"failed upgrade preserves preferences");
            Check(!MWInstallForUser(home, saver, home, NO, &error), @"invalid payload rejected");
            Check([files fileExistsAtPath:marker.path], @"invalid payload cannot modify installed files");
            puts("PASS: native installer fresh install, upgrade, paths, preference preservation and rollback");
        } @finally {
            unsetenv("MW_INSTALLER_FAIL_COMMIT"); [files removeItemAtURL:home error:nil];
        }
    }
    return EXIT_SUCCESS;
}
