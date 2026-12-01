#import <Cocoa/Cocoa.h>
#import <CoreText/CoreText.h>

FOUNDATION_EXPORT NSString * const MWPreferencesChanged;
FOUNDATION_EXPORT NSString * const MWSaverIdentifier;
FOUNDATION_EXPORT NSDictionary *MWDefaultAppearance(void);
FOUNDATION_EXPORT NSDictionary *MWValidatedAppearance(id value);

typedef struct {
    CGFloat fontSize, density, speed, trailFraction, fade, brightness, red, green, blue;
    NSTimeInterval frameInterval;
} MWAppearance;

typedef struct {
    NSUInteger columns, rows, trailLength;
    NSInteger *heads;
    uint8_t *symbols, *active;
    uint32_t randomState;
    NSTimeInterval accumulator;
    uint64_t ticks;
    MWAppearance appearance;
} MWRain;
enum { MWEmpty = 2, MWShadeCount = 16, MWHeadShade = 16 };
FOUNDATION_EXPORT void MWDestroyRain(MWRain *rain);
FOUNDATION_EXPORT void MWResizeRain(MWRain *rain, NSSize size);
FOUNDATION_EXPORT BOOL MWAdvanceRain(MWRain *rain, NSTimeInterval elapsed);

@interface MWPreferences : NSObject
+ (instancetype)sharedPreferences;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults;
- (instancetype)initWithDefaults:(NSUserDefaults *)defaults sharedURL:(NSURL *)sharedURL
                       cacheURL:(NSURL *)cacheURL canWriteShared:(BOOL)canWriteShared;
- (NSString *)stringForKey:(NSString *)key;
- (NSDictionary *)appearanceForSaver:(BOOL)saver;
- (void)setAppearance:(NSDictionary *)appearance forSaver:(BOOL)saver;
- (BOOL)boolForKey:(NSString *)key;
- (NSInteger)integerForKey:(NSString *)key;
- (void)setValue:(id)value forSetting:(NSString *)key;
- (void)reload;
@end

@interface MWRainView : NSView {
    MWRain _rain;
    CTFontRef _font;
    CGGlyph _digits[2];
    CGFloat _digitOffsets[2];
    CGGlyph *_batchGlyphs;
    CGPoint *_batchPositions;
    NSUInteger _batchCapacity;
    BOOL _ready;
}
- (void)setAppearance:(NSDictionary *)profile;
- (void)advanceBy:(NSTimeInterval)elapsed;
- (void)resetClock;
@end
