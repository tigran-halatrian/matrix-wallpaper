#import "MatrixInstaller.h"
#include <unistd.h>

static NSString *MWInstallText(NSString *english, NSString *russian) {
    return [NSLocale.preferredLanguages.firstObject hasPrefix:@"ru"] ? russian : english;
}
static BOOL MWInstallError(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"MatrixInstaller" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}
static int MWInstallRun(NSString *program, NSArray<NSString *> *arguments, NSString **output) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:program]; task.arguments = arguments;
    NSPipe *pipe = NSPipe.pipe; task.standardOutput = pipe; task.standardError = pipe;
    NSError *error;
    if (![task launchAndReturnError:&error]) { if (output) *output = error.localizedDescription; return -1; }
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (output) *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return task.terminationStatus;
}
static BOOL MWInstallOwned(NSURL *url, NSString *identifier) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:
        [url URLByAppendingPathComponent:@"Contents/Info.plist"]];
    return [info[@"CFBundleIdentifier"] isEqual:identifier];
}
static BOOL MWInstallDirectory(NSURL *url, NSError **error) {
    return [NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:error];
}
static BOOL MWInstallReplace(NSURL *staged, NSURL *target, NSURL *previous,
                             NSMutableArray *changes, NSError **error) {
    NSFileManager *files = NSFileManager.defaultManager;
    BOOL exists = [files fileExistsAtPath:target.path];
    if (exists && ![files moveItemAtURL:target toURL:previous error:error]) return NO;
    [changes addObject:@{@"target":target, @"previous":exists ? (id)previous : NSNull.null}];
    return [files moveItemAtURL:staged toURL:target error:error];
}
static BOOL MWInstallStopApp(NSURL *target, NSError **error) {
    NSURL *executable = [target URLByAppendingPathComponent:@"Contents/MacOS/MatrixWallpaper"];
    for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.matrixwallpaper"]) {
        if (app.processIdentifier == getpid()) continue;
        if (![app.executableURL.URLByResolvingSymlinksInPath isEqual:executable.URLByResolvingSymlinksInPath]) continue;
        [app terminate];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:8];
        while (!app.terminated && deadline.timeIntervalSinceNow > 0) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
        }
        if (!app.terminated) return MWInstallError(error, MWInstallText(@"Quit MatrixWallpaper, then try installing again.",
            @"Завершите работу MatrixWallpaper и повторите установку."));
    }
    return YES;
}
BOOL MWInstallForUser(NSURL *application, NSURL *saver, NSURL *home,
                      BOOL manageServices, NSError **error) {
    NSFileManager *files = NSFileManager.defaultManager;
    if (!MWInstallOwned(application, @"local.matrixwallpaper") || !MWInstallOwned(saver, @"local.matrixscreensaver"))
        return MWInstallError(error, @"The application or screen-saver payload is invalid.");
    for (NSURL *payload in @[application, saver]) {
        NSString *diagnostic;
        if (MWInstallRun(@"/usr/bin/codesign", @[@"--verify", @"--strict", @"--deep", payload.path], &diagnostic) != 0)
            return MWInstallError(error, diagnostic ?: @"Payload signature verification failed.");
    }
    NSURL *applications = [home URLByAppendingPathComponent:@"Applications" isDirectory:YES];
    NSURL *savers = [home URLByAppendingPathComponent:@"Library/Screen Savers" isDirectory:YES];
    NSURL *agents = [home URLByAppendingPathComponent:@"Library/LaunchAgents" isDirectory:YES];
    NSURL *targetApp = [applications URLByAppendingPathComponent:@"MatrixWallpaper.app"];
    NSURL *targetSaver = [savers URLByAppendingPathComponent:@"Matrix.saver"];
    NSURL *agent = [agents URLByAppendingPathComponent:@"local.matrixwallpaper.plist"];
    for (NSArray *pair in @[@[targetApp,@"local.matrixwallpaper"], @[targetSaver,@"local.matrixscreensaver"]]) {
        if ([files fileExistsAtPath:[pair[0] path]] && !MWInstallOwned(pair[0], pair[1]))
            return MWInstallError(error, @"An unrelated app occupies the installation path. Move it before installing.");
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSURL *backup = [home URLByAppendingPathComponent:[@"Library/Application Support/MatrixWallpaper/Backups/install-" stringByAppendingString:identifier]];
    for (NSURL *directory in @[applications, savers, agents, backup]) if (!MWInstallDirectory(directory, error)) return NO;
    for (NSURL *existing in @[targetApp, targetSaver, agent]) {
        if ([files fileExistsAtPath:existing.path] &&
            ![files copyItemAtURL:existing toURL:[backup URLByAppendingPathComponent:existing.lastPathComponent] error:error]) return NO;
    }
    NSData *previousAgent = [NSData dataWithContentsOfURL:agent];
    NSDictionary *previousConfig = previousAgent ? [NSPropertyListSerialization propertyListWithData:previousAgent options:0 format:nil error:nil] : nil;
    BOOL autoStart = previousConfig[@"RunAtLoad"] ? [previousConfig[@"RunAtLoad"] boolValue] : YES;
    NSDictionary *config = @{@"Label":@"local.matrixwallpaper", @"ProgramArguments":@[
        [targetApp URLByAppendingPathComponent:@"Contents/MacOS/MatrixWallpaper"].path, @"--agent"],
        @"RunAtLoad":@(autoStart), @"KeepAlive":@(autoStart), @"LimitLoadToSessionType":@"Aqua", @"ThrottleInterval":@30};
    NSData *newAgent = [NSPropertyListSerialization dataWithPropertyList:config format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if (!newAgent) return NO;
    NSURL *appStage = [applications URLByAppendingPathComponent:[@".Matrix-" stringByAppendingString:identifier]];
    NSURL *saverStage = [savers URLByAppendingPathComponent:[@".Matrix-" stringByAppendingString:identifier]];
    NSMutableArray *changes = [NSMutableArray array];
    NSString *domain = [NSString stringWithFormat:@"gui/%u", getuid()];
    NSString *service = [domain stringByAppendingString:@"/local.matrixwallpaper"];
    BOOL loaded = manageServices && MWInstallRun(@"/bin/launchctl", @[@"print", service], NULL) == 0;
    BOOL stopped = NO, agentChanged = NO, success = NO;
    @try {
        if (!MWInstallDirectory(appStage, error) || !MWInstallDirectory(saverStage, error)) return NO;
        NSURL *newApp = [appStage URLByAppendingPathComponent:@"MatrixWallpaper.app"];
        NSURL *newSaver = [saverStage URLByAppendingPathComponent:@"Matrix.saver"];
        if (![files copyItemAtURL:application toURL:newApp error:error] ||
            ![files copyItemAtURL:saver toURL:newSaver error:error]) return NO;
        if (loaded && MWInstallRun(@"/bin/launchctl", @[@"bootout", service], NULL) != 0)
            return MWInstallError(error, @"Could not stop the previous login agent.");
        stopped = YES;
        if (manageServices && !MWInstallStopApp(targetApp, error)) return NO;
        if (!MWInstallReplace(newApp, targetApp, [appStage URLByAppendingPathComponent:@"Previous.app"], changes, error)) return NO;
#ifdef MATRIX_INSTALLER_TESTING
        if (getenv("MW_INSTALLER_FAIL_COMMIT")) return MWInstallError(error, @"Simulated commit failure");
#endif
        if (!MWInstallReplace(newSaver, targetSaver, [saverStage URLByAppendingPathComponent:@"Previous.saver"], changes, error)) return NO;
        if (![newAgent writeToURL:agent options:NSDataWritingAtomic error:error]) return NO;
        agentChanged = YES;
        if (manageServices) {
            NSString *diagnostic;
            if (MWInstallRun(@"/bin/launchctl", @[@"bootstrap", domain, agent.path], &diagnostic) != 0)
                return MWInstallError(error, diagnostic ?: @"Could not load the login agent.");
            if (!autoStart) MWInstallRun(@"/bin/launchctl", @[@"kickstart", service], NULL);
        }
        success = YES;
    } @finally {
        if (!success && stopped) {
            if (manageServices) MWInstallRun(@"/bin/launchctl", @[@"bootout", service], NULL);
            for (NSDictionary *change in changes.reverseObjectEnumerator) {
                [files removeItemAtURL:change[@"target"] error:nil];
                if (change[@"previous"] != NSNull.null) [files moveItemAtURL:change[@"previous"] toURL:change[@"target"] error:nil];
            }
            if (agentChanged) {
                if (previousAgent) [previousAgent writeToURL:agent options:NSDataWritingAtomic error:nil];
                else [files removeItemAtURL:agent error:nil];
            }
            if (loaded) {
                MWInstallRun(@"/bin/launchctl", @[@"bootstrap", domain, agent.path], NULL);
                if (!autoStart) MWInstallRun(@"/bin/launchctl", @[@"kickstart", service], NULL);
            }
        }
        [files removeItemAtURL:appStage error:nil]; [files removeItemAtURL:saverStage error:nil];
    }
    return success;
}
BOOL MWHandleInstallation(NSArray<NSString *> *arguments) {
    if ([arguments containsObject:@"--agent"] || [arguments containsObject:@"--smoke-test"]) return NO;
    NSBundle *bundle = NSBundle.mainBundle;
    NSURL *payload = [bundle URLForResource:@"Matrix" withExtension:@"saver"];
    if (!payload) return NO; // Development builds can run without an embedded payload.
    NSURL *target = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Applications/MatrixWallpaper.app"]];
    BOOL atTarget = [bundle.bundleURL.URLByResolvingSymlinksInPath isEqual:target.URLByResolvingSymlinksInPath];
    NSString *agentPath = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/local.matrixwallpaper.plist"];
    NSDictionary *saverInfo = [NSDictionary dictionaryWithContentsOfFile:[NSHomeDirectory()
        stringByAppendingPathComponent:@"Library/Screen Savers/Matrix.saver/Contents/Info.plist"]];
    if (atTarget && [NSFileManager.defaultManager fileExistsAtPath:agentPath] &&
        [saverInfo[@"CFBundleVersion"] isEqual:bundle.infoDictionary[@"CFBundleVersion"]]) return NO;
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    if (@available(macOS 14.0, *)) [NSApp activate]; else [NSApp activateIgnoringOtherApps:YES];
    NSAlert *prompt = [NSAlert new];
    prompt.messageText = MWInstallText(@"Install Matrix Wallpaper?", @"Установить Matrix Wallpaper?");
    prompt.informativeText = MWInstallText(@"Installs the app, screen saver and login agent for your user account. Existing settings are kept. No administrator access is required.",
        @"Установит приложение, заставку и агент запуска для вашей учётной записи. Текущие настройки сохранятся. Права администратора не нужны.");
    [prompt addButtonWithTitle:MWInstallText(@"Install", @"Установить")];
    [prompt addButtonWithTitle:MWInstallText(@"Cancel", @"Отмена")];
    if ([prompt runModal] != NSAlertFirstButtonReturn) return YES;
    NSError *error;
    BOOL installed = MWInstallForUser(bundle.bundleURL, payload,
        [NSURL fileURLWithPath:NSHomeDirectory() isDirectory:YES], YES, &error);
    NSAlert *result = [NSAlert new];
    result.messageText = installed ? MWInstallText(@"Matrix is installed", @"Matrix установлен") : MWInstallText(@"Installation failed", @"Не удалось установить");
    result.informativeText = installed ? MWInstallText(@"Use the 01 menu to change settings. Choose Matrix in macOS Screen Saver settings. If macOS blocks the app, approve MatrixWallpaper in System Settings → Privacy & Security → Open Anyway, then open it again.",
        @"Настройки доступны в меню 01. Выберите Matrix в настройках заставки macOS. Если система блокирует приложение, разрешите MatrixWallpaper в Системных настройках → Конфиденциальность и безопасность → Всё равно открыть, затем откройте его снова.") : error.localizedDescription;
    [result addButtonWithTitle:MWInstallText(@"Done", @"Готово")];
    [result runModal];
    return YES;
}
