#import <Metal/Metal.h>
#import <sys/utsname.h>
#import "../LauncherPreferences.h"
#import "../LauncherPrefManageJREViewController.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"

#define fm NSFileManager.defaultManager

static NSString *DXNumText(double v) {
    return v == rint(v) && fabs(v) < 1e9 ? [NSString stringWithFormat:@"%lld", (long long)v] : [NSString stringWithFormat:@"%.1f", v];
}
static double DXDouble(id o, NSString *key, double fallback) {
    id v = [o isKindOfClass:NSDictionary.class] ? o[key] : nil;
    return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback;
}
static id DXDxFile(DXInstance *i, NSString *name) { return DXReadJSON([i.dxDir stringByAppendingPathComponent:name]); }

static NSArray<NSString *> *DXPatchIds(void) { return @[@"lazy_dfu", @"narrator_off", @"shader_fix"]; }
static NSString *DXPatchTitle(NSString *p) {
    return DXS([p isEqualToString:@"lazy_dfu"] ? @"dx_patch_lazy_dfu" : [p isEqualToString:@"narrator_off"] ? @"dx_patch_narrator" : @"dx_patch_shader_fix");
}
static NSString *DXPatchText(NSString *p) {
    return DXS([p isEqualToString:@"lazy_dfu"] ? @"dx_patch_lazy_dfu_desc" : [p isEqualToString:@"narrator_off"] ? @"dx_patch_narrator_desc" : @"dx_patch_shader_fix_desc");
}

#pragma mark - Performance

@implementation DXPerformancePage

- (void)build {
    DXInstance *i = self.instance;
    [self header:DXS(@"dx_page_performance") sub:i ? [NSString stringWithFormat:@"%@ · %@", i.name, i.versionId ?: @"—"] : @""];
    [self featureOff:@"general.dx_perf" title:@"dx_feature_optimizer"];
    if (!self.requireInstance) return;
    [self profiles];
    [self memory];

    [self section:DXS(@"dx_section_cpu")];
    DXCard *cpu = [self card];
    [self text:DXS(@"dx_cpu_cores", @(NSProcessInfo.processInfo.activeProcessorCount)) size:14 color:DXWhite bold:NO in:cpu];
    [self dim:DXS(@"dx_cpu_threads_note") in:cpu];

    [self section:DXS(@"dx_section_jvm")];
    DXCard *jvm = [self card];
    [self dim:DXS(@"dx_jvm_for_java", @(i.javaVersion)) in:jvm];
    NSArray *flags = DXJvmFlags(i.profile, i.javaVersion, i.userArgs);
    [self mono:[NSString stringWithFormat:@"-Xmx%dM -Xms%dM\n%@", i.xmx, i.xms,
        flags.count ? [flags componentsJoinedByString:@"\n"] : DXS(@"dx_jvm_none")] in:jvm];

    NSDictionary *last = DXDxFile(i, @"last_launch.json");
    if (![last isKindOfClass:NSDictionary.class]) return;
    [self section:DXS(@"dx_section_last_launch")];
    DXCard *c = [self card];
    [self text:DXS(@"dx_last_launch_summary", DXStr(last, @"profile") ?: @"—", @(DXNum(last, @"java")), @(DXNum(last, @"xmxMb")),
        DXRendererName(DXStr(last, @"renderer") ?: @"")) size:13 color:DXWhite bold:NO in:c];
    NSData *json = [NSJSONSerialization dataWithJSONObject:last options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes error:nil];
    [self mono:[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] in:c];
}

- (void)setProfile:(NSString *)p {
    [self.instance setDx:p key:@"profile"];
    [self rebuild];
}

- (void)profiles {
    [self section:DXS(@"dx_section_profile")];
    NSString *current = self.instance.profile;
    __weak typeof(self) weak = self;
    for (NSString *p in @[@"SAFE", @"BALANCED", @"EXTREME"]) {
        NSString *key = [@"dx_profile_" stringByAppendingString:p.lowercaseString];
        DXCard *c = [self cardSelected:[p isEqualToString:current]];
        [self title:DXS(key) in:c];
        [self dim:DXS([key stringByAppendingString:@"_desc"]) in:c];
        if ([p isEqualToString:@"BALANCED"]) [self badge:DXS(@"dx_recommended") color:DXGreen in:c];
        c.onTap = ^{
            if ([p isEqualToString:@"EXTREME"] && ![current isEqualToString:p]) {
                DXConfirm(DXS(@"dx_profile_extreme"), DXS(@"dx_extreme_warning"), DXS(@"dx_ok"), ^{ [weak setProfile:p]; });
            } else [weak setProfile:p];
        };
    }
}

- (void)memory {
    DXInstance *i = self.instance;
    __weak typeof(self) weak = self;
    [self section:DXS(@"dx_section_memory")];
    DXCard *c = [self card];
    int safe = DXMaxSafeMemory(), recommended = DXRecommendedMemory(i.loader != nil);
    [self dim:DXS(@"dx_memory_device", @(DXTotalMemory()), @(DXAvailableMemory())) in:c];
    [self dim:DXS(@"dx_memory_recommended", @(recommended), @(safe)) in:c];
    BOOL more = getEntitlementValue(@"com.apple.developer.kernel.increased-memory-limit");
    [self badge:DXS(more ? @"dx_memory_entitlement_ok" : @"dx_memory_entitlement_no") color:more ? DXGreen : DXYellow in:c];
    BOOL autoRam = [[i dx:@"ramMb"] intValue] <= 0;
    [self toggle:DXS(@"dx_memory_auto") desc:DXS(@"dx_memory_auto_desc", @(recommended)) on:autoRam in:c change:^(BOOL on) {
        [i setDx:on ? nil : @(MIN(recommended, safe)) key:@"ramMb"];
        [weak rebuild];
    }];
    if (autoRam) [self title:DXS(@"dx_memory_xmx", @(i.xmx)) in:c];
    else [self slider:i.xmx min:512 max:MAX(576, safe) step:64 in:c label:^(float v) { return DXS(@"dx_memory_xmx", @((int)v)); }
               change:^(float v) { [i setDx:@((int)v) key:@"ramMb"]; }];
    BOOL equal = [[i dx:@"xmsMb"] intValue] == -1;
    [self toggle:DXS(@"dx_memory_xms_equal") desc:DXS(@"dx_memory_xms_desc") on:equal in:c change:^(BOOL on) {
        [i setDx:on ? @(-1) : nil key:@"xmsMb"];
        [weak rebuild];
    }];
    if (!equal) [self slider:i.xms min:128 max:MAX(192, i.xmx) step:64 in:c label:^(float v) { return DXS(@"dx_memory_xms", @((int)v)); }
                      change:^(float v) { [i setDx:@((int)v) key:@"xmsMb"]; }];
    [self dim:DXS(@"dx_memory_guard") in:c];
}
@end

#pragma mark - Рендереры

@implementation DXRenderersPage

// Правила те же, что в dx-render (RendererAdvisor); LTW на iOS заменяет MobileGlues.
- (NSArray *)verdict:(NSString *)r {
    DXInstance *i = self.instance;
    NSString *t = i.releaseTime.length >= 10 ? [i.releaseTime substringToIndex:10] : @"9999";
    BOOL compat = [t compare:@"2021-03-10"] == NSOrderedAscending;
    BOOL gl4esNew = [t compare:@"2025-02-07"] != NSOrderedAscending;
    BOOL modern = [i.mcVersion hasPrefix:@"26."];
    BOOL sodium = NO;
    for (NSString *f in [fm contentsOfDirectoryAtPath:i.modsDir error:nil]) {
        NSString *low = f.lowercaseString;
        if ([low hasSuffix:@".jar"] && ([low containsString:@"sodium"] || [low containsString:@"embeddium"] || [low containsString:@"rubidium"])) sodium = YES;
    }
    NSMutableArray *reasons = [NSMutableArray new];
    int status = 1; // 0 рекомендуется, 1 работает, 2 не рекомендуется, 3 не поддерживается
    if (DXVersionUnsupported(i.mcVersion)) return @[@3, @[DXS(@"dx_advisor_reason_sdl")]];
    if ([r isEqualToString:@"libgl4es_114.dylib"]) {
        if (compat) status = 0;
        else if (gl4esNew) { status = 3; [reasons addObject:DXS(@"dx_advisor_reason_gl4es_new")]; }
        else if (sodium) { status = 3; [reasons addObject:DXS(@"dx_advisor_reason_sodium")]; }
        else { status = 2; }
        [reasons addObject:DXS(@"dx_renderer_gl4es_desc")];
    } else if (modern && ![r isEqualToString:@"libmobileglues.dylib"]) {
        status = 3;
        [reasons addObject:DXS(@"dx_advisor_reason_mg2")];
    } else if ([r isEqualToString:@"libmobileglues.dylib"]) {
        status = compat ? 3 : 0;
        if (compat) [reasons addObject:DXS(@"dx_advisor_reason_compat")];
        [reasons addObject:DXS(@"dx_renderer_mg_desc")];
    } else if ([r isEqualToString:@"libOSMesa.8.dylib"]) {
        status = 2;
        [reasons addObject:DXS(@"dx_renderer_zink_desc")];
        [reasons addObject:DXS(@"dx_advisor_reason_unverified")];
    } else {
        status = compat ? 3 : sodium ? 2 : 1;
        if (compat) [reasons addObject:DXS(@"dx_advisor_reason_compat")];
        [reasons addObject:DXS(@"dx_renderer_angle_desc")];
    }
    if (status < 3 && [t compare:@"2026-01-01"] != NSOrderedAscending) [reasons addObject:DXS(@"dx_advisor_reason_new")];
    return @[@(status), reasons];
}

- (void)choose:(NSString *)key {
    [self.instance setValue:key key:@"renderer"];
    [self rebuild];
}

- (void)build {
    [self header:DXS(@"dx_page_renderers") sub:DXS(@"dx_renderers_subtitle")];
    if (!self.requireInstance) return;
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;

    [self section:DXS(@"dx_section_device_gpu")];
    DXCard *gpu = [self card];
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    struct utsname u;
    uname(&u);
    [self title:device.name ?: @"—" in:gpu];
    [self dim:[NSString stringWithFormat:@"%s · iOS %@", u.machine, UIDevice.currentDevice.systemVersion] in:gpu];
    if (device) [self badge:DXS(@"dx_renderers_metal") color:DXGreen in:gpu];

    NSMutableArray *keys = [NSMutableArray new];
    for (NSString *k in getRendererKeys(NO)) if (![k isEqualToString:@"auto"]) [keys addObject:k];
    NSString *best = nil, *fallback = nil;
    NSMutableDictionary *verdicts = [NSMutableDictionary new];
    for (NSString *k in keys) {
        NSArray *v = [self verdict:k];
        verdicts[k] = v;
        if ([v[0] intValue] == 0 && !best) best = k;
        if ([v[0] intValue] == 1 && !fallback) fallback = k;
    }
    best = best ?: fallback;
    NSString *own = [i value:@"renderer"];
    if (![own isKindOfClass:NSString.class] || !own.length) own = nil;

    [self section:DXS(@"dx_advisor_section")];
    DXCard *advice = [self card];
    if (!i.releaseTime) [self dim:DXS(@"dx_java_no_version") in:advice];
    [self title:best ? DXS(@"dx_advisor_recommended", DXRendererName(best)) : DXS(@"dx_advisor_none") in:advice];
    if (best && ![best isEqualToString:own ?: @""]) {
        [self button:DXS(@"dx_advisor_apply") in:advice tap:^{ [weak choose:best]; }];
    }

    [self section:DXS(@"dx_section_renderers")];
    DXCard *def = [self cardSelected:own == nil];
    [self title:DXS(@"dx_renderer_default") in:def];
    [self dim:DXS(@"dx_renderer_default_desc", DXRendererName(getPrefObject(@"video.renderer") ?: @"auto")) in:def];
    def.onTap = ^{ [weak choose:nil]; };
    DXCard *automatic = [self cardSelected:[own isEqualToString:@"auto"]];
    [self title:DXRendererName(@"auto") in:automatic];
    [self dim:DXS(@"dx_renderer_auto_desc") in:automatic];
    automatic.onTap = ^{ [weak choose:@"auto"]; };
    NSArray *labels = @[@"dx_advisor_status_recommended", @"dx_advisor_status_ok", @"dx_advisor_status_not_recommended", @"dx_advisor_status_unsupported"];
    NSArray *colors = @[DXGreen, DXGreen, DXYellow, DXOrange];
    for (NSString *k in keys) {
        DXCard *c = [self cardSelected:[k isEqualToString:own ?: @""]];
        [self title:DXRendererName(k) in:c];
        int s = [verdicts[k][0] intValue];
        [self badge:DXS(labels[s]) color:colors[s] in:c];
        for (NSString *r in verdicts[k][1]) [self dim:r in:c];
        c.onTap = ^{ [weak choose:k]; };
    }

    [self section:DXS(@"dx_section_native_vulkan")];
    [self dim:DXS(@"dx_renderers_vulkan_note") in:[self card]];
    [self section:DXS(@"dx_section_shaders")];
    DXCard *shaders = [self card];
    [self dim:DXS(@"dx_shader_advice_generic") in:shaders];
    [self button:DXS(@"dx_shaders_title") in:shaders tap:^{ [weak open:[DXShadersPage new]]; }];
}
@end

#pragma mark - JAR Optimizer

static NSArray<NSString *> *DXLines(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return @[];
    // Журнал пишут и нативные библиотеки: битый UTF-8 не должен терять весь файл.
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    return [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
}

static NSString *DXShaderReport(DXInstance *i) {
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@\n", DXS(@"dx_shaderlog_fixes")];
    NSInteger fixed = 0;
    for (NSString *l in DXLines([i.dxDir stringByAppendingPathComponent:@"shader_fixes.log"])) {
        if (!l.length || fixed >= 200) continue;
        [out appendFormat:@"• %@\n", l];
        fixed++;
    }
    if (!fixed) [out appendFormat:@"%@\n", DXS(@"dx_shaderlog_none")];
    NSRegularExpression *error = [NSRegularExpression regularExpressionWithPattern:
        @"error compiling|shader compil|could not compile|failed to compile|compile error|link error|error: \\d+:\\d+|S0\\d{3}:" options:NSRegularExpressionCaseInsensitive error:nil];
    NSRegularExpression *file = [NSRegularExpression regularExpressionWithPattern:@"([\\w./-]+\\.(?:fsh|vsh|gsh|csh|frag|vert|glsl))" options:0 error:nil];
    NSMutableOrderedSet *errors = [NSMutableOrderedSet new], *files = [NSMutableOrderedSet new];
    BOOL lvalue = NO, version = NO, extension = NO;
    // latestlog.old.txt: игра, после которой лаунчер открыли заново.
    for (NSString *name in @[@"latestlog.old.txt", @"latestlog.txt"]) {
        for (NSString *l in DXLines([@(getenv("AME_HOME")) stringByAppendingPathComponent:name])) {
            NSRange all = NSMakeRange(0, l.length);
            if (![error firstMatchInString:l options:0 range:all]) continue;
            NSString *low = l.lowercaseString;
            if ([low containsString:@"lvalue"] || [low containsString:@"l-value"] || [l containsString:@"S0027"]) lvalue = YES;
            if ([low containsString:@"version"] && ([low containsString:@"not supported"] || [low containsString:@"unsupported"])) version = YES;
            if ([low containsString:@"extension"] && [low containsString:@"not supported"]) extension = YES;
            NSTextCheckingResult *m = [file firstMatchInString:l options:0 range:all];
            if (m) [files addObject:[l substringWithRange:[m rangeAtIndex:1]]];
            if (errors.count < 40) [errors addObject:[l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]];
        }
    }
    [out appendFormat:@"\n%@\n", DXS(@"dx_shaderlog_errors")];
    if (!errors.count) [out appendFormat:@"%@\n", DXS(@"dx_shaderlog_no_errors")];
    if (files.count) [out appendFormat:@"%@\n", DXS(@"dx_shaderlog_files", [files.array componentsJoinedByString:@", "])];
    for (NSString *e in errors) [out appendFormat:@"• %@\n", e];
    [out appendFormat:@"\n%@\n", DXS(@"dx_shaderlog_advice")];
    if (lvalue) [out appendFormat:@"• %@\n", DXS(@"dx_shaderlog_advice_lvalue")];
    if (version) [out appendFormat:@"• %@\n", DXS(@"dx_shaderlog_advice_version")];
    if (extension) [out appendFormat:@"• %@\n", DXS(@"dx_shaderlog_advice_extension")];
    [out appendFormat:@"• %@", DXS(@"dx_shaderlog_advice_general")];
    return out;
}

@implementation DXOptimizerPage

- (void)setPatch:(NSString *)p on:(BOOL)on {
    DXInstance *i = self.instance;
    NSArray *old = [i dx:@"disabledPatches"];
    NSMutableArray *disabled = [NSMutableArray arrayWithArray:[old isKindOfClass:NSArray.class] ? old : @[]];
    [disabled removeObject:p];
    if (!on) [disabled addObject:p];
    [i setDx:disabled.count ? disabled : nil key:@"disabledPatches"];
    if (on) [i setDx:nil key:@"optimizerOff"];
    if (on && ![DXProfilePatches(i.profile) containsObject:p]) [i setDx:@"BALANCED" key:@"profile"];
    [self rebuild];
}

- (void)build {
    [self header:DXS(@"dx_page_optimizer") sub:DXS(@"dx_optimizer_subtitle")];
    [self featureOff:@"general.dx_optimizer" title:@"dx_feature_jar_optimizer"];
    if (!self.requireInstance) return;
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    BOOL off = [[i dx:@"optimizerOff"] boolValue];
    DXCard *master = [self cardSelected:!off];
    [self toggle:DXS(@"dx_optimizer_enabled") desc:DXS(@"dx_optimizer_enabled_desc") on:!off in:master change:^(BOOL on) {
        [i setDx:on ? nil : @YES key:@"optimizerOff"];
        [weak rebuild];
    }];

    NSMutableDictionary *report = [NSMutableDictionary new];
    for (id r in DXArr(DXDxFile(i, @"optimizer_report.json"), @"patches")) if (DXStr(r, @"id")) report[DXStr(r, @"id")] = r;
    NSArray *disabled = [[i dx:@"disabledPatches"] isKindOfClass:NSArray.class] ? [i dx:@"disabledPatches"] : @[];
    [self section:DXS(@"dx_section_patches")];
    for (NSString *p in DXPatchIds()) {
        BOOL inProfile = [DXProfilePatches(i.profile) containsObject:p];
        DXCard *c = [self card];
        [self toggle:DXPatchTitle(p) desc:DXPatchText(p) on:inProfile && !off && ![disabled containsObject:p] in:c
              change:^(BOOL on) { [weak setPatch:p on:on]; }];
        if (!inProfile) [self badge:DXS(@"dx_patch_not_in_profile", i.profile) color:DXDim in:c];
        NSDictionary *r = report[p];
        NSString *status = DXStr(r, @"status");
        if ([status isEqualToString:@"applied"]) {
            NSArray *classes = DXArr(r, @"classes") ?: @[];
            NSString *names = [[classes subarrayWithRange:NSMakeRange(0, MIN(3, classes.count))] componentsJoinedByString:@", "];
            if (classes.count > 3) names = [names stringByAppendingString:@" …"];
            [self badge:DXS(@"dx_patch_status_applied", @(DXNum(r, @"sites")), names) color:DXGreen in:c];
        } else if ([status isEqualToString:@"skipped"]) {
            [self badge:DXS(@"dx_patch_status_skipped", DXStr(r, @"reason") ?: @"") color:DXOrange in:c];
        } else if (r) {
            [self badge:DXS(@"dx_patch_status_waiting") color:DXDim in:c];
        }
    }

    [self section:DXS(@"dx_section_integrity")];
    DXCard *integrity = [self card];
    [self dim:DXS(@"dx_integrity_desc") in:integrity];
    NSDictionary *last = DXDxFile(i, @"last_launch.json");
    if (DXStr(last, @"clientJarSha256")) {
        [self text:DXStr(last, @"clientJar") ?: @"" size:13 color:DXWhite bold:YES in:integrity];
        [self mono:[@"SHA-256: " stringByAppendingString:DXStr(last, @"clientJarSha256")] in:integrity];
        if (last[@"clientJarUnchanged"]) {
            BOOL same = DXNum(last, @"clientJarUnchanged") != 0;
            [self badge:DXS(same ? @"dx_integrity_same" : @"dx_integrity_changed") color:same ? DXGreen : DXOrange in:integrity];
        }
    } else [self dim:DXS(@"dx_integrity_after_launch") in:integrity];
    [self button:DXS(@"dx_integrity_verify_now") in:integrity tap:^{ [weak verify]; }];

    [self section:DXS(@"dx_section_restore")];
    DXCard *restore = [self card];
    [self dim:DXS(@"dx_restore_desc") in:restore];
    [self button:DXS(@"dx_restore_button") in:restore tap:^{
        DXConfirm(DXS(@"dx_restore_button"), DXS(@"dx_restore_confirm"), DXS(@"dx_ok"), ^{
            [i setDx:@YES key:@"optimizerOff"];
            [i setDx:@"SAFE" key:@"profile"];
            for (NSString *k in @[@"disabledPatches", @"ramMb", @"xmsMb"]) [i setDx:nil key:k];
            [weak rebuild];
        });
    }];

    [self section:DXS(@"dx_section_shaders")];
    DXCard *shaders = [self card];
    [self dim:DXS(@"dx_shaders_desc") in:shaders];
    [self button:DXS(@"dx_shaders_open_log") in:shaders tap:^{
        DXBackgroundRun(^{
            NSString *text = DXShaderReport(i);
            DXMainRun(^{ if (weak.alive) DXShowText(DXS(@"dx_section_shaders"), text); });
        });
    }];
}

- (void)verify {
    DXInstance *i = self.instance;
    NSString *jar = i.clientJar;
    if (!jar || ![fm fileExistsAtPath:jar]) {
        DXAlert(DXS(@"dx_section_integrity"), DXS(@"dx_integrity_no_jar"));
        return;
    }
    NSString *known = DXStr(DXDxFile(i, @"last_launch.json"), @"clientJarSha256");
    DXBackgroundRun(^{
        NSString *hash = DXHashFile(jar, @"sha256");
        NSString *state = DXS(!known ? @"dx_integrity_first" : [known isEqualToString:hash] ? @"dx_integrity_same" : @"dx_integrity_changed");
        DXMainRun(^{ DXAlert(DXS(@"dx_section_integrity"), [NSString stringWithFormat:@"%@\nSHA-256: %@\n\n%@", jar.lastPathComponent, hash, state]); });
    });
}
@end

#pragma mark - Benchmark

@interface DXBenchmarkPage ()
@property(nonatomic) NSMutableArray<NSString *> *picked;
@end

@implementation DXBenchmarkPage

- (NSArray<NSDictionary *> *)sessions {
    NSString *dir = [self.instance.dxDir stringByAppendingPathComponent:@"benchmarks"];
    NSMutableArray *list = [NSMutableArray new];
    NSArray *names = [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *n in names.reverseObjectEnumerator) {
        if (![n hasSuffix:@".json"]) continue;
        id s = DXReadJSON([dir stringByAppendingPathComponent:n]);
        if (DXNum(s, @"frames") <= 0) continue;
        s[@"file"] = n;
        [list addObject:s];
    }
    return list;
}

- (void)build {
    [self header:DXS(@"dx_page_benchmark") sub:DXS(@"dx_benchmark_subtitle")];
    if (!self.requireInstance) return;
    if (!self.picked) self.picked = [NSMutableArray new];
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    DXCard *how = [self card];
    [self dim:DXS(@"dx_benchmark_howto") in:how];
    BOOL on = ![[i dx:@"benchmarkOff"] boolValue] && ![[i dx:@"optimizerOff"] boolValue];
    [self toggle:DXS(@"dx_benchmark_record") desc:DXS(@"dx_benchmark_record_desc") on:on in:how change:^(BOOL checked) {
        [i setDx:checked ? nil : @YES key:@"benchmarkOff"];
        if (checked) [i setDx:nil key:@"optimizerOff"];
        [weak rebuild];
    }];
    NSArray<NSDictionary *> *sessions = self.sessions;
    if (self.picked.count == 2) [self compare:sessions];
    [self section:DXS(@"dx_section_sessions", @(sessions.count))];
    if (!sessions.count) [self dim:DXS(@"dx_benchmark_empty") in:[self card]];
    for (NSDictionary *s in sessions) {
        NSString *file = s[@"file"];
        DXCard *c = [self cardSelected:[self.picked containsObject:file]];
        [self title:[[file stringByReplacingOccurrencesOfString:@"bench_" withString:@""] stringByDeletingPathExtension] in:c];
        double low = DXDouble(s, @"low1Fps", -1);
        [self dim:DXS(@"dx_bench_line", s[@"avgFps"] ? DXNumText(DXDouble(s, @"avgFps", 0)) : @"—", low >= 0 ? DXNumText(low) : DXS(@"dx_bench_not_enough"),
            DXNumText(DXDouble(s, @"avgFrameMs", 0)), @(DXNum(s, @"heapPeakMb")), @(DXNum(s, @"heapMaxMb")), DXStr(s, @"renderer") ?: @"—",
            DXStr(s, @"javaVersion") ?: @"—", DXStr(s, @"profile") ?: @"—", DXNumText(DXNum(s, @"firstFrameMs") / 1000.0), DXNumText(DXDouble(s, @"durationSec", 0))) in:c];
        NSMutableArray *patches = [NSMutableArray new];
        for (id o in DXArr(s, @"optimizations")) {
            NSString *pid = DXStr(o, @"id");
            if (pid && ![pid isEqualToString:@"benchmark"]) [patches addObject:[NSString stringWithFormat:@"%@ (%@)", pid, DXStr(o, @"status") ?: @"?"]];
        }
        [self text:patches.count ? [patches componentsJoinedByString:@", "] : DXS(@"dx_bench_no_patches") size:11 color:DXPurpleLight bold:NO in:c];
        c.onTap = ^{
            NSMutableArray *picked = weak.picked;
            if ([picked containsObject:file]) [picked removeObject:file];
            else {
                if (picked.count == 2) [picked removeObjectAtIndex:0];
                [picked addObject:file];
            }
            [weak rebuild];
        };
    }
}

- (void)compare:(NSArray<NSDictionary *> *)sessions {
    NSArray *names = [self.picked sortedArrayUsingSelector:@selector(compare:)];
    NSDictionary *a = nil, *b = nil;
    for (NSDictionary *s in sessions) {
        if ([s[@"file"] isEqualToString:names[0]]) a = s;
        if ([s[@"file"] isEqualToString:names[1]]) b = s;
    }
    if (!a || !b) return;
    [self section:DXS(@"dx_section_compare")];
    DXCard *c = [self cardSelected:YES];
    NSArray *rows = @[@[@"dx_bench_avg_fps", @"avgFps", @YES], @[@"dx_bench_low_fps", @"low1Fps", @YES], @[@"dx_bench_frame_ms", @"avgFrameMs", @NO],
        @[@"dx_bench_p99_ms", @"p99FrameMs", @NO], @[@"dx_bench_heap_peak", @"heapPeakMb", @NO], @[@"dx_bench_gc_ms", @"gcTimeMs", @NO],
        @[@"dx_bench_first_frame", @"firstFrameMs", @NO]];
    NSMutableString *text = [NSMutableString new];
    for (NSArray *r in rows) {
        NSString *label = [DXS(r[0]) stringByPaddingToLength:15 withString:@" " startingAtIndex:0];
        double x = DXDouble(a, r[1], -1), y = DXDouble(b, r[1], -1);
        if (x < 0 || y < 0) {
            [text appendFormat:@"%@ —\n", label];
            continue;
        }
        double delta = x == 0 ? 0 : (y - x) / x * 100;
        BOOL better = [r[2] boolValue] ? y > x : y < x;
        [text appendFormat:@"%@ %@ → %@  %+.1f%% %@\n", label, DXNumText(x), DXNumText(y), delta, fabs(delta) < 2 ? @"≈" : better ? @"▲" : @"▼"];
    }
    [self mono:text in:c];
    BOOL same = [DXStr(a, @"renderer") ?: @"" isEqualToString:DXStr(b, @"renderer") ?: @""];
    [self dim:DXS(same ? @"dx_bench_compare_note" : @"dx_bench_compare_warn_renderer") in:c];
}
@end

#pragma mark - DX Core

@implementation DXCorePage
- (void)build {
    [self header:DXS(@"dx_page_core") sub:DXS(@"dx_page_core_sub")];
    [self section:DXS(@"dx_core_section_engine")];
    [self dim:DXS(@"dx_core_engine_text") in:[self card]];
    __weak typeof(self) weak = self;
    if (self.requireInstance) {
        DXInstance *i = self.instance;
        [self section:DXS(@"dx_core_section_fps")];
        DXCard *c = [self card];
        [self dim:DXS(@"dx_core_fps_desc") in:c];
        NSArray *values = @[@0, @30, @45, @60, @90, @120, @144, @260];
        NSMutableArray *labels = [NSMutableArray new];
        for (NSNumber *v in values) [labels addObject:v.intValue == 0 ? DXS(@"dx_core_fps_keep") : v.intValue == 260 ? @"∞" : v.stringValue];
        NSUInteger now = [values indexOfObject:@([[i dx:@"maxFps"] intValue])];
        [self chips:labels selected:now == NSNotFound ? 0 : now in:c tap:^(NSInteger n) {
            [i setDx:n ? values[n] : nil key:@"maxFps"];
            [weak rebuild];
        }];
        [self section:DXS(@"dx_core_section_launch")];
        double ms = DXDouble(DXDxFile(i, @"last_launch.json"), @"clickToJvmMs", -1);
        [self text:ms < 0 ? DXS(@"dx_core_launch_none") : DXS(@"dx_core_launch_time", [NSString stringWithFormat:@"%.1f", ms / 1000])
              size:14 color:ms < 0 ? DXDim : DXWhite bold:NO in:[self card]];
    }
    DXCard *log = [self card];
    [self button:DXS(@"dx_core_show_log") in:log tap:^{
        // Пока лаунчер открыт, журнал игры лежит в latestlog.old.txt, если его запустили заново.
        NSString *home = @(getenv("AME_HOME")), *text = @"";
        for (NSString *n in @[@"latestlog.old.txt", @"latestlog.txt"]) {
            NSString *part = [DXLines([home stringByAppendingPathComponent:n]) componentsJoinedByString:@"\n"];
            if (part.length > 20000) part = [part substringFromIndex:part.length - 20000];
            if (part.length) text = [text stringByAppendingFormat:@"===== %@ =====\n%@\n", n, part];
        }
        DXShowText(DXS(@"dx_core_show_log"), text.length ? text : DXS(@"dx_core_log_empty"));
    }];
    [self button:DXS(@"main_share_logs") in:log tap:^{ DXShareLog(nil); }];
}
@end

#pragma mark - Java

@implementation DXJavaPage
- (void)build {
    [self header:DXS(@"dx_page_java") sub:DXS(@"dx_java_sub")];
    [self section:DXS(@"dx_java_section_installed")];
    NSDictionary *homes = getPrefObject(@"java.java_homes");
    NSArray *versions = [homes.allKeys sortedArrayUsingComparator:^(NSString *a, NSString *b) { return [@(a.intValue) compare:@(b.intValue)]; }];
    for (NSString *v in versions) {
        if (!v.intValue || ![homes[v] isKindOfClass:NSString.class]) continue;
        BOOL builtin = [homes[v] isEqualToString:@"internal"];
        NSString *path = builtin ? [NSString stringWithFormat:@"%@/java_runtimes/java-%@-openjdk", NSBundle.mainBundle.bundlePath, v]
            : [NSString stringWithFormat:@"%s/java_runtimes/%@", getenv("AME_HOME"), homes[v]];
        DXCard *c = [self card];
        [self title:builtin ? DXS(@"dx_java_builtin", v) : DXS(@"dx_java_custom", v, homes[v]) in:c];
        NSString *full = nil;
        for (NSString *l in DXLines([path stringByAppendingPathComponent:@"release"])) {
            if ([l hasPrefix:@"JAVA_VERSION="]) full = [[l substringFromIndex:13] stringByReplacingOccurrencesOfString:@"\"" withString:@""];
        }
        [self dim:[NSString stringWithFormat:@"%@ · arm64", full ?: v] in:c];
        BOOL ok = [fm fileExistsAtPath:[path stringByAppendingPathComponent:@"lib/server/libjvm.dylib"]]
            || [fm fileExistsAtPath:[path stringByAppendingPathComponent:@"jre/lib/server/libjvm.dylib"]];
        [self badge:ok ? @"OK" : DXS(@"dx_java_problem_no_libjvm") color:ok ? DXGreen : DXYellow in:c];
    }
    __weak typeof(self) weak = self;
    [self button:DXS(@"dx_java_manage") in:[self card] tap:^{ [weak open:[LauncherPrefManageJREViewController new]]; }];

    [self section:DXS(@"dx_java_section_choice")];
    DXCard *c = [self card];
    DXInstance *i = self.instance;
    if (!i) {
        [self dim:DXS(@"dx_no_instance_selected") in:c];
        return;
    }
    if (!i.installed) [self dim:DXS(@"dx_java_no_version") in:c];
    NSString *own = [i value:@"javaVersion"];
    int need = i.javaVersion;
    NSString *home = [own isKindOfClass:NSString.class] && own.intValue ? own : nil;
    NSString *chosen = getSelectedJavaHome(need <= 8 ? @"1_16_5_older" : @"1_17_newer", home ? home.intValue : need);
    [self text:DXS(@"dx_java_choice", i.versionId ?: i.mcVersion ?: @"—", @(need), chosen ? chosen.lastPathComponent : DXS(@"dx_java_none"))
          size:14 color:DXWhite bold:NO in:c];
    if (!chosen) [self badge:DXS(@"dx_java_none") color:DXYellow in:c];
}
@end
