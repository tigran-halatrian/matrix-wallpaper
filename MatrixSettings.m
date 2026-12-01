#import "MatrixSettings.h"
#import "MatrixLocalization.h"
#define L(key) MWLocalized((key), [_preferences stringForKey:@"language"])

@implementation MWSettingsController {
    MWPreferences *_preferences;
    NSSegmentedControl *_mode;
    NSButton *_inherit, *_enabled, *_login;
    NSColorWell *_color;
    NSMutableDictionary<NSString *, NSSlider *> *_sliders;
    NSMutableDictionary<NSString *, NSTextField *> *_values;
    NSPopUpButton *_fps, *_displays, *_battery, *_presets;
    NSArray<NSView *> *_desktopControls;
    NSTextField *_desktopHeading, *_saverNote;
    MWRainView *_preview;
    NSTimer *_previewTimer;
    NSTimeInterval _lastPreviewTime;
    NSPopUpButton *_language;
    NSMutableArray<NSArray *> *_localizedItems;
}
- (NSTextField *)label:(NSString *)text frame:(NSRect)frame secondary:(BOOL)secondary {
    NSTextField *label = [NSTextField labelWithString:L(text)];
    [_localizedItems addObject:@[label, text, @"stringValue"]];
    label.frame = frame;
    label.font = [NSFont systemFontOfSize:13];
    if (secondary) label.textColor = NSColor.secondaryLabelColor;
    [self.window.contentView addSubview:label];
    return label;
}
- (NSPopUpButton *)popup:(NSArray<NSString *> *)titles frame:(NSRect)frame action:(SEL)action {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    for (NSString *title in titles) {
        [popup addItemWithTitle:L(title)];
        [_localizedItems addObject:@[popup.lastItem, title, @"title"]];
    }
    popup.target = self; popup.action = action;
    [self.window.contentView addSubview:popup];
    return popup;
}
- (instancetype)initForScreenSaverSheet:(BOOL)sheet {
    return [self initForScreenSaverSheet:sheet preferences:MWPreferences.sharedPreferences];
}
- (instancetype)initForScreenSaverSheet:(BOOL)sheet preferences:(MWPreferences *)preferences {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 852, 660)
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
        backing:NSBackingStoreBuffered defer:NO];
    window.releasedWhenClosed = NO;
    window.title = @"Matrix Settings";
    window.restorable = NO;
    if ((self = [super initWithWindow:window])) {
        _localizedItems = [NSMutableArray array];
        _preferences = preferences;
        window.title = L(@"Matrix Settings");
        _sliders = [NSMutableDictionary dictionary]; _values = [NSMutableDictionary dictionary];
        window.delegate = self;
        NSTextField *heading = [self label:@"Matrix" frame:NSMakeRect(24, 612, 340, 30) secondary:NO];
        heading.font = [NSFont systemFontOfSize:25 weight:NSFontWeightSemibold];
        _mode = [NSSegmentedControl segmentedControlWithLabels:@[@"Wallpaper", @"Screen Saver"]
            trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(modeChanged:)];
        _mode.frame = NSMakeRect(24, 568, 340, 30);
        _mode.selectedSegment = sheet ? 1 : 0;
        if (sheet) [_mode setEnabled:NO forSegment:0];
        [window.contentView addSubview:_mode];
        _inherit = [NSButton checkboxWithTitle:@"Use wallpaper settings" target:self action:@selector(inheritanceChanged:)];
        _inherit.frame = NSMakeRect(24, 532, 350, 24);
        [window.contentView addSubview:_inherit];
        [_localizedItems addObject:@[_inherit, @"Use wallpaper settings", @"title"]];
        [self label:@"Color" frame:NSMakeRect(24, 496, 120, 22) secondary:NO];
        _color = [[NSColorWell alloc] initWithFrame:NSMakeRect(151, 490, 61, 30)];
        _color.target = self; _color.action = @selector(colorChanged:);
        _color.accessibilityIdentifier = @"matrix.color";
        [window.contentView addSubview:_color];
        NSArray *rows = @[
            @[@"brightness", @"Brightness", @0.15, @1], @[@"fontSize", @"Digit size", @10, @36],
            @[@"density", @"Density", @0.15, @1], @[@"speed", @"Speed", @0.25, @3],
            @[@"trailFraction", @"Trail length", @0.1, @0.65], @[@"fade", @"Fade", @0.4, @2.4]
        ];
        CGFloat y = 450;
        for (NSArray *row in rows) {
            NSString *key = row[0];
            [self label:row[1] frame:NSMakeRect(24, y, 123, 22) secondary:NO];
            NSSlider *slider = [NSSlider sliderWithValue:1 minValue:[row[2] doubleValue]
                maxValue:[row[3] doubleValue] target:self action:@selector(sliderChanged:)];
            slider.frame = NSMakeRect(148, y - 2, 151, 25);
            slider.continuous = YES;
            slider.identifier = key;
            slider.accessibilityIdentifier = [@"matrix." stringByAppendingString:key];
            [window.contentView addSubview:slider]; _sliders[key] = slider;
            NSTextField *value = [self label:@"" frame:NSMakeRect(307, y, 65, 22) secondary:YES];
            value.alignment = NSTextAlignmentRight; _values[key] = value;
            y -= 42;
        }
        [self label:@"Frame rate" frame:NSMakeRect(24, 198, 125, 22) secondary:NO];
        _fps = [self popup:@[@"4 — economical", @"8 — normal", @"15 — smoother", @"30 — maximum"]
            frame:NSMakeRect(148, 193, 224, 28) action:@selector(fpsChanged:)];
        _fps.accessibilityIdentifier = @"matrix.fps";
        [self label:@"Presets" frame:NSMakeRect(24, 157, 300, 22) secondary:YES];
        _presets = [self popup:@[@"Choose a preset…", @"Classic", @"Calm", @"Economical"]
            frame:NSMakeRect(24, 120, 348, 28) action:@selector(presetChanged:)];
        NSButton *reset = [NSButton buttonWithTitle:@"Reset settings" target:self action:@selector(resetAppearance:)];
        reset.frame = NSMakeRect(24, 33, 190, 30);
        [window.contentView addSubview:reset];
        [_localizedItems addObject:@[reset, @"Reset settings", @"title"]];
        [self label:@"Preview" frame:NSMakeRect(407, 586, 420, 24) secondary:NO];
        _preview = [[MWRainView alloc] initWithFrame:NSMakeRect(407, 300, 420, 272)];
        _preview.accessibilityIdentifier = @"matrix.preview";
        [window.contentView addSubview:_preview];
        NSTextField *hint = [self label:@"Changes apply immediately and are saved automatically."
            frame:NSMakeRect(407, 249, 420, 39) secondary:YES];
        hint.maximumNumberOfLines = 2;
        _desktopHeading = [self label:@"Desktop" frame:NSMakeRect(407, 217, 420, 22) secondary:NO];
        NSTextField *displayLabel = [self label:@"Displays" frame:NSMakeRect(407, 183, 135, 22) secondary:NO];
        _displays = [self popup:@[@"All displays", @"Primary display only"]
            frame:NSMakeRect(548, 177, 279, 28) action:@selector(desktopChanged:)];
        _displays.identifier = @"primaryOnly";
        NSTextField *batteryLabel = [self label:@"On battery" frame:NSMakeRect(407, 143, 135, 22) secondary:NO];
        _battery = [self popup:@[@"Normal mode", @"Economical mode", @"Pause wallpaper"]
            frame:NSMakeRect(548, 137, 279, 28) action:@selector(desktopChanged:)];
        _battery.identifier = @"batteryMode";
        _enabled = [NSButton checkboxWithTitle:@"Wallpaper enabled" target:self action:@selector(desktopChanged:)];
        _enabled.frame = NSMakeRect(407, 100, 420, 24); _enabled.identifier = @"enabled";
        [window.contentView addSubview:_enabled];
        [_localizedItems addObject:@[_enabled, @"Wallpaper enabled", @"title"]];
        _login = [NSButton checkboxWithTitle:@"Launch at login" target:self action:@selector(desktopChanged:)];
        _login.frame = NSMakeRect(407, 68, 420, 24); _login.identifier = @"launchAtLogin";
        [window.contentView addSubview:_login];
        [_localizedItems addObject:@[_login, @"Launch at login", @"title"]];
        _desktopControls = @[displayLabel, _displays, batteryLabel, _battery, _enabled, _login];
        _saverNote = [self label:@"Select Matrix in macOS Screen Saver settings.\nStartup and display-sleep timing are managed by macOS."
            frame:NSMakeRect(407, 126, 420, 70) secondary:YES];
        _saverNote.maximumNumberOfLines = 3;
        if (sheet) {
            NSButton *done = [NSButton buttonWithTitle:@"Done" target:self action:@selector(finishSheet:)];
            done.accessibilityIdentifier = @"matrix.done";
            done.frame = NSMakeRect(725, 33, 102, 30); done.keyEquivalent = @"\r";
            [window.contentView addSubview:done];
        [_localizedItems addObject:@[done, @"Done", @"title"]];
        } else {
            NSButton *system = [NSButton buttonWithTitle:@"macOS Screen Saver Settings…" target:self action:@selector(openSystemSettings:)];
            system.frame = NSMakeRect(407, 26, 420, 30);
            [window.contentView addSubview:system];
        [_localizedItems addObject:@[system, @"macOS Screen Saver Settings…", @"title"]];
        }
        [self label:@"Language" frame:NSMakeRect(24, 78, 123, 22) secondary:NO];
        _language = [self popup:@[@"System default", @"English", @"Русский"]
            frame:NSMakeRect(148, 73, 224, 28) action:@selector(languageChanged:)];
        _language.accessibilityIdentifier = @"matrix.language";
        _mode.accessibilityIdentifier = @"matrix.mode";
        _inherit.accessibilityIdentifier = @"matrix.inherit";
        _enabled.accessibilityIdentifier = @"matrix.enabled";
        _login.accessibilityIdentifier = @"matrix.launchAtLogin";
        _displays.accessibilityIdentifier = @"matrix.displays";
        _battery.accessibilityIdentifier = @"matrix.battery";
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(preferencesChanged:)
            name:MWPreferencesChanged object:_preferences];
        [self reloadUI];
        [window center];
    }
    return self;
}
- (BOOL)isSaver { return _mode.selectedSegment == 1; }
- (void)reloadUI {
    self.window.title = L(@"Matrix Settings");
    for (NSArray *item in _localizedItems) [item[0] setValue:L(item[1]) forKey:item[2]];
    [_mode setLabel:L(@"Wallpaper") forSegment:0];
    [_mode setLabel:L(@"Screen Saver") forSegment:1];
    NSString *language = [_preferences stringForKey:@"language"];
    [_language selectItemAtIndex:[language isEqual:@"en"] ? 1 : [language isEqual:@"ru"] ? 2 : 0];
    BOOL saver = self.isSaver, linked = saver && [_preferences boolForKey:@"saverUsesWallpaper"];
    NSDictionary *profile = [_preferences appearanceForSaver:saver];
    _inherit.hidden = !saver;
    _inherit.state = linked ? NSControlStateValueOn : NSControlStateValueOff;
    for (NSString *key in _sliders) {
        double value = [profile[key] doubleValue];
        _sliders[key].doubleValue = value; _sliders[key].enabled = !linked;
        NSString *text;
        if ([key isEqual:@"fontSize"]) text = [NSString stringWithFormat:L(@"%.0f pt"), value];
        else if ([key isEqual:@"speed"] || [key isEqual:@"fade"]) text = [NSString stringWithFormat:@"%.2f×", value];
        else text = [NSString stringWithFormat:@"%.0f %%", value * 100];
        _values[key].stringValue = text;
    }
    NSArray *color = profile[@"color"];
    _color.color = [NSColor colorWithSRGBRed:[color[0] doubleValue] green:[color[1] doubleValue]
        blue:[color[2] doubleValue] alpha:1];
    _color.enabled = !linked; _fps.enabled = !linked; _presets.enabled = !linked;
    double fps = [profile[@"fps"] doubleValue];
    [_fps selectItemAtIndex:fps < 6 ? 0 : fps < 12 ? 1 : fps < 23 ? 2 : 3];
    [_displays selectItemAtIndex:[_preferences boolForKey:@"primaryOnly"] ? 1 : 0];
    [_battery selectItemAtIndex:[_preferences integerForKey:@"batteryMode"]];
    _enabled.state = [_preferences boolForKey:@"enabled"] ? NSControlStateValueOn : NSControlStateValueOff;
    _login.state = [_preferences boolForKey:@"launchAtLogin"] ? NSControlStateValueOn : NSControlStateValueOff;
    for (NSView *view in _desktopControls) view.hidden = saver;
    _desktopHeading.stringValue = saver ? L(@"Matrix Screen Saver") : L(@"Desktop");
    _saverNote.hidden = !saver;
    [_preview setAppearance:profile];
    if (_previewTimer) [self startPreviewTimer];
}
- (void)preferencesChanged:(NSNotification *)notification { (void)notification; [self reloadUI]; }
- (void)languageChanged:(NSPopUpButton *)sender {
    [_preferences setValue:@[@"system", @"en", @"ru"][(NSUInteger)sender.indexOfSelectedItem] forSetting:@"language"];
}
- (void)modeChanged:(id)sender { (void)sender; [self reloadUI]; }
- (void)inheritanceChanged:(NSButton *)sender {
    [_preferences setValue:@(sender.state == NSControlStateValueOn) forSetting:@"saverUsesWallpaper"];
}
- (void)sliderChanged:(NSSlider *)sender {
    NSMutableDictionary *profile = [[_preferences appearanceForSaver:self.isSaver] mutableCopy];
    profile[sender.identifier] = @(sender.doubleValue);
    [_preferences setAppearance:profile forSaver:self.isSaver];
}
- (void)colorChanged:(NSColorWell *)sender {
    NSColor *color = [sender.color colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    if (!color) return;
    NSMutableDictionary *profile = [[_preferences appearanceForSaver:self.isSaver] mutableCopy];
    profile[@"color"] = @[@(color.redComponent), @(color.greenComponent), @(color.blueComponent)];
    [_preferences setAppearance:profile forSaver:self.isSaver];
}
- (void)fpsChanged:(NSPopUpButton *)sender {
    NSArray *rates = @[@4, @(1.0/0.12), @15, @30];
    NSMutableDictionary *profile = [[_preferences appearanceForSaver:self.isSaver] mutableCopy];
    profile[@"fps"] = rates[(NSUInteger)sender.indexOfSelectedItem];
    [_preferences setAppearance:profile forSaver:self.isSaver];
}
- (void)presetChanged:(NSPopUpButton *)sender {
    NSInteger index = sender.indexOfSelectedItem;
    if (index == 0) return;
    NSMutableDictionary *profile = [MWDefaultAppearance() mutableCopy];
    if (index == 2) { profile[@"speed"] = @0.6; profile[@"brightness"] = @0.65; profile[@"density"] = @0.65; }
    if (index == 3) { profile[@"fps"] = @4; profile[@"density"] = @0.45; profile[@"fontSize"] = @22; }
    [_preferences setAppearance:profile forSaver:self.isSaver];
    [sender selectItemAtIndex:0];
}
- (void)resetAppearance:(id)sender {
    (void)sender;
    if (self.isSaver && [_preferences boolForKey:@"saverUsesWallpaper"]) {
        [_preferences setValue:@NO forSetting:@"saverUsesWallpaper"];
    }
    [_preferences setAppearance:MWDefaultAppearance() forSaver:self.isSaver];
}
- (void)desktopChanged:(NSControl *)sender {
    id value;
    if (sender == _displays) value = @(_displays.indexOfSelectedItem == 1);
    else if (sender == _battery) value = @(_battery.indexOfSelectedItem);
    else value = @([(NSButton *)sender state] == NSControlStateValueOn);
    [_preferences setValue:value forSetting:sender.identifier];
}
- (void)openSystemSettings:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Wallpaper-Settings.extension"]];
}
- (void)prepareForPresentation {
    [_preferences reload]; [self reloadUI];
    [self startPreviewTimer];
}
- (void)startPreviewTimer {
    NSTimeInterval interval = 1.0 / [[_preferences appearanceForSaver:self.isSaver][@"fps"] doubleValue];
    if (_previewTimer && fabs(_previewTimer.timeInterval - interval) < 1e-6) return;
    [_previewTimer invalidate];
    _lastPreviewTime = NSProcessInfo.processInfo.systemUptime;
    __weak MWSettingsController *weakSelf = self;
    _previewTimer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        MWSettingsController *strongSelf = weakSelf;
        if (!strongSelf) return;
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        [strongSelf->_preview advanceBy:now - strongSelf->_lastPreviewTime];
        strongSelf->_lastPreviewTime = now;
    }];
    _previewTimer.tolerance = 0.01;
    [NSRunLoop.mainRunLoop addTimer:_previewTimer forMode:NSRunLoopCommonModes];
}
- (void)showWindow:(id)sender {
    [self prepareForPresentation];
    [super showWindow:sender];
    [self.window makeKeyAndOrderFront:sender];
}
- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    [_previewTimer invalidate]; _previewTimer = nil;
}
- (void)windowDidChangeOcclusionState:(NSNotification *)notification {
    (void)notification;
    if (self.window.visible && (self.window.occlusionState & NSWindowOcclusionStateVisible)) {
        [self startPreviewTimer];
    } else {
        [_previewTimer invalidate]; _previewTimer = nil;
    }
}
- (void)finishSheet:(id)sender {
    (void)sender;
    [_previewTimer invalidate]; _previewTimer = nil;
    NSWindow *parent = self.window.sheetParent;
    if (parent) [parent endSheet:self.window];
    [self.window orderOut:nil];
}
- (void)dealloc {
    [_previewTimer invalidate];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end
