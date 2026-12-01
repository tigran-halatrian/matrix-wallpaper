#import "MatrixCore.h"
#import <ScreenSaver/ScreenSaver.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <pwd.h>
#include <unistd.h>

NSString * const MWPreferencesChanged = @"MWPreferencesChanged";
NSString * const MWSaverIdentifier = @"local.matrixscreensaver";
static NSString * const MWDistributedChange = @"local.matrixwallpaper.preferences.changed";
static NSString * const MWDistributedRequest = @"local.matrixwallpaper.preferences.request";
static const NSTimeInterval MWStepInterval = 0.12;

NSDictionary *MWDefaultAppearance(void) {
    return @{@"fontSize": @18, @"density": @1, @"speed": @1,
             @"trailFraction": @(1.0/3.0), @"fade": @1, @"brightness": @1,
             @"color": @[@0.05, @0.85, @0.05], @"fps": @(1.0/0.12)};
}
static double MWNumber(id value, double fallback, double minimum, double maximum) {
    if (![value isKindOfClass:NSNumber.class]) return fallback;
    double n = [value doubleValue];
    return isfinite(n) ? fmin(maximum, fmax(minimum, n)) : fallback;
}
NSDictionary *MWValidatedAppearance(id value) {
    NSDictionary *input = [value isKindOfClass:NSDictionary.class] ? value : @{};
    NSMutableDictionary *result = [MWDefaultAppearance() mutableCopy];
    NSDictionary *ranges = @{@"fontSize": @[@10,@36], @"density": @[@0.15,@1],
        @"speed": @[@0.25,@3], @"trailFraction": @[@0.10,@0.65], @"fade": @[@0.4,@2.4],
        @"brightness": @[@0.15,@1], @"fps": @[@4,@30]};
    for (NSString *key in ranges) {
        result[key] = @(MWNumber(input[key], [result[key] doubleValue],
            [ranges[key][0] doubleValue], [ranges[key][1] doubleValue]));
    }
    id color = input[@"color"];
    if ([color isKindOfClass:NSArray.class] && [color count] == 3) {
        result[@"color"] = @[@(MWNumber(color[0], .05, 0, 1)),
                              @(MWNumber(color[1], .85, 0, 1)),
                              @(MWNumber(color[2], .05, 0, 1))];
    }
    return result;
}
static MWAppearance MWAppearanceFromDictionary(NSDictionary *value) {
    NSDictionary *p = MWValidatedAppearance(value);
    return (MWAppearance){.fontSize=[p[@"fontSize"] doubleValue], .density=[p[@"density"] doubleValue],
        .speed=[p[@"speed"] doubleValue], .trailFraction=[p[@"trailFraction"] doubleValue],
        .fade=[p[@"fade"] doubleValue], .brightness=[p[@"brightness"] doubleValue],
        .red=[p[@"color"][0] doubleValue], .green=[p[@"color"][1] doubleValue],
        .blue=[p[@"color"][2] doubleValue], .frameInterval=1.0/[p[@"fps"] doubleValue]};
}

@implementation MWPreferences {
    NSUserDefaults *_defaults;
    NSDictionary *_configuration;
    NSURL *_sharedURL;
    NSURL *_cacheURL;
    BOOL _canWriteShared;
    BOOL _usesDistributedNotifications;
}
+ (instancetype)sharedPreferences {
    static MWPreferences *preferences;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if ([NSProcessInfo.processInfo.environment[@"MW_TEST_MODE"] boolValue]) {
            preferences = [[self alloc] initWithDefaults:[[NSUserDefaults alloc] initWithSuiteName:
                [NSString stringWithFormat:@"local.matrixwallpaper.smoke.%u", getpid()]]];
            return;
        }
        preferences = [[self alloc] initWithDefaults:
            [ScreenSaverDefaults defaultsForModuleWithName:MWSaverIdentifier]];
        preferences->_usesDistributedNotifications = YES;
        struct passwd *account = getpwuid(getuid());
        NSString *home = account && account->pw_dir ? [NSString stringWithUTF8String:account->pw_dir] : NSHomeDirectory();
        preferences->_sharedURL = [NSURL fileURLWithPath:[home stringByAppendingPathComponent:
            @"Library/Application Support/MatrixWallpaper/Settings.plist"]];
        preferences->_canWriteShared = [NSBundle.mainBundle.bundleIdentifier isEqual:@"local.matrixwallpaper"];
        if (![NSHomeDirectory() isEqual:home]) {
            // The legacy host has a writable container but read-only access to
            // the real home. Keep a local copy when the wallpaper app is closed.
            preferences->_cacheURL = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/MatrixWallpaper/SettingsCache.plist"]];
        }
        [preferences reload];
        [preferences persistSharedConfiguration];
        [NSDistributedNotificationCenter.defaultCenter addObserver:preferences
            selector:@selector(externalChange:) name:MWDistributedChange object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        [NSDistributedNotificationCenter.defaultCenter addObserver:preferences
            selector:@selector(snapshotRequested:) name:MWDistributedRequest object:nil
            suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:MWDistributedRequest
            object:nil userInfo:nil deliverImmediately:YES];
        [preferences publishSnapshot];
    });
    return preferences;
}
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults {
    if ((self = [super init])) {
        _defaults = defaults;
        [self reload];
    }
    return self;
}
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults sharedURL:(NSURL *)sharedURL
                       cacheURL:(NSURL *)cacheURL canWriteShared:(BOOL)canWriteShared {
    if ((self = [self initWithDefaults:defaults])) {
        _sharedURL = sharedURL; _cacheURL = cacheURL; _canWriteShared = canWriteShared;
        [self reload];
    }
    return self;
}
- (NSDictionary *)validatedConfiguration:(id)value {
    NSDictionary *input = [value isKindOfClass:NSDictionary.class] ? value : @{};
    NSMutableDictionary *result = [@{@"version": @1,
        @"wallpaper": MWValidatedAppearance(input[@"wallpaper"]),
        @"saver": MWValidatedAppearance(input[@"saver"])} mutableCopy];
    for (NSString *key in @[@"enabled", @"launchAtLogin", @"saverUsesWallpaper", @"primaryOnly", @"saverConfigured"]) {
        BOOL fallback = ![key isEqual:@"primaryOnly"] && ![key isEqual:@"saverConfigured"];
        id item = input[key];
        result[key] = [item isKindOfClass:NSNumber.class] ? @([item boolValue]) : @(fallback);
    }
    NSString *language = input[@"language"];
    result[@"language"] = [@[@"system", @"en", @"ru"] containsObject:language ?: @""] ? language : @"system";
    result[@"modified"] = @(MWNumber(input[@"modified"], 0, 0, 1e12));
    result[@"batteryMode"] = @((NSInteger)MWNumber(input[@"batteryMode"], 1, 0, 2));
    return result;
}
- (void)persistSharedConfiguration {
    NSMutableArray<NSURL *> *destinations = [NSMutableArray array];
    if (_canWriteShared && _sharedURL) [destinations addObject:_sharedURL];
    if (_cacheURL) [destinations addObject:_cacheURL];
    for (NSURL *url in destinations) {
        NSError *error;
        [NSFileManager.defaultManager createDirectoryAtURL:[url URLByDeletingLastPathComponent]
            withIntermediateDirectories:YES attributes:nil error:&error];
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:_configuration
            format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
        if (data) [data writeToURL:url options:NSDataWritingAtomic error:&error];
    }
}
- (void)reload {
    [_defaults synchronize];
    NSDictionary *value = [self validatedConfiguration:[_defaults objectForKey:@"MatrixConfiguration"]];
    NSMutableArray<NSURL *> *sources = [NSMutableArray array];
    if (_sharedURL) [sources addObject:_sharedURL];
    if (_cacheURL) [sources addObject:_cacheURL];
    for (NSURL *url in sources) {
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:nil];
        if ([attributes[NSFileSize] unsignedLongLongValue] <= 65536) {
            NSDictionary *file = [NSDictionary dictionaryWithContentsOfURL:url];
            if (file) {
                NSDictionary *shared = [self validatedConfiguration:file];
                if ([shared[@"modified"] doubleValue] >= [value[@"modified"] doubleValue]) value = shared;
            }
        }
    }
    if ([_configuration[@"modified"] doubleValue] > [value[@"modified"] doubleValue]) value = _configuration;
    BOOL changed = _configuration && ![_configuration isEqual:value];
    _configuration = value;
    if (changed) [NSNotificationCenter.defaultCenter postNotificationName:MWPreferencesChanged object:self];
}
- (void)publishSnapshot {
    if (!_usesDistributedNotifications) return;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:_configuration
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    // Sandboxed screen savers may send a string object, but no userInfo dictionary.
    // The small, validated snapshot keeps each host's defaults in sync too.
    NSString *snapshot = [@"mw1:" stringByAppendingString:[data base64EncodedStringWithOptions:0]];
    [NSDistributedNotificationCenter.defaultCenter postNotificationName:MWDistributedChange
        object:snapshot userInfo:nil deliverImmediately:YES];
}
- (void)snapshotRequested:(NSNotification *)notification {
    (void)notification;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self snapshotRequested:nil]; }); return;
    }
    [self reload]; [self publishSnapshot];
}
- (void)externalChange:(NSNotification *)notification {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self externalChange:notification]; }); return;
    }
    NSString *snapshot = [notification.object isKindOfClass:NSString.class] ? notification.object : nil;
    if (snapshot.length > 4 && snapshot.length < 65536 && [snapshot hasPrefix:@"mw1:"]) {
        NSData *data = [[NSData alloc] initWithBase64EncodedString:[snapshot substringFromIndex:4] options:0];
        id decoded = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
        if ([decoded isKindOfClass:NSDictionary.class]) {
            NSDictionary *value = [self validatedConfiguration:decoded];
            if ([value[@"modified"] doubleValue] >= [_configuration[@"modified"] doubleValue] && ![value isEqual:_configuration]) {
                _configuration = value;
                if (!_cacheURL) { [_defaults setObject:value forKey:@"MatrixConfiguration"]; [_defaults synchronize]; }
                [self persistSharedConfiguration];
                [NSNotificationCenter.defaultCenter postNotificationName:MWPreferencesChanged object:self];
            }
            return;
        }
    }
    [self reload];
}
- (NSDictionary *)appearanceForSaver:(BOOL)saver {
    NSString *key = saver && ![self boolForKey:@"saverUsesWallpaper"] ? @"saver" : @"wallpaper";
    return _configuration[key];
}
- (NSString *)stringForKey:(NSString *)key { return [_configuration[key] isKindOfClass:NSString.class] ? _configuration[key] : nil; }
- (BOOL)boolForKey:(NSString *)key { return [_configuration[key] boolValue]; }
- (NSInteger)integerForKey:(NSString *)key { return [_configuration[key] integerValue]; }
- (void)commit:(NSDictionary *)configuration {
    NSMutableDictionary *next = [[self validatedConfiguration:configuration] mutableCopy];
    next[@"modified"] = @(MAX(NSDate.date.timeIntervalSince1970,
        [_configuration[@"modified"] doubleValue] + .001));
    _configuration = next;
    if (!_cacheURL) { [_defaults setObject:_configuration forKey:@"MatrixConfiguration"]; [_defaults synchronize]; }
    [NSNotificationCenter.defaultCenter postNotificationName:MWPreferencesChanged object:self];
    [self persistSharedConfiguration];
    if (_sharedURL) [self publishSnapshot];
}
- (void)setAppearance:(NSDictionary *)appearance forSaver:(BOOL)saver {
    // Reload first to preserve edits from the other process or configuration sheet.
    [self reload];
    NSMutableDictionary *configuration = [_configuration mutableCopy];
    configuration[saver ? @"saver" : @"wallpaper"] = MWValidatedAppearance(appearance);
    if (saver) configuration[@"saverConfigured"] = @YES;
    [self commit:configuration];
}
- (void)setValue:(id)value forSetting:(NSString *)key {
    if (![@[@"enabled", @"launchAtLogin", @"saverUsesWallpaper", @"primaryOnly", @"batteryMode", @"language"] containsObject:key]) return;
    [self reload];
    NSMutableDictionary *configuration = [_configuration mutableCopy];
    if ([key isEqual:@"saverUsesWallpaper"] && ![value boolValue] && [self boolForKey:key] && ![self boolForKey:@"saverConfigured"]) {
        configuration[@"saver"] = configuration[@"wallpaper"];
        configuration[@"saverConfigured"] = @YES;
    }
    configuration[key] = value;
    [self commit:configuration];
}
- (void)dealloc { [NSDistributedNotificationCenter.defaultCenter removeObserver:self]; }
@end

static uint32_t MWRandom(MWRain *rain, uint32_t limit) {
    uint32_t x = rain->randomState;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    rain->randomState = x;
    return limit ? x % limit : 0;
}
void MWDestroyRain(MWRain *rain) {
    free(rain->heads); free(rain->symbols); free(rain->active);
    memset(rain, 0, sizeof(*rain));
}
static void MWGenerateSymbols(MWRain *rain) {
    if (!rain->columns || !rain->rows) return;
    memset(rain->symbols, MWEmpty, rain->columns * rain->rows);
    for (NSUInteger x = 0; x < rain->columns; x++) {
        if (!rain->active[x]) continue;
        uint8_t previous = MWEmpty;
        for (NSInteger k = 0; k < (NSInteger)rain->trailLength; k++) {
            NSInteger row = rain->heads[x] - k;
            if (row < 0) break;
            if (row >= (NSInteger)rain->rows) continue;
            uint8_t symbol = (k == 0 || MWRandom(rain, 10) < 7) ? (uint8_t)MWRandom(rain, 2) : previous;
            rain->symbols[(NSUInteger)row * rain->columns + x] = symbol;
            previous = symbol;
        }
    }
}
void MWResizeRain(MWRain *rain, NSSize size) {
    if (!rain->appearance.fontSize) rain->appearance = MWAppearanceFromDictionary(nil);
    CGFloat columnWidth = rain->appearance.fontSize, rowHeight = columnWidth * 1.2;
    NSUInteger columns = (NSUInteger)MAX(0.0, floor(size.width / columnWidth));
    NSUInteger rows = (NSUInteger)MAX(0.0, floor(size.height / rowHeight));
    if (columns == rain->columns && rows == rain->rows) return;
    uint32_t seed = rain->randomState ?: 1;
    MWAppearance appearance = rain->appearance;
    MWDestroyRain(rain);
    rain->randomState = seed;
    rain->appearance = appearance;
    if (!columns || !rows) return;
    if (columns > SIZE_MAX / rows || columns > SIZE_MAX / sizeof(NSInteger)) {
        [NSException raise:NSMallocException format:@"Matrix grid is too large"];
    }
    rain->heads = calloc(columns, sizeof(NSInteger));
    rain->symbols = malloc(columns * rows);
    rain->active = calloc(columns, 1);
    if (!rain->heads || !rain->symbols || !rain->active) {
        MWDestroyRain(rain);
        [NSException raise:NSMallocException format:@"Cannot allocate matrix grid"];
    }
    rain->columns = columns; rain->rows = rows;
    rain->trailLength = MAX(2, (NSUInteger)floor(rows * appearance.trailFraction) + 2);
    for (NSUInteger x = 0; x < columns; x++) {
        rain->heads[x] = (NSInteger)MWRandom(rain, (uint32_t)rows + 6) - 6;
        rain->active[x] = MWRandom(rain, 10000) < appearance.density * 10000;
    }
    MWGenerateSymbols(rain);
}
BOOL MWAdvanceRain(MWRain *rain, NSTimeInterval elapsed) {
    if (!rain->columns || !rain->rows || !isfinite(elapsed) || elapsed <= 0) return NO;
    rain->accumulator += MIN(elapsed, 0.5) * rain->appearance.speed;
    BOOL changed = NO;
    while (rain->accumulator + 1e-9 >= MWStepInterval) {
        rain->accumulator = MAX(0.0, rain->accumulator - MWStepInterval);
        for (NSUInteger x = 0; x < rain->columns; x++) {
            if (MWRandom(rain, 10) < 8) rain->heads[x]++;
            if (rain->heads[x] >= (NSInteger)rain->rows) rain->heads[x] = -(NSInteger)MWRandom(rain, 9);
        }
        MWGenerateSymbols(rain);
        rain->ticks++; changed = YES;
    }
    return changed;
}

@implementation MWRainView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        _rain.randomState = arc4random() ?: 1;
        _ready = YES;
        [self setAppearance:MWDefaultAppearance()];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (BOOL)isOpaque { return YES; }
- (void)setAppearance:(NSDictionary *)profile {
    MWAppearance next = MWAppearanceFromDictionary(profile), old = _rain.appearance;
    BOOL rebuild = next.fontSize != old.fontSize || next.density != old.density || next.trailFraction != old.trailFraction;
    if (rebuild) {
        uint32_t seed = _rain.randomState ?: 1;
        MWDestroyRain(&_rain);
        _rain.randomState = seed;
    }
    _rain.appearance = next;
    if (!_font || next.fontSize != old.fontSize) {
        if (_font) CFRelease(_font);
        _font = CTFontCreateWithName(CFSTR("Menlo"), next.fontSize, NULL);
        const UniChar characters[] = {'0', '1'};
        CTFontGetGlyphsForCharacters(_font, characters, _digits, 2);
        CGSize advances[2];
        CTFontGetAdvancesForGlyphs(_font, kCTFontOrientationHorizontal, _digits, advances, 2);
        for (NSUInteger i = 0; i < 2; i++) _digitOffsets[i] = (next.fontSize - advances[i].width) / 2;
    }
    [self resizeGrid];
    self.needsDisplay = YES;
}
- (void)resizeGrid {
    MWResizeRain(&_rain, self.bounds.size);
    NSUInteger capacity = _rain.columns * _rain.trailLength;
    if (capacity == _batchCapacity) return;
    free(_batchGlyphs); free(_batchPositions);
    _batchGlyphs = NULL; _batchPositions = NULL;
    _batchCapacity = capacity;
    if (capacity) {
        if (capacity > SIZE_MAX / sizeof(CGPoint)) [NSException raise:NSMallocException format:@"Matrix draw batch too large"];
        _batchGlyphs = calloc(capacity, sizeof(CGGlyph));
        _batchPositions = calloc(capacity, sizeof(CGPoint));
        if (!_batchGlyphs || !_batchPositions) [NSException raise:NSMallocException format:@"Cannot allocate matrix draw batch"];
    }
}
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    if (_ready) { [self resizeGrid]; self.needsDisplay = YES; }
}
- (void)viewDidChangeBackingProperties { [super viewDidChangeBackingProperties]; self.needsDisplay = YES; }
- (void)advanceBy:(NSTimeInterval)elapsed { if (MWAdvanceRain(&_rain, elapsed)) self.needsDisplay = YES; }
- (void)resetClock { _rain.accumulator = 0; }
- (void)drawRect:(NSRect)dirtyRect {
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    dirtyRect = NSIntersectionRect(dirtyRect, self.bounds);
    CGContextSaveGState(context);
    CGContextClipToRect(context, NSRectToCGRect(self.bounds));
    CGContextSetRGBFillColor(context, 0, 0, 0, 1);
    CGContextFillRect(context, NSRectToCGRect(dirtyRect));
    CGContextTranslateCTM(context, 0, NSHeight(self.bounds)); CGContextScaleCTM(context, 1, -1);
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    CGFloat baseline = CTFontGetDescent(_font), columnWidth = _rain.appearance.fontSize, rowHeight = columnWidth * 1.2;
    NSUInteger starts[MWShadeCount + 1] = {0}, counts[MWShadeCount + 1] = {0}, count = 0;
    for (NSInteger k = 0; k < (NSInteger)_rain.trailLength; k++) {
        CGFloat alpha = pow(MAX(0.12, 1.0 - (CGFloat)k / _rain.trailLength * 0.95), _rain.appearance.fade);
        NSUInteger shade = k == 0 ? MWHeadShade : (NSUInteger)lround(alpha * (MWShadeCount - 1));
        if (!counts[shade]) starts[shade] = count;
        for (NSUInteger x = 0; x < _rain.columns; x++) {
            if (!_rain.active[x]) continue;
            NSInteger row = _rain.heads[x] - k;
            if (row < 0 || row >= (NSInteger)_rain.rows) continue;
            uint8_t digit = _rain.symbols[(NSUInteger)row * _rain.columns + x];
            if (digit == MWEmpty) continue;
            NSRect cell = NSMakeRect(x * columnWidth, row * rowHeight, columnWidth, rowHeight);
            if (!NSIntersectsRect(cell, dirtyRect)) continue;
            _batchGlyphs[count] = _digits[digit];
            _batchPositions[count] = CGPointMake(cell.origin.x + _digitOffsets[digit], NSHeight(self.bounds) - NSMaxY(cell) + baseline);
            count++; counts[shade]++;
        }
    }
    for (NSUInteger shade = 0; shade <= MWHeadShade; shade++) {
        if (!counts[shade]) continue;
        CGFloat brightness = (CGFloat)shade / (MWShadeCount - 1) * _rain.appearance.brightness;
        CGFloat r = _rain.appearance.red, g = _rain.appearance.green, b = _rain.appearance.blue;
        if (shade == MWHeadShade) {
            brightness = _rain.appearance.brightness;
            r = MIN(1, r + .25); g = MIN(1, g + .15); b = MIN(1, b + .25);
        }
        CGContextSetRGBFillColor(context, r * brightness, g * brightness, b * brightness, 1);
        CTFontDrawGlyphs(_font, _batchGlyphs + starts[shade], _batchPositions + starts[shade], counts[shade], context);
    }
    CGContextRestoreGState(context);
}
- (void)dealloc {
    MWDestroyRain(&_rain); free(_batchGlyphs); free(_batchPositions);
    if (_font) CFRelease(_font);
}
@end
