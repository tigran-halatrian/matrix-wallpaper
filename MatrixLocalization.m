#import "MatrixLocalization.h"
@interface MWLocalizationAnchor : NSObject
@end
@implementation MWLocalizationAnchor
@end
NSString *MWLocalized(NSString *key, NSString *language) {
    NSBundle *bundle = [NSBundle bundleForClass:MWLocalizationAnchor.class];
    if (![language isEqual:@"en"] && ![language isEqual:@"ru"]) {
        language = @"en";
        for (NSString *preferred in NSLocale.preferredLanguages) {
            NSString *code = [[preferred componentsSeparatedByCharactersInSet:
                [NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject];
            if ([code isEqual:@"en"] || [code isEqual:@"ru"]) { language = code; break; }
        }
    }
    NSString *path = [bundle pathForResource:language ofType:@"lproj"];
    NSBundle *localized = path ? [NSBundle bundleWithPath:path] : bundle;
    return [localized localizedStringForKey:key value:key table:nil];
}
