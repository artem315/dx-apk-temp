#import "UnzipKit.h"
#import "../LauncherPreferences.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"

#define fm NSFileManager.defaultManager
#define DX_SHADER_MC @"1.21.11"
#define DX_MG @"libmobileglues.dylib"

#pragma mark - Разбор пака

// Требования и настройки шейдерпака (те же правила, что в dx-render: ShaderPack, ShaderOptions).
@interface DXShaderPack : NSObject
@property(nonatomic) BOOL valid, compat, geometry, compute, float32;
@property(nonatomic) NSInteger programs, glsl;
@property(nonatomic) NSMutableDictionary<NSString *, NSArray<NSString *> *> *values;
@property(nonatomic) NSMutableDictionary<NSString *, NSString *> *defaults;
@property(nonatomic) NSMutableSet<NSString *> *toggles;
@property(nonatomic) NSString *error;
@end

@implementation DXShaderPack

static void DXMatch(NSString *pattern, NSString *src, void (^found)(NSTextCheckingResult *m)) {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary new]; });
    NSRegularExpression *r;
    @synchronized (cache) {
        r = cache[pattern] ?: (cache[pattern] = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionAnchorsMatchLines error:nil]);
    }
    [r enumerateMatchesInString:src options:0 range:NSMakeRange(0, src.length) usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) { found(m); }];
}

+ (DXShaderPack *)read:(NSString *)path {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    NSDictionary *attr = [fm attributesOfItemAtPath:path error:nil];
    NSString *key = [NSString stringWithFormat:@"%@|%llu|%@", path, attr.fileSize, attr.fileModificationDate];
    DXShaderPack *p = [cache objectForKey:key];
    if (p) return p;
    p = [DXShaderPack new];
    p.values = [NSMutableDictionary new];
    p.defaults = [NSMutableDictionary new];
    p.toggles = [NSMutableSet new];
    NSError *e = nil;
    UZKArchive *zip = [[UZKArchive alloc] initWithPath:path error:&e];
    NSArray<UZKFileInfo *> *files = [zip listFileInfo:&e];
    if (!files) {
        p.error = e.localizedDescription ?: @"zip";
        return p;
    }
    NSString *root = nil;
    for (UZKFileInfo *f in files) {
        NSRange at = [f.filename rangeOfString:@"shaders/"];
        if (at.location == NSNotFound || (at.location && [f.filename characterAtIndex:at.location - 1] != '/')) continue;
        NSString *rest = [f.filename substringFromIndex:NSMaxRange(at)];
        if ([rest containsString:@"/"]) continue;
        if ([rest hasSuffix:@".fsh"] || [rest hasSuffix:@".vsh"] || [rest isEqualToString:@"shaders.properties"]) {
            NSString *candidate = [f.filename substringToIndex:NSMaxRange(at)];
            if (!root || candidate.length < root.length) root = candidate;
        }
    }
    if (root) {
        p.valid = YES;
        NSMutableSet *programs = [NSMutableSet new];
        for (UZKFileInfo *f in files) {
            if (f.isDirectory || ![f.filename hasPrefix:root]) continue;
            NSString *rel = [f.filename substringFromIndex:root.length], *ext = rel.pathExtension.lowercaseString;
            BOOL program = [@[@"fsh", @"vsh", @"gsh", @"csh"] containsObject:ext];
            if (!program && ![@[@"glsl", @"inc"] containsObject:ext]) continue;
            if (program && ![rel containsString:@"/"]) [programs addObject:rel.stringByDeletingPathExtension];
            if ([ext isEqualToString:@"gsh"]) p.geometry = YES;
            if ([ext isEqualToString:@"csh"]) p.compute = YES;
            if (f.uncompressedSize > 2 << 20 || !f.uncompressedSize) continue;
            @autoreleasepool {
                NSData *data = [zip extractData:f error:nil];
                NSString *src = [[NSString alloc] initWithData:data ?: NSData.data encoding:NSUTF8StringEncoding]
                    ?: [[NSString alloc] initWithData:data ?: NSData.data encoding:NSISOLatin1StringEncoding];
                [p scan:src];
            }
        }
        p.programs = programs.count;
    }
    [cache setObject:p forKey:key];
    return p;
}

- (void)scan:(NSString *)src {
    DXMatch(@"^\\s*#\\s*version\\s+(\\d+)[ \\t]*(\\w*)", src, ^(NSTextCheckingResult *m) {
        self.glsl = MAX(self.glsl, [src substringWithRange:[m rangeAtIndex:1]].integerValue);
        if ([[src substringWithRange:[m rangeAtIndex:2]] isEqualToString:@"compatibility"]) self.compat = YES;
    });
    if ([src containsString:@"local_size_x"]) self.compute = YES;
    if (!self.float32) DXMatch(@"\\b\\w+Format\\s*=\\s*RG?B?A?32F\\b", src, ^(NSTextCheckingResult *m) { self.float32 = YES; });
    for (NSString *pattern in @[@"^[ \\t]*#define[ \\t]+(\\w+)[ \\t]+(-?[\\d.]+)[ \\t]*//[ \\t]*\\[([^\\]\\n]*)\\]",
        @"^[ \\t]*const[ \\t]+(?:float|int)[ \\t]+(\\w+)[ \\t]*=[ \\t]*(-?[\\d.]+)[ \\t]*;[ \\t]*//[ \\t]*\\[([^\\]\\n]*)\\]"]) {
        DXMatch(pattern, src, ^(NSTextCheckingResult *m) {
            NSString *name = [src substringWithRange:[m rangeAtIndex:1]];
            if (self.values[name]) return;
            NSArray *raw = [[src substringWithRange:[m rangeAtIndex:3]] componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            self.values[name] = [raw filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
            self.defaults[name] = [src substringWithRange:[m rangeAtIndex:2]];
        });
    }
    DXMatch(@"^[ \\t]*(?://[ \\t]*)?#define[ \\t]+(\\w+)[ \\t]*(?://.*)?$", src, ^(NSTextCheckingResult *m) {
        [self.toggles addObject:[src substringWithRange:[m rangeAtIndex:1]]];
    });
}

- (BOOL)modern { return self.glsl >= 130; }
- (BOOL)accepts:(NSString *)name value:(NSString *)value {
    if (self.values[name]) return [self.values[name] containsObject:value] || [value isEqualToString:self.defaults[name]];
    return [self.toggles containsObject:name] && ([value isEqualToString:@"true"] || [value isEqualToString:@"false"]);
}
- (BOOL)mobile {
    for (NSString *m in @[@"SHADOW_QUALITY", @"DETAIL_QUALITY", @"CLOUD_QUALITY", @"SSAO_QUALI_DEFINE", @"LIGHTSHAFT_QUALI_DEFINE"]) if (!self.values[m]) return NO;
    return YES;
}
@end

#pragma mark - Пресет для телефона (только файл настроек пака)

static NSDictionary<NSString *, NSString *> *DXPreset(BOOL fps) {
    NSMutableDictionary *m = [@{@"SHADOW_QUALITY": @"0", @"shadowDistance": @"64.0", @"ENTITY_SHADOW": @"-1", @"SSAO_QUALI_DEFINE": @"0",
        @"LIGHTSHAFT_QUALI_DEFINE": @"0", @"DETAIL_QUALITY": @"0", @"CLOUD_QUALITY": @"1", @"WATER_REFLECT_QUALITY": @"1", @"BLOCK_REFLECT_QUALITY": @"0",
        @"WORLD_SPACE_REFLECTIONS": @"-1", @"REFLECTION_RES": @"0.5", @"COLORED_LIGHTING": @"0", @"RAIN_PUDDLES": @"0", @"ANISOTROPIC_FILTER": @"0",
        @"FXAA_DEFINE": @"-1", @"TAA_DEFINE": @"-1", @"MOTION_BLUR_EFFECT": @"-1", @"WORLD_BLUR": @"0", @"LENSFLARE_MODE": @"0", @"CHROMA_ABERRATION": @"0",
        @"CLOUD_SHADOWS": @"false", @"DOUBLE_REIM_CLOUDS": @"false", @"LIGHTSHAFT_SMOKE": @"false"} mutableCopy];
    if (fps) [m addEntriesFromDictionary:@{@"SHADOW_QUALITY": @"-1", @"CLOUD_QUALITY": @"0", @"WATER_REFLECT_QUALITY": @"0", @"BLOOM_ENABLED": @"-1", @"IMPROVED_RAIN_DEFINE": @"0"}];
    return m;
}
static NSString *DXOptionsPath(NSString *pack) { return [pack stringByAppendingString:@".txt"]; }
static NSString *DXOptionsBackup(NSString *pack) { return [pack stringByAppendingString:@".txt.dx-backup"]; }

static NSString *DXApplyPreset(NSString *pack, BOOL fps) {
    DXShaderPack *p = [DXShaderPack read:pack];
    NSString *file = DXOptionsPath(pack), *backup = DXOptionsBackup(pack);
    if (![fm fileExistsAtPath:backup]) {
        // Пустая копия значит, что своих настроек у пака не было.
        if (![fm copyItemAtPath:file toPath:backup error:nil]) [fm createFileAtPath:backup contents:NSData.data attributes:nil];
    }
    NSMutableDictionary *values = DXLoadProperties(file);
    NSMutableArray *skipped = [NSMutableArray new];
    __block NSInteger applied = 0;
    [DXPreset(fps) enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        if ([p accepts:k value:v]) {
            values[k] = v;
            applied++;
        } else [skipped addObject:k];
    }];
    if (!DXSaveProperties(values, file, fps ? @"DX Launcher: MAX_FPS" : @"DX Launcher: BALANCED")) return DXS(@"dx_err_storage");
    NSString *msg = DXS(@"dx_shaders_mobile_applied", @(applied));
    if (skipped.count) msg = [msg stringByAppendingFormat:@"\n%@", DXS(@"dx_shaders_mobile_skipped", [skipped componentsJoinedByString:@", "])];
    return msg;
}

// 0 — нет, 1 — баланс, 2 — максимум FPS
static int DXCurrentPreset(NSString *pack) {
    NSDictionary *values = DXLoadProperties(DXOptionsPath(pack));
    for (int level = 2; level > 0; level--) {
        NSDictionary *preset = DXPreset(level == 2);
        if (![preset[@"SHADOW_QUALITY"] isEqualToString:values[@"SHADOW_QUALITY"] ?: @""]) continue;
        BOOL all = YES;
        for (NSString *k in preset) if (values[k] && ![values[k] isEqualToString:preset[k]]) all = NO;
        if (all) return level;
    }
    return 0;
}

static BOOL DXAutoPreset(NSString *pack) {
    if ([fm fileExistsAtPath:DXOptionsPath(pack)] || ![DXShaderPack read:pack].mobile) return NO;
    DXApplyPreset(pack, NO);
    return YES;
}

#pragma mark - Включённый пак

static NSString *DXShaderConfig(NSString *game, BOOL optifine) {
    return [game stringByAppendingPathComponent:optifine ? @"optionsshaders.txt" : @"config/iris.properties"];
}
static NSString *DXActivePack(NSString *game, BOOL optifine) {
    NSDictionary *p = DXLoadProperties(DXShaderConfig(game, optifine));
    NSString *name = p[@"shaderPack"];
    if (!name.length || [name isEqualToString:@"OFF"] || [name isEqualToString:@"(internal)"]) return nil;
    return !optifine && [p[@"enableShaders"] isEqualToString:@"false"] ? nil : name;
}
static void DXSetActivePack(NSString *game, NSString *name, BOOL optifine) {
    NSString *file = DXShaderConfig(game, optifine);
    NSMutableDictionary *p = DXLoadProperties(file);
    if (optifine) p[@"shaderPack"] = name ?: @"OFF";
    else {
        p[@"enableShaders"] = name ? @"true" : @"false";
        if (name) p[@"shaderPack"] = name;
    }
    if (!DXSaveProperties(p, file, @"DX Launcher")) DXAlert(nil, DXS(@"dx_err_storage"));
}

// «Pack_r5.5.1 (1).zip» -> «Pack_r5.5.1.zip»
static NSString *DXCleanPackName(NSString *file) {
    NSString *base = [file.pathExtension.lowercaseString isEqualToString:@"zip"] ? file.stringByDeletingPathExtension : file;
    NSRegularExpression *copy = [NSRegularExpression regularExpressionWithPattern:@"(?:\\s*\\(\\d+\\))+$" options:0 error:nil];
    NSString *clean = [copy stringByReplacingMatchesInString:base options:0 range:NSMakeRange(0, base.length) withTemplate:@""];
    NSRegularExpression *suffix = [NSRegularExpression regularExpressionWithPattern:@"^(.*\\d\\.\\d+)[_-]\\d{1,2}$" options:0 error:nil];
    clean = [suffix stringByReplacingMatchesInString:clean options:0 range:NSMakeRange(0, clean.length) withTemplate:@"$1"];
    return [(clean.length ? clean : base) stringByAppendingString:@".zip"];
}

#pragma mark - Страница

@interface DXShadersPage ()
@property(nonatomic) BOOL legacy, fabric, optifine, busy;
@property(nonatomic) NSString *step;
@property(nonatomic) NSArray<NSString *> *packs;   // прочитанные паки; nil — ещё читаются
@property(nonatomic, weak) UILabel *stepLabel;
@end

@implementation DXShadersPage

- (NSString *)packsDir { return [self.instance.gameDir stringByAppendingPathComponent:@"shaderpacks"]; }

- (BOOL)has:(NSString *)mod {
    for (NSString *f in [fm contentsOfDirectoryAtPath:self.instance.modsDir error:nil]) {
        NSString *n = f.lowercaseString;
        if ([n hasSuffix:@".jar"] && ([n hasPrefix:mod] || [n containsString:[@"-" stringByAppendingString:mod]] || [n containsString:[@"_" stringByAppendingString:mod]])) return YES;
    }
    return NO;
}

- (void)check:(BOOL)ok text:(NSString *)text in:(DXCard *)c {
    [self text:[(ok ? @"✓ " : @"✗ ") stringByAppendingString:text] size:13 color:ok ? DXGreen : DXYellow bold:NO in:c];
}

- (void)readPacks {
    NSString *dir = self.packsDir;
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSMutableArray *list = [NSMutableArray new];
        for (NSString *f in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
            if (![f.lowercaseString hasSuffix:@".zip"]) continue;
            NSString *path = [dir stringByAppendingPathComponent:f];
            [DXShaderPack read:path];
            [list addObject:path];
        }
        DXMainRun(^{
            weak.packs = list;
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)build {
    [self header:DXS(@"dx_shaders_title") sub:DXS(@"dx_shaders_sub")];
    if (!self.requireInstance) return;
    if (self.busy) {
        DXCard *c = [self cardSelected:YES];
        [self title:DXS(@"dx_shaders_create_title") in:c];
        self.stepLabel = [self dim:self.step ?: DXS(@"dx_loading") in:c];
        return;
    }
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    self.optifine = [i.versionId.lowercaseString containsString:@"optifine"] || [self has:@"optifine"];
    self.fabric = [@[@"fabric", @"quilt"] containsObject:i.loader ?: @""];
    self.legacy = i.releaseTime.length >= 10 && [[i.releaseTime substringToIndex:10] compare:@"2021-03-10"] == NSOrderedAscending;
    [self readiness];

    [self section:DXS(@"dx_shaders_installed")];
    [self button:DXS(@"dx_shaders_import") in:[self card] tap:^{ DXPickFile(@[@"zip"], ^(NSString *path) { [weak import:path]; }); }];
    NSString *active = DXActivePack(i.gameDir, self.optifine);
    if (!self.packs) {
        [self dim:DXS(@"dx_loading") in:[self card]];
        [self readPacks];
    } else if (!self.packs.count) {
        [self dim:DXS(@"dx_shaders_none") in:[self card]];
    }
    for (NSString *p in self.packs) [self pack:p active:[p.lastPathComponent isEqualToString:active ?: @""]];
    if (active) [self button:DXS(@"dx_shaders_disable") in:[self card] tap:^{
        DXSetActivePack(i.gameDir, nil, weak.optifine);
        [weak rebuild];
    }];
    [self section:DXS(@"dx_shaders_notes")];
    DXCard *notes = [self card];
    [self text:DXS(@"dx_shaders_note_ios") size:12 color:DXYellow bold:NO in:notes];
    [self dim:DXS(@"dx_shaders_note_files") in:notes];
    [self dim:DXS(@"dx_shaders_note_perf") in:notes];
}

- (void)readiness {
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    [self section:DXS(@"dx_shaders_ready")];
    DXCard *c = [self card];
    if (self.optifine) [self check:YES text:DXS(@"dx_shaders_check_optifine") in:c];
    else if (!self.fabric) [self check:NO text:DXS(@"dx_shaders_check_loader") in:c];
    else {
        BOOL ok = [self has:@"iris"] && [self has:@"sodium"];
        [self check:ok text:DXS(@"dx_shaders_check_iris") in:c];
        if (!ok) [self button:DXS(@"dx_shaders_install_iris") in:c tap:^{ [weak installIris]; }];
    }
    if ([self has:@"vulkanmod"]) {
        [self check:NO text:DXS(@"dx_shaders_check_vulkanmod") in:c];
        [self button:DXS(@"dx_shaders_disable_vulkanmod") in:c tap:^{
            NSString *dir = weak.instance.modsDir;
            for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
                if (![f.lowercaseString containsString:@"vulkanmod"] || ![f hasSuffix:@".jar"]) continue;
                NSString *p = [dir stringByAppendingPathComponent:f];
                [fm moveItemAtPath:p toPath:[p stringByAppendingString:@".disabled"] error:nil];
            }
            [weak rebuild];
        }];
    }
    if (self.legacy) {
        [self check:NO text:DXS(@"dx_shaders_check_legacy", i.mcVersion) in:c];
        return;
    }
    // «Авто» для 1.17+ включает MobileGlues.
    BOOL mg = [@[DX_MG, @"auto"] containsObject:i.renderer];
    [self check:mg text:DXS(@"dx_shaders_check_ltw") in:c];
    if (!mg) [self button:DXS(@"dx_shaders_use_ltw") in:c tap:^{
        [i setValue:DX_MG key:@"renderer"];
        [weak rebuild];
    }];
    [self check:i.xmx >= 3072 text:DXS(@"dx_shaders_check_memory", @(i.xmx)) in:c];
}

- (void)pack:(NSString *)path active:(BOOL)active {
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    NSString *name = path.lastPathComponent;
    DXCard *c = [self cardSelected:active];
    [self title:name in:c];
    [self dim:DXHumanSize([[fm attributesOfItemAtPath:path error:nil] fileSize]) in:c];
    DXShaderPack *p = [DXShaderPack read:path];
    if (p.error || !p.valid) {
        [self text:p.error ? DXS(@"dx_shaders_unreadable", p.error) : DXS(@"dx_shaders_not_pack") size:12 color:DXYellow bold:NO in:c];
        return;
    }
    NSMutableArray *req = [NSMutableArray arrayWithObject:DXS(@"dx_shaders_req_programs", @(p.programs), @(p.glsl), p.compat ? @" compatibility" : @"")];
    if (p.geometry) [req addObject:DXS(@"dx_shaders_req_geometry")];
    if (p.compute) [req addObject:DXS(@"dx_shaders_req_compute")];
    if (p.float32) [req addObject:DXS(@"dx_shaders_req_float")];
    if (p.modern) [req addObject:DXS(@"dx_shaders_req_ltw")];
    [self dim:[req componentsJoinedByString:@"\n"] in:c];
    if (self.legacy && p.modern) [self text:DXS(@"dx_shaders_pack_legacy", @(p.glsl)) size:13 color:DXYellow bold:YES in:c];
    if (p.modern && (self.legacy || !self.fabric)) {
        [self button:DXS(@"dx_shaders_create_instance", DX_SHADER_MC) in:c tap:^{ [weak createFor:path]; }];
    }
    if (p.mobile) [self mobile:path in:c];
    if (active) [self badge:DXS(@"dx_shaders_active") color:DXGreen in:c];
    else [self button:DXS(@"dx_shaders_enable") in:c tap:^{
        DXSetActivePack(i.gameDir, name, weak.optifine);
        [weak rebuild];
    }];
}

- (void)mobile:(NSString *)path in:(DXCard *)parent {
    __weak typeof(self) weak = self;
    DXCard *c = [self subCardIn:parent];
    [self title:DXS(@"dx_shaders_mobile_title") in:c];
    [self dim:DXS(@"dx_shaders_mobile_desc", path.lastPathComponent) in:c];
    int level = DXCurrentPreset(path);
    NSArray *states = @[@"dx_shaders_mobile_none", @"dx_shaders_mobile_balanced_on", @"dx_shaders_mobile_fps_on"];
    [self text:DXS(states[level]) size:13 color:level ? DXGreen : DXDim bold:NO in:c];
    [self buttons:@[DXS(@"dx_shaders_mobile_balanced"), DXS(@"dx_shaders_mobile_fps")] in:c tap:^(NSInteger n, DXButton *b) {
        NSString *msg = DXApplyPreset(path, n == 1);
        [weak rebuild];
        DXAlert(nil, msg);
    }];
    if ([fm fileExistsAtPath:DXOptionsBackup(path)]) [self button:DXS(@"dx_shaders_mobile_restore") in:c tap:^{
        NSString *file = DXOptionsPath(path), *backup = DXOptionsBackup(path);
        [fm removeItemAtPath:file error:nil];
        if ([[fm attributesOfItemAtPath:backup error:nil] fileSize]) [fm moveItemAtPath:backup toPath:file error:nil];
        else [fm removeItemAtPath:backup error:nil];
        [weak rebuild];
    }];
    NSInteger scale = getPrefInt(@"video.resolution");
    [self dim:DXS(@"dx_shaders_mobile_scale", @(scale)) in:c];
    if (scale > 70) [self button:DXS(@"dx_shaders_mobile_scale_set") in:c tap:^{
        setPrefInt(@"video.resolution", 70);
        [weak rebuild];
    }];
}

- (void)installIris {
    DXInstance *i = self.instance;
    BOOL iris = [self has:@"iris"], sodium = [self has:@"sodium"];
    DXModStore *store = [[DXModStore alloc] initWithInstance:i];
    __weak typeof(self) weak = self;
    self.busy = YES;
    self.step = DXS(@"dx_mods_installing");
    [self rebuild];
    DXBackgroundRun(^{
        NSMutableArray *result = [NSMutableArray new];
        for (NSString *project in @[@"sodium", @"iris"]) {
            if ([project isEqualToString:@"iris"] ? iris : sodium) continue;
            NSError *e = nil;
            NSArray *versions = DXModrinthVersions(project, i.mcVersion, i.loader, &e);
            NSString *report = versions.count ? [store install:versions[0] error:&e] : nil;
            [result addObject:report ?: e ? DXS(@"dx_mod_install_failed", e.localizedDescription) : DXS(@"dx_shaders_no_version", project, i.mcVersion)];
        }
        // Второй мод мог стоять раньше и быть старее: подбираем пару.
        NSError *e = nil;
        NSString *fixed = [store fixProblems:nil error:&e];
        if (!fixed || fixed.length) [result addObject:fixed ?: e.localizedDescription ?: @""];
        DXMainRun(^{
            weak.busy = NO;
            if (weak.alive) [weak rebuild];
            DXAlert(nil, [result componentsJoinedByString:@"\n"]);
        });
    });
}

// Копия сверяется с источником по SHA-256, сам пак не меняется.
static NSString *DXCopyPack(NSString *from, NSString *to, NSError **error) {
    NSString *part = [to stringByAppendingString:@".part"];
    [fm createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:part error:nil];
    if (![fm copyItemAtPath:from toPath:part error:error]) return nil;
    NSString *hash = DXHashFile(from, @"sha256");
    if (!hash.length || ![hash isEqualToString:DXHashFile(part, @"sha256")]) {
        [fm removeItemAtPath:part error:nil];
        if (error) *error = DXError(DXS(@"dx_err_hash"));
        return nil;
    }
    [fm removeItemAtPath:to error:nil];
    return [fm moveItemAtPath:part toPath:to error:error] ? hash : nil;
}

- (void)import:(NSString *)path {
    NSString *name = DXCleanPackName(path.lastPathComponent), *target = [self.packsDir stringByAppendingPathComponent:name];
    __weak typeof(self) weak = self;
    void (^copy)(void) = ^{
        DXBackgroundRun(^{
            NSError *e = nil;
            NSString *msg, *hash;
            if (![DXShaderPack read:path].valid) msg = DXS(@"dx_shaders_not_pack");
            else if (!(hash = DXCopyPack(path, target, &e))) msg = DXS(@"dx_shaders_import_failed", e.localizedDescription);
            else {
                msg = DXS(@"dx_shaders_imported", name, [hash substringToIndex:16]);
                if (DXAutoPreset(target)) msg = [msg stringByAppendingFormat:@"\n%@", DXS(@"dx_shaders_mobile_auto")];
            }
            DXMainRun(^{
                weak.packs = nil;
                if (weak.alive) [weak rebuild];
                DXAlert(nil, msg);
            });
        });
    };
    if ([fm fileExistsAtPath:target]) DXConfirm(nil, DXS(@"dx_shaders_replace", name), DXS(@"dx_ok"), copy);
    else copy();
}

// Новая сборка под пак на GLSL 1.30+: Fabric, Sodium, Iris, MobileGlues.
- (void)createFor:(NSString *)pack {
    __weak typeof(self) again = self;
    if (DXAskVPNOff(^{ [again createFor:pack]; })) return;
    self.busy = YES;
    self.step = nil;
    [self rebuild];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    __weak typeof(self) weak = self;
    DXInstance *made = [DXInstance create:[pack.lastPathComponent.stringByDeletingPathExtension stringByAppendingString:@" (Iris)"] version:DX_SHADER_MC icon:@"fabric"];
    [made setValue:DX_MG key:@"renderer"];
    void (^step)(NSString *) = ^(NSString *s) {
        DXMainRun(^{
            weak.step = DXS(@"dx_shaders_create_step", s);
            weak.stepLabel.text = weak.step;
        });
    };
    DXBackgroundRun(^{
        NSError *e = nil;
        step(@"Fabric " DX_SHADER_MC);
        NSString *loader = DXLoaderVersions(@"fabric", DX_SHADER_MC, &e).firstObject;
        BOOL ok = loader && DXInstallLoader(made, @"fabric", DX_SHADER_MC, loader, &e);
        DXModStore *store = [[DXModStore alloc] initWithInstance:made];
        for (NSString *project in @[@"sodium", @"iris"]) {
            if (!ok) break;
            step(project);
            NSArray *versions = DXModrinthVersions(project, DX_SHADER_MC, @"fabric", &e);
            NSDictionary *v = versions.firstObject;
            for (NSDictionary *x in versions) {
                if (![DXStr(x, @"version_type") isEqualToString:@"release"]) continue;
                v = x;
                break;
            }
            if (!v && !e) e = DXError(DXS(@"dx_shaders_no_version", project, DX_SHADER_MC));
            ok = v && [store install:v error:&e];
        }
        if (ok) [store fixProblems:nil error:nil];
        if (ok) {
            step(pack.lastPathComponent);
            NSString *target = [made.gameDir stringByAppendingFormat:@"/shaderpacks/%@", pack.lastPathComponent];
            ok = DXCopyPack(pack, target, &e) != nil;
            if (ok) DXAutoPreset(target);
        }
        DXMainRun(^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            weak.busy = NO;
            if (ok) {
                DXSetActivePack(made.gameDir, pack.lastPathComponent, NO);
                [made select];
                weak.instance = made;
                weak.packs = nil;
            } else [made removeWithFiles:YES];
            if (weak.alive) [weak rebuild];
            DXAlert(nil, ok ? DXS(@"dx_shaders_create_done", made.name, DX_SHADER_MC) : DXS(@"dx_shaders_create_failed", e.localizedDescription ?: @""));
        });
    });
}
@end
