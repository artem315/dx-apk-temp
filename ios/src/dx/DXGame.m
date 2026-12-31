#include <ifaddrs.h>
#include <net/if.h>
#include <os/proc.h>
#include <sys/sysctl.h>

#import "UnzipKit.h"
#import "../LauncherPreferences.h"
#import "../LauncherNavigationController.h"
#import "../PLProfiles.h"
#import "../utils.h"
#import "DXKit.h"
#import "DXNet.h"
#import "DXGame.h"

NSString *const DXInstancesChanged = @"DXInstancesChanged";
NSString *const DXVersionsChanged = @"DXVersionsChanged";
#define fm NSFileManager.defaultManager

#pragma mark - Версии

NSComparisonResult DXCompareVersions(NSString *a, NSString *b) {
    NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@".-+_"];
    NSArray<NSString *> *x = [a componentsSeparatedByCharactersInSet:sep], *y = [b componentsSeparatedByCharactersInSet:sep];
    for (NSUInteger i = 0; i < MAX(x.count, y.count); i++) {
        NSString *p = i < x.count ? x[i] : nil, *q = i < y.count ? y[i] : nil;
        BOOL pn = p.length && [p rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
        BOOL qn = q.length && [q rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound;
        if (!p) return qn ? (q.integerValue ? NSOrderedAscending : NSOrderedSame) : NSOrderedDescending; // 1.0 > 1.0-beta
        if (!q) return pn ? (p.integerValue ? NSOrderedDescending : NSOrderedSame) : NSOrderedAscending;
        if (pn && qn) {
            if (p.longLongValue != q.longLongValue) return p.longLongValue < q.longLongValue ? NSOrderedAscending : NSOrderedDescending;
        } else if (pn != qn) {
            return pn ? NSOrderedDescending : NSOrderedAscending;
        } else {
            NSComparisonResult r = [p caseInsensitiveCompare:q];
            if (r != NSOrderedSame) return r;
        }
    }
    return NSOrderedSame;
}

BOOL DXVersionUnsupported(NSString *mc) {
    NSArray<NSString *> *p = [mc componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@".-"]];
    if (p.count < 2) return NO;
    // Проверены версии до 26.4; следующим может понадобиться то, чего нет в LWJGL лаунчера.
    int major = p[0].intValue, minor = p[1].intValue;
    return major > 26 ? major < 100 : major == 26 && minor >= 5;
}

NSString *DXResolveVersion(NSString *versionId) {
    NSString *kind = [versionId isEqualToString:@"latest-release"] ? @"release" : [versionId isEqualToString:@"latest-snapshot"] ? @"snapshot" : nil;
    if (!kind) return versionId;
    return DXStr(getPrefObject(@"internal.latest_version"), kind) ?: versionId;
}

NSArray<NSDictionary *> *DXRemoteVersions(void) {
    NSMutableArray *list = [NSMutableArray new];
    for (NSDictionary *v in remoteVersionList.copy) if (DXStr(v, @"url")) [list addObject:v];
    return list;
}

#pragma mark - VPN для JIT

BOOL DXVPNActive(void) {
    struct ifaddrs *list = NULL;
    BOOL found = NO;
    if (getifaddrs(&list)) return NO;
    // У служебных туннелей iOS есть только IPv6, у VPN-приложений есть и IPv4.
    for (struct ifaddrs *i = list; i; i = i->ifa_next) {
        if (!i->ifa_addr || i->ifa_addr->sa_family != AF_INET || !(i->ifa_flags & IFF_UP)) continue;
        if (!strncmp(i->ifa_name, "utun", 4) || !strncmp(i->ifa_name, "ipsec", 5) || !strncmp(i->ifa_name, "ppp", 3)) found = YES;
    }
    freeifaddrs(list);
    return found;
}

static BOOL vpnSkip, vpnAgain;
static BOOL DXAskVPNByHand(BOOL on, void (^done)(void));

NSArray<NSString *> *DXVPNAppKeys(void) { return @[@"auto", @"clashmi", @"localdevvpn", @"manual"]; }

NSString *DXVPNAppName(NSString *key) {
    return @{@"clashmi": @"Clash Mi", @"localdevvpn": @"LocalDevVPN", @"manual": DXS(@"dx_vpn_manual")}[key ?: @""] ?: DXS(@"dx_vpn_auto");
}

// Приложение VPN, которым можно управлять по ссылке; nil — всё вручную.
static NSString *DXVPNApp(void) {
    NSString *app = getPrefObject(@"general.dx_vpn_app");
    if ([app isEqualToString:@"manual"]) return nil;
    if ([app isEqualToString:@"clashmi"] || [app isEqualToString:@"localdevvpn"]) return app;
    for (NSString *key in @[@"clashmi", @"localdevvpn"])
        if ([UIApplication.sharedApplication canOpenURL:[NSURL URLWithString:[key stringByAppendingString:@"://"]]]) return key;
    return nil;
}

// Открывает Clash Mi или LocalDevVPN с командой и ждёт, пока VPN переключится, а лаунчер снова окажется на экране.
static void DXSwitchVPN(NSString *app, BOOL on, void (^done)(void), void (^cancelled)(void)) {
    BOOL local = [app isEqualToString:@"localdevvpn"];
    NSString *url = local ? [NSString stringWithFormat:@"localdevvpn://%@?scheme=amethyst", on ? @"enable" : @"disable"]
        : (on ? @"clashmi://connect" : @"clashmi://disconnect");
    __block BOOL finished = NO;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXS(on ? @"dx_vpn_auto_on" : @"dx_vpn_auto_off", DXVPNAppName(app))
        message:DXS(local ? @"dx_vpn_auto_wait" : @"dx_vpn_auto_back") preferredStyle:UIAlertControllerStyleAlert];
    void (^finish)(BOOL) = ^(BOOL ok) {
        if (finished) return;
        finished = YES;
        NSLog(@"[DX] %@: %@", url, ok ? @"done" : @"no effect");
        if (!ok) vpnAgain = YES;            // дальше обычное окно с просьбой
        [wait dismissViewControllerAnimated:YES completion:done];
    };
    [wait addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) {
        if (finished) return;
        finished = YES;
        if (cancelled) cancelled();
    }]];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    // Полторы секунды, чтобы успеть прочитать, как вернуться.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (finished) return;
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:url] options:@{} completionHandler:^(BOOL opened) {
            if (!opened) finish(NO);
        }];
        __block int visible = 0;
        [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) {
            if (finished) {
                [timer invalidate];
                return;
            }
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
                visible = 0;
                return;
            }
            visible++;
            // Секунда после возвращения: сеть и туннель поднимаются не мгновенно.
            if (visible >= 3 && DXVPNActive() == on) finish(YES);
            else if (visible > 20) finish(NO);
            if (finished) [timer invalidate];
        }];
    });
}

static BOOL DXAskVPN(BOOL on, void (^done)(void)) {
    if (DXVPNActive() == on || vpnSkip) {
        vpnSkip = vpnAgain = NO;
        return NO;
    }
    BOOL attached = !on && JIT26IsLikelyDebuggerKeepAttached();
    NSString *app = vpnAgain || attached ? nil : DXVPNApp();
    if (app && on) {
        DXSwitchVPN(app, on, done, nil);
        return YES;
    }
    if (!on && !vpnAgain) {
        // LocalDevVPN и правильно настроенный Clash Mi интернету не мешают: тогда отключать нечего.
        UIAlertController *check = [UIAlertController alertControllerWithTitle:nil message:DXS(@"dx_vpn_check") preferredStyle:UIAlertControllerStyleAlert];
        [DXTopVC() presentViewController:check animated:YES completion:nil];
        DXBackgroundRun(^{
            BOOL works = DXInternetWorks();
            DXMainRun(^{
                [check dismissViewControllerAnimated:YES completion:^{
                    if (works) {
                        vpnSkip = YES;
                        done();
                    } else if (app) {
                        DXSwitchVPN(app, NO, done, nil);
                    } else {
                        DXAskVPNByHand(NO, done);
                    }
                }];
            });
        });
        return YES;
    }
    return DXAskVPNByHand(on, done);
}

static BOOL DXAskVPNByHand(BOOL on, void (^done)(void)) {
    NSString *title = DXS(on ? (vpnAgain ? @"dx_vpn_on_again" : @"dx_vpn_on") : (vpnAgain ? @"dx_vpn_off_again" : @"dx_vpn_off"));
    NSString *message = DXS(on ? @"dx_vpn_on_text" : @"dx_vpn_off_text");
    if (!on && JIT26IsLikelyDebuggerKeepAttached()) message = [message stringByAppendingFormat:@"\n\n%@", DXS(@"dx_vpn_off_restart")];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *yes = [UIAlertAction actionWithTitle:DXS(on ? @"dx_vpn_on_yes" : @"dx_vpn_off_yes") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        DXBackgroundRun(^{
            for (int n = 0; n < 15 && DXVPNActive() != on; n++) usleep(200000);
            if (!on) sleep(1);
            DXMainRun(^{
                vpnAgain = YES;
                done();
            });
        });
    }];
    [alert addAction:yes];
    [alert addAction:[UIAlertAction actionWithTitle:DXS(on ? @"dx_vpn_on_skip" : @"dx_vpn_off_skip") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        vpnSkip = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), done);
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { vpnAgain = NO; }]];
    alert.preferredAction = yes;
    [DXTopVC() presentViewController:alert animated:YES completion:nil];
    return YES;
}

BOOL DXAskVPNOff(void (^done)(void)) { return DXAskVPN(NO, done); }

void DXVPNOffInGame(void) {
    static BOOL once;
    if (once || NSThread.isMainThread) return;
    once = YES;
    // Пока отладчик подключён, VPN трогать нельзя: связь с ним идёт через этот VPN.
    if (!getPrefBool(@"general.dx_vpn_off_game") || !DXVPNActive() || JIT26IsLikelyDebuggerKeepAttached()) return;
    __block NSString *app;
    dispatch_sync(dispatch_get_main_queue(), ^{ app = DXVPNApp(); });
    if (!app || DXInternetWorks()) return;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    DXMainRun(^{
        DXSwitchVPN(app, NO, ^{ dispatch_semaphore_signal(ready); }, ^{ dispatch_semaphore_signal(ready); });
    });
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
    vpnAgain = NO;
    NSLog(@"[DX] VPN before the game window: %@", DXVPNActive() ? @"on" : @"off");
}

BOOL DXAskVPNOn(void (^done)(void)) {
    if (isJITEnabled(false) || getPrefBool(@"debug.debug_skip_wait_jit") || getEntitlementValue(@"jb.pmap_cs.custom_trust")
        || getenv("SIMULATOR_DEVICE_NAME") || NSProcessInfo.processInfo.macCatalystApp) return NO;
    return DXAskVPN(YES, done);
}

void DXDownloadFinished(void) {
    DXInstance *i = DXInstance.selected;
    [i setDx:i.versionId key:@"ready"];
}

#pragma mark - Список версий

static BOOL versionsLoading;
static NSString *versionsError;

BOOL DXVersionsLoading(void) { return versionsLoading; }
NSString *DXVersionsError(void) { return versionsError; }

static BOOL DXApplyVersions(id manifest) {
    NSArray *versions = DXArr(manifest, @"versions");
    if (!versions.count) return NO;
    NSMutableArray *list = [NSMutableArray arrayWithArray:@[
        @{@"id": @"latest-release", @"type": @"release"}, @{@"id": @"latest-snapshot", @"type": @"snapshot"}]];
    [list addObjectsFromArray:versions];
    remoteVersionList = list;
    if (DXObj(manifest, @"latest")) setPrefObject(@"internal.latest_version", DXObj(manifest, @"latest"));
    return YES;
}

void DXLoadVersions(void (^done)(void)) {
    static NSMutableArray *waiting;
    if (!waiting) waiting = [NSMutableArray new];
    if (done) [waiting addObject:done];
    void (^flush)(void) = ^{
        NSArray *blocks = waiting.copy;
        [waiting removeAllObjects];
        for (void (^b)(void) in blocks) b();
        [NSNotificationCenter.defaultCenter postNotificationName:DXVersionsChanged object:nil];
    };
    NSString *cache = [NSString stringWithFormat:@"%s/dx_versions.json", getenv("AME_HOME")];
    if (!DXRemoteVersions().count) DXApplyVersions(DXReadJSON(cache));
    if (DXRemoteVersions().count) flush();
    if (versionsLoading) return;
    versionsLoading = YES;
    DXBackgroundRun(^{
        NSError *error = nil;
        id manifest = nil;
        NSArray *hosts = @[@"piston-meta.mojang.com", @"launchermeta.mojang.com"];
        for (int attempt = 0; attempt < 4 && !manifest; attempt++) {
            if (attempt) [NSThread sleepForTimeInterval:attempt];
            error = nil;
            id json = DXFetchJSON([NSString stringWithFormat:@"https://%@/mc/game/version_manifest_v2.json", hosts[attempt % 2]], nil, &error);
            if (DXArr(json, @"versions").count) manifest = json;
            else NSLog(@"[DX] Version list, attempt %d: %@", attempt + 1, error.localizedDescription ?: @"bad answer");
        }
        if (manifest) DXWriteJSON(manifest, cache);
        DXMainRun(^{
            versionsLoading = NO;
            versionsError = manifest ? nil : error.localizedDescription ?: DXS(@"dx_err_network");
            if (manifest) DXApplyVersions(manifest);
            flush();
        });
    });
}

NSString *DXVersionJsonPath(NSString *versionId) {
    return [NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), versionId];
}

// JSON версии с кешем: главный экран читает его при каждой перерисовке.
static NSDictionary *DXVersionJson(NSString *versionId) {
    if (!versionId.length) return nil;
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSString *path = DXVersionJsonPath(versionId);
    NSDate *date = [[fm attributesOfItemAtPath:path error:nil] fileModificationDate];
    if (!date) return nil;
    NSString *key = [NSString stringWithFormat:@"%@|%f", path, date.timeIntervalSince1970];
    NSDictionary *info = [cache objectForKey:key];
    if (!info) {
        id json = DXReadJSON(path);
        info = [json isKindOfClass:NSDictionary.class] ? json : @{};
        [cache setObject:info forKey:key];
    }
    return info;
}

NSString *DXRendererName(NSString *key) {
    if ([key isEqualToString:@"auto"]) return DXS(@"dx_memory_auto");
    if ([key isEqualToString:@ RENDERER_NAME_GL4ES]) return @"GL4ES";
    if ([key isEqualToString:@ RENDERER_NAME_MTL_ANGLE]) return @"ANGLE (Metal)";
    if ([key isEqualToString:@ RENDERER_NAME_MOBILEGLUES]) return @"MobileGlues";
    if ([key isEqualToString:@ RENDERER_NAME_MOBILEGLUES2]) return @"MobileGlues 2";
    if ([key isEqualToString:@ RENDERER_NAME_VK_ZINK]) return @"Zink (MoltenVK)";
    return key;
}

#pragma mark - Память и профили

int DXTotalMemory(void) { return (int)(NSProcessInfo.processInfo.physicalMemory >> 20); }
int DXAvailableMemory(void) { return (int)(os_proc_available_memory() >> 20); }

int DXMaxSafeMemory(void) {
    // Без увеличенного лимита iOS закрывает приложение примерно на половине памяти устройства.
    BOOL big = getEntitlementValue(@"com.apple.developer.kernel.increased-memory-limit") || getEntitlementValue(@"com.apple.private.memorystatus");
    return MAX(512, (int)(DXTotalMemory() * (big ? 0.55 : 0.35)) / 64 * 64);
}

int DXRecommendedMemory(BOOL modded) {
    int total = DXTotalMemory();
    int rec = total < 3072 ? 1024 : total < 4096 ? 1280 : total < 6144 ? 1792 : total < 9216 ? 2304 : total < 12288 ? 3072 : 4096;
    if (modded) rec += 512;
    return MIN(rec, DXMaxSafeMemory());
}

NSArray<NSString *> *DXProfilePatches(NSString *profile) {
    return [profile isEqualToString:@"SAFE"] ? @[@"lazy_dfu", @"narrator_off"] : @[@"lazy_dfu", @"narrator_off", @"shader_fix"];
}

NSArray<NSString *> *DXJvmFlags(NSString *profile, int java, NSString *userArgs) {
    if ([profile isEqualToString:@"SAFE"]) return @[];
    BOOL extreme = [profile isEqualToString:@"EXTREME"];
    int cores = (int)NSProcessInfo.processInfo.processorCount;
    int gc = MIN(cores, 4);
    NSMutableArray *flags = [NSMutableArray new];
    BOOL ownGc = [userArgs rangeOfString:@"-XX:\\+Use\\w+GC\\b" options:NSRegularExpressionSearch].location != NSNotFound;
    // G1 на Java 8 для iOS не проверен, поэтому там он включается только в EXTREME.
    if (!ownGc && (java > 8 || extreme)) {
        [flags addObjectsFromArray:@[@"-XX:+UseG1GC", @"-XX:+UnlockExperimentalVMOptions"]];
        [flags addObjectsFromArray:extreme
            ? @[@"-XX:MaxGCPauseMillis=30", @"-XX:G1NewSizePercent=30", @"-XX:G1MaxNewSizePercent=40", @"-XX:G1HeapRegionSize=8M",
                @"-XX:G1ReservePercent=20", @"-XX:G1MixedGCCountTarget=4", @"-XX:InitiatingHeapOccupancyPercent=15",
                @"-XX:SurvivorRatio=32", @"-XX:MaxTenuringThreshold=1"]
            : @[@"-XX:MaxGCPauseMillis=50", @"-XX:G1NewSizePercent=20", @"-XX:G1ReservePercent=20"]];
        [flags addObject:[NSString stringWithFormat:@"-XX:ParallelGCThreads=%d", gc]];
        [flags addObject:[NSString stringWithFormat:@"-XX:ConcGCThreads=%d", MAX(1, (gc + 2) / 4)]];
    }
    [flags addObject:@"-XX:+PerfDisableSharedMem"];
    [flags addObject:[NSString stringWithFormat:@"-Dmax.bg.threads=%d", MAX(2, cores / 2)]];
    if (extreme) [flags addObject:@"-Dorg.lwjgl.util.NoChecks=true"];
    return flags;
}

#pragma mark - Сборка

@interface DXInstance ()
@property(nonatomic) NSString *name;
@end

@implementation DXInstance

+ (instancetype)wrap:(NSString *)name {
    DXInstance *i = [DXInstance new];
    i.name = name;
    return i;
}

+ (NSArray<DXInstance *> *)all {
    NSDictionary *profiles = PLProfiles.current.profiles;
    NSArray *names = [profiles.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        long long x = DXNum(DXObj(profiles[a], @"dx"), @"created"), y = DXNum(DXObj(profiles[b], @"dx"), @"created");
        return x != y ? (x > y ? NSOrderedAscending : NSOrderedDescending) : [a localizedStandardCompare:b];
    }];
    NSMutableArray *list = [NSMutableArray new];
    for (NSString *n in names) [list addObject:[self wrap:n]];
    return list;
}

+ (DXInstance *)selected { return [self named:PLProfiles.current.selectedProfileName] ?: self.all.firstObject; }

+ (DXInstance *)named:(NSString *)name {
    return name && PLProfiles.current.profiles[name] ? [self wrap:name] : nil;
}

+ (NSString *)freeName:(NSString *)base {
    base = [base stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!base.length) base = @"Minecraft";
    NSString *name = base;
    for (int i = 2; PLProfiles.current.profiles[name]; i++) name = [NSString stringWithFormat:@"%@ (%d)", base, i];
    return name;
}

+ (NSString *)freeDir:(NSString *)name {
    NSMutableString *slug = [NSMutableString new];
    NSString *latin = [name stringByApplyingTransform:@"Any-Latin; Latin-ASCII; Lower" reverse:NO] ?: name;
    for (NSUInteger i = 0; i < latin.length && slug.length < 40; i++) {
        unichar c = [latin characterAtIndex:i];
        BOOL ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '_';
        if (ok) [slug appendFormat:@"%C", c];
        else if (slug.length && ![slug hasSuffix:@"-"]) [slug appendString:@"-"];
    }
    while ([slug hasPrefix:@"."]) [slug deleteCharactersInRange:NSMakeRange(0, 1)];
    if (!slug.length) [slug appendString:@"instance"];
    NSString *dir = [@"./custom_gamedir/" stringByAppendingString:slug];
    for (int i = 2; [fm fileExistsAtPath:[self absolute:dir]]; i++) dir = [NSString stringWithFormat:@"./custom_gamedir/%@-%d", slug, i];
    return dir;
}

+ (NSString *)absolute:(NSString *)dir {
    return [NSString stringWithFormat:@"%s/instances/%@/%@", getenv("AME_HOME"), getPrefObject(@"general.game_directory"), dir].stringByStandardizingPath;
}

+ (DXInstance *)create:(NSString *)name version:(NSString *)versionId icon:(NSString *)loader {
    name = [self freeName:name];
    NSString *dir = [self freeDir:name];
    [fm createDirectoryAtPath:[self absolute:dir] withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableDictionary *p = [NSMutableDictionary dictionaryWithDictionary:@{
        @"name": name, @"lastVersionId": versionId ?: @"", @"gameDir": dir,
        @"dx": @{@"created": @((long long)(NSDate.date.timeIntervalSince1970 * 1000)), @"dir": dir}.mutableCopy
    }];
    PLProfiles.current.profiles[name] = (id)p;
    DXInstance *i = [self wrap:name];
    [i select];
    return i;
}

- (NSMutableDictionary *)raw { return (id)PLProfiles.current.profiles[self.name]; }

- (void)select {
    PLProfiles.current.selectedProfileName = self.name;
    [NSNotificationCenter.defaultCenter postNotificationName:DXInstancesChanged object:nil];
}

- (void)save { [PLProfiles.current save]; }

- (BOOL)renameTo:(NSString *)name {
    if ([name isEqualToString:self.name]) return YES;
    if (!name.length || PLProfiles.current.profiles[name]) return NO;
    BOOL selected = [PLProfiles.current.selectedProfileName isEqualToString:self.name];
    NSMutableDictionary *p = self.raw;
    p[@"name"] = name;
    PLProfiles.current.profiles[name] = (id)p;
    [PLProfiles.current.profiles removeObjectForKey:self.name];
    self.name = name;
    if (selected) [self select];
    else [self save];
    return YES;
}

- (void)removeWithFiles:(BOOL)files {
    NSString *dir = self.gameDir, *own = [DXInstance absolute:@"custom_gamedir"];
    BOOL safe = files && !self.shared && [dir hasPrefix:[own stringByAppendingString:@"/"]];
    [PLProfiles.current.profiles removeObjectForKey:self.name];
    for (DXInstance *other in DXInstance.all) if ([other.gameDir isEqualToString:dir]) safe = NO;
    if (safe) [fm removeItemAtPath:dir error:nil];
    PLProfiles.current.selectedProfileName = DXInstance.all.firstObject.name ?: @"";
    [NSNotificationCenter.defaultCenter postNotificationName:DXInstancesChanged object:nil];
}

- (id)value:(NSString *)key { return self.raw[key]; }

- (void)setValue:(id)value key:(NSString *)key {
    if (value) self.raw[key] = value;
    else [self.raw removeObjectForKey:key];
    [self save];
}

- (id)dx:(NSString *)key { return DXObj(self.raw, @"dx")[key]; }

- (void)setDx:(id)value key:(NSString *)key {
    NSMutableDictionary *d = [DXObj(self.raw, @"dx") mutableCopy] ?: [NSMutableDictionary new];
    if (value) d[key] = value;
    else [d removeObjectForKey:key];
    self.raw[@"dx"] = d;
    [self save];
}

- (NSString *)versionId { return DXResolveVersion(DXStr(self.raw, @"lastVersionId") ?: @""); }
- (void)setVersionId:(NSString *)versionId {
    [self setValue:versionId key:@"lastVersionId"];
    [NSNotificationCenter.defaultCenter postNotificationName:DXInstancesChanged object:nil];
}

- (NSString *)mcVersion {
    NSString *parent = DXStr(DXVersionJson(self.versionId), @"inheritsFrom");
    return parent ?: DXStr(DXObj(self.raw, @"dx"), @"mc") ?: self.versionId;
}

- (NSString *)loader {
    NSString *text = [NSString stringWithFormat:@"%@ %@", self.versionId, DXStr(DXVersionJson(self.versionId), @"mainClass") ?: @""].lowercaseString;
    for (NSString *l in @[@"neoforge", @"quilt", @"fabric", @"forge"]) if ([text containsString:l]) return l;
    if ([text containsString:@"modlauncher"] || [text containsString:@"bootstraplauncher"]) return @"forge";
    return nil;
}

- (NSString *)releaseTime {
    NSString *mc = self.mcVersion;
    NSString *t = DXStr(DXVersionJson(mc), @"releaseTime");
    if (t) return t;
    for (NSDictionary *v in remoteVersionList.copy) if ([DXStr(v, @"id") isEqualToString:mc]) return DXStr(v, @"releaseTime") ?: @"";
    return @"";
}

// Старые версии без Forge: Forge до 1.16.5 и LaunchWrapper рассчитаны только на Java 8.
BOOL DXRunsOnJava17(NSString *mainClass) {
    return [@[@"net.minecraft.client.main.Main", @"net.fabricmc.loader.impl.launch.knot.KnotClient",
              @"org.quiltmc.loader.impl.launch.knot.KnotClient"] containsObject:mainClass ?: @""];
}

- (int)javaVersion {
    int j = [self officialJava];
    return j <= 8 && DXRunsOnJava17(DXStr(DXVersionJson(self.versionId), @"mainClass")) ? 17 : j;
}

- (int)officialJava {
    int j = (int)DXNum(DXObj(DXVersionJson(self.versionId), @"javaVersion"), @"majorVersion")
        ?: (int)DXNum(DXObj(DXVersionJson(self.mcVersion), @"javaVersion"), @"majorVersion");
    if (j) return j;
    // Версия ещё не скачана: дата выхода первой версии на новой Java.
    NSString *t = self.releaseTime;
    if (!t.length) return 8;
    if ([t compare:@"2025-12-15"] != NSOrderedAscending) return 25;
    if ([t compare:@"2024-04-03"] != NSOrderedAscending) return 21;
    if ([t compare:@"2021-11-16"] != NSOrderedAscending) return 17;
    return [t compare:@"2021-05-12"] != NSOrderedAscending ? 16 : 8;
}

- (NSString *)clientJar {
    for (NSString *v in @[self.versionId, self.mcVersion]) {
        NSString *path = [[DXVersionJsonPath(v) stringByDeletingPathExtension] stringByAppendingString:@".jar"];
        if ([[fm attributesOfItemAtPath:path error:nil] fileSize] > 0) return path;
    }
    return nil;
}

- (BOOL)installed { return self.clientJar != nil; }
- (NSString *)gameDir { return [DXInstance absolute:DXStr(self.raw, @"gameDir") ?: @"."]; }
- (NSString *)dxDir { return [self.gameDir stringByAppendingPathComponent:@"dx"]; }
- (NSString *)modsDir { return [self.gameDir stringByAppendingPathComponent:@"mods"]; }

- (BOOL)shared {
    NSString *dir = DXStr(self.raw, @"gameDir");
    return !dir.length || [dir isEqualToString:@"."];
}
+ (void)isolateAll {
    if (!getPrefBool(@"general.dx_isolate")) return;
    NSString *common = [self absolute:@"."];
    for (DXInstance *i in self.all) {
        if (!i.shared) continue;
        NSString *dir = DXStr(DXObj(i.raw, @"dx"), @"dir");
        if (!dir.length || [dir isEqualToString:@"."]) dir = [self freeDir:i.name];
        NSString *own = [self absolute:dir];
        NSError *error = nil;
        BOOL ok = [fm createDirectoryAtPath:own withIntermediateDirectories:YES attributes:nil error:&error];
        // Копии на APFS почти не занимают места; в общей папке всё остаётся.
        for (NSString *name in @[@"saves", @"mods", @"config", @"resourcepacks", @"shaderpacks", @"screenshots", @"options.txt", @"optionsof.txt", @"servers.dat"]) {
            NSString *from = [common stringByAppendingPathComponent:name], *to = [own stringByAppendingPathComponent:name];
            if (!ok || ![fm fileExistsAtPath:from] || [fm fileExistsAtPath:to]) continue;
            ok = [fm copyItemAtPath:from toPath:to error:&error];
            if (!ok) [fm removeItemAtPath:to error:nil];        // недокопированное: в следующий раз заново
        }
        if (!ok) {
            NSLog(@"[DX] Could not separate %@: %@", i.name, error.localizedDescription);
            continue;
        }
        NSLog(@"[DX] %@ now uses its own folder %@", i.name, dir);
        [i setDx:dir key:@"dir"];
        [i setValue:dir key:@"gameDir"];
    }
}

- (void)setShared:(BOOL)shared {
    if (shared == self.shared) return;
    NSString *own = DXStr(DXObj(self.raw, @"dx"), @"dir") ?: [DXInstance freeDir:self.name];
    if (!shared) {
        [fm createDirectoryAtPath:[DXInstance absolute:own] withIntermediateDirectories:YES attributes:nil error:nil];
        [self setDx:own key:@"dir"];
    } else if (![self dx:@"dir"]) {
        [self setDx:DXStr(self.raw, @"gameDir") key:@"dir"];
    }
    [self setValue:shared ? @"." : own key:@"gameDir"];
}

- (NSString *)profile {
    NSString *p = DXStr(DXObj(self.raw, @"dx"), @"profile");
    return [@[@"SAFE", @"BALANCED", @"EXTREME"] containsObject:p ?: @""] ? p : @"BALANCED";
}

- (NSArray<NSString *> *)patches {
    NSMutableArray *list = DXProfilePatches(self.profile).mutableCopy;
    [list removeObjectsInArray:DXArr(DXObj(self.raw, @"dx"), @"disabledPatches") ?: @[]];
    return list;
}

- (NSString *)renderer {
    NSString *r = DXStr(self.raw, @"renderer");
    return r.length ? r : getPrefObject(@"video.renderer");
}

- (NSString *)userArgs {
    NSString *own = DXStr(self.raw, @"javaArgs") ?: @"", *global = getPrefObject(@"java.java_args") ?: @"";
    if (!own.length) return global;
    switch ([[self dx:@"argsMode"] intValue]) {
        case 1: return [NSString stringWithFormat:@"%@ %@", global, own];
        case 2: return [NSString stringWithFormat:@"%@ %@", own, global];
        default: return own;
    }
}

- (int)xmx {
    int own = [[self dx:@"ramMb"] intValue];
    return own > 0 ? MAX(512, MIN(own, DXMaxSafeMemory())) : DXRecommendedMemory(self.loader != nil);
}

- (int)xms {
    int own = [[self dx:@"xmsMb"] intValue];     // 0: небольшая начальная куча, -1: равна -Xmx
    return own < 0 ? self.xmx : own > 0 ? MIN(own, self.xmx) : 128;
}

@end

#pragma mark - Загрузчики модов

static NSString *DXEncode(NSString *s) {
    return [s stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
}

static NSArray<NSString *> *DXMaven(NSString *url, NSError **error) {
    NSData *data = DXFetch(url, nil, nil, error);
    if (!data) return nil;
    NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    NSMutableArray *out = [NSMutableArray new];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"<version>([^<]+)</version>" options:0 error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:xml options:0 range:NSMakeRange(0, xml.length)]) {
        [out addObject:[xml substringWithRange:[m rangeAtIndex:1]]];
    }
    return out;
}

static NSString *DXMeta(NSString *loader) {
    return [loader isEqualToString:@"quilt"] ? @"https://meta.quiltmc.org/v3/" : @"https://meta.fabricmc.net/v2/";
}

NSArray<NSString *> *DXLoaderVersions(NSString *loader, NSString *mc, NSError **error) {
    NSMutableArray<NSString *> *out = [NSMutableArray new];
    NSComparator newest = ^NSComparisonResult(NSString *a, NSString *b) { return DXCompareVersions(b, a); };
    if ([loader isEqualToString:@"fabric"] || [loader isEqualToString:@"quilt"]) {
        id list = DXFetchJSON([NSString stringWithFormat:@"%@versions/loader/%@", DXMeta(loader), DXEncode(mc)], nil, error);
        if (![list isKindOfClass:NSArray.class]) return nil;
        NSMutableArray *unstable = [NSMutableArray new];
        for (id e in list) {
            NSDictionary *l = DXObj(e, @"loader");
            NSString *v = DXStr(l, @"version");
            if (!v) continue;
            BOOL stable = l[@"stable"] ? DXNum(l, @"stable") != 0 : ![v containsString:@"-"];
            [(stable ? out : unstable) addObject:v];
        }
        [out addObjectsFromArray:unstable];
        return out;
    }
    if ([loader isEqualToString:@"forge"]) {
        NSDictionary *promos = DXObj(DXFetchJSON(@"https://files.minecraftforge.net/net/minecraftforge/forge/promotions_slim.json", nil, nil), @"promos");
        for (NSString *kind in @[@"recommended", @"latest"]) {
            NSString *v = DXStr(promos, [NSString stringWithFormat:@"%@-%@", mc, kind]);
            if (v && ![out containsObject:v]) [out addObject:v];
        }
        NSArray *all = DXMaven(@"https://maven.minecraftforge.net/net/minecraftforge/forge/maven-metadata.xml", error);
        if (!all) return out.count ? out : nil;
        NSString *prefix = [mc stringByAppendingString:@"-"];
        NSMutableArray *rest = [NSMutableArray new];
        for (NSString *v in all) if ([v hasPrefix:prefix]) [rest addObject:[v substringFromIndex:prefix.length]];
        // Старые версии записаны как 1.7.10-10.13.4.1614-1.7.10, а в promotions без хвоста: оставляем полное имя.
        for (NSUInteger i = 0; i < out.count; i++) {
            if ([rest containsObject:out[i]]) continue;
            for (NSString *v in rest) if ([v hasPrefix:[out[i] stringByAppendingString:@"-"]]) { out[i] = v; break; }
        }
        for (NSString *v in [rest sortedArrayUsingComparator:newest]) if (![out containsObject:v]) [out addObject:v];
        return out;
    }
    // NeoForge
    NSArray<NSString *> *p = [mc componentsSeparatedByString:@"."];
    NSString *prefix = p.count < 2 ? nil : [p[0] isEqualToString:@"1"]
        ? [NSString stringWithFormat:@"%@.%@.", p[1], p.count > 2 ? p[2] : @"0"]
        : [[mc componentsSeparatedByString:@"-"].firstObject stringByAppendingString:@"."];
    NSArray *all = DXMaven(@"https://maven.neoforged.net/releases/net/neoforged/neoforge/maven-metadata.xml", error);
    if (!all) return nil;
    for (NSString *v in all) if (prefix && [v hasPrefix:prefix]) [out addObject:v];
    if ([mc isEqualToString:@"1.20.1"]) {
        for (NSString *v in DXMaven(@"https://maven.neoforged.net/releases/net/neoforged/forge/maven-metadata.xml", nil)) {
            if ([v hasPrefix:@"1.20.1-"]) [out addObject:v];
        }
    }
    [out sortUsingComparator:newest];
    return out;
}

NSString *DXInstallMetaLoader(NSString *loader, NSString *mc, NSString *version, NSError **error) {
    NSString *url = [NSString stringWithFormat:@"%@versions/loader/%@/%@/profile/json", DXMeta(loader), DXEncode(mc), DXEncode(version)];
    id json = DXFetchJSON(url, nil, error);
    NSString *vid = DXStr(json, @"id");
    if (!vid.length || [vid containsString:@"/"] || ![DXStr(json, @"inheritsFrom") isEqualToString:mc]) {
        if (error && !*error) *error = DXError(DXS(@"dx_err_version_broken"));
        return nil;
    }
    if (!DXWriteJSON(json, DXVersionJsonPath(vid))) {
        if (error) *error = DXError(DXS(@"dx_err_storage"));
        return nil;
    }
    return vid;
}

NSString *DXInstallerUrl(NSString *loader, NSString *mc, NSString *version) {
    if ([loader isEqualToString:@"forge"]) {
        NSString *full = [NSString stringWithFormat:@"%@-%@", mc, version];
        return [NSString stringWithFormat:@"https://maven.minecraftforge.net/net/minecraftforge/forge/%1$@/forge-%1$@-installer.jar", full];
    }
    if ([version hasPrefix:@"1.20.1-"]) {
        return [NSString stringWithFormat:@"https://maven.neoforged.net/releases/net/neoforged/forge/%1$@/forge-%1$@-installer.jar", version];
    }
    return [NSString stringWithFormat:@"https://maven.neoforged.net/releases/net/neoforged/neoforge/%1$@/neoforge-%1$@-installer.jar", version];
}

NSString *DXExpectedVersionId(NSString *loader, NSString *mc, NSString *version) {
    if ([loader isEqualToString:@"forge"]) return [NSString stringWithFormat:@"%@-forge-%@", mc, version];
    if ([version hasPrefix:@"1.20.1-"]) return [NSString stringWithFormat:@"1.20.1-forge-%@", [version substringFromIndex:7]];
    return [@"neoforge-" stringByAppendingString:version];
}

// Пути файлов из раздела data установщика: [группа:имя:версия:вариант@расширение]
static NSArray<NSString *> *DXMavenFiles(NSDictionary *profile, NSArray<NSString *> *keys) {
    NSMutableOrderedSet *out = [NSMutableOrderedSet new];
    for (NSString *key in keys) {
        NSString *v = DXStr(DXObj(DXObj(profile, @"data"), key), @"client");
        if (![v hasPrefix:@"["] || ![v hasSuffix:@"]"]) continue;
        NSArray *halves = [[v substringWithRange:NSMakeRange(1, v.length - 2)] componentsSeparatedByString:@"@"];
        NSArray *c = [halves[0] componentsSeparatedByString:@":"];
        if (c.count < 3) continue;
        NSString *name = [[c subarrayWithRange:NSMakeRange(1, c.count - 1)] componentsJoinedByString:@"-"];
        [out addObject:[NSString stringWithFormat:@"%@/%@/%@/%@.%@", [c[0] stringByReplacingOccurrencesOfString:@"." withString:@"/"],
            c[1], c[2], name, halves.count > 1 ? halves[1] : @"jar"]];
    }
    return out.array;
}

NSArray<NSString *> *DXInstallerOutputs(NSString *jar) {
    UZKArchive *zip = [[UZKArchive alloc] initWithPath:jar error:nil];
    NSData *raw = [zip extractDataFromFile:@"install_profile.json" error:nil];
    id profile = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
    if (![profile isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *data = DXObj(profile, @"data");
    NSMutableOrderedSet *out = [NSMutableOrderedSet new];
    for (NSDictionary *p in DXArr(profile, @"processors")) {
        if (![p isKindOfClass:NSDictionary.class]) continue;
        NSArray *sides = DXArr(p, @"sides");
        if (sides && ![sides containsObject:@"client"]) continue;
        NSString *args = [DXArr(p, @"args") ?: @[] componentsJoinedByString:@" "];
        for (NSString *key in data)
            if ([args containsString:[NSString stringWithFormat:@"{%@}", key]]) [out addObjectsFromArray:DXMavenFiles(profile, @[key])];
    }
    return out.array;
}

static id DXZipJSON(UZKArchive *zip, NSString *name) {
    NSData *raw = [zip extractDataFromFile:name error:nil];
    id json = raw ? [NSJSONSerialization JSONObjectWithData:raw options:NSJSONReadingMutableContainers error:nil] : nil;
    return [json isKindOfClass:NSDictionary.class] ? json : nil;
}

BOOL DXInstallerOffline;

// Описание версии Minecraft: с диска или с сервера Mojang
static NSDictionary *DXMinecraftJson(NSString *mc, NSError **error) {
    NSString *path = DXVersionJsonPath(mc);
    NSDictionary *game = DXReadJSON(path);
    if (DXObj(DXObj(game, @"downloads"), @"client")) return game;
    NSArray *list = DXRemoteVersions();
    if (!list.count) {
        id manifest = DXFetchJSON(@"https://piston-meta.mojang.com/mc/game/version_manifest_v2.json", nil, error);
        list = DXArr(manifest, @"versions");
        if (!list) return nil;
    }
    NSDictionary *entry;
    for (NSDictionary *v in list) if ([DXStr(v, @"id") isEqualToString:mc]) entry = v;
    return DXDownload(DXStr(entry, @"url"), path, @"sha1", DXStr(entry, @"sha1"), 0, nil, nil, error) ? DXReadJSON(path) : nil;
}

// Мелкие файлы игры идут через одно соединение, и каждый повторяется при обрыве.
static BOOL DXFetchObject(NSString *url, NSString *path, NSString *sha, long long size, BOOL (^cancelled)(void), NSError **error) {
    if (size > 4 << 20 || !sha.length) return DXDownload(url, path, @"sha1", sha, size, nil, cancelled, error);
    NSError *last = nil;
    for (int attempt = 0; attempt < 5; attempt++) {
        if (cancelled()) {
            last = DXError(DXS(@"dx_err_cancelled"));
            break;
        }
        if (attempt) [NSThread sleepForTimeInterval:attempt];
        @autoreleasepool {
            NSError *e = nil;
            NSData *data = DXFetch(url, nil, nil, &e);
            if (data && [DXHashData(data, @"sha1") caseInsensitiveCompare:sha] == NSOrderedSame) {
                [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                if ([data writeToFile:path options:NSDataWritingAtomic error:&e]) return YES;
            } else if (data) {
                e = DXError([NSString stringWithFormat:@"%@: %@", path.lastPathComponent, DXS(@"dx_err_hash")]);
            }
            last = e;
        }
    }
    if (error) *error = last;
    return NO;
}

BOOL DXPrepareGame(NSString *versionId, void (^progress)(NSInteger, NSInteger), BOOL (^cancelled)(void), NSError **error) {
    if ([versionId isEqualToString:@"latest-release"]) versionId = getPrefObject(@"internal.latest_version.release");
    if ([versionId isEqualToString:@"latest-snapshot"]) versionId = getPrefObject(@"internal.latest_version.snapshot");
    if (![versionId isKindOfClass:NSString.class] || !versionId.length) return YES;
    // У сборки с загрузчиком своё описание, а игра описана в родительской версии.
    NSDictionary *own = DXReadJSON(DXVersionJsonPath(versionId));
    NSString *parent = DXStr(own, @"inheritsFrom");
    NSDictionary *game = own && !parent && !DXObj(DXObj(own, @"downloads"), @"client") ? own : DXMinecraftJson(parent ?: versionId, error);
    if (!game) return NO;

    NSMutableDictionary<NSString *, NSDictionary *> *files = [NSMutableDictionary new];
    NSString *root = @(getenv("GAME_DIR"));
    for (NSDictionary *json in own ? @[game, own] : @[game]) {
        for (NSDictionary *lib in DXArr(json, @"libraries")) {
            NSDictionary *downloads = DXObj(lib, @"downloads"), *a = DXObj(downloads, @"artifact");
            NSString *path = DXStr(a, @"path");
            if (!path.length || !DXStr(a, @"url").length || downloads[@"classifiers"] || [DXStr(lib, @"name") hasPrefix:@"org.lwjgl"]) continue;
            NSString *target = DXSafePath([root stringByAppendingPathComponent:@"libraries"], path);
            if (target) files[target] = a;
        }
    }
    // Клиент лежит рядом с описанием той версии, которая запускается.
    NSDictionary *client = DXObj(DXObj(game, @"downloads"), @"client");
    NSString *jar = [DXVersionJsonPath(versionId).stringByDeletingPathExtension stringByAppendingString:@".jar"];
    if (client) {
        NSString *plain = [DXVersionJsonPath(parent ?: versionId).stringByDeletingPathExtension stringByAppendingString:@".jar"];
        if (parent && ![fm fileExistsAtPath:jar] && [DXHashFile(plain, @"sha1") caseInsensitiveCompare:DXStr(client, @"sha1") ?: @""] == NSOrderedSame)
            [fm copyItemAtPath:plain toPath:jar error:nil];
        files[jar] = client;
    }
    // Звуки, языки и остальные ресурсы
    NSDictionary *index = DXObj(own, @"assetIndex") ?: DXObj(game, @"assetIndex");
    NSString *indexId = DXStr(index, @"id");
    if (indexId.length) {
        NSString *path = [root stringByAppendingFormat:@"/assets/indexes/%@.json", indexId];
        if (!DXDownload(DXStr(index, @"url"), path, @"sha1", DXStr(index, @"sha1"), 0, nil, cancelled, error)) return NO;
        NSDictionary *assets = DXReadJSON(path), *objects = DXObj(assets, @"objects");
        BOOL old = [assets[@"map_to_resources"] boolValue];
        for (NSString *name in objects) {
            NSDictionary *o = DXObj(objects, name);
            NSString *hash = DXStr(o, @"hash");
            if (hash.length != 40 || [name hasSuffix:@"/minecraft.icns"]) continue;     // значок основа убирает намеренно
            NSString *object = [NSString stringWithFormat:@"%@/%@", [hash substringToIndex:2], hash];
            NSString *target = old ? DXSafePath([root stringByAppendingPathComponent:@"resources"], name) : [root stringByAppendingFormat:@"/assets/objects/%@", object];
            if (target) files[target] = @{@"url": [@"https://resources.download.minecraft.net/" stringByAppendingString:object], @"sha1": hash, @"size": @(DXNum(o, @"size"))};
        }
    }

    NSMutableArray<BOOL (^)(NSError **)> *jobs = [NSMutableArray new];
    for (NSString *path in files) {
        NSDictionary *f = files[path];
        NSString *sha = DXStr(f, @"sha1"), *url = DXStr(f, @"url");
        long long size = DXNum(f, @"size");
        // Хеши готовых файлов перед запуском сверяет основа, здесь хватает размера.
        NSDictionary *have = [fm attributesOfItemAtPath:path error:nil];
        if (have && (size <= 0 || (long long)have.fileSize == size)) continue;
        [jobs addObject:^BOOL(NSError **e) { return DXFetchObject(url, path, sha, size, cancelled, e); }];
    }
    NSLog(@"[DX] Game files of %@: %lu, to download: %lu", versionId, (unsigned long)files.count, (unsigned long)jobs.count);
    NSInteger total = jobs.count;
    return !total || DXFetchAll(jobs, ^(NSInteger done) { progress(done, total); }, error);
}

BOOL DXPrepareInstaller(NSString *jar, BOOL network, void (^progress)(NSInteger, NSInteger), BOOL *offline, BOOL *needsNetwork, NSError **error) {
    *offline = *needsNetwork = NO;
    UZKArchive *zip = [[UZKArchive alloc] initWithPath:jar error:nil];
    NSMutableDictionary *profile = DXZipJSON(zip, @"install_profile.json");
    NSString *mc = DXStr(profile, @"minecraft"), *file = DXStr(profile, @"json");
    NSDictionary *version = file ? DXZipJSON(zip, [file hasPrefix:@"/"] ? [file substringFromIndex:1] : file) : nil;
    if (!mc.length || !version) return YES;         // установщики до 1.12: качают сами

    NSString *jsonPath = DXVersionJsonPath(mc);
    if (!network && !DXObj(DXObj(DXReadJSON(jsonPath), @"downloads"), @"client")) {
        *needsNetwork = YES;
        return NO;
    }
    NSDictionary *game = DXMinecraftJson(mc, error);
    if (!game) return NO;

    NSString *root = [NSString stringWithFormat:@"%s/libraries", getenv("GAME_DIR")];
    NSMutableDictionary<NSString *, NSDictionary *> *files = [NSMutableDictionary new];
    for (NSArray *libs in @[DXArr(profile, @"libraries") ?: @[], DXArr(version, @"libraries") ?: @[]]) {
        for (NSDictionary *lib in libs) {
            NSDictionary *a = DXObj(DXObj(lib, @"downloads"), @"artifact");
            NSString *path = DXStr(a, @"path");
            // Пустой адрес: файл лежит внутри установщика.
            NSString *target = path.length && DXStr(a, @"url").length ? DXSafePath(root, path) : nil;
            if (target) files[target] = a;
        }
    }
    NSDictionary *client = DXObj(DXObj(game, @"downloads"), @"client");
    if (client) files[[jsonPath.stringByDeletingPathExtension stringByAppendingString:@".jar"]] = client;

    // Таблицы имён Mojang установщик скачивает каждый раз заново: качаем сами, а этот шаг убираем из своей копии установщика.
    NSMutableArray *steps = [NSMutableArray new];
    BOOL mojmaps = NO;
    for (NSDictionary *p in DXArr(profile, @"processors")) {
        if ([p isKindOfClass:NSDictionary.class] && [DXArr(p, @"args") containsObject:@"DOWNLOAD_MOJMAPS"]) mojmaps = YES;
        else [steps addObject:p];
    }
    NSString *mapsPath;
    for (NSString *f in DXMavenFiles(profile, @[@"MOJMAPS"])) mapsPath = DXSafePath(root, f);
    NSDictionary *maps = DXObj(DXObj(game, @"downloads"), @"client_mappings");
    if (mapsPath && maps) {
        files[mapsPath] = maps;
    } else if (mojmaps) {
        mojmaps = NO;
        steps = nil;
    }

    NSMutableArray<BOOL (^)(NSError **)> *jobs = [NSMutableArray new];
    for (NSString *path in files) {
        NSDictionary *f = files[path];
        NSString *sha = DXStr(f, @"sha1"), *url = DXStr(f, @"url");
        long long size = DXNum(f, @"size");
        if (sha.length && [fm fileExistsAtPath:path] && [DXHashFile(path, @"sha1") caseInsensitiveCompare:sha] == NSOrderedSame) continue;
        [jobs addObject:^BOOL(NSError **e) { return DXDownload(url, path, @"sha1", sha, size, nil, nil, e); }];
    }
    NSLog(@"[DX] Installer files: %lu, to download: %lu", (unsigned long)files.count, (unsigned long)jobs.count);
    if (jobs.count && !network) {
        *needsNetwork = YES;
        return NO;
    }
    NSInteger total = jobs.count;
    if (total && !DXFetchAll(jobs, ^(NSInteger done) { progress(done, total); }, error)) return NO;
    if (!steps) return YES;

    if (mojmaps) {
        NSString *copy = [jar stringByAppendingString:@".tmp"];
        [fm removeItemAtPath:copy error:nil];
        profile[@"processors"] = steps;
        NSData *raw = [NSJSONSerialization dataWithJSONObject:profile options:0 error:nil];
        NSUInteger entries = [zip listFilenames:nil].count;
        BOOL ok = raw && [fm copyItemAtPath:jar toPath:copy error:nil];
        if (ok) {
            UZKArchive *edited = [[UZKArchive alloc] initWithPath:copy error:nil];
            ok = [edited writeData:raw filePath:@"install_profile.json" error:nil];
        }
        UZKArchive *check = ok ? [[UZKArchive alloc] initWithPath:copy error:nil] : nil;
        ok = ok && [check listFilenames:nil].count == entries && DXArr(DXZipJSON(check, @"install_profile.json"), @"processors").count == steps.count
            && [check checkDataIntegrity] && [fm removeItemAtPath:jar error:nil] && [fm moveItemAtPath:copy toPath:jar error:nil];
        [fm removeItemAtPath:copy error:nil];
        if (!ok) {
            NSLog(@"[DX] Installer copy was not changed, it will use the network");
            return YES;
        }
    }
    *offline = YES;
    return YES;
}

BOOL DXOutputsReady(NSArray<NSString *> *outputs) {
    for (NSString *f in outputs) {
        NSString *path = [NSString stringWithFormat:@"%s/libraries/%@", getenv("GAME_DIR"), f];
        if (![[fm attributesOfItemAtPath:path error:nil] fileSize]) {
            NSLog(@"[DX] Loader file is missing: %@", f);
            return NO;
        }
    }
    return YES;
}

NSString *DXDownloadInstaller(NSString *loader, NSString *mc, NSString *version, NSError **error) {
    NSString *url = DXInstallerUrl(loader, mc, version);
    NSData *sha = DXFetch([url stringByAppendingString:@".sha1"], nil, nil, nil);
    NSString *hash = sha ? [[[NSString alloc] initWithData:sha encoding:NSUTF8StringEncoding] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:url.lastPathComponent];
    if (hash.length != 40) {
        hash = nil;
        [fm removeItemAtPath:path error:nil];
    }
    return DXDownload(url, path, @"sha1", hash, 0, nil, nil, error) ? path : nil;
}

#pragma mark - Запуск

static NSTimeInterval gClick;
void DXLaunchClick(void) { gClick = NSProcessInfo.processInfo.systemUptime; }

static BOOL DXPerf(void) { return getPrefBool(@"general.dx_perf"); }

int DXLaunchXmx(int fallback) {
    DXInstance *i = DXInstance.selected;
    return DXPerf() && i ? i.xmx : fallback;
}

int DXLaunchXms(int xmx) {
    DXInstance *i = DXInstance.selected;
    return DXPerf() && i ? MIN(i.xms, xmx) : 128;
}

NSString *DXLaunchUserArgs(void) { return DXInstance.selected.userArgs ?: getPrefObject(@"java.java_args"); }

static BOOL DXAgentOn(DXInstance *i) {
    return getPrefBool(@"general.dx_optimizer") && ![[i dx:@"optimizerOff"] boolValue];
}

NSString *DXLaunchAgent(NSDictionary *version, NSString *gameDir, NSString *renderer) {
    DXInstance *i = DXInstance.selected;
    NSString *jar = [NSString stringWithFormat:@"%@/dx/dx_optimizer.jar", NSBundle.mainBundle.bundlePath];
    if (!DXAgentOn(i) || ![fm fileExistsAtPath:jar]) return nil;
    NSString *dxDir = [gameDir stringByAppendingPathComponent:@"dx"];
    if (![fm createDirectoryAtPath:dxDir withIntermediateDirectories:YES attributes:nil error:nil]) return nil;

    // Игра добавляет библиотеки в classpath уже после старта агента, поэтому список передаётся сразу.
    NSMutableArray<NSString *> *classpath = [NSMutableArray new];
    for (NSDictionary *library in version[@"libraries"]) {
        NSString *path = DXStr(DXObj(DXObj(library, @"downloads"), @"artifact"), @"path");
        if (![library[@"skip"] boolValue] && path) {
            [classpath addObject:[NSString stringWithFormat:@"%s/libraries/%@", getenv("GAME_DIR"), path]];
        }
    }
    NSString *props = [NSString stringWithFormat:
        @"patches=%@\nbenchmark=%@\noutputDir=%@\nprofile=%@\nrenderer=%@\nmainClass=%@\nclasspath=%@\n",
        [i.patches componentsJoinedByString:@","], [[i dx:@"benchmarkOff"] boolValue] ? @"false" : @"true",
        dxDir, i.profile, renderer, version[@"mainClass"], [classpath componentsJoinedByString:@":"]];
    NSString *propsPath = [dxDir stringByAppendingPathComponent:@"optimizer.properties"];
    if (![props writeToFile:propsPath atomically:YES encoding:NSUTF8StringEncoding error:nil]) return nil;
    return [NSString stringWithFormat:@"-javaagent:%@=%@", jar, propsPath];
}

static NSString *DXReleaseVersion(NSString *javaHome) {
    NSString *text = [NSString stringWithContentsOfFile:[javaHome stringByAppendingPathComponent:@"release"] encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSRange r = [text rangeOfString:@"JAVA_VERSION=\"[^\"]+" options:NSRegularExpressionSearch];
    return r.location == NSNotFound ? @"" : [text substringWithRange:NSMakeRange(r.location + 14, r.length - 14)];
}

// Embeddium с «Use Compact Vertex Format» роняет графику при входе в мир на MobileGlues
// (MobileGlues-release#334). Выключаем настройку один раз: если игрок включит её снова, она останется.
void DXPrepareEmbeddium(NSString *gameDir, NSArray<NSString *> *mods, NSString *renderer) {
    if ([renderer hasPrefix:@"libOSMesa"]) return;
    BOOL found = NO;
    for (NSString *f in mods) if ([f.lowercaseString containsString:@"embeddium"]) found = YES;
    NSString *done = [gameDir stringByAppendingPathComponent:@"dx/embeddium_compact_off"];
    if (!found || [fm fileExistsAtPath:done]) return;
    NSString *file = [gameDir stringByAppendingPathComponent:@"config/embeddium-options.json"];
    NSDictionary *old = DXReadJSON(file);
    if ([fm fileExistsAtPath:file] && ![old isKindOfClass:NSDictionary.class]) return;
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:old ?: @{}];
    NSMutableDictionary *performance = [NSMutableDictionary dictionaryWithDictionary:DXObj(o, @"performance") ?: @{}];
    performance[@"use_compact_vertex_format"] = @NO;
    o[@"performance"] = performance;
    if (!DXWriteJSON(o, file)) return;
    DXWriteJSON(@{@"done": @YES}, done);
    NSLog(@"[DX] Embeddium: Use Compact Vertex Format is off (it crashes the graphics driver)");
}

// Java 8 пишет отчёт о вылете только в файл игры: показываем его в следующем журнале, один раз.
static void DXLogLastCrash(NSString *gameDir) {
    NSString *last = nil;
    NSDate *lastDate = nil;
    for (NSString *f in [fm contentsOfDirectoryAtPath:gameDir error:nil]) {
        if (![f hasPrefix:@"hs_err_pid"] || ![f hasSuffix:@".log"]) continue;
        NSDate *d = [fm attributesOfItemAtPath:[gameDir stringByAppendingPathComponent:f] error:nil].fileModificationDate;
        if (d && (!lastDate || [d compare:lastDate] == NSOrderedDescending)) { last = f; lastDate = d; }
    }
    NSString *seen = [gameDir stringByAppendingPathComponent:@"dx/last_crash.json"];
    if (!last || [DXStr(DXReadJSON(seen), @"file") isEqualToString:last]) return;
    NSString *text = [NSString stringWithContentsOfFile:[gameDir stringByAppendingPathComponent:last] encoding:NSISOLatin1StringEncoding error:nil];
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    NSLog(@"[DX] Previous JVM crash (%@):\n%@", last, [[lines subarrayWithRange:NSMakeRange(0, MIN(lines.count, 110))] componentsJoinedByString:@"\n"]);
    DXWriteJSON(@{@"file": last}, seen);
}

void DXLaunchFlags(NSDictionary *version, NSString *gameDir, NSString *renderer, NSString *javaHome, int xmx, int *argc, const char **argv) {
    DXInstance *i = DXInstance.selected;
    NSString *full = DXReleaseVersion(javaHome);
    int java = [full hasPrefix:@"1."] ? 8 : full.intValue;
    NSArray *flags = DXPerf() ? DXJvmFlags(i.profile, java, i.userArgs) : @[];
    for (NSString *f in flags) {
        if (*argc > 900) break;
        argv[++*argc] = strdup(f.UTF8String);
        NSLog(@"[DX] JVM flag: %@", f);
    }

    if (java >= 17) argv[++*argc] = "-XX:+ErrorFileToStdout";       // отчёт о вылете сразу в latestlog.txt
    DXLogLastCrash(gameDir);

    // Список модов в журнале: по нему видно, что изменилось между запусками.
    NSArray *mods = [[fm contentsOfDirectoryAtPath:[gameDir stringByAppendingPathComponent:@"mods"] error:nil]
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF ENDSWITH[c] '.jar'"]];
    if (mods.count) {
        NSLog(@"[DX] Mods folder: %lu jar\n  %@", (unsigned long)mods.count,
            [[mods sortedArrayUsingSelector:@selector(localizedStandardCompare:)] componentsJoinedByString:@"\n  "]);
        DXPrepareEmbeddium(gameDir, mods, renderer);
    }

    BOOL agent = DXAgentOn(i);
    NSString *file = [gameDir stringByAppendingPathComponent:@"dx/last_launch.json"];
    NSDictionary *old = DXReadJSON(file);
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:@{
        @"time": @((long long)(NSDate.date.timeIntervalSince1970 * 1000)), @"version": version[@"id"] ?: @"",
        @"profile": i.profile ?: @"", @"renderer": renderer ?: @"", @"java": @(java), @"runtime": full,
        @"xmxMb": @(xmx), @"xmsMb": @(DXLaunchXms(xmx)), @"optimizer": @(agent), @"dxOptimizer": @(DXPerf()),
        @"patches": agent ? i.patches : @[], @"jvmFlags": flags
    }];
    if (gClick > 0) o[@"clickToJvmMs"] = @((long long)((NSProcessInfo.processInfo.systemUptime - gClick) * 1000));
    gClick = 0;
    NSString *jar = i.clientJar;
    if (jar) {
        NSString *hash = DXHashFile(jar, @"sha256");
        o[@"clientJar"] = jar.lastPathComponent;
        o[@"clientJarSha256"] = hash;
        NSString *before = DXStr(old, @"clientJarSha256");
        if (before.length && [DXStr(old, @"clientJar") isEqualToString:jar.lastPathComponent]) o[@"clientJarUnchanged"] = @([before isEqualToString:hash]);
    }
    DXWriteJSON(o, file);
}

void DXLaunchOptions(NSString *gameDir) {
    int fps = [[DXInstance.selected dx:@"maxFps"] intValue];
    if (fps <= 0 || !DXPerf()) return;
    NSString *path = [gameDir stringByAppendingPathComponent:@"options.txt"];
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
    NSMutableArray *lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    [lines filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *l, NSDictionary *b) { return l.length && ![l hasPrefix:@"maxFps:"]; }]];
    [lines addObject:[NSString stringWithFormat:@"maxFps:%d", MAX(10, MIN(260, fps))]];
    [[lines componentsJoinedByString:@"\n"] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}
