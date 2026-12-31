#import "../LauncherPreferences.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"

static NSString *DXCount(long long n) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    return [f stringFromNumber:@(n)];
}

// Карточка результата поиска Modrinth или CurseForge.
static void DXResultCard(DXPage *page, DXCard *c, NSDictionary *o, BOOL curse) {
    [page title:DXStr(o, curse ? @"name" : @"title") ?: @"" in:c];
    [page dim:DXStr(o, curse ? @"summary" : @"description") ?: @"" in:c];
    NSString *author = curse ? DXStr(DXArr(o, @"authors").firstObject, @"name") : DXStr(o, @"author");
    [page text:[NSString stringWithFormat:@"%@ · ⬇ %@", author ?: @"—", DXCount(DXNum(o, curse ? @"downloadCount" : @"downloads"))]
          size:11 color:DXPurpleLight bold:NO in:c];
}

static NSString *DXVersionLabel(NSDictionary *v, BOOL curse) {
    return curse ? DXStr(v, @"displayName") ?: @"?" : [NSString stringWithFormat:@"%@ · %@", DXStr(v, @"version_number") ?: @"?", DXStr(v, @"version_type") ?: @""];
}

#pragma mark - Менеджер модов

@interface DXModsPage ()
@property(nonatomic) NSInteger tab, category, sort, searchId;
@property(nonatomic) NSString *query, *status;
@property(nonatomic) NSArray<DXMod *> *mods;
@property(nonatomic) NSArray<NSDictionary *> *native, *hits;
@property(nonatomic) BOOL loading, scanning;
@end

@implementation DXModsPage

static NSArray *DXCategories(void) {
    return @[@"", @"optimization", @"utility", @"library", @"technology", @"magic", @"adventure", @"decoration", @"worldgen", @"storage",
        @"equipment", @"mobs", @"food", @"transportation"];
}
static NSArray *DXSorts(void) { return @[@"relevance", @"downloads", @"follows", @"newest", @"updated"]; }

- (void)build {
    DXInstance *i = self.instance;
    [self header:DXS(@"dx_page_mods") sub:i ? [NSString stringWithFormat:@"%@ · %@", i.mcVersion ?: @"—", DXLoaderName(i.loader)] : @""];
    if (!self.requireInstance) return;
    if (!i.loader) [self dim:DXS(@"dx_mods_need_loader") in:[self card]];
    __weak typeof(self) weak = self;
    DXCard *tabs = [self card];
    [self chips:@[DXS(@"dx_mods_tab_installed"), DXS(@"dx_mods_tab_modrinth"), DXS(@"dx_mods_tab_curseforge")] selected:self.tab in:tabs tap:^(NSInteger n) {
        weak.tab = n;
        weak.status = nil;
        weak.hits = nil;
        [weak rebuild];
    }];
    if (self.status.length) [self text:self.status size:13 color:DXWhite bold:NO in:[self cardSelected:YES]];
    if (self.tab == 0) [self buildInstalled];
    else [self buildSearch:self.tab == 2];
}

- (void)load:(BOOL)updates {
    if (self.loading) return;
    self.loading = YES;
    DXModStore *store = [[DXModStore alloc] initWithInstance:self.instance];
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *list = [store list:&e];
        NSString *status = nil;
        if (!e && updates) {
            NSInteger n = [store checkUpdates:list error:&e];
            status = DXS(@"dx_mods_updates_found", @(n));
        }
        if (e) status = DXS(@"dx_network_error", e.localizedDescription);
        DXMainRun(^{
            weak.loading = NO;
            weak.mods = list;
            if (status) weak.status = status;
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)run:(BOOL (^)(DXModStore *store, NSError **error))action done:(NSString *)done {
    DXModStore *store = [[DXModStore alloc] initWithInstance:self.instance];
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        BOOL ok = action(store, &e);
        DXMainRun(^{
            weak.status = ok ? done : e.localizedDescription ?: DXS(@"dx_error");
            weak.mods = nil;
            weak.native = nil;
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)buildInstalled {
    __weak typeof(self) weak = self;
    NSString *dir = self.instance.modsDir;
    DXCard *c = [self card];
    [self dim:DXS(@"dx_mods_folder", [dir stringByReplacingOccurrencesOfString:@(getenv("AME_HOME")) withString:@"DX Launcher"]) in:c];
    NSMutableArray<DXMod *> *updates = [NSMutableArray new];
    for (DXMod *m in self.mods) if (m.update) [updates addObject:m];
    if (updates.count) {
        [self button:DXS(@"dx_mods_update_all", @(updates.count)) in:c tap:^{
            weak.status = DXS(@"dx_mods_installing");
            [weak run:^BOOL(DXModStore *store, NSError **e) {
                for (DXMod *m in updates) if (![store update:m error:e]) return NO;
                return YES;
            } done:DXS(@"dx_mods_all_updated")];
            [weak rebuild];
        }];
    }
    [self button:DXS(@"dx_mods_check_updates") in:c tap:^{ [weak load:YES]; }];
    [self buttons:@[DXS(@"dx_mods_backups"), DXS(@"dx_native_scan")] in:c tap:^(NSInteger n, DXButton *b) {
        if (n == 0) [weak backups];
        else [weak scan];
    }];
    if (self.scanning) [self dim:DXS(@"dx_loading") in:c];
    if (self.native) [self buildNative];
    if (!self.mods) {
        [self dim:DXS(@"dx_loading") in:[self card]];
        [self load:NO];
        return;
    }
    [self section:DXS(@"dx_mods_installed_count", @(self.mods.count))];
    if (!self.mods.count) [self dim:DXS(@"dx_mods_empty") in:[self card]];
    for (DXMod *m in self.mods) {
        DXCard *card = [self card];
        NSString *desc = m.number ? [NSString stringWithFormat:@"%@ · %@", m.path.lastPathComponent, m.number] : m.path.lastPathComponent;
        [self toggle:m.title desc:desc on:m.enabled in:card change:^(BOOL on) {
            NSError *e = nil;
            if (![[[DXModStore alloc] initWithInstance:weak.instance] setEnabled:on mod:m error:&e]) {
                weak.status = e.localizedDescription;
                [weak rebuild];
            }
        }];
        if (!m.project) [self badge:DXS(@"dx_mods_unknown_source") color:DXDim in:card];
        if (m.update) {
            [self badge:DXS(@"dx_mods_update_available", DXStr(m.update, @"version_number") ?: @"") color:DXGreen in:card];
            [self button:DXS(@"dx_mods_update") in:card tap:^{
                [weak run:^BOOL(DXModStore *store, NSError **e) { return [store update:m error:e]; } done:DXS(@"dx_mods_updated", m.title)];
            }];
        }
        [self button:DXS(@"dx_mods_remove") in:card tap:^{
            DXConfirm(nil, DXS(@"dx_mods_remove_confirm", m.title), DXS(@"dx_ok"), ^{
                [weak run:^BOOL(DXModStore *store, NSError **e) { return [store remove:m error:e]; } done:DXS(@"dx_mods_removed", m.title)];
            });
        }];
    }
}

- (void)scan {
    if (self.scanning) return;
    self.scanning = YES;
    NSString *dir = self.instance.modsDir;
    __weak typeof(self) weak = self;
    [self rebuild];
    DXBackgroundRun(^{
        NSArray *found = DXNativeScan(dir);
        DXMainRun(^{
            weak.scanning = NO;
            weak.native = found;
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)buildNative {
    [self section:DXS(@"dx_native_title")];
    DXCard *c = [self card];
    [self dim:DXS(self.native.count ? @"dx_native_desc" : @"dx_native_none") in:c];
    for (NSDictionary *f in self.native) {
        [self text:[NSString stringWithFormat:@"%@ · %@", f[@"mod"], f[@"library"]] size:14 color:DXWhite bold:YES in:c];
        BOOL ios = [f[@"platforms"] containsString:@"iOS"], optional = [f[@"optional"] boolValue];
        if (!ios) [self text:DXS(optional ? @"dx_native_optional" : @"dx_native_unsupported") size:12 color:optional ? DXDim : DXYellow bold:NO in:c];
        [self dim:DXS(@"dx_native_platforms", f[@"platforms"]) in:c];
    }
}

- (void)backups {
    NSArray *list = [[[DXModStore alloc] initWithInstance:self.instance] backups];
    if (!list.count) {
        DXAlert(nil, DXS(@"dx_mods_no_backups"));
        return;
    }
    __weak typeof(self) weak = self;
    [DXPicker pick:DXS(@"dx_mods_backups") items:list subtitles:nil selected:-1 done:^(NSInteger n) {
        [weak run:^BOOL(DXModStore *store, NSError **e) { return [store restore:list[n] error:e]; } done:DXS(@"dx_mods_restored", list[n])];
    }];
}

- (void)buildSearch:(BOOL)curse {
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    if (curse && !DXCurseKeyOk(getPrefObject(@"general.dx_cf_key"))) {
        DXCard *c = [self card];
        [self dim:DXS(@"dx_cf_key_explain") in:c];
        UITextField *field = [self field:nil hint:DXS(@"dx_cf_key_hint") in:c done:nil];
        field.secureTextEntry = YES;
        [self button:DXS(@"dx_cf_key_save") in:c tap:^{
            NSString *key = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            BOOL ok = DXCurseKeyOk(key);
            if (ok) setPrefObject(@"general.dx_cf_key", key);
            weak.status = ok ? nil : DXS(@"dx_cf_key_invalid");
            [weak rebuild];
        }];
        return;
    }
    DXCard *box = [self card];
    UITextField *field = [self field:self.query hint:DXS(@"dx_mods_search_hint") in:box done:nil];
    field.returnKeyType = UIReturnKeySearch;
    [field addTarget:self action:@selector(typed:) forControlEvents:UIControlEventEditingChanged];
    [field addTarget:self action:@selector(search) forControlEvents:UIControlEventEditingDidEndOnExit];
    if (!curse) {
        NSString *cat = self.category ? DXCategories()[self.category] : DXS(@"dx_mods_all_categories");
        [self choice:DXS(@"dx_mods_category") value:cat in:box tap:^{
            NSMutableArray *names = [DXCategories() mutableCopy];
            names[0] = DXS(@"dx_mods_all_categories");
            [DXPicker pick:DXS(@"dx_mods_category") items:names subtitles:nil selected:weak.category done:^(NSInteger n) {
                weak.category = n;
                [weak search];
            }];
        }];
        [self choice:DXS(@"dx_mods_sort") value:DXSorts()[self.sort] in:box tap:^{
            [DXPicker pick:DXS(@"dx_mods_sort") items:DXSorts() subtitles:nil selected:weak.sort done:^(NSInteger n) {
                weak.sort = n;
                [weak search];
            }];
        }];
    }
    [self dim:DXS(@"dx_mods_filtered_for", i.mcVersion ?: @"—", DXLoaderName(i.loader)) in:box];
    [self button:DXS(@"dx_mods_search") in:box tap:^{ [weak search]; }];
    if (!self.hits) {
        [self dim:DXS(@"dx_loading") in:[self card]];
        if (!self.searchId) [self search];
        return;
    }
    if (!self.hits.count) [self dim:DXS(@"dx_mods_nothing") in:[self card]];
    for (NSDictionary *o in self.hits) {
        DXCard *c = [self card];
        DXResultCard(self, c, o, curse);
        c.onTap = ^{ [weak versions:o curse:curse]; };
    }
}

- (void)typed:(UITextField *)field { self.query = field.text; }

- (void)search {
    BOOL curse = self.tab == 2;
    NSString *q = [self.query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSString *mc = self.instance.mcVersion, *loader = self.instance.loader, *cat = DXCategories()[self.category], *sort = DXSorts()[self.sort];
    NSInteger ticket = ++self.searchId;
    self.hits = nil;
    self.status = nil;
    [self rebuild];
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *hits = curse ? DXCurseSearch(q, NO, mc, loader, &e) : DXModrinthSearch(q, @"mod", mc, loader, cat, sort, &e);
        DXMainRun(^{
            if (weak.searchId != ticket) return;
            weak.hits = hits ?: @[];
            if (e) weak.status = DXS(@"dx_network_error", e.localizedDescription);
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)setTab:(NSInteger)tab {
    _tab = tab;
    // Другая вкладка — новый поиск.
    self.searchId = 0;
}

- (void)versions:(NSDictionary *)project curse:(BOOL)curse {
    DXInstance *i = self.instance;
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *list = curse ? DXCurseFiles(DXNum(project, @"id"), i.mcVersion, i.loader, &e)
            : DXModrinthVersions(DXStr(project, @"project_id") ?: @"", i.mcVersion, i.loader, &e);
        DXMainRun(^{
            if (!weak.alive) return;
            if (!list.count) {
                DXAlert(nil, e ? DXS(@"dx_network_error", e.localizedDescription) : DXS(@"dx_mods_no_versions", i.mcVersion ?: @"—"));
                return;
            }
            NSMutableArray *labels = [NSMutableArray new];
            for (NSDictionary *v in list) [labels addObject:DXVersionLabel(v, curse)];
            [DXPicker pick:DXS(@"dx_mods_choose_version") items:labels subtitles:nil selected:-1 done:^(NSInteger n) { [weak install:list[n] curse:curse]; }];
        });
    });
}

- (void)install:(NSDictionary *)version curse:(BOOL)curse {
    __weak typeof(self) again = self;
    if (DXAskVPNOff(^{ [again install:version curse:curse]; })) return;
    self.status = DXS(@"dx_mods_installing");
    [self rebuild];
    DXModStore *store = [[DXModStore alloc] initWithInstance:self.instance];
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSString *report = curse ? [store installCurse:version error:&e] : [store install:version error:&e];
        DXMainRun(^{
            weak.status = report ?: DXS(@"dx_mod_install_failed", e.localizedDescription ?: @"");
            weak.mods = nil;
            if (weak.alive) [weak rebuild];
            else if (!report) DXAlert(nil, weak.status);
        });
    });
}
@end

#pragma mark - Модпаки

@interface DXModpacksPage ()
@property(nonatomic) NSString *query, *error, *progressText;
@property(nonatomic) NSArray<NSDictionary *> *hits;
@property(nonatomic) NSInteger searchId;
@property(nonatomic) BOOL curse, busy;
@property(nonatomic, weak) UILabel *progressLabel;
@property(nonatomic, weak) UIProgressView *bar;
@end

@implementation DXModpacksPage

- (void)build {
    [self header:DXS(@"dx_page_modpacks") sub:DXS(@"dx_modpacks_sub")];
    __weak typeof(self) weak = self;
    if (self.busy) {
        DXCard *p = [self cardSelected:YES];
        self.progressLabel = [self title:self.progressText ?: DXS(@"dx_loading") in:p];
        self.bar = [self progressIn:p];
        return;
    }
    DXCard *c = [self card];
    [self button:DXS(@"dx_modpacks_import") in:c tap:^{
        DXPickFile(@[@"mrpack", @"zip"], ^(NSString *path) {
            [weak install:^NSString *(NSError **e) { return path; } title:path.lastPathComponent.stringByDeletingPathExtension];
        });
    }];
    UILabel *source = [self text:DXS(self.curse ? @"dx_modpacks_source_cf" : @"dx_modpacks_source_modrinth") size:13 color:DXPurpleLight bold:YES in:c];
    (void)source;
    c.onTap = ^{
        weak.curse = !weak.curse;
        [weak search];
    };
    if (self.curse && !DXCurseKeyOk(getPrefObject(@"general.dx_cf_key"))) {
        [self dim:DXS(@"dx_modpacks_cf_need_key") in:[self card]];
        return;
    }
    DXCard *box = [self card];
    UITextField *field = [self field:self.query hint:DXS(@"dx_search") in:box done:nil];
    field.returnKeyType = UIReturnKeySearch;
    [field addTarget:self action:@selector(typed:) forControlEvents:UIControlEventEditingChanged];
    [field addTarget:self action:@selector(search) forControlEvents:UIControlEventEditingDidEndOnExit];
    [self button:DXS(@"dx_mods_search") in:box tap:^{ [weak search]; }];
    if (self.error) [self text:self.error size:13 color:DXYellow bold:NO in:[self card]];
    if (!self.hits) {
        [self dim:DXS(@"dx_loading") in:[self card]];
        if (!self.searchId) [self search];
        return;
    }
    if (!self.hits.count && !self.error) [self dim:DXS(@"dx_mods_nothing") in:[self card]];
    for (NSDictionary *o in self.hits) {
        DXCard *r = [self card];
        BOOL cf = self.curse;
        DXResultCard(self, r, o, cf);
        r.onTap = ^{ [weak versions:o curse:cf]; };
    }
}

- (void)typed:(UITextField *)field { self.query = field.text; }

- (void)search {
    BOOL cf = self.curse;
    NSString *q = [self.query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSInteger ticket = ++self.searchId;
    self.hits = nil;
    self.error = nil;
    [self rebuild];
    if (cf && !DXCurseKeyOk(getPrefObject(@"general.dx_cf_key"))) return;
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *hits = cf ? DXCurseSearch(q, YES, nil, nil, &e) : DXModrinthSearch(q, @"modpack", nil, nil, nil, @"relevance", &e);
        DXMainRun(^{
            if (weak.searchId != ticket) return;
            weak.hits = hits ?: @[];
            weak.error = e ? DXS(@"dx_network_error", e.localizedDescription) : nil;
            if (weak.alive) [weak rebuild];
        });
    });
}

- (void)versions:(NSDictionary *)project curse:(BOOL)cf {
    NSString *title = DXStr(project, cf ? @"name" : @"title") ?: @"Modpack";
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSArray *list = cf ? DXCurseFiles(DXNum(project, @"id"), nil, nil, &e) : DXModrinthVersions(DXStr(project, @"project_id") ?: @"", nil, nil, &e);
        DXMainRun(^{
            if (!weak.alive) return;
            if (!list.count) {
                DXAlert(nil, e ? DXS(@"dx_network_error", e.localizedDescription) : DXS(@"dx_modpacks_no_versions"));
                return;
            }
            NSMutableArray *labels = [NSMutableArray new], *subs = [NSMutableArray new];
            for (NSDictionary *v in list) {
                [labels addObject:DXVersionLabel(v, cf)];
                [subs addObject:[NSString stringWithFormat:@"%@ %@", [DXArr(v, cf ? @"gameVersions" : @"game_versions") ?: @[] componentsJoinedByString:@", "],
                    [DXArr(v, @"loaders") ?: @[] componentsJoinedByString:@", "]]];
            }
            [DXPicker pick:title items:labels subtitles:subs selected:-1 done:^(NSInteger n) {
                NSDictionary *v = list[n];
                [weak install:^NSString *(NSError **err) {
                    NSString *zip = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".zip"]];
                    if (!cf) return DXModrinthDownload(DXModrinthFile(v), zip, err) ? zip : nil;
                    int r = DXCurseDownload(v, zip, err);
                    if (r < 0 && err) *err = DXError(DXS(@"dx_modpacks_cf_blocked"));
                    return r > 0 ? zip : nil;
                } title:title];
            }];
        });
    });
}

- (void)install:(NSString *(^)(NSError **))fetch title:(NSString *)title {
    if (self.busy) return;
    __weak typeof(self) again = self;
    if (DXAskVPNOff(^{ [again install:fetch title:title]; })) return;
    self.busy = YES;
    self.progressText = DXS(@"dx_modpack_progress_download");
    [self rebuild];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    __weak typeof(self) weak = self;
    DXBackgroundRun(^{
        NSError *e = nil;
        NSString *zip = fetch(&e);
        DXModpackResult *r = zip ? DXInstallModpack(zip, title, ^(NSString *text, float value) {
            DXMainRun(^{
                weak.progressText = text;
                weak.progressLabel.text = text;
                weak.bar.progress = value;
            });
        }, &e) : nil;
        if (zip) [NSFileManager.defaultManager removeItemAtPath:zip error:nil];
        DXMainRun(^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            weak.busy = NO;
            if (weak.alive) [weak rebuild];
            if (!r) {
                DXAlert(DXS(@"dx_modpack_failed"), e.localizedDescription);
                return;
            }
            [r.instance select];
            BOOL gui = [[r.instance dx:@"installer"] length] > 0;
            NSString *msg = gui ? DXS(@"dx_modpack_done_gui", r.instance.name, DXLoaderName([r.instance dx:@"installerLoader"])) : DXS(@"dx_modpack_done", r.instance.name);
            if (r.blocked.count) msg = [msg stringByAppendingFormat:@"\n\n%@\n%@", DXS(@"dx_modpack_blocked"), [r.blocked componentsJoinedByString:@"\n"]];
            if (gui) DXConfirm(nil, msg, DXS(@"dx_run_installer"), ^{ DXRunInstaller(r.instance); });
            else DXAlert(nil, msg);
        });
    });
}
@end
