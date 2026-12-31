#import "../LauncherPreferences.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"
#include "ed25519.h"

#define fm NSFileManager.defaultManager

// Источник сборок по адресу пользователя: каталог (packs) или манифест одной сборки, подпись Ed25519 в файле .sig.

static NSString *DXTrim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @""; }

static NSData *DXKeyData(NSString *text, NSUInteger size) {
    text = DXTrim(text);
    NSData *d = text.length == size * 2 ? DXFromHex(text) : nil;
    if (!d) {
        text = [[text stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
        while (text.length % 4) text = [text stringByAppendingString:@"="];
        d = [[NSData alloc] initWithBase64EncodedString:text options:NSDataBase64DecodingIgnoreUnknownCharacters];
    }
    return d.length == size ? d : nil;
}

static BOOL DXSchemeOk(NSString *url, NSError **error) {
    NSString *low = url.lowercaseString;
    if ([low hasPrefix:@"https://"] || ([low hasPrefix:@"http://"] && getPrefBool(@"general.dx_packs_http"))) return YES;
    if (error) *error = DXError([@"HTTPS: " stringByAppendingString:url ?: @""]);
    return NO;
}

// Манифест, прошедший проверку подписи (если задан ключ) и схемы.
static NSDictionary *DXVerifiedManifest(NSString *url, NSData *data, NSString *keyText, NSError **error) {
    if (keyText.length) {
        NSData *key = DXKeyData(keyText, 32);
        if (!key) {
            if (error) *error = DXError(DXS(@"dx_packs_key_hint"));
            return nil;
        }
        NSData *raw = DXFetch([url stringByAppendingString:@".sig"], nil, nil, error);
        if (!raw) return nil;
        NSData *sig = raw.length == 64 ? raw : DXKeyData([[NSString alloc] initWithData:raw encoding:NSUTF8StringEncoding], 64);
        if (!sig || !dx_ed25519_verify(key.bytes, data.bytes, data.length, sig.bytes)) {
            if (error) *error = DXError(DXS(@"dx_packs_bad_signature"));
            return nil;
        }
    }
    id m = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *problem = nil;
    if (!DXStr(m, @"version").length || (m[@"schema"] && DXNum(m, @"schema") != 1)) problem = @"schema/version";
    NSArray *files = DXArr(m, @"files") ?: @[], *archives = DXArr(m, @"archives") ?: @[];
    if (!files.count && !archives.count) problem = @"files";
    for (id f in [files arrayByAddingObjectsFromArray:archives]) {
        NSString *sha = DXStr(f, @"sha256");
        if (!DXSafePath(@"/", DXStr(f, @"path")) || sha.length != 64 || !DXFromHex(sha)) problem = DXStr(f, @"path") ?: @"path";
    }
    NSDictionary *game = DXObj(m, @"game");
    if (game) {
        NSPredicate *name = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[0-9A-Za-z._+-]+"];
        NSString *loader = (DXStr(game, @"loader") ?: @"vanilla").lowercaseString, *lv = DXStr(game, @"loaderVersion");
        if (![name evaluateWithObject:DXStr(game, @"minecraft") ?: @""] || (lv.length && ![name evaluateWithObject:lv])
            || ![@[@"vanilla", @"fabric", @"quilt", @"forge", @"neoforge"] containsObject:loader]) problem = @"game";
    }
    if (!problem) return m;
    if (error) *error = DXError([NSString stringWithFormat:@"%@: %@", DXS(@"dx_packs_bad_manifest"), problem]);
    return nil;
}

static NSArray<NSDictionary *> *DXListPacks(NSString *url, NSString *key, NSError **error) {
    if (!DXSchemeOk(url, error)) return nil;
    NSData *data = DXFetch(url, nil, nil, error);
    if (!data) return nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSArray *packs = DXArr(root, @"packs");
    if (!packs) {
        NSDictionary *m = DXVerifiedManifest(url, data, key, error);
        if (!m) return nil;
        NSString *pid = DXStr(m, @"id").length ? DXStr(m, @"id") : @"build";
        return @[@{@"id": pid, @"title": pid, @"ref": url, @"version": DXStr(m, @"version")}];
    }
    NSPredicate *valid = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"[A-Za-z0-9._-]{1,64}"];
    NSMutableArray *out = [NSMutableArray new];
    for (id p in packs) {
        NSString *pid = DXStr(p, @"id"), *ref = DXStr(p, @"manifest");
        NSString *full = ref.length ? [NSURL URLWithString:ref relativeToURL:[NSURL URLWithString:url]].absoluteString : nil;
        if (![valid evaluateWithObject:pid ?: @""] || !full) {
            if (error) *error = DXError([NSString stringWithFormat:@"%@: %@", DXS(@"dx_packs_bad_manifest"), pid ?: @"id"]);
            return nil;
        }
        if (!DXSchemeOk(full, error)) return nil;
        NSMutableDictionary *o = [@{@"id": pid, @"title": DXStr(p, @"title") ?: pid, @"ref": full} mutableCopy];
        o[@"description"] = DXStr(p, @"description");
        o[@"version"] = DXStr(p, @"version");
        [out addObject:o];
    }
    return out;
}

@interface DXPacksPage ()
@property(nonatomic) NSArray<NSDictionary *> *packs;
@property(nonatomic) NSString *error, *status, *busyId;
@property(nonatomic) BOOL loading;
@property(atomic) BOOL cancel;
@property(nonatomic) float value;
@property(nonatomic, weak) UILabel *statusLabel;
@property(nonatomic, weak) UIProgressView *bar;
@property(nonatomic) NSString *statusId;
@end

@implementation DXPacksPage

static NSString *DXPackInstanceName(NSDictionary *pack) { return [@"pack: " stringByAppendingString:pack[@"id"]]; }

- (void)build {
    __weak typeof(self) weak = self;
    [self header:DXS(@"dx_page_packs") sub:DXS(@"dx_packs_subtitle")];
    [self section:DXS(@"dx_packs_source")];
    DXCard *src = [self card];
    UITextField *url = [self field:getPrefObject(@"general.dx_packs_url") hint:DXS(@"dx_packs_url_hint") in:src done:^(NSString *t) {
        setPrefObject(@"general.dx_packs_url", DXTrim(t));
    }];
    url.keyboardType = UIKeyboardTypeURL;
    UITextField *key = [self field:getPrefObject(@"general.dx_packs_key") hint:DXS(@"dx_packs_key_hint") in:src done:^(NSString *t) {
        setPrefObject(@"general.dx_packs_key", DXTrim(t));
    }];
    [self toggle:DXS(@"dx_packs_http") desc:nil on:getPrefBool(@"general.dx_packs_http") in:src change:^(BOOL on) { setPrefBool(@"general.dx_packs_http", on); }];
    [self button:DXS(@"dx_packs_load") in:src tap:^{
        setPrefObject(@"general.dx_packs_url", DXTrim(url.text));
        setPrefObject(@"general.dx_packs_key", DXTrim(key.text));
        if (!DXTrim(url.text).length) DXAlert(nil, DXS(@"dx_packs_need_url"));
        else [weak load];
    }];
    if (self.loading) [self dim:DXS(@"dx_packs_loading") in:[self card]];
    if (self.error) [self text:DXS(@"dx_packs_error", self.error) size:14 color:DXOrange bold:YES in:[self card]];
    if (self.packs && !self.packs.count) [self dim:DXS(@"dx_packs_empty") in:[self card]];
    for (NSDictionary *p in self.packs) [self pack:p];
    if (self.packs.count) [self dim:DXS(@"dx_pack_resume") in:[self card]];
}

- (void)pack:(NSDictionary *)p {
    __weak typeof(self) weak = self;
    DXCard *c = [self card];
    [self title:p[@"title"] in:c];
    if ([p[@"description"] length]) [self dim:p[@"description"] in:c];
    if (p[@"version"]) [self dim:DXS(@"dx_packs_version", p[@"version"]) in:c];
    DXInstance *i = [DXInstance named:DXPackInstanceName(p)];
    NSString *installed = i ? DXStr(DXReadJSON([i.dxDir stringByAppendingPathComponent:@"pack.json"]), @"version") : nil;
    if (installed) {
        BOOL update = p[@"version"] && ![p[@"version"] isEqualToString:installed];
        [self badge:update ? DXS(@"dx_packs_update", installed, p[@"version"]) : DXS(@"dx_packs_installed", installed) color:update ? DXYellow : DXGreen in:c];
    }
    BOOL busy = [self.busyId isEqualToString:p[@"id"]];
    if (busy) {
        self.bar = [self progressIn:c];
        self.bar.progress = self.value;
    }
    if ([self.statusId isEqualToString:p[@"id"]] && self.status) {
        UILabel *l = [self dim:self.status in:c];
        if (busy) self.statusLabel = l;
    }
    [self buttons:@[DXS(installed ? @"dx_packs_btn_update" : @"dx_packs_btn_download"), DXS(@"dx_packs_play")] in:c tap:^(NSInteger n, DXButton *b) {
        if (n == 0) [weak install:p];
        else if (weak.busyId) DXAlert(nil, DXS(@"dx_packs_wait"));
        else if (!installed) DXAlert(nil, DXS(@"dx_packs_not_installed"));
        else {
            [[DXInstance named:DXPackInstanceName(p)] select];
            [weak.navigationController popToRootViewControllerAnimated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ DXPlay(); });
        }
    }];
    [self buttons:@[DXS(@"dx_packs_pause"), DXS(@"dx_packs_btn_verify")] in:c tap:^(NSInteger n, DXButton *b) {
        if (n == 1) [weak install:p];
        else if (weak.busyId) {
            weak.cancel = YES;
            weak.statusLabel.text = DXS(@"dx_packs_paused");
        }
    }];
}

- (void)load {
    if (self.loading || self.busyId) return;
    self.loading = YES;
    self.packs = nil;
    self.error = nil;
    [self rebuild];
    NSString *url = getPrefObject(@"general.dx_packs_url"), *key = getPrefObject(@"general.dx_packs_key");
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *list = DXListPacks(url, key, &e);
        DXMainRun(^{
            weak.loading = NO;
            weak.packs = list;
            weak.error = list ? nil : e.localizedDescription ?: DXS(@"dx_err_network");
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)show:(NSString *)text value:(float)value {
    self.status = text;
    self.value = value;
    self.statusLabel.text = text;
    self.bar.progress = value;
}

- (void)install:(NSDictionary *)pack {
    if (self.busyId) {
        DXAlert(nil, DXS(@"dx_packs_wait"));
        return;
    }
    __weak typeof(self) again = self;
    if (DXAskVPNOff(^{ [again install:pack]; })) return;
    self.busyId = self.statusId = pack[@"id"];
    self.cancel = NO;
    [self show:DXS(@"dx_packs_loading") value:0];
    [self rebuild];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    NSString *key = getPrefObject(@"general.dx_packs_key");
    __weak typeof(self) weak = self;
    // Загрузка продолжается, даже если страницу закрыли.
    DXPacksPage *page = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSString *text = [page sync:pack key:key error:&e];
        BOOL paused = page.cancel;
        DXMainRun(^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            page.busyId = nil;
            page.status = text ? text : paused ? DXS(@"dx_packs_paused") : DXS(@"dx_packs_error", e.localizedDescription ?: @"");
            if (weak.alive) [weak rebuild];
        });
    });
}

- (NSString *)sync:(NSDictionary *)pack key:(NSString *)key error:(NSError **)error {
    NSString *ref = pack[@"ref"];
    NSData *data = DXSchemeOk(ref, error) ? DXFetch(ref, nil, nil, error) : nil;
    NSDictionary *m = data ? DXVerifiedManifest(ref, data, key, error) : nil;
    if (!m) return nil;
    NSDictionary *game = DXObj(m, @"game");
    NSString *mc = DXStr(game, @"minecraft"), *loader = (DXStr(game, @"loader") ?: @"vanilla").lowercaseString, *lv = DXStr(game, @"loaderVersion");
    if (mc && DXVersionUnsupported(mc)) {
        if (error) *error = DXError(DXS(@"dx_new_unsupported", mc));
        return nil;
    }
    __block DXInstance *i;
    dispatch_sync(dispatch_get_main_queue(), ^{
        i = [DXInstance named:DXPackInstanceName(pack)] ?: [DXInstance create:DXPackInstanceName(pack) version:mc icon:[loader isEqualToString:@"vanilla"] ? nil : loader];
    });
    NSString *root = i.gameDir, *cache = [i.dxDir stringByAppendingPathComponent:@"packs-cache"];
    NSMutableArray<NSString *> *mirrors = [NSMutableArray new];
    for (id u in DXArr(m, @"mirrors")) if ([u isKindOfClass:NSString.class] && [u length]) [mirrors addObject:u];
    if (!mirrors.count) [mirrors addObject:[ref substringToIndex:[ref rangeOfString:@"/" options:NSBackwardsSearch].location]];

    // Что уже на месте: размер и SHA-256.
    void (^stage)(NSString *) = ^(NSString *s) { DXMainRun(^{ [self show:DXS(@"dx_packs_stage", s) value:self.value]; }); };
    BOOL (^ready)(NSDictionary *, NSString *) = ^BOOL(NSDictionary *f, NSString *path) {
        NSDictionary *attr = [fm attributesOfItemAtPath:path error:nil];
        if (!attr || (f[@"size"] && DXNum(f, @"size") >= 0 && (long long)attr.fileSize != DXNum(f, @"size"))) return NO;
        return [DXHashFile(path, @"sha256") caseInsensitiveCompare:DXStr(f, @"sha256")] == NSOrderedSame;
    };
    stage(@"resolve");
    NSArray *files = DXArr(m, @"files") ?: @[], *archives = DXArr(m, @"archives") ?: @[];
    NSMutableArray<NSArray *> *need = [NSMutableArray new];
    long long total = 0;
    NSInteger same = 0;
    for (NSArray *group in @[files, archives]) {
        for (NSDictionary *f in group) {
            if (self.cancel) return nil;
            NSString *path = DXSafePath(group == files ? root : cache, DXStr(f, @"path"));
            if (ready(f, path)) {
                if (group == files) same++;
                continue;
            }
            [need addObject:@[f, path]];
            total += MAX(0, DXNum(f, @"size"));
        }
    }

    stage(@"download");
    __block long long before = 0;
    __block NSTimeInterval shown = 0;
    for (NSUInteger n = 0; n < need.count; n++) {
        NSDictionary *f = need[n][0];
        NSString *rel = DXStr(f, @"url").length ? DXStr(f, @"url") : DXStr(f, @"path");
        BOOL ok = NO;
        for (NSString *mirror in mirrors) {
            NSString *url = [NSString stringWithFormat:@"%@/%@", [mirror hasSuffix:@"/"] ? [mirror substringToIndex:mirror.length - 1] : mirror, rel];
            if (!DXSchemeOk(url, error)) continue;
            ok = DXDownload(url, need[n][1], @"sha256", DXStr(f, @"sha256"), DXNum(f, @"size"), ^(long long done, long long size) {
                NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                if (now - shown < 0.2) return;
                shown = now;
                long long all = before + done;
                DXMainRun(^{
                    [self show:DXS(@"dx_packs_files", DXHumanSize(all), DXHumanSize(total), @(n), @(need.count)) value:total ? (float)all / total : 0];
                });
            }, ^BOOL { return self.cancel; }, error);
            if (ok || self.cancel) break;
        }
        if (!ok) return nil;
        before += MAX(0, DXNum(f, @"size"));
    }

    NSInteger extracted = 0;
    if (archives.count) stage(@"extract");
    for (NSDictionary *a in archives) {
        NSString *to = DXStr(a, @"extractTo"), *dir = to.length && ![to isEqualToString:@"."] ? DXSafePath(root, to) : root;
        NSInteger n = dir ? DXUnzip(DXSafePath(cache, DXStr(a, @"path")), @"", dir, ^BOOL { return self.cancel; }, error) : -1;
        if (n < 0) return nil;
        extracted += n;
    }
    stage(@"verify");
    for (NSDictionary *f in files) {
        if (ready(f, DXSafePath(root, DXStr(f, @"path")))) continue;
        if (error) *error = DXError([NSString stringWithFormat:@"%@: %@", DXS(@"dx_err_hash"), DXStr(f, @"path")]);
        return nil;
    }

    NSString *note = nil;
    if (!mc) note = DXS(@"dx_packs_pick_version");
    else if ([loader isEqualToString:@"vanilla"]) dispatch_sync(dispatch_get_main_queue(), ^{ i.versionId = mc; });
    else {
        if (!lv.length) lv = DXLoaderVersions(loader, mc, error).firstObject;
        if (!lv || !DXInstallLoader(i, loader, mc, lv, error)) return nil;
        if ([[i dx:@"installer"] length]) note = DXS(@"dx_packs_installer_on_play", DXLoaderName(loader));
    }
    DXWriteJSON(@{@"id": pack[@"id"], @"version": DXStr(m, @"version"), @"manifest": ref}, [i.dxDir stringByAppendingPathComponent:@"pack.json"]);
    dispatch_sync(dispatch_get_main_queue(), ^{ [i select]; });
    NSString *done = DXS(@"dx_packs_done", @(need.count), @(same), @(extracted));
    return note ? [done stringByAppendingFormat:@"\n%@", note] : done;
}
@end
