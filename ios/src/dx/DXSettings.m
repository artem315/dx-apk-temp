#import <QuartzCore/CAMetalLayer.h>
#import "../LauncherNavigationController.h"
#import "../LauncherPrefContCfgViewController.h"
#import "../LauncherPreferences.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"

@interface LauncherNavigationController (DXSettings)
- (void)enterCustomControls;
- (void)fetchLocalVersionList;
@end

@interface CAMetalLayer (DXSettings)
@property(nonatomic) NSDictionary *developerHUDProperties;
@end

// Тексты: свои (dx_pref_*), иначе из движка.
static NSString *DXPrefText(NSString *kind, NSString *key) {
    NSString *own = [NSString stringWithFormat:@"dx_pref_%@%@", [kind isEqualToString:@"detail"] ? @"d_" : @"", key];
    NSString *text = DXS(own);
    if (![text isEqualToString:own]) return text;
    NSString *full = [NSString stringWithFormat:@"preference.%@.%@", kind, key];
    text = localize(full, nil);
    return [text isEqualToString:full] ? nil : text;
}

@implementation DXSettingsPage

- (void)pref:(NSString *)path in:(DXCard *)c {
    [self pref:path in:c changed:nil];
}

- (void)pref:(NSString *)path in:(DXCard *)c changed:(void (^)(BOOL on))changed {
    NSString *key = [path componentsSeparatedByString:@"."][1];
    [self toggle:DXPrefText(@"title", key) ?: key desc:DXPrefText(@"detail", key) on:getPrefBool(path) in:c change:^(BOOL on) {
        setPrefBool(path, on);
        if (changed) changed(on);
    }];
}

- (void)range:(NSString *)path min:(int)min max:(int)max step:(int)step in:(DXCard *)c {
    NSString *key = [path componentsSeparatedByString:@"."][1];
    NSString *title = DXPrefText(@"title", key) ?: key;
    [self slider:getPrefFloat(path) min:min max:max step:step in:c label:^(float v) { return [NSString stringWithFormat:@"%@: %d", title, (int)v]; }
          change:^(float v) { setPrefFloat(path, v); }];
    NSString *detail = DXPrefText(@"detail", key);
    if (detail) [self dim:detail in:c];
}

- (void)string:(NSString *)path hint:(NSString *)hint in:(DXCard *)c {
    NSString *key = [path componentsSeparatedByString:@"."][1];
    [self title:DXPrefText(@"title", key) ?: key in:c];
    NSString *detail = DXPrefText(@"detail", key);
    if (detail) [self dim:detail in:c];
    [self field:getPrefObject(path) hint:hint in:c done:^(NSString *t) { setPrefObject(path, t ?: @""); }];
}

- (void)build {
    __weak typeof(self) weak = self;
    [self header:DXS(@"dx_page_settings") sub:DXS(@"dx_settings_sub")];

    [self section:DXS(@"dx_features_title")];
    DXCard *c = [self card];
    [self dim:DXS(@"dx_features_desc") in:c];
    [self toggle:DXS(@"dx_feature_optimizer") desc:DXS(@"dx_feature_optimizer_desc") on:getPrefBool(@"general.dx_perf") in:c change:^(BOOL on) { setPrefBool(@"general.dx_perf", on); }];
    [self toggle:DXS(@"dx_feature_jar_optimizer") desc:DXS(@"dx_feature_jar_optimizer_desc") on:getPrefBool(@"general.dx_optimizer") in:c change:^(BOOL on) { setPrefBool(@"general.dx_optimizer", on); }];

    [self section:DXS(@"dx_isolate_section")];
    c = [self card];
    [self toggle:DXS(@"dx_isolate") desc:DXS(@"dx_isolate_desc") on:getPrefBool(@"general.dx_isolate") in:c change:^(BOOL on) {
        setPrefBool(@"general.dx_isolate", on);
        [DXInstance isolateAll];
    }];

    [self section:@"JIT"];
    c = [self card];
    [self choice:DXS(@"dx_vpn_app") value:DXVPNAppName(getPrefObject(@"general.dx_vpn_app")) in:c tap:^{
        NSArray *keys = DXVPNAppKeys();
        NSMutableArray *names = [NSMutableArray new];
        for (NSString *k in keys) [names addObject:DXVPNAppName(k)];
        NSUInteger now = [keys indexOfObject:getPrefObject(@"general.dx_vpn_app") ?: @"auto"];
        [DXPicker pick:DXS(@"dx_vpn_app") items:names subtitles:nil selected:now == NSNotFound ? 0 : now done:^(NSInteger n) {
            setPrefObject(@"general.dx_vpn_app", keys[n]);
            [weak rebuild];
        }];
    }];
    [self dim:DXS(@"dx_vpn_app_desc") in:c];
    [self toggle:DXS(@"dx_vpn_off_game") desc:DXS(@"dx_vpn_off_game_desc") on:getPrefBool(@"general.dx_vpn_off_game") in:c change:^(BOOL on) { setPrefBool(@"general.dx_vpn_off_game", on); }];

    [self section:DXS(@"dx_set_video")];
    c = [self card];
    [self choice:DXS(@"dx_set_default_renderer") value:DXRendererName(getPrefObject(@"video.renderer") ?: @"auto") in:c tap:^{
        NSArray *keys = getRendererKeys(NO);
        NSMutableArray *names = [NSMutableArray new];
        for (NSString *k in keys) [names addObject:DXRendererName(k)];
        NSUInteger now = [keys indexOfObject:getPrefObject(@"video.renderer") ?: @"auto"];
        [DXPicker pick:DXS(@"dx_set_default_renderer") items:names subtitles:nil selected:now == NSNotFound ? -1 : now done:^(NSInteger n) {
            setPrefObject(@"video.renderer", keys[n]);
            [weak rebuild];
        }];
    }];
    [self range:@"video.resolution" min:25 max:150 step:5 in:c];
    if (UIScreen.mainScreen.maximumFramesPerSecond > 60) [self pref:@"video.max_framerate" in:c];
    if ([CAMetalLayer instancesRespondToSelector:@selector(developerHUDProperties)]) [self pref:@"video.performance_hud" in:c];
    for (NSString *k in @[@"fullscreen_airplay", @"silence_other_audio", @"silence_with_switch", @"allow_microphone"]) {
        [self pref:[@"video." stringByAppendingString:k] in:c];
    }

    [self section:DXS(@"dx_set_controls")];
    c = [self card];
    [self button:DXS(@"dx_set_touch") in:c tap:^{ [DXNav() enterCustomControls]; }];
    [self button:DXS(@"dx_set_gamepad") in:c tap:^{
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[LauncherPrefContCfgViewController new]];
        [DXTopVC() presentViewController:nav animated:YES completion:nil];
    }];
    for (NSString *k in @[@"hardware_hide", @"recording_hide", @"gesture_mouse", @"gesture_hotbar", @"disable_haptics", @"slideable_hotbar"]) {
        [self pref:[@"control." stringByAppendingString:k] in:c];
    }
    [self range:@"control.press_duration" min:100 max:1000 step:10 in:c];
    [self range:@"control.button_scale" min:50 max:500 step:5 in:c];
    [self range:@"control.mouse_scale" min:25 max:300 step:5 in:c];
    [self range:@"control.mouse_speed" min:25 max:300 step:5 in:c];
    [self pref:@"control.virtmouse_enable" in:c];
    [self pref:@"control.gyroscope_enable" in:c changed:^(BOOL on) { [weak rebuild]; }];
    if (getPrefBool(@"control.gyroscope_enable")) {
        [self pref:@"control.gyroscope_invert_x_axis" in:c];
        [self range:@"control.gyroscope_sensitivity" min:50 max:300 step:5 in:c];
    }

    [self section:DXS(@"dx_set_java")];
    c = [self card];
    [self dim:DXS(@"dx_settings_java_page") in:c];
    [self button:DXS(@"dx_page_java") in:c tap:^{ [weak open:[DXJavaPage new]]; }];
    [self string:@"java.java_args" hint:DXS(@"dx_instance_args_hint") in:c];
    [self string:@"java.env_variables" hint:@"NAME=value" in:c];
    [self pref:@"java.auto_ram" in:c changed:^(BOOL on) { [weak rebuild]; }];
    if (!getPrefBool(@"java.auto_ram")) [self range:@"java.allocated_memory" min:250 max:DXTotalMemory() * 0.85 step:50 in:c];

    [self section:DXS(@"dx_mods_tab_curseforge")];
    c = [self card];
    [self dim:DXS(@"dx_cf_key_explain") in:c];
    UITextField *key = [self field:getPrefObject(@"general.dx_cf_key") hint:DXS(@"dx_cf_key_hint") in:c done:^(NSString *t) {
        NSString *k = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
        if (k.length && !DXCurseKeyOk(k)) DXAlert(nil, DXS(@"dx_cf_key_invalid"));
        else setPrefObject(@"general.dx_cf_key", k);
    }];
    key.secureTextEntry = YES;

    [self section:DXS(@"dx_settings_general")];
    c = [self card];
    for (NSString *k in @[@"check_sha", @"cosmetica", @"debug_logging"]) [self pref:[@"general." stringByAppendingString:k] in:c];
    [self button:DXS(@"dx_set_accounts") in:c tap:^{ DXShowAccounts(nil, nil); }];
    [self button:DXPrefText(@"title", @"reset_warnings") in:c tap:^{
        resetWarnings();
        DXAlert(nil, DXPrefText(@"title", @"done.reset_warnings"));
    }];
    [self button:DXPrefText(@"title", @"reset_settings") in:c tap:^{
        DXConfirm(DXPrefText(@"title", @"reset_settings"), DXPrefText(@"title", @"confirm.reset_settings"), DXS(@"dx_ok"), ^{
            loadPreferences(YES);
            [weak rebuild];
        });
    }];
    NSString *demo = [NSString stringWithFormat:@"%s/.demo", getenv("AME_HOME")];
    if ([NSFileManager.defaultManager contentsOfDirectoryAtPath:demo error:nil].count) {
        [self button:DXPrefText(@"title", @"erase_demo_data") in:c tap:^{
            DXConfirm(DXPrefText(@"title", @"erase_demo_data"), DXPrefText(@"title", @"confirm.erase_demo_data"), DXS(@"dx_ok"), ^{
                NSError *e = nil;
                NSFileManager *fm = NSFileManager.defaultManager;
                if ([fm removeItemAtPath:demo error:&e]) [fm createDirectoryAtPath:demo withIntermediateDirectories:YES attributes:nil error:nil];
                else DXAlert(DXS(@"dx_error"), e.localizedDescription);
                if (getenv("DEMO_LOCK")) [DXNav() fetchLocalVersionList];
                [weak rebuild];
            });
        }];
    }

    [self section:DXS(@"dx_set_debug")];
    c = [self card];
    BOOL blocked = DXJITBlocked();
    [self text:DXS(blocked ? @"dx_jit_blocked_title" : isJITEnabled(false) ? @"dx_jit_on" : @"dx_jit_off") size:14 color:blocked ? DXOrange : DXWhite bold:YES in:c];
    if (blocked) [self dim:DXS(@"dx_jit_blocked") in:c];
    if (DeviceHasJITFlags(JIT_FLAG_FORCE_MIRRORED | JIT_FLAG_HAS_TXM)) [self pref:@"debug.debug_always_attached_jit" in:c];
    for (NSString *k in @[@"debug_skip_wait_jit", @"debug_hide_home_indicator", @"debug_ipad_ui", @"debug_auto_correction"]) {
        [self pref:[@"debug." stringByAppendingString:k] in:c];
    }

    [self section:DXS(@"dx_set_about")];
    c = [self card];
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"?";
    [self text:DXS(@"dx_set_about_text", version) size:13 color:DXWhite bold:NO in:c];
    [self dim:[NSString stringWithFormat:@"iOS %@", UIDevice.currentDevice.systemVersion] in:c];
    [self button:DXS(@"main_share_logs") in:c tap:^{ DXShareLog(nil); }];
}
@end
