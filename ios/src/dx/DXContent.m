#import "UnzipKit.h"
#import "../LauncherPreferences.h"
#import "../utils.h"
#import "DXKit.h"
#import "DXNet.h"
#import "DXContent.h"
#import "DXForgeMods.h"
#import "DXPages.h"

#define fm NSFileManager.defaultManager
#define DX_MODRINTH @"https://api.modrinth.com/v2/"
#define DX_CURSE @"https://api.curseforge.com/v1/"

static NSString *DXQuery(NSString *s) {
    static NSCharacterSet *allowed;
    if (!allowed) allowed = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @"";
}

static NSArray<NSDictionary *> *DXDicts(id list) {
    if (![list isKindOfClass:NSArray.class]) return nil;
    return [list filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id o, NSDictionary *b) { return [o isKindOfClass:NSDictionary.class]; }]];
}

static BOOL DXFail(NSError **error, NSString *message) {
    if (error) *error = DXError(message);
    return NO;
}

#pragma mark - Modrinth

NSArray<NSDictionary *> *DXModrinthSearch(NSString *query, NSString *type, NSString *mc, NSString *loader, NSString *category, NSString *sort, NSError **error) {
    NSMutableString *facets = [NSMutableString stringWithFormat:@"[[\"project_type:%@\"]", type];
    if (mc.length) [facets appendFormat:@",[\"versions:%@\"]", mc];
    if (loader.length) [facets appendFormat:@",[\"categories:%@\"]", loader];
    if (category.length) [facets appendFormat:@",[\"categories:%@\"]", category];
    [facets appendString:@"]"];
    NSMutableString *url = [NSMutableString stringWithFormat:DX_MODRINTH @"search?limit=30&index=%@&facets=%@", sort ?: @"relevance", DXQuery(facets)];
    if (query.length) [url appendFormat:@"&query=%@", DXQuery(query)];
    return DXDicts(DXArr(DXFetchJSON(url, nil, error), @"hits"));
}

NSArray<NSDictionary *> *DXModrinthVersions(NSString *project, NSString *mc, NSString *loader, NSError **error) {
    NSMutableString *url = [NSMutableString stringWithFormat:DX_MODRINTH @"project/%@/version?", DXQuery(project)];
    if (loader.length) [url appendFormat:@"loaders=%@&", DXQuery([NSString stringWithFormat:@"[\"%@\"]", loader])];
    if (mc.length) [url appendFormat:@"game_versions=%@", DXQuery([NSString stringWithFormat:@"[\"%@\"]", mc])];
    return DXDicts(DXFetchJSON(url, nil, error));
}

NSDictionary *DXModrinthFile(NSDictionary *version) {
    NSArray *files = DXDicts(DXArr(version, @"files"));
    for (NSDictionary *f in files) if (DXNum(f, @"primary")) return f;
    return files.firstObject;
}

BOOL DXModrinthDownload(NSDictionary *file, NSString *path, NSError **error) {
    NSString *url = DXStr(file, @"url");
    NSDictionary *hashes = DXObj(file, @"hashes");
    NSString *name = DXStr(hashes, @"sha512") ? @"sha512" : @"sha1";
    if (![url hasPrefix:@"https://cdn.modrinth.com/"]) return DXFail(error, DXS(@"dx_err_http"));
    if (!DXStr(hashes, name)) return DXFail(error, DXS(@"dx_err_hash"));
    return DXDownload(url, path, name, DXStr(hashes, name), DXNum(file, @"size"), nil, nil, error);
}

#pragma mark - CurseForge

BOOL DXCurseKeyOk(NSString *key) {
    return [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 20;
}

static NSDictionary *DXCurseHeaders(void) { return @{@"x-api-key": getPrefObject(@"general.dx_cf_key") ?: @""}; }

static int DXCurseLoader(NSString *loader) {
    return [@{@"forge": @1, @"fabric": @4, @"quilt": @5, @"neoforge": @6}[loader ?: @""] intValue];
}

NSArray<NSDictionary *> *DXCurseSearch(NSString *query, BOOL modpacks, NSString *mc, NSString *loader, NSError **error) {
    NSMutableString *url = [NSMutableString stringWithFormat:DX_CURSE @"mods/search?gameId=432&classId=%d&pageSize=30&sortField=2&sortOrder=desc", modpacks ? 4471 : 6];
    if (query.length) [url appendFormat:@"&searchFilter=%@", DXQuery(query)];
    if (mc.length) [url appendFormat:@"&gameVersion=%@", DXQuery(mc)];
    if (DXCurseLoader(loader)) [url appendFormat:@"&modLoaderType=%d", DXCurseLoader(loader)];
    return DXDicts(DXArr(DXFetchJSON(url, DXCurseHeaders(), error), @"data"));
}

NSArray<NSDictionary *> *DXCurseFiles(long long project, NSString *mc, NSString *loader, NSError **error) {
    NSMutableString *url = [NSMutableString stringWithFormat:DX_CURSE @"mods/%lld/files?pageSize=30", project];
    if (mc.length) [url appendFormat:@"&gameVersion=%@", DXQuery(mc)];
    if (DXCurseLoader(loader)) [url appendFormat:@"&modLoaderType=%d", DXCurseLoader(loader)];
    return DXDicts(DXArr(DXFetchJSON(url, DXCurseHeaders(), error), @"data"));
}

int DXCurseDownload(NSDictionary *file, NSString *path, NSError **error) {
    NSString *url = DXStr(file, @"downloadUrl");
    if (!url.length) return -1;
    if (![url hasPrefix:@"https://edge.forgecdn.net/"] && ![url hasPrefix:@"https://mediafilez.forgecdn.net/"]) {
        DXFail(error, DXS(@"dx_err_http"));
        return 0;
    }
    NSString *sha1 = nil;
    for (NSDictionary *h in DXDicts(DXArr(file, @"hashes"))) if (DXNum(h, @"algo") == 1) sha1 = DXStr(h, @"value");
    return DXDownload(url, path, @"sha1", sha1, DXNum(file, @"fileLength"), nil, nil, error) ? 1 : 0;
}

#pragma mark - Совместимость модов

// Версия как в Fabric: числа через точку, после «-» предварительная, после «+» сборка (не сравнивается).
static NSArray *DXSemver(NSString *s, NSString **pre, BOOL *wild) {
    s = [s componentsSeparatedByString:@"+"].firstObject;
    NSRange dash = [s rangeOfString:@"-"];
    *pre = dash.length ? [s substringFromIndex:NSMaxRange(dash)] : nil;
    if (dash.length) s = [s substringToIndex:dash.location];
    NSMutableArray *out = [NSMutableArray new];
    NSCharacterSet *other = NSCharacterSet.decimalDigitCharacterSet.invertedSet;
    for (NSString *part in [s componentsSeparatedByString:@"."]) {
        if (wild && [@[@"x", @"X", @"*"] containsObject:part]) {
            *wild = YES;
            break;
        }
        if (!part.length || [part rangeOfCharacterFromSet:other].length) return nil;
        [out addObject:@(part.longLongValue)];
    }
    return out;
}

static NSComparisonResult DXSemverCompare(NSArray *a, NSString *preA, NSArray *b, NSString *preB) {
    for (NSUInteger n = 0; n < MAX(a.count, b.count); n++) {
        NSComparisonResult r = [n < a.count ? a[n] : @0 compare:n < b.count ? b[n] : @0];
        if (r != NSOrderedSame) return r;
    }
    if (!preA || !preB) return preA ? NSOrderedAscending : preB ? NSOrderedDescending : NSOrderedSame;
    return [preA compare:preB options:NSNumericSearch];
}

static int DXTermFits(NSString *version, NSString *term) {
    if ([term isEqualToString:@"*"]) return 1;
    NSString *op = @"=";
    for (NSString *o in @[@">=", @"<=", @">", @"<", @"=", @"~", @"^"]) {
        if (![term hasPrefix:o]) continue;
        op = o;
        term = [term substringFromIndex:o.length];
        break;
    }
    NSString *preV, *preT;
    BOOL wild = NO;
    NSArray *v = DXSemver(version, &preV, NULL), *t = DXSemver(term, &preT, &wild);
    if (!v || !t) return [version isEqualToString:term] ? 1 : -1;
    // «0.8.x», «~1.2.3» и «^1.2»: сколько первых чисел обязаны совпасть.
    NSUInteger same = wild ? t.count : [op isEqualToString:@"~"] ? MIN(t.count, 2) : [op isEqualToString:@"^"] ? 1 : 0;
    if (wild || same) {
        for (NSUInteger n = 0; n < same; n++) if (![n < v.count ? v[n] : @0 isEqual:t[n]]) return 0;
        if (wild) return 1;
        op = @">=";
    }
    NSComparisonResult r = DXSemverCompare(v, preV, t, preT);
    if ([op isEqualToString:@">="]) return r != NSOrderedAscending;
    if ([op isEqualToString:@"<="]) return r != NSOrderedDescending;
    if ([op isEqualToString:@">"]) return r == NSOrderedDescending;
    if ([op isEqualToString:@"<"]) return r == NSOrderedAscending;
    return r == NSOrderedSame;
}

int DXVersionFits(NSString *version, id rule) {
    if ([rule isKindOfClass:NSArray.class]) {
        int best = 0;
        for (id r in rule) {
            int fits = DXVersionFits(version, r);
            if (fits == 1) return 1;
            if (fits) best = fits;
        }
        return best;
    }
    if (![rule isKindOfClass:NSString.class]) return -1;
    int all = 1;
    for (NSString *term in [rule componentsSeparatedByString:@" "]) {
        if (!term.length) continue;
        int fits = DXTermFits(version, term);
        if (!fits) return 0;
        if (fits < 0) all = -1;
    }
    return all;
}

static NSString *DXShortVersion(NSString *v) { return [v componentsSeparatedByString:@"+"].firstObject; }

static NSDictionary *DXFabricMod(NSString *path) {
    NSData *raw = [[[UZKArchive alloc] initWithPath:path error:nil] extractDataFromFile:@"fabric.mod.json" error:nil];
    if (!raw) return nil;
    // Часть модов оставляет в строках настоящие переносы: для JSON это ошибка, а Fabric их принимает.
    NSMutableData *data = raw.mutableCopy;
    unsigned char *bytes = data.mutableBytes;
    for (NSUInteger n = 0; n < data.length; n++) if (bytes[n] < 32) bytes[n] = ' ';
    id o = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *modId = DXStr(o, @"id"), *version = DXStr(o, @"version");
    if (!modId || !version) return nil;
    NSMutableArray *ids = [NSMutableArray arrayWithObject:modId];
    for (id p in DXArr(o, @"provides")) if ([p isKindOfClass:NSString.class]) [ids addObject:p];
    return @{@"path": path, @"id": modId, @"ids": ids, @"version": version, @"name": DXStr(o, @"name") ?: modId,
        @"depends": DXObj(o, @"depends") ?: @{}, @"breaks": DXObj(o, @"breaks") ?: @{}};
}

static NSArray<NSDictionary *> *DXFabricMods(NSString *dir) {
    NSMutableArray *mods = [NSMutableArray new];
    for (NSString *f in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        if (![f.lowercaseString hasSuffix:@".jar"]) continue;
        @autoreleasepool {
            NSDictionary *m = DXFabricMod([dir stringByAppendingPathComponent:f]);
            if (m) [mods addObject:m];
        }
    }
    return mods;
}

static BOOL DXForgeLoader(NSString *loader) { return [loader isEqualToString:@"forge"] || [loader isEqualToString:@"neoforge"]; }

// В одном файле Forge может быть несколько модов. NeoForge читает свой файл описания, а при его отсутствии общий.
static NSArray<NSDictionary *> *DXForgeJar(NSString *path, NSString *loader) {
    UZKArchive *zip = [[UZKArchive alloc] initWithPath:path error:nil];
    NSData *toml = [loader isEqualToString:@"neoforge"] ? [zip extractDataFromFile:@"META-INF/neoforge.mods.toml" error:nil] : nil;
    if (!toml) toml = [zip extractDataFromFile:@"META-INF/mods.toml" error:nil];
    NSString *text = toml ? [[NSString alloc] initWithData:toml encoding:NSUTF8StringEncoding] : nil;
    if (!text) return @[];
    NSData *raw = [zip extractDataFromFile:@"META-INF/MANIFEST.MF" error:nil];
    NSString *manifest = raw ? [[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding] : nil, *version = nil;
    for (NSString *line in [manifest componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if ([line hasPrefix:@"Implementation-Version:"])
            version = [[line substringFromIndex:23] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    NSMutableArray *out = [NSMutableArray new];
    for (NSDictionary *m in DXForgeParse(text, version)) {
        NSMutableDictionary *mod = m.mutableCopy;
        mod[@"path"] = path;
        mod[@"ids"] = @[m[@"id"]];
        mod[@"forge"] = @YES;
        [out addObject:mod];
    }
    return out;
}

static NSArray<NSDictionary *> *DXJarMods(NSString *path, NSString *loader) {
    if (DXForgeLoader(loader)) return DXForgeJar(path, loader);
    NSDictionary *m = DXFabricMod(path);
    return m ? @[m] : @[];
}

static NSArray<NSDictionary *> *DXInstalledMods(NSString *dir, NSString *loader, NSString *mc) {
    if (!DXForgeLoader(loader)) return DXFabricMods(dir);
    NSMutableArray *mods = [NSMutableArray new];
    for (NSString *f in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)]) {
        if (![f.lowercaseString hasSuffix:@".jar"]) continue;
        @autoreleasepool {
            [mods addObjectsFromArray:DXForgeJar([dir stringByAppendingPathComponent:f], loader)];
        }
    }
    // Мод для другой версии Minecraft — тоже ошибка запуска. Снапшоты с буквами в имени не сравниваются.
    if (mc.length && [mc rangeOfString:@"^[0-9]+([.][0-9]+)+$" options:NSRegularExpressionSearch].length)
        [mods addObject:@{@"id": @"minecraft", @"ids": @[@"minecraft"], @"version": mc, @"name": @"Minecraft", @"depends": @{}, @"breaks": @{}}];
    return mods;
}

// Моды внутри других модов (Jar-in-Jar): они уже есть, хотя отдельного файла нет.
static BOOL DXForgeNested(NSString *dir, NSString *modId, NSString *loader) {
    static NSMutableDictionary<NSString *, NSSet *> *cache;
    @synchronized (DXModStore.class) {
        if (!cache) cache = [NSMutableDictionary new];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![f.lowercaseString hasSuffix:@".jar"]) continue;
            NSString *path = [dir stringByAppendingPathComponent:f];
            NSString *key = [NSString stringWithFormat:@"%@ %llu", path, [fm attributesOfItemAtPath:path error:nil].fileSize];
            if (!cache[key]) @autoreleasepool {
                NSMutableSet *ids = [NSMutableSet new];
                UZKArchive *zip = [[UZKArchive alloc] initWithPath:path error:nil];
                NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dx-nested.jar"];
                for (NSString *n in [zip listFilenames:nil]) {
                    if (![n hasPrefix:@"META-INF/jarjar/"] || ![n hasSuffix:@".jar"]) continue;
                    if (![[zip extractDataFromFile:n error:nil] writeToFile:tmp atomically:NO]) continue;
                    for (NSDictionary *m in DXForgeJar(tmp, loader)) [ids addObject:m[@"id"]];
                }
                [fm removeItemAtPath:tmp error:nil];
                cache[key] = ids;
            }
            if ([cache[key] containsObject:modId]) return YES;
        }
    }
    return NO;
}

// Моды, без которых другие не запустятся: их лаунчер может поставить сам.
static NSDictionary *DXMissingMods(BOOL forge) {
    if (forge) return @{@"geckolib": @"geckolib", @"architectury": @"architectury-api", @"curios": @"curios", @"balm": @"balm",
        @"cloth_config": @"cloth-config", @"kotlinforforge": @"kotlin-for-forge", @"moonlight": @"moonlight", @"patchouli": @"patchouli",
        @"creativecore": @"creativecore", @"yungsapi": @"yungs-api", @"sophisticatedcore": @"sophisticated-core", @"terrablender": @"terrablender",
        @"embeddium": @"embeddium", @"sodium": @"sodium"};
    return @{@"fabric-api": @"fabric-api", @"fabric": @"fabric-api", @"sodium": @"sodium", @"fabric-language-kotlin": @"fabric-language-kotlin"};
}

static NSArray<NSDictionary *> *DXProblemsIn(NSArray<NSDictionary *> *mods, NSString *dir, NSString *loader) {
    NSMutableDictionary<NSString *, NSMutableArray *> *byId = [NSMutableDictionary new];
    for (NSDictionary *m in mods) for (NSString *n in m[@"ids"]) {
        if (!byId[n]) byId[n] = [NSMutableArray new];
        [byId[n] addObject:m];
    }
    NSMutableArray *problems = [NSMutableArray new];
    for (NSDictionary *m in mods) {
        if (byId[m[@"id"]].count > 1) continue;         // из двух версий мода загрузчик сам выбирает одну
        BOOL forge = m[@"forge"] != nil;
        for (NSString *kind in @[@"depends", @"breaks"]) {
            BOOL breaks = [kind isEqualToString:@"breaks"];
            [m[kind] enumerateKeysAndObjectsUsingBlock:^(NSString *other, id rule, BOOL *stop) {
                NSArray *found = byId[other];
                BOOL optional = forge && [rule isKindOfClass:NSDictionary.class];
                if (optional) rule = rule[@"optional"];
                if (!found.count) {
                    if (!breaks && !optional && DXMissingMods(forge)[other] && !(forge && DXForgeNested(dir, other, loader))) [problems addObject:@{@"owner": m, @"id": other}];
                    return;
                }
                for (NSDictionary *t in found) {
                    if (t == m || (forge ? DXMavenFits(t[@"version"], rule) : DXVersionFits(t[@"version"], rule)) != (breaks ? 1 : 0)) return;
                    // NeoForge считает 1.21.1 совместимым с 1.21 (так помечены Iris и JEI), поэтому подходит и первая версия ветки.
                    NSArray *n = !breaks && !t[@"path"] ? [t[@"version"] componentsSeparatedByString:@"."] : nil;
                    if (n.count > 2 && DXMavenFits([NSString stringWithFormat:@"%@.%@", n[0], n[1]], rule) == 1) return;
                }
                [problems addObject:@{@"owner": m, @"target": found[0], @"id": other}];
            }];
        }
    }
    return problems;
}

NSArray<NSDictionary *> *DXModProblems(NSString *modsDir, NSString *loader, NSString *mc) {
    if (!DXForgeLoader(loader) && ![@[@"fabric", @"quilt"] containsObject:loader ?: @""]) return @[];
    return DXProblemsIn(DXInstalledMods(modsDir, loader, mc), modsDir, loader);
}

NSString *DXModProblemText(NSDictionary *p) {
    NSDictionary *owner = p[@"owner"], *target = p[@"target"];
    if (!target) return DXS(@"dx_compat_missing", owner[@"name"], p[@"id"]);
    return DXS(@"dx_compat_conflict", owner[@"name"], DXShortVersion(owner[@"version"]), target[@"name"], DXShortVersion(target[@"version"]));
}

#pragma mark - Моды сборки

@implementation DXMod
@end

@interface DXModStore ()
@property(nonatomic) NSString *mods, *dx, *mc, *loader, *backupDir;
@end

@implementation DXModStore

- (instancetype)initWithInstance:(DXInstance *)i { return [self initWithMods:i.modsDir dx:i.dxDir mc:i.mcVersion loader:i.loader]; }

- (instancetype)initWithMods:(NSString *)mods dx:(NSString *)dx mc:(NSString *)mc loader:(NSString *)loader {
    self = [super init];
    self.mods = mods;
    self.dx = dx;
    self.mc = mc;
    self.loader = loader;
    return self;
}

- (NSArray<DXMod *> *)list:(NSError **)networkError {
    NSMutableArray<DXMod *> *list = [NSMutableArray new];
    for (NSString *name in [fm contentsOfDirectoryAtPath:self.mods error:nil]) {
        NSString *low = name.lowercaseString;
        BOOL jar = [low hasSuffix:@".jar"];
        if (!jar && ![low hasSuffix:@".jar.disabled"]) continue;
        DXMod *m = [DXMod new];
        m.path = [self.mods stringByAppendingPathComponent:name];
        m.enabled = jar;
        m.sha1 = DXHashFile(m.path, @"sha1");
        m.title = jar ? name : name.stringByDeletingPathExtension;
        [list addObject:m];
    }
    if (list.count) {
        id known = DXPostJSON(DX_MODRINTH @"version_files", nil, @{@"hashes": [list valueForKey:@"sha1"], @"algorithm": @"sha1"}, networkError);
        for (DXMod *m in list) {
            NSDictionary *v = DXObj(known, m.sha1);
            if (!v) continue;
            m.project = DXStr(v, @"project_id");
            m.versionId = DXStr(v, @"id");
            m.number = DXStr(v, @"version_number");
            if (DXStr(v, @"name").length) m.title = DXStr(v, @"name");
        }
    }
    [list sortUsingComparator:^(DXMod *a, DXMod *b) { return [a.title localizedCaseInsensitiveCompare:b.title]; }];
    return list;
}

- (NSInteger)checkUpdates:(NSArray<DXMod *> *)mods error:(NSError **)error {
    NSMutableArray *hashes = [NSMutableArray new];
    for (DXMod *m in mods) if (m.project) [hashes addObject:m.sha1];
    if (!hashes.count || !self.loader) return 0;
    id updates = DXPostJSON(DX_MODRINTH @"version_files/update", nil,
        @{@"hashes": hashes, @"algorithm": @"sha1", @"loaders": @[self.loader], @"game_versions": @[self.mc]}, error);
    NSInteger count = 0;
    for (DXMod *m in mods) {
        NSDictionary *v = DXObj(updates, m.sha1);
        if (!v || [DXStr(v, @"id") isEqualToString:m.versionId ?: @""]) continue;
        m.update = v;
        count++;
    }
    return count;
}

- (BOOL)setEnabled:(BOOL)enabled mod:(DXMod *)m error:(NSError **)error {
    if (m.enabled == enabled) return YES;
    NSString *target = enabled ? m.path.stringByDeletingPathExtension : [m.path stringByAppendingString:@".disabled"];
    if (![fm moveItemAtPath:m.path toPath:target error:error]) return NO;
    m.path = target;
    m.enabled = enabled;
    return YES;
}

- (BOOL)backup:(NSString *)path move:(BOOL)move error:(NSError **)error {
    if (!self.backupDir) {
        NSDateFormatter *f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"yyyyMMdd_HHmmss";
        self.backupDir = [NSString stringWithFormat:@"%@/mod_backups/%@", self.dx, [f stringFromDate:NSDate.date]];
    }
    if (![fm createDirectoryAtPath:self.backupDir withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *target = [self.backupDir stringByAppendingPathComponent:path.lastPathComponent];
    [fm removeItemAtPath:target error:nil];
    return move ? [fm moveItemAtPath:path toPath:target error:error] : [fm copyItemAtPath:path toPath:target error:error];
}

- (BOOL)remove:(DXMod *)m error:(NSError **)error { return [self backup:m.path move:YES error:error]; }

// Имя файла приходит с сервера: допускается только имя без пути.
- (NSString *)target:(NSString *)name error:(NSError **)error {
    if (name.length && ![name containsString:@"/"] && ![name containsString:@"\\"] && ![name hasPrefix:@"."]) {
        return [self.mods stringByAppendingPathComponent:name];
    }
    DXFail(error, DXS(@"dx_err_http"));
    return nil;
}

- (BOOL)update:(DXMod *)m error:(NSError **)error {
    NSDictionary *file = DXModrinthFile(m.update);
    NSString *target = [self target:DXStr(file, @"filename") error:error];
    if (!target || ![self backup:m.path move:NO error:error]) return NO;
    if (!m.enabled) target = [target stringByAppendingString:@".disabled"];
    if (!DXModrinthDownload(file, target, error)) return NO;
    if (![target isEqualToString:m.path]) [fm removeItemAtPath:m.path error:nil];
    return YES;
}

- (NSString *)install:(NSDictionary *)version error:(NSError **)error {
    NSMutableSet *installed = [NSMutableSet new];
    for (DXMod *m in [self list:nil]) if (m.project && m.enabled) [installed addObject:m.project];
    NSMutableArray *report = [NSMutableArray new], *warnings = [NSMutableArray new];
    if (![self install:version installed:installed report:report warnings:warnings depth:0 error:error]) return nil;
    NSArray *problems = DXModProblems(self.mods, self.loader, self.mc);
    for (NSDictionary *p in problems) [warnings addObject:DXModProblemText(p)];
    if (problems.count) [warnings addObject:DXS(@"dx_compat_later")];
    for (NSString *w in warnings) [report addObject:[@"⚠ " stringByAppendingString:w]];
    return [report componentsJoinedByString:@"\n"];
}

- (NSString *)fixProblems:(void (^)(NSString *))step error:(NSError **)error {
    NSMutableArray *report = [NSMutableArray new];
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dx-compat.jar"];
    for (int round = 0; round < 10; round++) {
        NSArray<NSDictionary *> *mods = DXInstalledMods(self.mods, self.loader, self.mc), *problems = DXProblemsIn(mods, self.mods, self.loader);
        if (!problems.count) return [report componentsJoinedByString:@"\n"];
        NSDictionary *p = problems[0];
        BOOL fixed = NO;
        // Сначала пробуем сменить мод, на который жалуются, потом тот, который жалуется.
        for (NSDictionary *mod in p[@"target"] ? @[p[@"target"], p[@"owner"]] : @[NSNull.null]) {
            NSDictionary *old = [mod isKindOfClass:NSDictionary.class] ? mod : nil;
            if (old && !old[@"path"]) continue;                         // это сам Minecraft
            NSString *project = DXMissingMods(DXForgeLoader(self.loader))[p[@"id"]], *current = nil;
            if (old) {
                NSString *sha1 = DXHashFile(old[@"path"], @"sha1");
                NSDictionary *known = DXObj(DXPostJSON(DX_MODRINTH @"version_files", nil, @{@"hashes": @[sha1 ?: @""], @"algorithm": @"sha1"}, nil), sha1 ?: @"");
                current = DXStr(known, @"id");
                project = DXStr(known, @"project_id") ?: ([@[@"iris", @"sodium"] containsObject:old[@"id"]] ? old[@"id"] : nil);
            }
            if (!project) continue;
            NSArray *all = DXModrinthVersions(project, self.mc, self.loader, error);
            NSPredicate *release = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *v, NSDictionary *b) { return [DXStr(v, @"version_type") isEqualToString:@"release"]; }];
            NSArray *candidates = [[all filteredArrayUsingPredicate:release] arrayByAddingObjectsFromArray:
                [all filteredArrayUsingPredicate:[NSCompoundPredicate notPredicateWithSubpredicate:release]] ?: @[]];
            int tries = 0;
            for (NSDictionary *v in candidates) {
                if ([DXStr(v, @"id") isEqualToString:current ?: @""]) continue;
                if (++tries > 8) break;
                NSDictionary *file = DXModrinthFile(v);
                NSString *target = [self target:DXStr(file, @"filename") error:nil];
                if (step) step([NSString stringWithFormat:@"%@ %@", old[@"name"] ?: project, DXStr(v, @"version_number") ?: @""]);
                [fm removeItemAtPath:tmp error:nil];
                if (!target || !DXModrinthDownload(file, tmp, error)) continue;
                NSArray<NSDictionary *> *jar = DXJarMods(tmp, self.loader);
                if (!jar.count) continue;
                NSDictionary *made = jar[0];
                for (NSDictionary *m in jar) if ([m[@"id"] isEqualToString:p[@"id"]] || [m[@"id"] isEqualToString:old[@"id"] ?: @""]) made = m;
                NSMutableArray *next = mods.mutableCopy;
                if (old) [next filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *m, NSDictionary *b) { return ![m[@"path"] isEqual:old[@"path"]]; }]];
                [next addObjectsFromArray:jar];
                if (DXProblemsIn(next, self.mods, self.loader).count >= problems.count) continue;
                if (old && ![self backup:old[@"path"] move:YES error:error]) return nil;
                [fm removeItemAtPath:target error:nil];
                if (![fm moveItemAtPath:tmp toPath:target error:error]) return nil;
                NSString *line = old ? [NSString stringWithFormat:@"%@: %@ → %@", old[@"name"], DXShortVersion(old[@"version"]), DXShortVersion(made[@"version"])]
                    : [NSString stringWithFormat:@"+ %@ %@", made[@"name"], DXShortVersion(made[@"version"])];
                NSLog(@"[DX] Mod versions fixed: %@", line);
                [report addObject:line];
                fixed = YES;
                break;
            }
            if (fixed) break;
        }
        [fm removeItemAtPath:tmp error:nil];
        if (!fixed) {
            if (error && !*error) *error = DXError([NSString stringWithFormat:@"%@ %@", DXModProblemText(p), DXS(@"dx_compat_no_version", self.mc ?: @"")]);
            return nil;
        }
    }
    DXFail(error, DXS(@"dx_compat_no_version", self.mc ?: @""));
    return nil;
}

- (BOOL)install:(NSDictionary *)version installed:(NSMutableSet *)installed report:(NSMutableArray *)report
       warnings:(NSMutableArray *)warnings depth:(int)depth error:(NSError **)error {
    NSString *project = DXStr(version, @"project_id") ?: @"", *name = DXStr(version, @"name") ?: @"";
    if ([installed containsObject:project]) {
        [report addObject:DXS(@"dx_mod_report_already", name)];
        return YES;
    }
    NSArray *deps = DXDicts(DXArr(version, @"dependencies"));
    for (NSDictionary *d in deps) {
        NSString *p = DXStr(d, @"project_id");
        if ([DXStr(d, @"dependency_type") isEqualToString:@"incompatible"] && p && [installed containsObject:p]) {
            [warnings addObject:DXS(@"dx_mod_report_incompatible", name, p)];
        }
    }
    NSDictionary *file = DXModrinthFile(version);
    NSString *target = [self target:DXStr(file, @"filename") error:error];
    if (!target || !DXModrinthDownload(file, target, error)) return NO;
    [installed addObject:project];
    [report addObject:[NSString stringWithFormat:@"+ %@ %@", name, DXStr(version, @"version_number") ?: @""]];

    NSString *dbPath = [self.dx stringByAppendingPathComponent:@"mods.json"];
    id db = DXReadJSON(dbPath);
    if (![db isKindOfClass:NSMutableDictionary.class]) db = [NSMutableDictionary new];
    db[target.lastPathComponent] = @{@"source": @"modrinth", @"project_id": project, @"version_id": DXStr(version, @"id") ?: @"",
        @"name": name, @"installed": @((long long)(NSDate.date.timeIntervalSince1970 * 1000))};
    DXWriteJSON(db, dbPath);

    if (depth > 6) return YES;
    for (NSDictionary *d in deps) {
        if (![DXStr(d, @"dependency_type") isEqualToString:@"required"]) continue;
        NSString *p = DXStr(d, @"project_id"), *vid = DXStr(d, @"version_id");
        if (p && [installed containsObject:p]) continue;
        id dep = vid.length ? DXFetchJSON([DX_MODRINTH @"version/" stringByAppendingString:DXQuery(vid)], nil, error)
            : p ? DXModrinthVersions(p, self.mc, self.loader, error).firstObject : nil;
        if (![dep isKindOfClass:NSDictionary.class]) {
            [warnings addObject:DXS(@"dx_mod_report_missing_dep", p ?: vid ?: @"?", self.mc)];
            continue;
        }
        if (![self install:dep installed:installed report:report warnings:warnings depth:depth + 1 error:error]) return NO;
    }
    return YES;
}

- (NSString *)installCurse:(NSDictionary *)file error:(NSError **)error {
    NSMutableArray *report = [NSMutableArray new];
    return [self installCurse:file done:[NSMutableSet new] report:report depth:0 error:error] ? [report componentsJoinedByString:@"\n"] : nil;
}

- (BOOL)installCurse:(NSDictionary *)file done:(NSMutableSet *)done report:(NSMutableArray *)report depth:(int)depth error:(NSError **)error {
    NSNumber *mod = @(DXNum(file, @"modId"));
    if ([done containsObject:mod]) return YES;
    [done addObject:mod];
    NSString *name = DXStr(file, @"fileName");
    NSString *target = [self target:name error:error];
    if (!target) return NO;
    int result = DXCurseDownload(file, target, error);
    if (!result) return NO;
    [report addObject:result > 0 ? [@"+ " stringByAppendingString:name]
        : [NSString stringWithFormat:@"✗ %@: https://www.curseforge.com/projects/%@", name, mod]];
    if (depth > 6) return YES;
    for (NSDictionary *d in DXDicts(DXArr(file, @"dependencies"))) {
        if (DXNum(d, @"relationType") != 3) continue;
        NSDictionary *dep = DXCurseFiles(DXNum(d, @"modId"), self.mc, self.loader, error).firstObject;
        if (!dep) [report addObject:[NSString stringWithFormat:@"⚠ https://www.curseforge.com/projects/%lld", DXNum(d, @"modId")]];
        else if (![self installCurse:dep done:done report:report depth:depth + 1 error:error]) return NO;
    }
    return YES;
}

- (NSString *)backupsRoot { return [self.dx stringByAppendingPathComponent:@"mod_backups"]; }

- (NSArray<NSString *> *)backups {
    NSArray *names = [[fm contentsOfDirectoryAtPath:self.backupsRoot error:nil] sortedArrayUsingSelector:@selector(compare:)];
    return names.reverseObjectEnumerator.allObjects ?: @[];
}

- (BOOL)restore:(NSString *)backup error:(NSError **)error {
    NSString *dir = [self.backupsRoot stringByAppendingPathComponent:backup];
    if (![fm createDirectoryAtPath:self.mods withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *target = [self.mods stringByAppendingPathComponent:f];
        if ([fm fileExistsAtPath:target]) continue;
        if (![fm copyItemAtPath:[dir stringByAppendingPathComponent:f] toPath:target error:error]) return NO;
    }
    return YES;
}
@end

#pragma mark - Нативный код

static NSString *DXReplace(NSString *s, NSString *pattern) {
    return [s stringByReplacingOccurrencesOfString:pattern withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, s.length)];
}

static NSString *DXLibraryName(NSString *path) {
    if ([path containsString:@"physx"]) return @"PhysX (physx-jni)";
    if ([path hasPrefix:@"org/bytedeco/"]) return @"FFmpeg (JavaCPP)";
    if ([path containsString:@"org/lwjgl/nfd"]) return @"LWJGL NFD";
    if ([path containsString:@"netty"]) return @"Netty";
    if ([path containsString:@"lz4-java"]) return @"LZ4";
    if ([path containsString:@"jnidispatch"]) return @"JNA";
    if ([path containsString:@"jolt"]) return @"Jolt Physics";
    if ([path containsString:@"imgui"]) return @"Dear ImGui";
    NSString *file = DXReplace(DXReplace(path.lastPathComponent, @"^lib"), @"\\.(so|dll|dylib|jnilib)$");
    file = DXReplace(file, @"[-_.]?(x86_64|x64|amd64|aarch64|arm64|arm|x86|i386|64|32)$");
    file = DXReplace(file, @"[-_][0-9][0-9.\\-_]*$");
    return file.length ? file : path;
}

static NSString *DXPlatform(NSString *p) {
    BOOL arm = [p containsString:@"arm64"] || [p containsString:@"aarch64"];
    if ([p containsString:@"android"] || [p containsString:@"arm64-v8a"]) return @"Android";
    if ([p containsString:@"ios"] && [p hasSuffix:@".dylib"] && ![p containsString:@"macos"]) return @"iOS";
    if ([p hasSuffix:@".dll"]) return @"Windows";
    if ([p hasSuffix:@".dylib"] || [p hasSuffix:@".jnilib"]) return @"macOS";
    return arm ? @"Linux arm64" : @"Linux x64";
}

static void DXScanEntries(NSArray<NSString *> *names, NSMutableDictionary<NSString *, NSMutableOrderedSet *> *libs) {
    for (NSString *name in names) {
        NSString *low = name.lowercaseString;
        if (![@[@"so", @"dll", @"dylib", @"jnilib"] containsObject:low.pathExtension]) continue;
        NSString *key = DXLibraryName(low);
        if (!libs[key]) libs[key] = [NSMutableOrderedSet new];
        [libs[key] addObject:DXPlatform(low)];
    }
}

NSArray<NSDictionary *> *DXNativeScan(NSString *modsDir) {
    // Без них моды работают через запасной путь на Java.
    NSArray *optional = @[@"Netty", @"LZ4", @"JNA", @"opus4j", @"rnnoise4j", @"speex4j", @"lame4j", @"asyncprofiler", @"junixsocket-native", @"sdl3", @"hidapi"];
    NSMutableArray *found = [NSMutableArray new];
    for (NSString *f in [[fm contentsOfDirectoryAtPath:modsDir error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if (![f.lowercaseString hasSuffix:@".jar"]) continue;
        @autoreleasepool {
            UZKArchive *zip = [[UZKArchive alloc] initWithPath:[modsDir stringByAppendingPathComponent:f] error:nil];
            NSMutableDictionary *libs = [NSMutableDictionary new];
            for (UZKFileInfo *info in [zip listFileInfo:nil]) {
                DXScanEntries(@[info.filename], libs);
                BOOL nested = [info.filename hasPrefix:@"META-INF/jars/"] || [info.filename hasPrefix:@"META-INF/jarjar/"];
                if (!nested || ![info.filename hasSuffix:@".jar"] || info.uncompressedSize > 64 << 20) continue;
                NSData *data = [zip extractData:info error:nil];
                NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
                if (![data writeToFile:tmp atomically:NO]) continue;
                DXScanEntries([[[UZKArchive alloc] initWithPath:tmp error:nil] listFilenames:nil], libs);
                [fm removeItemAtPath:tmp error:nil];
            }
            for (NSString *key in [libs.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                BOOL ok = NO;
                for (NSString *o in optional) if ([key.lowercaseString hasPrefix:o.lowercaseString]) ok = YES;
                [found addObject:@{@"mod": f, @"library": key, @"platforms": [[libs[key] array] componentsJoinedByString:@", "], @"optional": @(ok)}];
            }
        }
    }
    return found;
}

#pragma mark - Архивы

NSInteger DXUnzip(NSString *zip, NSString *prefix, NSString *dir, BOOL (^cancelled)(void), NSError **error) {
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:zip error:error];
    NSArray<UZKFileInfo *> *list = [archive listFileInfo:error];
    if (!list) return -1;
    NSInteger count = 0;
    for (UZKFileInfo *info in list) {
        if (cancelled && cancelled()) {
            DXFail(error, DXS(@"dx_err_cancelled"));
            return -1;
        }
        NSString *name = info.filename;
        if (info.isDirectory || [name hasSuffix:@"/"] || (prefix.length && ![name hasPrefix:prefix]) || name.length == prefix.length) continue;
        NSString *target = DXSafePath(dir, [name substringFromIndex:prefix.length]);
        if (!target) {
            DXFail(error, [NSString stringWithFormat:@"%@: %@", DXS(@"dx_error"), name]);
            return -1;
        }
        @autoreleasepool {
            // Пустой файл распаковщик возвращает как nil.
            NSData *data = info.uncompressedSize ? [archive extractData:info error:nil] : NSData.data;
            [fm createDirectoryAtPath:target.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
            if (!data || ![data writeToFile:target atomically:YES]) {
                DXFail(error, [NSString stringWithFormat:@"%@ (%@)", DXS(@"dx_err_storage"), name]);
                return -1;
            }
        }
        count++;
    }
    return count;
}

#pragma mark - Модпаки

@implementation DXModpackResult
@end

BOOL DXFetchAll(NSArray<BOOL (^)(NSError **)> *jobs, void (^progress)(NSInteger done), NSError **error) {
    __block NSError *failure;
    __block NSInteger done = 0;
    NSObject *lock = [NSObject new];
    NSOperationQueue *queue = [NSOperationQueue new];
    queue.maxConcurrentOperationCount = 6;
    for (BOOL (^job)(NSError **) in jobs) {
        [queue addOperationWithBlock:^{
            @synchronized (lock) { if (failure) return; }
            NSError *e = nil;
            BOOL ok = job(&e);
            @synchronized (lock) {
                if (!ok && !failure) failure = e ?: DXError(DXS(@"dx_err_network"));
                done++;
                progress(done);
            }
        }];
    }
    [queue waitUntilAllOperationsAreFinished];
    if (failure && error) *error = failure;
    return failure == nil;
}

DXModpackResult *DXInstallModpack(NSString *zip, NSString *title, void (^progress)(NSString *, float), NSError **error) {
    progress(DXS(@"dx_modpack_progress_reading"), 0);
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:zip error:error];
    NSData *indexData = [archive extractDataFromFile:@"modrinth.index.json" error:nil];
    NSData *manifestData = indexData ? nil : [archive extractDataFromFile:@"manifest.json" error:nil];
    id index = indexData ?: manifestData ? [NSJSONSerialization JSONObjectWithData:indexData ?: manifestData options:0 error:nil] : nil;
    NSString *mc = nil, *loader = nil, *version = nil;
    if (indexData) {
        NSDictionary *deps = DXObj(index, @"dependencies");
        mc = DXStr(deps, @"minecraft");
        for (NSArray *l in @[@[@"fabric-loader", @"fabric"], @[@"quilt-loader", @"quilt"], @[@"forge", @"forge"], @[@"neoforge", @"neoforge"]]) {
            if (!DXStr(deps, l[0])) continue;
            loader = l[1];
            version = DXStr(deps, l[0]);
        }
    } else {
        NSDictionary *game = DXObj(index, @"minecraft");
        mc = DXStr(game, @"version");
        NSString *lid = nil;
        for (NSDictionary *l in DXDicts(DXArr(game, @"modLoaders"))) if (!lid || DXNum(l, @"primary")) lid = DXStr(l, @"id");
        NSRange dash = lid ? [lid rangeOfString:@"-"] : NSMakeRange(NSNotFound, 0);
        if (dash.location != NSNotFound) {
            loader = [lid substringToIndex:dash.location];
            version = [lid substringFromIndex:dash.location + 1];
        }
    }
    if (!mc.length) {
        DXFail(error, DXS(@"dx_err_version_broken"));
        return nil;
    }
    if (DXVersionUnsupported(mc)) {
        DXFail(error, DXS(@"dx_new_unsupported", mc));
        return nil;
    }
    NSArray *files = DXDicts(DXArr(index, @"files"));
    if (!indexData && files.count && !DXCurseKeyOk(getPrefObject(@"general.dx_cf_key"))) {
        DXFail(error, DXS(@"dx_modpacks_cf_need_key"));
        return nil;
    }

    __block DXInstance *instance;
    dispatch_sync(dispatch_get_main_queue(), ^{
        instance = [DXInstance create:title.length ? title : DXStr(index, @"name") version:mc icon:loader];
    });
    NSString *gameDir = instance.gameDir;
    NSMutableArray<NSString *> *blocked = [NSMutableArray new];
    NSMutableArray *jobs = [NSMutableArray new];
    __block NSString *failure = nil;
    void (^fail)(NSString *) = ^(NSString *message) {
        failure = message;
        dispatch_sync(dispatch_get_main_queue(), ^{ [instance removeWithFiles:YES]; });
    };

    if (indexData) {
        NSArray *hosts = @[@"https://cdn.modrinth.com/", @"https://github.com/", @"https://raw.githubusercontent.com/", @"https://gitlab.com/"];
        for (NSDictionary *f in files) {
            if ([DXStr(DXObj(f, @"env"), @"client") isEqualToString:@"unsupported"]) continue;
            NSString *rel = DXStr(f, @"path") ?: @"", *target = DXSafePath(gameDir, rel), *url = nil;
            for (NSString *u in DXArr(f, @"downloads")) {
                for (NSString *h in hosts) if (!url && [u isKindOfClass:NSString.class] && [u hasPrefix:h]) url = u;
            }
            NSDictionary *hashes = DXObj(f, @"hashes");
            NSString *name = DXStr(hashes, @"sha512") ? @"sha512" : @"sha1", *hash = DXStr(hashes, name);
            if (!target || !url || !hash) { fail([NSString stringWithFormat:@"%@: %@", DXS(@"dx_modpack_failed"), rel]); DXFail(error, failure); return nil; }
            long long size = DXNum(f, @"fileSize");
            [jobs addObject:^BOOL(NSError **e) { return DXDownload(url, target, name, hash, size, nil, nil, e); }];
        }
    } else if (files.count) {
        NSMutableDictionary<NSNumber *, NSNumber *> *projects = [NSMutableDictionary new];
        for (NSDictionary *f in files) {
            if (f[@"required"] && !DXNum(f, @"required")) continue;
            projects[@(DXNum(f, @"fileID"))] = @(DXNum(f, @"projectID"));
        }
        NSError *e = nil;
        NSArray *infos = DXDicts(DXArr(DXPostJSON(DX_CURSE @"mods/files", DXCurseHeaders(), @{@"fileIds": projects.allKeys}, &e), @"data"));
        if (!infos) { fail(e.localizedDescription ?: DXS(@"dx_err_network")); DXFail(error, failure); return nil; }
        NSMutableSet *known = [NSMutableSet new];
        for (NSDictionary *f in infos) {
            NSNumber *fid = @(DXNum(f, @"id"));
            [known addObject:fid];
            NSString *name = DXStr(f, @"fileName") ?: [NSString stringWithFormat:@"%@.jar", fid];
            // Ресурспаки и шейдеры в списке CurseForge лежат рядом с модами.
            NSString *folder = [name.lowercaseString hasSuffix:@".jar"] ? @"mods/" : @"resourcepacks/";
            NSString *target = DXSafePath(gameDir, [folder stringByAppendingString:name]);
            if (!target) { fail([NSString stringWithFormat:@"%@: %@", DXS(@"dx_modpack_failed"), name]); DXFail(error, failure); return nil; }
            if (!DXStr(f, @"downloadUrl").length) {
                [blocked addObject:[NSString stringWithFormat:@"%@: https://www.curseforge.com/projects/%@", name, projects[fid]]];
                continue;
            }
            [jobs addObject:^BOOL(NSError **err) { return DXCurseDownload(f, target, err) > 0; }];
        }
        for (NSNumber *fid in projects) {
            if (![known containsObject:fid]) [blocked addObject:[NSString stringWithFormat:@"%@: https://www.curseforge.com/projects/%@", fid, projects[fid]]];
        }
    }

    NSInteger total = jobs.count;
    NSError *e = nil;
    if (!DXFetchAll(jobs, ^(NSInteger done) {
        progress(DXS(@"dx_modpack_progress_files", @(done), @(total)), total ? (float)done / total : 1);
    }, &e)) { fail(e.localizedDescription); DXFail(error, failure); return nil; }

    NSArray *prefixes = @[@"overrides/", @"client-overrides/"];
    if (!indexData) {
        NSString *o = DXStr(index, @"overrides") ?: @"overrides";
        prefixes = @[[o hasSuffix:@"/"] ? o : [o stringByAppendingString:@"/"]];
    }
    for (NSString *p in prefixes) if (DXUnzip(zip, p, gameDir, nil, &e) < 0) { fail(e.localizedDescription); DXFail(error, failure); return nil; }

    if (loader) {
        progress(DXS(@"dx_modpack_progress_loader", DXLoaderName(loader)), 1);
        if (!DXInstallLoader(instance, loader, mc, version, &e)) { fail(e.localizedDescription); DXFail(error, failure); return nil; }
    }
    DXModpackResult *r = [DXModpackResult new];
    r.instance = instance;
    r.blocked = blocked;
    return r;
}

#pragma mark - Properties

NSMutableDictionary<NSString *, NSString *> *DXLoadProperties(NSString *path) {
    NSMutableDictionary *out = [NSMutableDictionary new];
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    for (NSString *raw in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!line.length || [line hasPrefix:@"#"] || [line hasPrefix:@"!"]) continue;
        NSMutableString *key = [NSMutableString new], *value = [NSMutableString new], *cur = key;
        for (NSUInteger i = 0; i < line.length; i++) {
            unichar c = [line characterAtIndex:i];
            if (c == '\\' && i + 1 < line.length) {
                unichar n = [line characterAtIndex:++i];
                if (n == 'u' && i + 4 < line.length) {
                    unsigned code = 0;
                    [[NSScanner scannerWithString:[line substringWithRange:NSMakeRange(i + 1, 4)]] scanHexInt:&code];
                    n = (unichar)code;
                    i += 4;
                } else if (n == 'n') n = '\n';
                else if (n == 't') n = '\t';
                [cur appendFormat:@"%C", n];
            } else if (cur == key && (c == '=' || c == ':')) {
                cur = value;
            } else {
                [cur appendFormat:@"%C", c];
            }
        }
        out[[key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]] =
            [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    return out;
}

BOOL DXSaveProperties(NSDictionary<NSString *, NSString *> *values, NSString *path, NSString *comment) {
    NSString *(^escape)(NSString *, BOOL) = ^(NSString *s, BOOL key) {
        NSMutableString *o = [NSMutableString new];
        for (NSUInteger i = 0; i < s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c == '\n') [o appendString:@"\\n"];
            else {
                if (c == '\\' || c == '=' || c == ':' || c == '#' || c == '!' || (c == ' ' && (key || !i))) [o appendString:@"\\"];
                [o appendFormat:@"%C", c];
            }
        }
        return o;
    };
    NSMutableString *text = [NSMutableString stringWithFormat:@"#%@\n", comment];
    for (NSString *k in [values.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        [text appendFormat:@"%@=%@\n", escape(k, YES), escape(values[k], NO)];
    }
    [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    return [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
