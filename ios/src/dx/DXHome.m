#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

#import "../AccountListViewController.h"
#import "../LauncherNavigationController.h"
#import "../LauncherPreferences.h"
#import "../PLProfiles.h"
#import "UIImageView+AFNetworking.h"
#import "../authenticator/BaseAuthenticator.h"
#import "../ios_uikit_bridge.h"
#import "../UIKit+hook.h"
#import "../utils.h"
#import "DXContent.h"
#import "DXPages.h"

#define fm NSFileManager.defaultManager

// Методы и поля движка, которых нет в его заголовке.
@interface LauncherNavigationController (DX)
@property(nonatomic) id task;
@property(nonatomic) UIButton *buttonInstall;
@property(nonatomic) UIBarButtonItem *buttonInstallItem;
- (void)reloadProfileList;
- (void)performInstallOrShowDetails:(id)sender;
- (void)enterCustomControls;
- (void)enterModInstaller;
@end

@interface NSObject (DXMenu)
- (void)updateAccountInfo;
@end

#pragma mark - Общее

LauncherNavigationController *DXNav(void) {
    UISplitViewController *split = (id)UIWindow.mainWindow.rootViewController;
    if (![split isKindOfClass:UISplitViewController.class]) return nil;
    return (id)split.viewControllers.lastObject;
}

static void DXUpdateAccount(void) {
    UISplitViewController *split = (id)UIWindow.mainWindow.rootViewController;
    if (![split isKindOfClass:UISplitViewController.class]) return;
    UINavigationController *side = (id)split.viewControllers.firstObject;
    id menu = [side isKindOfClass:UINavigationController.class] ? side.viewControllers.firstObject : nil;
    // Боковая панель движка переключает папку игры для демо-аккаунта.
    if ([menu respondsToSelector:@selector(updateAccountInfo)]) [menu updateAccountInfo];
}

void DXShowAccounts(UIView *source, void (^done)(void)) {
    UIViewController *top = DXTopVC();
    AccountListViewController *vc = [AccountListViewController new];
    vc.whenDelete = ^(NSString *name) {
        if (![name isEqualToString:getPrefObject(@"internal.selected_account")]) return;
        BaseAuthenticator.current = nil;
        setPrefObject(@"internal.selected_account", @"");
        DXUpdateAccount();
        [NSNotificationCenter.defaultCenter postNotificationName:DXInstancesChanged object:nil];
    };
    vc.whenItemSelected = ^{
        setPrefObject(@"internal.selected_account", BaseAuthenticator.current.authData[@"username"]);
        DXUpdateAccount();
        [NSNotificationCenter.defaultCenter postNotificationName:DXInstancesChanged object:nil];
        if (done) done();
    };
    vc.modalPresentationStyle = UIModalPresentationPopover;
    vc.preferredContentSize = CGSizeMake(350, 250);
    source = source ?: top.view;
    vc.popoverPresentationController.sourceView = source;
    vc.popoverPresentationController.sourceRect = source.bounds;
    vc.popoverPresentationController.delegate = (id)vc;
    [top presentViewController:vc animated:YES completion:nil];
}

void DXShowText(NSString *title, NSString *text) {
    UIViewController *vc = [UIViewController new];
    vc.title = title;
    UITextView *view = [UITextView new];
    view.editable = NO;
    view.backgroundColor = DXBackground;
    view.textColor = DXWhite;
    view.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    view.text = text;
    vc.view = view;
    [DXNav() pushViewController:vc animated:YES];
    DXNav().navigationBarHidden = NO;
    dispatch_async(dispatch_get_main_queue(), ^{ [view scrollRangeToVisible:NSMakeRange(text.length, 0)]; });
}

void DXOpenGameFolder(DXInstance *instance) {
    NSString *path = instance.gameDir ?: @(getenv("AME_HOME"));
    [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *escaped = [path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
    NSURL *url = [NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:escaped]];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL ok) {
        if (!ok) DXAlert(nil, [NSString stringWithFormat:@"%@\n\n%@", DXS(@"dx_folder_failed", path), DXS(@"dx_gamedir_note")]);
    }];
}

void DXShareLog(UIView *source) {
    NSString *path = [NSString stringWithFormat:@"%s/latestlog.txt", getenv("AME_HOME")];
    NSString *old = [NSString stringWithFormat:@"%s/latestlog.old.txt", getenv("AME_HOME")];
    NSMutableArray *items = [NSMutableArray new];
    // latestlog.old.txt: игра, после которой лаунчер открыли заново.
    for (NSString *p in @[path, old]) if ([fm fileExistsAtPath:p]) [items addObject:[NSURL fileURLWithPath:p]];
    if (!items.count) {
        DXAlert(nil, DXS(@"dx_no_log"));
        return;
    }
    UIViewController *top = DXTopVC();
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    source = source ?: top.view;
    vc.popoverPresentationController.sourceView = source;
    vc.popoverPresentationController.sourceRect = source.bounds;
    [top presentViewController:vc animated:YES completion:nil];
}

@interface DXFilePicker : NSObject <UIDocumentPickerDelegate>
@property(nonatomic, copy) void (^done)(NSString *path);
@end
@implementation DXFilePicker
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (urls.firstObject && self.done) self.done(urls.firstObject.path);
}
@end

void DXPickFile(NSArray<NSString *> *extensions, void (^done)(NSString *path)) {
    NSMutableArray *types = [NSMutableArray new];
    for (NSString *e in extensions) {
        UTType *t = [UTType typeWithFilenameExtension:e];
        if (t) [types addObject:t];
    }
    if (!types.count) [types addObject:UTTypeData];
    UIDocumentPickerViewController *vc = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    DXFilePicker *delegate = [DXFilePicker new];
    delegate.done = done;
    vc.delegate = delegate;
    static char key;
    objc_setAssociatedObject(vc, &key, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [DXTopVC() presentViewController:vc animated:YES completion:nil];
}

#pragma mark - Установщики Forge и NeoForge

BOOL DXInstallLoader(DXInstance *instance, NSString *loader, NSString *mc, NSString *version, NSError **error) {
    if ([loader isEqualToString:@"fabric"] || [loader isEqualToString:@"quilt"]) {
        NSString *vid = DXInstallMetaLoader(loader, mc, version, error);
        if (!vid) return NO;
        dispatch_sync(dispatch_get_main_queue(), ^{ instance.versionId = vid; });
        return YES;
    }
    NSString *expected = DXExpectedVersionId(loader, mc, version);
    NSString *jar = DXDownloadInstaller(loader, mc, version, error);
    if (!jar) return NO;
    NSArray *outputs = DXInstallerOutputs(jar);
    if (!outputs) {
        [fm removeItemAtPath:jar error:nil];
        if (error) *error = DXError(DXS(@"dx_installer_broken"));
        return NO;
    }
    // Описание версии установщик пишет в самом начале, поэтому одного его мало.
    if ([fm fileExistsAtPath:DXVersionJsonPath(expected)] && DXOutputsReady(outputs)) {
        [fm removeItemAtPath:jar error:nil];
        jar = nil;
    }
    if (jar) {
        // Временная папка может очиститься до запуска установщика.
        NSString *kept = [instance.dxDir stringByAppendingPathComponent:jar.lastPathComponent];
        [fm createDirectoryAtPath:instance.dxDir withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:kept error:nil];
        if (![fm moveItemAtPath:jar toPath:kept error:error]) return NO;
        jar = kept.lastPathComponent;
    }
    dispatch_sync(dispatch_get_main_queue(), ^{
        [instance setDx:mc key:@"mc"];
        [instance setDx:outputs key:@"outputs"];
        [instance setDx:jar key:@"installer"];
        [instance setDx:nil key:@"offline"];
        [instance setDx:jar ? loader : nil key:@"installerLoader"];
        instance.versionId = expected;
    });
    return YES;
}

// Установщик мог назвать версию иначе (старые Forge): ищем её среди установленных.
static void DXFinishInstaller(DXInstance *i) {
    NSString *jar = [i dx:@"installer"];
    if (!jar.length) return;
    NSString *found = nil;
    if ([fm fileExistsAtPath:DXVersionJsonPath(i.versionId)]) {
        found = i.versionId;
    } else {
        NSString *mc = [i dx:@"mc"] ?: @"", *loader = [i dx:@"installerLoader"] ?: @"forge";
        // forge-1.20.1-47.4.0-installer.jar -> 47.4.0
        NSString *number = [[jar.stringByDeletingPathExtension stringByReplacingOccurrencesOfString:@"-installer" withString:@""]
            stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"%@-", mc] withString:@""];
        number = [number componentsSeparatedByString:@"-"].count > 1 ? [number componentsSeparatedByString:@"-"][1] : number;
        NSString *root = [NSString stringWithFormat:@"%s/versions", getenv("GAME_DIR")];
        for (NSString *v in [fm contentsOfDirectoryAtPath:root error:nil]) {
            NSString *low = v.lowercaseString;
            if ([low containsString:loader] && [low containsString:number.lowercaseString] && [fm fileExistsAtPath:DXVersionJsonPath(v)]) found = v;
        }
    }
    if (!found) return;
    NSArray *outputs = [i dx:@"outputs"];
    if (!outputs) {
        outputs = DXInstallerOutputs([i.dxDir stringByAppendingPathComponent:jar]);
        [i setDx:outputs key:@"outputs"];
    }
    if (!DXOutputsReady(outputs)) {
        [i setDx:nil key:@"offline"];       // проверить файлы заново
        return;
    }
    [fm removeItemAtPath:[i.dxDir stringByAppendingPathComponent:jar] error:nil];
    [i setDx:nil key:@"installer"];
    [i setDx:nil key:@"installerLoader"];
    if (![found isEqualToString:i.versionId]) [i setValue:found key:@"lastVersionId"];
}

BOOL DXJITBlocked(void) {
    return !getEntitlementValue(@"get-task-allow") && !getEntitlementValue(@"jb.pmap_cs.custom_trust")
        && !isJITEnabled(false) && !getenv("SIMULATOR_DEVICE_NAME") && !NSProcessInfo.processInfo.macCatalystApp;
}

// Без этой проверки движок бесконечно ждал бы JIT.
static BOOL DXStopWithoutJIT(void) {
    if (!DXJITBlocked() || getPrefBool(@"debug.debug_skip_wait_jit")) return NO;
    DXAlert(DXS(@"dx_jit_blocked_title"), [NSString stringWithFormat:@"%@\n\n%@", DXS(@"dx_jit_blocked"), DXS(@"dx_jit_blocked_data")]);
    return YES;
}

// Forge/NeoForge числится установленным, но файлов установщика нет: установка в прошлый раз оборвалась.
static BOOL DXRepairLoader(DXInstance *i) {
    NSString *vid = i.versionId, *loader, *version, *mc = i.mcVersion, *folder;
    if ([[i dx:@"installer"] length]) return NO;
    NSArray *outputs = [i dx:@"outputs"];
    if (outputs && DXOutputsReady(outputs)) return NO;
    NSRange r = [vid rangeOfString:@"-forge-"];
    if ([vid hasPrefix:@"neoforge-"]) {
        loader = @"neoforge";
        version = [vid substringFromIndex:9];
        folder = [@"net/neoforged/neoforge/" stringByAppendingString:version];
    } else if (r.location != NSNotFound) {
        mc = [vid substringToIndex:r.location];
        version = [vid substringFromIndex:NSMaxRange(r)];
        NSString *json = [NSString stringWithContentsOfFile:DXVersionJsonPath(vid) encoding:NSUTF8StringEncoding error:nil];
        BOOL neo = [json containsString:@"net.neoforged"];
        loader = neo ? @"neoforge" : @"forge";
        folder = [NSString stringWithFormat:@"net/%@/forge/%@-%@", neo ? @"neoforged" : @"minecraftforge", mc, version];
        if (neo) version = [NSString stringWithFormat:@"%@-%@", mc, version];
    } else {
        return NO;
    }
    if (!outputs) {
        // Сборка из прежней версии лаунчера: достаточно готового клиента загрузчика.
        NSString *root = [NSString stringWithFormat:@"%s/libraries", getenv("GAME_DIR")];
        for (NSString *f in [fm contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:folder] error:nil])
            if ([f hasSuffix:@"-client.jar"]) return NO;
        if ([loader isEqualToString:@"neoforge"] && [fm fileExistsAtPath:[NSString stringWithFormat:@"%@/net/neoforged/minecraft-client-patched/%@", root, version]]) return NO;
    }
    if (DXAskVPNOff(^{ DXPlay(); })) return YES;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXLoaderName(loader) message:DXS(@"dx_loading") preferredStyle:UIAlertControllerStyleAlert];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    DXBackgroundRun(^{
        NSError *error = nil;
        BOOL ok = DXInstallLoader(i, loader, mc, version, &error);
        DXMainRun(^{
            [wait dismissViewControllerAnimated:YES completion:^{
                if (ok) DXPlay();
                else DXAlert(DXS(@"dx_error"), error.localizedDescription ?: DXS(@"dx_err_network"));
            }];
        });
    });
    return YES;
}

static void DXPrepare(DXInstance *i, NSString *path, BOOL network);

static void DXPrepareOnline(DXInstance *i, NSString *path) {
    if (DXAskVPNOff(^{ DXPrepareOnline(i, path); })) return;
    DXPrepare(i, path, YES);
}

// Всё нужное установщику скачивает лаунчер: VPN отключается один раз, до JIT.
static void DXPrepare(DXInstance *i, NSString *path, BOOL network) {
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXLoaderName([i dx:@"installerLoader"])
        message:DXS(network ? @"dx_installer_files" : @"dx_loading") preferredStyle:UIAlertControllerStyleAlert];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    DXBackgroundRun(^{
        BOOL offline = NO, needsNetwork = NO;
        NSError *error = nil;
        BOOL ok = DXPrepareInstaller(path, network, ^(NSInteger done, NSInteger total) {
            DXMainRun(^{ wait.message = [NSString stringWithFormat:@"%@\n%ld / %ld", DXS(@"dx_installer_files"), (long)done, (long)total]; });
        }, &offline, &needsNetwork, &error);
        NSString *reason = error.localizedDescription ?: DXS(@"dx_err_network");
        DXMainRun(^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            [wait dismissViewControllerAnimated:YES completion:^{
                if (ok) {
                    [i setDx:@(offline) key:@"offline"];
                    DXRunInstaller(i);
                } else if (needsNetwork) {
                    DXPrepareOnline(i, path);
                } else {
                    DXConfirm(DXS(@"dx_error"), DXS(@"dx_installer_files_failed", reason), DXS(@"dx_versions_retry"), ^{ DXPrepareOnline(i, path); });
                }
            }];
        });
    });
}

BOOL DXInstallerFinished(void) {
    if (!DXInstallerOffline || NSThread.isMainThread) return YES;
    dispatch_semaphore_t closed = dispatch_semaphore_create(0);
    __block BOOL ready = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSArray *outputs = [DXInstance.selected dx:@"outputs"];
        ready = !outputs || DXOutputsReady(outputs);
        NSLog(@"[DX] Installer finished, all files are ready: %d", ready);
        if (!ready) {
            dispatch_semaphore_signal(closed);
            return;
        }
        // Установщик дописывает в список лишнюю сборку «forge»: сохраняем свой список.
        [PLProfiles.current save];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:DXS(@"dx_installer_done") message:DXS(@"dx_installer_done_text") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_installer_close") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { dispatch_semaphore_signal(closed); }]];
        [DXTopVC() presentViewController:alert animated:YES completion:nil];
    });
    dispatch_semaphore_wait(closed, DISPATCH_TIME_FOREVER);
    return ready;
}

void DXRunInstaller(DXInstance *i) {
    if (DXStopWithoutJIT()) return;
    NSString *jar = [i dx:@"installer"];
    NSString *path = [i.dxDir stringByAppendingPathComponent:jar ?: @""];
    if (!jar.length || ![fm fileExistsAtPath:path]) return;
    if (![i dx:@"offline"]) {
        DXPrepare(i, path, NO);
        return;
    }
    // Установщику нужен launcher_profiles.json в папке игры.
    NSString *profiles = [NSString stringWithFormat:@"%s/launcher_profiles.json", getenv("GAME_DIR")];
    if (![fm fileExistsAtPath:profiles]) DXWriteJSON(@{@"profiles": @{}}, profiles);
    NSString *text = DXS(@"dx_new_installer", DXLoaderName([i dx:@"installerLoader"]));
    if ([fm fileExistsAtPath:DXVersionJsonPath(i.versionId)]) text = [NSString stringWithFormat:@"%@\n\n%@", DXS(@"dx_installer_unfinished"), text];
    DXConfirm(DXS(@"dx_run_installer"), text, DXS(@"dx_ok"), ^{
        DXInstallerOffline = [[i dx:@"offline"] boolValue];
        [DXNav() enterModInstallerWithPath:path hitEnterAfterWindowShown:YES];
    });
}

#pragma mark - Запуск

static void DXStart(void);

// Игру скачивает лаунчер: с повторами после обрыва и с понятной ошибкой.
static void DXFixMods(DXInstance *i) {
    if (DXAskVPNOff(^{ DXFixMods(i); })) return;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXS(@"dx_compat_title") message:DXS(@"dx_compat_search") preferredStyle:UIAlertControllerStyleAlert];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    DXModStore *store = [[DXModStore alloc] initWithInstance:i];
    DXBackgroundRun(^{
        NSError *error = nil;
        NSString *report = [store fixProblems:^(NSString *step) {
            DXMainRun(^{ wait.message = [NSString stringWithFormat:@"%@\n%@", DXS(@"dx_compat_search"), step]; });
        } error:&error];
        DXMainRun(^{
            [wait dismissViewControllerAnimated:YES completion:^{
                if (report) DXConfirm(DXS(@"dx_compat_done"), report, DXS(@"dx_compat_play"), ^{ DXPlay(); });
                else DXAlert(DXS(@"dx_error"), error.localizedDescription ?: DXS(@"dx_err_network"));
            }];
        });
    });
}

// Fabric и Forge не запускают игру, если версии модов не подходят друг другу: говорим об этом до запуска. YES — показано окно.
static BOOL DXCheckMods(DXInstance *i) {
    static NSString *checked;       // набор модов без проблем или тот, который решили запустить как есть
    if (!i.loader) return NO;
    NSMutableString *key = [NSMutableString stringWithString:i.modsDir];
    for (NSString *f in [[fm contentsOfDirectoryAtPath:i.modsDir error:nil] sortedArrayUsingSelector:@selector(compare:)])
        [key appendFormat:@"\n%@ %llu", f, [fm attributesOfItemAtPath:[i.modsDir stringByAppendingPathComponent:f] error:nil].fileSize];
    if ([key isEqualToString:checked]) return NO;
    NSArray *problems = DXModProblems(i.modsDir, i.loader, i.mcVersion);
    if (!problems.count) {
        checked = key;
        return NO;
    }
    NSMutableArray *lines = [NSMutableArray new];
    for (NSDictionary *p in problems) if (lines.count < 6) [lines addObject:DXModProblemText(p)];
    NSLog(@"[DX] Mod problems: %@", [lines componentsJoinedByString:@" "]);
    [lines addObject:[@"\n" stringByAppendingString:DXS(@"dx_compat_hint")]];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:DXS(@"dx_compat_title") message:[lines componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *fix = [UIAlertAction actionWithTitle:DXS(@"dx_compat_fix") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { DXFixMods(i); }];
    [alert addAction:fix];
    [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_compat_skip") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        checked = key;
        DXPlay();
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:nil]];
    alert.preferredAction = fix;
    [DXTopVC() presentViewController:alert animated:YES completion:nil];
    return YES;
}

static void DXFetchGame(DXInstance *i) {
    // Как и в основе: скачивать игру можно только с аккаунтом Microsoft или в демо-режиме, иначе сообщение покажет она.
    NSDictionary *account = BaseAuthenticator.current.authData;
    if (!account[@"xboxGamertag"] && ![account[@"username"] hasPrefix:@"Demo."]) {
        DXStart();
        return;
    }
    NSString *text = DXS(@"dx_game_files");
    __block BOOL stop = NO;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:i.name message:text preferredStyle:UIAlertControllerStyleAlert];
    [wait addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *a) { stop = YES; }]];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    NSString *version = i.versionId;
    DXBackgroundRun(^{
        NSError *error = nil;
        BOOL ok = DXPrepareGame(version, ^(NSInteger done, NSInteger total) {
            DXMainRun(^{ wait.message = [NSString stringWithFormat:@"%@\n%ld / %ld", text, (long)done, (long)total]; });
        }, ^BOOL { return stop; }, &error);
        NSString *reason = error.localizedDescription ?: DXS(@"dx_err_network");
        if (!ok) NSLog(@"[DX] Game download: %@", reason);
        DXMainRun(^{
            UIApplication.sharedApplication.idleTimerDisabled = NO;
            if (stop) return;
            [wait dismissViewControllerAnimated:YES completion:^{
                if (ok) DXStart();
                else DXConfirm(DXS(@"dx_error"), DXS(@"dx_installer_files_failed", reason), DXS(@"dx_versions_retry"), ^{ DXPlay(); });
            }];
        });
    });
}

static void DXStart(void) {
    LauncherNavigationController *nav = DXNav();
    [nav reloadProfileList];
    DXLaunchClick();
    UIView *source = [nav.viewControllers.firstObject view];
    [nav performInstallOrShowDetails:source];
}

void DXPlay(void) {
    LauncherNavigationController *nav = DXNav();
    DXInstance *i = DXInstance.selected;
    if (nav.task) {
        [nav performInstallOrShowDetails:nav.viewControllers.firstObject.view];
        return;
    }
    if (!i) {
        DXAlert(nil, DXS(@"dx_play_no_instance"));
        return;
    }
    if (DXStopWithoutJIT()) return;
    DXFinishInstaller(i);
    if ([[i dx:@"installer"] length]) {
        DXRunInstaller(i);
        return;
    }
    if (DXRepairLoader(i)) return;
    if (!i.versionId.length) {
        DXAlert(nil, DXS(@"dx_instance_version_none"));
        return;
    }
    if (DXVersionUnsupported(i.mcVersion)) {
        DXAlert(nil, DXS(@"dx_new_unsupported", i.mcVersion));
        return;
    }
    BOOL ready = nav.buttonInstall ? nav.buttonInstall.enabled : nav.buttonInstallItem.enabled;
    if (!ready) {
        DXAlert(nil, DXS(@"dx_play_wait_versions"));
        return;
    }
    if (!BaseAuthenticator.current) {
        DXShowAccounts(nil, ^{ dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DXPlay(); }); });
        return;
    }
    if (DXCheckMods(i)) return;
    if (![[i dx:@"ready"] isEqual:i.versionId]) {
        if (!DXAskVPNOff(^{ DXPlay(); })) DXFetchGame(i);
        return;
    }
    DXStart();
}

#pragma mark - Страница сборки

@implementation DXInstancePage
- (void)viewDidLoad {
    if (!self.instance) self.instance = DXInstance.selected;
    [super viewDidLoad];
}

- (BOOL)requireInstance {
    if (self.instance) return YES;
    [self dim:DXS(@"dx_no_instance_selected") in:[self card]];
    return NO;
}

- (void)featureOff:(NSString *)pref title:(NSString *)titleKey {
    if (getPrefBool(pref)) return;
    DXCard *c = [self card];
    [self text:DXS(@"dx_feature_off", DXS(titleKey)) size:14 color:DXYellow bold:YES in:c];
    [self dim:DXS(@"dx_feature_off_hint") in:c];
}
@end

#pragma mark - Главный экран

static UIView *DXIconBox(UIImage *image, CGFloat side) {
    UIView *box = [UIView new];
    box.backgroundColor = DXHex(0x3B2160);
    box.layer.cornerRadius = 12;
    box.clipsToBounds = YES;
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.contentMode = UIViewContentModeScaleAspectFit;
    DXPin(view, box, UIEdgeInsetsMake(6, 6, 6, 6));
    [box.widthAnchor constraintEqualToConstant:side].active = YES;
    [box.heightAnchor constraintEqualToConstant:side].active = YES;
    return box;
}

static UIImage *DXInstanceIcon(DXInstance *i) {
    NSString *path = [i.dxDir stringByAppendingPathComponent:@"icon.png"];
    return (i.shared ? nil : [UIImage imageWithContentsOfFile:path]) ?: DXIcon(i.loader ?: @"logo");
}

static NSString *DXVersionTitle(DXInstance *i) {
    NSString *raw = [i value:@"lastVersionId"];
    if (![raw isKindOfClass:NSString.class] || !raw.length) return DXS(@"dx_instance_version_none");
    if ([raw isEqualToString:@"latest-release"]) return [NSString stringWithFormat:@"%@ · %@", DXS(@"profiles_latest_release"), i.versionId];
    if ([raw isEqualToString:@"latest-snapshot"]) return [NSString stringWithFormat:@"%@ · %@", DXS(@"profiles_latest_snapshot"), i.versionId];
    return i.loader ? [NSString stringWithFormat:@"Minecraft %@", i.mcVersion] : raw;
}

@interface DXHomeViewController ()
@property(nonatomic) UIView *accountBar, *playPanel;
@property(nonatomic) UILabel *playTitle, *playSub, *accountName, *accountKind;
@property(nonatomic) UIImageView *accountIcon;
@property(nonatomic) UIProgressView *progress;
@property(nonatomic) NSTimer *timer;
@end

// Самопроверка в симуляторе на GitHub: настоящие файлы Forge и игры. «install» готовит установщик, «game» — всё после него.
static void DXSelfTest(NSString *step) {
    NSString *copy = [NSString stringWithFormat:@"%s/dx-test-installer.jar", getenv("AME_HOME")], *mc = @"1.20.1", *number = @"47.4.28";
    NSError *error = nil;
    if ([step isEqualToString:@"install"]) {
        NSString *jar = DXDownloadInstaller(@"forge", mc, number, &error);
        BOOL offline = NO, needsNetwork = NO, dry = NO;
        if (jar) {
            [fm removeItemAtPath:copy error:nil];
            [fm moveItemAtPath:jar toPath:copy error:&error];
            dry = DXPrepareInstaller(copy, NO, ^(NSInteger a, NSInteger b) {}, &offline, &needsNetwork, &error);
        }
        BOOL asked = !dry && needsNetwork;
        BOOL ok = jar && DXPrepareInstaller(copy, YES, ^(NSInteger a, NSInteger b) {}, &offline, &needsNetwork, &error);
        // Настройка Embeddium: остальное в файле остаётся, второй раз файл не трогаем.
        NSString *game = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dx-embeddium"], *file = [game stringByAppendingPathComponent:@"config/embeddium-options.json"];
        [fm removeItemAtPath:game error:nil];
        DXWriteJSON(@{@"quality": @{@"a": @1}, @"performance": @{@"b": @2, @"use_compact_vertex_format": @YES}}, file);
        DXPrepareEmbeddium(game, @[@"embeddium-0.3.31+mc1.20.1.jar"], @"auto");
        NSDictionary *first = DXReadJSON(file);
        DXWriteJSON(@{@"performance": @{@"use_compact_vertex_format": @YES}}, file);
        DXPrepareEmbeddium(game, @[@"embeddium-0.3.31+mc1.20.1.jar"], @"auto");
        BOOL embeddium = [first isEqual:@{@"quality": @{@"a": @1}, @"performance": @{@"b": @2, @"use_compact_vertex_format": @NO}}]
            && [DXReadJSON(file)[@"performance"][@"use_compact_vertex_format"] boolValue];
        // Условия версий и настоящая пара из журнала: Iris 1.10.6 и Sodium 0.8.15 для 1.21.11.
        NSArray *rules = @[@[@"1.10.6+mc1.21.11", @"<=1.10.7", @1], @[@"1.10.8+mc1.21.11", @"<=1.10.7", @0], @[@"0.8.15+mc1.21.11", @[@"0.8.x"], @1],
            @[@"0.6.13", @"0.8.x", @0], @[@"0.8.15+mc1.21.11", @"=0.8.15+mc1.21.11", @1], @[@"1.21.11", @">=1.21.11- <1.21.12-", @1],
            @[@"1.21.12", @"~1.21.11", @1], @[@"1.22", @"~1.21.11", @0], @[@"1.6.0-beta.1", @"<1.6.0-beta.2", @1], @[@"1.6.0", @"<1.6.0-beta.2", @0],
            @[@"1.8.14-beta.1", @"<1.8.13", @0], @[@"2.0", @"^1.2", @0], @[@"0.5.13", @[@"0.5.10", @"0.5.11"], @0], @[@"abc", @">=1", @-1], @[@"abc", @"*", @1]];
        NSMutableArray *wrong = [NSMutableArray new];
        NSError *compatError = nil;
        for (NSArray *r in rules) if (DXVersionFits(r[0], r[1]) != [r[2] intValue]) [wrong addObject:r];
        NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:@"dx-compat"], *mods = [root stringByAppendingPathComponent:@"mods"];
        [fm removeItemAtPath:root error:nil];
        [fm createDirectoryAtPath:mods withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSString *v in @[@"TSXvi2yD", @"YDluZZCl"]) {
            NSDictionary *file = DXModrinthFile(DXFetchJSON([@"https://api.modrinth.com/v2/version/" stringByAppendingString:v], nil, &compatError));
            DXModrinthDownload(file, [mods stringByAppendingPathComponent:DXStr(file, @"filename") ?: v], &compatError);
        }
        NSArray *before = DXModProblems(mods, @"fabric", @"1.21.11");
        NSString *report = [[[DXModStore alloc] initWithMods:mods dx:[root stringByAppendingPathComponent:@"dx"] mc:@"1.21.11" loader:@"fabric"] fixProblems:nil error:&compatError];
        NSLog(@"[DX TEST] compat wrong=%lu before=%lu after=%lu report=%@ files=%@ %@", (unsigned long)wrong.count, (unsigned long)before.count,
            (unsigned long)DXModProblems(mods, @"fabric", @"1.21.11").count, report, [[fm contentsOfDirectoryAtPath:mods error:nil] componentsJoinedByString:@", "], compatError ?: (id)wrong);
        // Forge: Embeddium 0.3.31 требует Oculus новее 1.6.15, а Supplementaries — отсутствующий Moonlight.
        [fm removeItemAtPath:root error:nil];
        [fm createDirectoryAtPath:mods withIntermediateDirectories:YES attributes:nil error:nil];
        compatError = nil;
        NSMutableArray *files = [NSMutableArray new];
        for (NSString *v in @[@"UTbfe5d1", @"6xfXhsvf"])
            [files addObject:DXFetchJSON([@"https://api.modrinth.com/v2/version/" stringByAppendingString:v], nil, &compatError) ?: @{}];
        id newest = DXModrinthVersions(@"supplementaries", @"1.20.1", @"forge", &compatError).firstObject;
        if (newest) [files addObject:newest];
        for (id v in files) {
            NSDictionary *file = DXModrinthFile(v);
            DXModrinthDownload(file, [mods stringByAppendingPathComponent:DXStr(file, @"filename") ?: @"x"], &compatError);
        }
        before = DXModProblems(mods, @"forge", @"1.20.1");
        for (NSDictionary *p in before) NSLog(@"[DX TEST] forge problem: %@", DXModProblemText(p));
        report = [[[DXModStore alloc] initWithMods:mods dx:[root stringByAppendingPathComponent:@"dx"] mc:@"1.20.1" loader:@"forge"] fixProblems:nil error:&compatError];
        NSLog(@"[DX TEST] forge compat before=%lu after=%lu report=%@ files=%@ %@", (unsigned long)before.count,
            (unsigned long)DXModProblems(mods, @"forge", @"1.20.1").count, report, [[fm contentsOfDirectoryAtPath:mods error:nil] componentsJoinedByString:@", "], compatError);
        NSLog(@"[DX TEST] embeddium ok=%d internet=%d vpn=%d", embeddium, DXInternetWorks(), DXVPNActive());
        NSLog(@"[DX TEST] install ok=%d offline=%d asked=%d outputs=%lu %@", ok, offline, asked, (unsigned long)DXInstallerOutputs(copy).count, error);
    } else {
        NSString *version = DXExpectedVersionId(@"forge", mc, number);
        BOOL outputs = DXOutputsReady(DXInstallerOutputs(copy));
        NSDate *start = NSDate.date;
        BOOL ok = DXPrepareGame(version, ^(NSInteger a, NSInteger b) {}, ^BOOL { return NO; }, &error);
        int seconds = -start.timeIntervalSinceNow;
        __block NSInteger again = 0;
        BOOL second = DXPrepareGame(version, ^(NSInteger a, NSInteger b) { again = b; }, ^BOOL { return NO; }, &error);
        NSLog(@"[DX TEST] game ok=%d outputs=%d seconds=%d second=%d again=%ld %@", ok, outputs, seconds, second, (long)again, error);
    }
}

@implementation DXHomeViewController

- (void)viewDidLoad {
    self.bottomInset = 110;
    [DXInstance isolateAll];
    [super viewDidLoad];
    self.title = @"DX LAUNCHER";
    [self buildPlayPanel];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed) name:DXInstancesChanged object:nil];
    // Проверка экранов в симуляторе: DX_PAGE открывает страницу сразу после запуска.
    if (getenv("DX_TEST")) DXBackgroundRun(^{ DXSelfTest(@(getenv("DX_TEST"))); });
    const char *page = getenv("DX_PAGE");
    if (page) {
        Class cls = NSClassFromString(@(page));
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self migrate];
            if ([cls isSubclassOfClass:DXPage.class]) [self open:[cls new]];
            const char *offset = getenv("DX_SCROLL");
            DXPage *shown = (id)self.navigationController.topViewController;
            if (offset && [shown isKindOfClass:DXPage.class]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                CGFloat max = shown.scroll.contentSize.height - shown.scroll.bounds.size.height + shown.scroll.adjustedContentInset.bottom;
                shown.scroll.contentOffset = CGPointMake(0, MAX(-shown.scroll.adjustedContentInset.top, MIN(max, atof(offset) - shown.scroll.adjustedContentInset.top)));
            });
        });
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.navigationController setNavigationBarHidden:YES animated:animated];
    [self migrate];
    for (DXInstance *i in DXInstance.all) DXFinishInstaller(i);
    [self rebuild];
    [self.timer invalidate];
    __weak typeof(self) weak = self;
    self.timer = [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *t) { [weak refreshPlay]; }];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.timer invalidate];
    self.timer = nil;
    [self.navigationController setNavigationBarHidden:NO animated:animated];
}

- (void)changed {
    if (self.navigationController.topViewController == self) [self rebuild];
}

// Движок создаёт профиль «(Default)» с последним релизом, а он может быть новее проверенных версий.
- (void)migrate {
    DXInstance *i = [DXInstance named:@"(Default)"];
    if (!i || [i dx:@"created"]) return;
    NSString *raw = [i value:@"lastVersionId"];
    if ([raw isEqual:@"latest-release"] && (DXVersionUnsupported(i.versionId) || [i.versionId isEqualToString:@"latest-release"])) {
        [i setValue:@"1.21.11" key:@"lastVersionId"];
        [i renameTo:[DXInstance freeName:@"Minecraft 1.21.11"]];
    }
    [i setDx:@1 key:@"created"];
}

- (void)build {
    __weak typeof(self) weak = self;
    [self buildAccountBar];

    DXCard *hero = [self card];
    UIImageView *logo = [[UIImageView alloc] initWithImage:DXIcon(@"logo")];
    logo.contentMode = UIViewContentModeScaleAspectFit;
    [logo.widthAnchor constraintEqualToConstant:64].active = YES;
    [logo.heightAnchor constraintEqualToConstant:64].active = YES;
    UIStackView *names = [[UIStackView alloc] initWithArrangedSubviews:@[
        DXMakeLabel(@"DX LAUNCHER", 24, DXWhite, YES), DXMakeLabel(DXS(@"dx_subtitle"), 13, DXDim, NO)]];
    names.axis = UILayoutConstraintAxisVertical;
    names.spacing = 2;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[logo, names]];
    row.spacing = 14;
    row.alignment = UIStackViewAlignmentCenter;
    [hero.stack addArrangedSubview:row];

    if (DXJITBlocked()) {
        DXCard *c = [self card];
        [self text:DXS(@"dx_jit_blocked_title") size:15 color:DXOrange bold:YES in:c];
        [self dim:DXS(@"dx_jit_blocked") in:c];
        [self dim:DXS(@"dx_jit_blocked_data") in:c];
    }

    UILabel *section = [self section:DXS(@"dx_my_instances")];
    section.userInteractionEnabled = YES;
    DXButton *add = [DXButton buttonWithType:UIButtonTypeCustom];
    add.plain = YES;
    add.titleLabel.adjustsFontSizeToFitWidth = NO;
    add.titleLabel.numberOfLines = 1;
    NSString *plus = [NSLocale.preferredLanguages.firstObject hasPrefix:@"en"] ? @"+ New" : @"+ Новая";
    [add setTitle:plus forState:UIControlStateNormal];
    [add setTitleColor:DXPurpleLight forState:UIControlStateNormal];
    add.titleLabel.font = DXFont(14, YES);
    add.onTap = ^{ [weak open:[DXNewInstancePage new]]; };
    add.translatesAutoresizingMaskIntoConstraints = NO;
    [section addSubview:add];
    [NSLayoutConstraint activateConstraints:@[
        [add.trailingAnchor constraintEqualToAnchor:section.trailingAnchor],
        [add.centerYAnchor constraintEqualToAnchor:section.centerYAnchor],
        [add.heightAnchor constraintEqualToConstant:40]]];

    NSString *selected = DXInstance.selected.name;
    for (DXInstance *i in DXInstance.all) [self instanceCard:i selected:[i.name isEqualToString:selected]];

    [self section:DXS(@"dx_section_performance_hub")];
    NSArray *pages = @[
        @[@"speed", @"dx_page_performance", DXPerformancePage.class], @[@"renderer", @"dx_page_renderers", DXRenderersPage.class],
        @[@"jar", @"dx_page_optimizer", DXOptimizerPage.class], @[@"mods", @"dx_page_mods", DXModsPage.class],
        @[@"bench", @"dx_page_benchmark", DXBenchmarkPage.class], @[@"settings", @"dx_page_settings", DXSettingsPage.class],
        @[@"core", @"dx_page_core", DXCorePage.class], @[@"java", @"dx_page_java", DXJavaPage.class],
        @[@"packs", @"dx_page_packs", DXPacksPage.class], @[@"packs", @"dx_page_modpacks", DXModpacksPage.class]];
    NSMutableArray *tiles = [NSMutableArray new];
    for (NSArray *p in pages) {
        [tiles addObject:[self tile:p[0] title:DXS(p[1]) tap:^(UIView *v) { [weak open:[(Class)p[2] new]]; }]];
    }
    [self grid:tiles];

    [self section:DXS(@"dx_tools")];
    [self grid:@[
        [self tile:@"gamepad" title:DXS(@"mcl_option_customcontrol") tap:^(UIView *v) { [DXNav() enterCustomControls]; }],
        [self tile:@"jar" title:DXS(@"main_install_jar_file") tap:^(UIView *v) { [DXNav() enterModInstaller]; }],
        [self tile:@"folder" title:DXS(@"mcl_button_open_directory") tap:^(UIView *v) { DXOpenGameFolder(DXInstance.selected); }],
        [self tile:@"log" title:DXS(@"main_share_logs") tap:^(UIView *v) { DXShareLog(v); }],
        [self tile:@"github" title:DXS(@"mcl_button_social_media") tap:^(UIView *v) { openLink(weak, [NSURL URLWithString:@"https://github.com/artem315/Dx-launcher-X"]); }],
        [self tile:@"book" title:DXS(@"mcl_tab_wiki") tap:^(UIView *v) { openLink(weak, [NSURL URLWithString:@"https://minecraft.wiki"]); }]]];
    [self refreshPlay];
}

- (void)buildAccountBar {
    __weak typeof(self) weak = self;
    NSDictionary *account = BaseAuthenticator.current.authData;
    NSString *name = DXStr(account, @"username"), *kind = nil;
    if ([name hasPrefix:@"Demo."]) {
        name = [name substringFromIndex:5];
        kind = DXS(@"dx_account_demo");
    } else if (name) {
        kind = DXStr(account, @"xboxGamertag") ?: DXS(@"dx_account_local");
    }
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"DefaultAccount"]];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.widthAnchor constraintEqualToConstant:32].active = YES;
    [icon.heightAnchor constraintEqualToConstant:32].active = YES;
    NSString *pic = [DXStr(account, @"profilePicURL") stringByReplacingOccurrencesOfString:@"\\/" withString:@"/"];
    if (pic.length) [icon setImageWithURL:[NSURL URLWithString:pic] placeholderImage:icon.image];
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[DXMakeLabel(name ?: DXS(@"dx_account_add"), 15, DXWhite, YES)]];
    if (kind) [text addArrangedSubview:DXMakeLabel(kind, 12, DXDim, NO)];
    text.axis = UILayoutConstraintAxisVertical;

    DXButton *settings = [DXButton buttonWithType:UIButtonTypeCustom];
    settings.plain = YES;
    [settings setImage:DXTemplateIcon(@"settings") forState:UIControlStateNormal];
    settings.tintColor = DXWhite;
    settings.imageView.contentMode = UIViewContentModeScaleAspectFit;
    settings.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    settings.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
    settings.imageEdgeInsets = UIEdgeInsetsMake(10, 10, 10, 10);
    settings.accessibilityLabel = DXS(@"dx_page_settings");
    settings.onTap = ^{ [weak open:[DXSettingsPage new]]; };
    [settings.widthAnchor constraintEqualToConstant:44].active = YES;
    [settings.heightAnchor constraintEqualToConstant:44].active = YES;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text, settings]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    UIView *line = [UIView new];
    line.backgroundColor = DXPurple;
    [line.heightAnchor constraintEqualToConstant:2].active = YES;
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[row, line]];
    bar.axis = UILayoutConstraintAxisVertical;
    bar.spacing = 8;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapAccount:)];
    [text addGestureRecognizer:tap];
    [icon addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapAccount:)]];
    icon.userInteractionEnabled = YES;
    [self.root addArrangedSubview:bar];
}

- (void)tapAccount:(UITapGestureRecognizer *)tap { DXShowAccounts(tap.view, nil); }

- (void)instanceCard:(DXInstance *)i selected:(BOOL)selected {
    __weak typeof(self) weak = self;
    DXCard *c = [self cardSelected:selected];
    c.onTap = ^{ [i select]; };
    NSMutableArray *line = [NSMutableArray new];
    if (i.loader) [line addObject:DXMakeBadge(DXLoaderName(i.loader), DXLoaderColor(i.loader))];
    UILabel *version = DXMakeLabel(DXVersionTitle(i), 12, DXVersionUnsupported(i.mcVersion) ? DXOrange : DXDim, NO);
    [line addObject:version];
    UIStackView *meta = [[UIStackView alloc] initWithArrangedSubviews:line];
    meta.spacing = 6;
    meta.alignment = UIStackViewAlignmentCenter;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[DXMakeLabel(i.name, 15, DXWhite, YES), meta]];
    text.axis = UILayoutConstraintAxisVertical;
    text.alignment = UIStackViewAlignmentLeading;
    text.spacing = 4;
    DXButton *edit = [DXButton buttonWithType:UIButtonTypeCustom];
    edit.plain = YES;
    [edit setImage:DXTemplateIcon(@"edit") forState:UIControlStateNormal];
    edit.tintColor = DXPurpleLight;
    edit.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    edit.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
    edit.imageView.contentMode = UIViewContentModeScaleAspectFit;
    edit.imageEdgeInsets = UIEdgeInsetsMake(11, 11, 11, 11);
    edit.accessibilityLabel = DXS(@"dx_edit_instance");
    [edit.widthAnchor constraintEqualToConstant:44].active = YES;
    [edit.heightAnchor constraintEqualToConstant:44].active = YES;
    edit.onTap = ^{
        [i select];
        DXInstanceEditor *page = [DXInstanceEditor new];
        page.instance = i;
        [weak open:page];
    };
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[DXIconBox(DXInstanceIcon(i), 48), text, edit]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [c.stack addArrangedSubview:row];
    if ([[i dx:@"installer"] length]) {
        [self button:DXS(@"dx_run_installer") in:c tap:^{ [i select]; DXRunInstaller(i); }];
    }
}

- (UIView *)tile:(NSString *)icon title:(NSString *)title tap:(void (^)(UIView *view))tap {
    DXCard *c = [DXCard new];
    __weak DXCard *weakCard = c;
    c.onTap = ^{ tap(weakCard); };
    UIImageView *view = [[UIImageView alloc] initWithImage:[icon isEqualToString:@"github"] ? DXIcon(icon) : DXTemplateIcon(icon)];
    view.tintColor = DXPurpleLight;
    view.contentMode = UIViewContentModeScaleAspectFit;
    [view.widthAnchor constraintEqualToConstant:28].active = YES;
    [view.heightAnchor constraintEqualToConstant:28].active = YES;
    c.stack.alignment = UIStackViewAlignmentLeading;
    c.stack.spacing = 10;
    [c.stack addArrangedSubview:view];
    [c.stack addArrangedSubview:DXMakeLabel(title, 13, DXWhite, YES)];
    [c.heightAnchor constraintGreaterThanOrEqualToConstant:92].active = YES;
    return c;
}

- (void)grid:(NSArray<UIView *> *)tiles {
    NSUInteger columns = self.view.bounds.size.width > 700 ? 4 : 2;
    for (NSUInteger i = 0; i < tiles.count; i += columns) {
        NSMutableArray *cells = [NSMutableArray new];
        for (NSUInteger k = i; k < i + columns; k++) [cells addObject:k < tiles.count ? tiles[k] : [UIView new]];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:cells];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 10;
        [self.root addArrangedSubview:row];
    }
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:nil completion:^(id context) { [self changed]; }];
}

#pragma mark Кнопка «Играть»

- (void)buildPlayPanel {
    UIView *panel = [UIView new];
    panel.backgroundColor = DXSurface;
    panel.layer.cornerRadius = 24;
    panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:panel];

    DXGradientView *button = [DXGradientView new];
    [button setColors:@[DXPurpleDark, DXPurple] horizontal:YES];
    button.layer.cornerRadius = 18;
    button.clipsToBounds = YES;
    button.isAccessibilityElement = YES;
    button.accessibilityLabel = DXS(@"dx_play");
    button.accessibilityTraits = UIAccessibilityTraitButton;
    [button addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapPlay)]];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:button];

    UIImageView *icon = [[UIImageView alloc] initWithImage:DXTemplateIcon(@"play")];
    icon.tintColor = DXWhite;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.widthAnchor constraintEqualToConstant:26].active = YES;
    [icon.heightAnchor constraintEqualToConstant:26].active = YES;
    self.playTitle = DXMakeLabel(DXS(@"dx_play"), 18, DXWhite, YES);
    self.playSub = DXMakeLabel(@"", 12, [DXWhite colorWithAlphaComponent:0.85], NO);
    self.playSub.numberOfLines = 1;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[self.playTitle, self.playSub]];
    text.axis = UILayoutConstraintAxisVertical;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon, text]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    row.userInteractionEnabled = NO;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:row];
    self.progress = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    self.progress.progressTintColor = DXWhite;
    self.progress.trackTintColor = [DXWhite colorWithAlphaComponent:0.25];
    self.progress.hidden = YES;
    self.progress.translatesAutoresizingMaskIntoConstraints = NO;
    [button addSubview:self.progress];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [panel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [panel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [panel.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [button.topAnchor constraintEqualToAnchor:panel.topAnchor constant:14],
        [button.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [button.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [button.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-10],
        [button.heightAnchor constraintEqualToConstant:64],
        [row.centerXAnchor constraintEqualToAnchor:button.centerXAnchor],
        [row.centerYAnchor constraintEqualToAnchor:button.centerYAnchor],
        [row.widthAnchor constraintLessThanOrEqualToAnchor:button.widthAnchor constant:-32],
        [self.progress.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:18],
        [self.progress.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-18],
        [self.progress.bottomAnchor constraintEqualToAnchor:button.bottomAnchor constant:-5]]];
    self.playPanel = panel;
}

- (void)refreshPlay {
    LauncherNavigationController *nav = DXNav();
    BOOL busy = nav.task != nil;
    DXInstance *i = DXInstance.selected;
    self.playTitle.text = DXS(busy ? @"dx_play_details" : @"dx_play");
    self.progress.hidden = !busy;
    if (busy) {
        self.progress.progress = nav.progressViewMain.observedProgress ? nav.progressViewMain.observedProgress.fractionCompleted : 0;
        self.playSub.text = nav.progressText.text.length ? [nav.progressText.text stringByReplacingOccurrencesOfString:@"\n" withString:@" "] : i.name;
    } else {
        self.playSub.text = !i ? DXS(@"dx_play_no_instance") : i.installed ? [NSString stringWithFormat:@"%@ · %@", i.name, i.mcVersion]
            : [NSString stringWithFormat:@"%@ · %@", i.name, DXS(@"dx_not_installed_yet")];
    }
}

- (void)tapPlay { DXPlay(); }
@end

#pragma mark - Новая сборка

@implementation DXNewInstancePage

- (void)build {
    __weak typeof(self) weak = self;
    [self header:DXS(@"dx_new_title") sub:DXS(@"dx_new_sub")];
    NSArray *kinds = @[
        @[@"logo", DXS(@"dx_new_vanilla"), DXS(@"dx_new_vanilla_desc"), @""],
        @[@"fabric", @"Fabric", DXS(@"dx_new_fabric_desc"), @"fabric"],
        @[@"forge", @"Forge", DXS(@"dx_new_forge_desc"), @"forge"],
        @[@"neoforge", @"NeoForge", DXS(@"dx_new_neoforge_desc"), @"neoforge"],
        @[@"quilt", @"Quilt", DXS(@"dx_new_quilt_desc"), @"quilt"]];
    for (NSArray *k in kinds) {
        [self row:DXIcon(k[0]) title:k[1] desc:k[2] tap:^{ [weak pickMinecraft:[k[3] length] ? k[3] : nil]; }];
    }
    [self row:DXTemplateIcon(@"packs") title:DXS(@"dx_page_modpacks") desc:DXS(@"dx_new_modpack_desc") tap:^{ [weak open:[DXModpacksPage new]]; }];
    [self row:DXTemplateIcon(@"packs") title:DXS(@"dx_page_packs") desc:DXS(@"dx_new_packs_desc") tap:^{ [weak open:[DXPacksPage new]]; }];
}

- (void)row:(UIImage *)icon title:(NSString *)title desc:(NSString *)desc tap:(void (^)(void))tap {
    DXCard *c = [self card];
    c.onTap = tap;
    UIView *box = DXIconBox(icon, 48);
    box.tintColor = DXPurpleLight;
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[DXMakeLabel(title, 16, DXWhite, YES), DXMakeLabel(desc, 12, DXDim, NO)]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 2;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[box, text]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [c.stack addArrangedSubview:row];
}

- (void)pickMinecraft:(NSString *)loader {
    __weak typeof(self) weak = self;
    DXVersionPage *page = [DXVersionPage new];
    page.done = ^(NSString *mc) {
        if (loader) {
            [weak pickLoader:loader mc:mc];
            return;
        }
        [DXInstance create:[@"Minecraft " stringByAppendingString:mc] version:mc icon:nil];
        [weak.navigationController popToRootViewControllerAnimated:YES];
    };
    [self open:page];
}

- (void)pickLoader:(NSString *)loader mc:(NSString *)mc {
    __weak typeof(self) weak = self;
    if (DXAskVPNOff(^{ [weak pickLoader:loader mc:mc]; })) return;
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXLoaderName(loader) message:DXS(@"dx_loading") preferredStyle:UIAlertControllerStyleAlert];
    [DXTopVC() presentViewController:wait animated:YES completion:nil];
    DXBackgroundRun(^{
        NSError *error = nil;
        NSArray *versions = DXLoaderVersions(loader, mc, &error);
        DXMainRun(^{
            [wait dismissViewControllerAnimated:YES completion:^{
                if (!versions.count) {
                    DXAlert(nil, versions ? DXS(@"dx_new_no_loader", mc, DXLoaderName(loader)) : DXS(@"dx_network_error", error.localizedDescription ?: @""));
                    return;
                }
                [DXPicker pick:DXS(@"dx_new_loader", DXLoaderName(loader)) items:versions subtitles:nil selected:0 done:^(NSInteger index) {
                    [weak create:loader mc:mc version:versions[index]];
                }];
            }];
        });
    });
}

- (void)create:(NSString *)loader mc:(NSString *)mc version:(NSString *)version {
    __weak typeof(self) weak = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSString *previous = DXInstance.selected.name;
        UIAlertController *wait = [UIAlertController alertControllerWithTitle:DXLoaderName(loader) message:DXS(@"dx_loading") preferredStyle:UIAlertControllerStyleAlert];
        [DXTopVC() presentViewController:wait animated:YES completion:nil];
        DXInstance *i = [DXInstance create:[NSString stringWithFormat:@"%@ %@", DXLoaderName(loader), mc] version:mc icon:loader];
        DXBackgroundRun(^{
            NSError *error = nil;
            BOOL ok = DXInstallLoader(i, loader, mc, version, &error);
            DXMainRun(^{
                [wait dismissViewControllerAnimated:YES completion:^{
                    if (!ok) {
                        [i removeWithFiles:YES];
                        [[DXInstance named:previous] select];
                        DXAlert(DXS(@"dx_error"), error.localizedDescription ?: DXS(@"dx_err_network"));
                        return;
                    }
                    [weak.navigationController popToRootViewControllerAnimated:YES];
                    if ([[i dx:@"installer"] length]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ DXRunInstaller(i); });
                }];
            });
        });
    });
}
@end

#pragma mark - Выбор версии

@interface DXVersionPage ()
@property(nonatomic) NSInteger tab, shown;
@property(nonatomic) NSString *query;
@property(nonatomic) BOOL incomplete;       // на экране нет списка или он из кеша
@end

@implementation DXVersionPage

- (void)viewDidLoad {
    if (!DXRemoteVersions().count || DXVersionsError()) DXLoadVersions(nil);
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(versionsChanged) name:DXVersionsChanged object:nil];
}

- (void)retry {
    __weak typeof(self) weak = self;
    if (DXAskVPNOff(^{ [weak retry]; })) return;
    DXLoadVersions(nil);
    [self rebuild];
}

- (void)versionsChanged {
    if (self.incomplete) [self rebuild];
}

- (void)build {
    __weak typeof(self) weak = self;
    if (!self.shown) self.shown = 60;
    [self header:DXS(@"dx_versions_title") sub:nil];
    DXCard *filter = [self card];
    [self field:self.query ?: @"" hint:DXS(@"dx_versions_search") in:filter done:^(NSString *text) {
        weak.query = text;
        weak.shown = 60;
        [weak rebuild];
    }];
    NSArray *tabs = @[DXS(@"mcl_setting_veroption_release"), DXS(@"mcl_setting_veroption_snapshot"), DXS(@"mcl_setting_veroption_installed"),
                      DXS(@"mcl_setting_veroption_oldbeta"), DXS(@"mcl_setting_veroption_oldalpha")];
    [self chips:tabs selected:self.tab in:filter tap:^(NSInteger index) {
        weak.tab = index;
        weak.shown = 60;
        [weak rebuild];
    }];

    NSMutableArray<NSArray *> *list = [NSMutableArray new];
    NSString *q = self.query.lowercaseString ?: @"";
    if (self.tab == 2) {
        NSString *root = [NSString stringWithFormat:@"%s/versions", getenv("GAME_DIR")];
        NSArray *local = [[fm contentsOfDirectoryAtPath:root error:nil] sortedArrayUsingComparator:^(NSString *a, NSString *b) { return DXCompareVersions(b, a); }];
        for (NSString *v in local) {
            if ([fm fileExistsAtPath:DXVersionJsonPath(v)] && (!q.length || [v.lowercaseString containsString:q])) [list addObject:@[v, @""]];
        }
    } else {
        NSString *type = @[@"release", @"snapshot", @"", @"old_beta", @"old_alpha"][self.tab];
        for (NSDictionary *v in DXRemoteVersions()) {
            NSString *vid = DXStr(v, @"id"), *date = DXStr(v, @"releaseTime") ?: @"";
            if (![DXStr(v, @"type") isEqualToString:type] || (q.length && ![vid.lowercaseString containsString:q])) continue;
            [list addObject:@[vid, date.length >= 10 ? [date substringToIndex:10] : @""]];
        }
    }
    BOOL have = DXRemoteVersions().count > 0;
    self.incomplete = self.tab != 2 && (!have || DXVersionsError());
    if (self.incomplete) {
        DXCard *c = [self card];
        if (DXVersionsLoading()) {
            [self dim:DXS(@"dx_loading") in:c];
        } else {
            [self dim:DXS(have ? @"dx_versions_offline_cached" : @"dx_versions_offline") in:c];
            if (DXVersionsError()) [self dim:DXVersionsError() in:c];
            [self button:DXS(@"dx_versions_retry") in:c tap:^{ [weak retry]; }];
        }
        if (!have) return;
    }
    if (!list.count) [self dim:DXS(@"dx_versions_empty") in:[self card]];
    for (NSArray *v in [list subarrayWithRange:NSMakeRange(0, MIN(list.count, (NSUInteger)self.shown))]) {
        NSString *vid = v[0];
        BOOL bad = DXVersionUnsupported(vid);
        DXCard *c = [self cardSelected:[vid isEqualToString:self.selected ?: @""]];
        [self text:vid size:15 color:bad ? DXDim : DXWhite bold:YES in:c];
        NSMutableArray *sub = [NSMutableArray new];
        if ([v[1] length]) [sub addObject:v[1]];
        if (bad) [sub addObject:DXS(@"dx_versions_unsupported")];
        else if ([fm fileExistsAtPath:DXVersionJsonPath(vid)]) [sub addObject:DXS(@"dx_versions_installed")];
        if (sub.count) [self text:[sub componentsJoinedByString:@" · "] size:12 color:bad ? DXOrange : DXDim bold:NO in:c];
        c.onTap = ^{
            if (bad) {
                DXAlert(nil, DXS(@"dx_new_unsupported", vid));
                return;
            }
            void (^done)(NSString *) = weak.done;
            [weak.navigationController popViewControllerAnimated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (done) done(vid); });
        };
    }
    if (list.count > (NSUInteger)self.shown) {
        [self button:@"…" in:[self card] tap:^{
            weak.shown += 100;
            CGPoint offset = weak.scroll.contentOffset;
            [weak rebuild];
            [weak.view layoutIfNeeded];
            weak.scroll.contentOffset = offset;
        }];
    }
}
@end

#pragma mark - Редактор сборки

@interface DXInstanceEditor () <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@end

@implementation DXInstanceEditor

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (self.root.arrangedSubviews.count) [self rebuild];
}

- (void)build {
    __weak typeof(self) weak = self;
    [self header:DXS(@"dx_instance_title") sub:DXS(@"dx_instance_sub")];
    if (![self requireInstance]) return;
    DXInstance *i = self.instance;

    DXCard *main = [self card];
    UIView *icon = DXIconBox(DXInstanceIcon(i), 64);
    icon.isAccessibilityElement = YES;
    icon.accessibilityLabel = DXS(@"dx_instance_icon");
    icon.accessibilityTraits = UIAccessibilityTraitButton;
    [icon addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapIcon:)]];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[icon]];
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    [main.stack addArrangedSubview:row];
    UITextField *name = [self field:i.name hint:DXS(@"dx_instance_name_hint") in:main done:^(NSString *text) {
        NSString *clean = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (clean.length && ![i renameTo:clean]) DXAlert(nil, DXS(@"dx_instance_name_taken"));
        [weak rebuild];
    }];
    [row addArrangedSubview:name];

    [self section:DXS(@"dx_instance_game")];
    DXCard *game = [self card];
    [self choice:DXS(@"dx_instance_version") value:[NSString stringWithFormat:@"%@%@", DXVersionTitle(i), i.loader ? [@" · " stringByAppendingString:DXLoaderName(i.loader)] : @""] in:game tap:^{
        DXVersionPage *page = [DXVersionPage new];
        page.selected = i.versionId;
        page.done = ^(NSString *version) {
            void (^change)(void) = ^{
                [i setDx:nil key:@"installer"];
                [i setDx:nil key:@"mc"];
                [i setDx:nil key:@"outputs"];
                i.versionId = version;
                [weak rebuild];
            };
            BOOL mods = NO;
            for (NSString *f in [fm contentsOfDirectoryAtPath:i.modsDir error:nil]) if ([f.lowercaseString containsString:@".jar"]) mods = YES;
            if (!mods || [version isEqualToString:i.versionId]) {
                change();
                return;
            }
            // Моды от одной версии обычно ломают другую.
            UIAlertController *ask = [UIAlertController alertControllerWithTitle:DXS(@"dx_isolate_ask") message:DXS(@"dx_isolate_ask_text", version) preferredStyle:UIAlertControllerStyleAlert];
            [ask addAction:[UIAlertAction actionWithTitle:DXS(@"dx_isolate_ask_new") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
                [DXInstance create:[@"Minecraft " stringByAppendingString:version] version:version icon:nil];
                [weak.navigationController popToRootViewControllerAnimated:YES];
            }]];
            [ask addAction:[UIAlertAction actionWithTitle:DXS(@"dx_isolate_ask_here") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { change(); }]];
            [ask addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:nil]];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [DXTopVC() presentViewController:ask animated:YES completion:nil]; });
        };
        [weak open:page];
    }];
    NSArray *keys = getRendererKeys(NO);
    NSMutableArray *names = [NSMutableArray arrayWithObject:DXS(@"dx_instance_default")];
    for (NSString *k in keys) [names addObject:DXRendererName(k)];
    NSString *renderer = [i value:@"renderer"];
    NSInteger current = renderer.length ? [keys indexOfObject:renderer] + 1 : 0;
    if (current < 0 || current >= (NSInteger)names.count) current = 0;
    [self choice:DXS(@"dx_set_default_renderer") value:names[current] in:game tap:^{
        [DXPicker pick:DXS(@"dx_page_renderers") items:names subtitles:nil selected:current done:^(NSInteger index) {
            [i setValue:index ? keys[index - 1] : nil key:@"renderer"];
            [weak rebuild];
        }];
    }];
    [self controls:DXS(@"dx_instance_controls") key:@"defaultTouchCtrl" folder:@"controlmap" in:game];
    [self controls:DXS(@"dx_instance_gamepad") key:@"defaultGamepadCtrl" folder:@"controlmap/gamepads" in:game];
    if (!i.shared) [self dim:DXS(@"dx_instance_folder", [i value:@"gameDir"]) in:game];
    if (!getPrefBool(@"general.dx_isolate")) [self toggle:DXS(@"dx_instance_shared") desc:DXS(@"dx_instance_shared_desc") on:i.shared in:game change:^(BOOL on) { i.shared = on; }];

    [self section:DXS(@"dx_instance_java")];
    DXCard *java = [self card];
    NSMutableArray *versions = [NSMutableArray arrayWithObject:@"0"];
    for (NSString *v in [[getPrefObject(@"java.java_homes") allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if (v.intValue > 0) [versions addObject:v];
    }
    NSMutableArray *titles = [NSMutableArray arrayWithObject:DXS(@"dx_instance_java_auto")];
    for (NSString *v in versions) if (v.intValue) [titles addObject:[@"Java " stringByAppendingString:v]];
    NSString *own = [[i value:@"javaVersion"] description] ?: @"0";
    NSUInteger at = [versions indexOfObject:own];
    if (at == NSNotFound) at = 0;
    [self choice:DXS(@"dx_instance_runtime") value:titles[at] in:java tap:^{
        [DXPicker pick:DXS(@"dx_instance_runtime") items:titles subtitles:nil selected:at done:^(NSInteger index) {
            [i setValue:index ? versions[index] : nil key:@"javaVersion"];
            [weak rebuild];
        }];
    }];
    [self title:DXS(@"dx_section_jvm") in:java];
    [self field:[i value:@"javaArgs"] ?: @"" hint:DXS(@"dx_instance_args_hint") in:java done:^(NSString *text) {
        [i setValue:text.length ? text : nil key:@"javaArgs"];
    }];
    NSArray *modes = @[DXS(@"dx_instance_args_modes_0"), DXS(@"dx_instance_args_modes_1"), DXS(@"dx_instance_args_modes_2")];
    NSInteger mode = MAX(0, MIN(2, [[i dx:@"argsMode"] integerValue]));
    [self choice:DXS(@"dx_instance_args_mode") value:modes[mode] in:java tap:^{
        [DXPicker pick:DXS(@"dx_instance_args_mode") items:modes subtitles:nil selected:mode done:^(NSInteger index) {
            [i setDx:@(index) key:@"argsMode"];
            [weak rebuild];
        }];
    }];

    [self section:DXS(@"dx_instance_pages")];
    DXCard *pages = [self card];
    for (NSArray *p in @[@[@"dx_page_performance", DXPerformancePage.class], @[@"dx_page_mods", DXModsPage.class],
                         @[@"dx_page_renderers", DXRenderersPage.class], @[@"dx_shaders_title", DXShadersPage.class]]) {
        [self button:DXS(p[0]) in:pages tap:^{ [weak open:[(Class)p[1] new]]; }];
    }

    DXCard *actions = [self card];
    [self button:DXS(@"mcl_button_open_directory") in:actions tap:^{ DXOpenGameFolder(i); }];
    [self button:DXS(@"dx_instance_copy") in:actions tap:^{ [weak copyInstance]; }];
    [self button:DXS(@"dx_instance_delete") in:actions tap:^{
        BOOL shared = i.shared;
        DXConfirm(DXS(@"dx_instance_delete"), DXS(shared ? @"dx_instance_delete_shared" : @"dx_instance_delete_confirm", i.name), DXS(@"dx_instance_delete"), ^{
            [weak.navigationController popToRootViewControllerAnimated:YES];
            [i removeWithFiles:!shared];
        });
    }];
}

- (void)controls:(NSString *)title key:(NSString *)key folder:(NSString *)folder in:(DXCard *)card {
    __weak typeof(self) weak = self;
    DXInstance *i = self.instance;
    NSString *dir = [NSString stringWithFormat:@"%s/%@", getenv("AME_HOME"), folder];
    NSMutableArray *files = [NSMutableArray arrayWithObject:DXS(@"dx_instance_default")];
    for (NSString *f in [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"json"]) [files addObject:f];
    }
    NSString *value = [i value:key];
    NSUInteger at = value.length ? [files indexOfObject:value] : 0;
    [self choice:title value:value.length ? value : files[0] in:card tap:^{
        [DXPicker pick:title items:files subtitles:nil selected:at == NSNotFound ? -1 : at done:^(NSInteger index) {
            [i setValue:index ? files[index] : nil key:key];
            [weak rebuild];
        }];
    }];
}

- (void)copyInstance {
    DXInstance *i = self.instance;
    DXInstance *copy = [DXInstance create:i.name version:[i value:@"lastVersionId"] icon:i.loader];
    for (NSString *key in @[@"renderer", @"javaVersion", @"javaArgs", @"defaultTouchCtrl", @"defaultGamepadCtrl"]) {
        [copy setValue:[i value:key] key:key];
    }
    for (NSString *key in @[@"mc", @"profile", @"ramMb", @"xmsMb", @"maxFps", @"optimizerOff", @"benchmarkOff", @"disabledPatches", @"argsMode"]) {
        [copy setDx:[i dx:key] key:key];
    }
    DXAlert(nil, DXS(@"dx_new_done", copy.name));
    [self.navigationController popToRootViewControllerAnimated:YES];
}

- (void)tapIcon:(UITapGestureRecognizer *)tap {
    NSString *path = [self.instance.dxDir stringByAppendingPathComponent:@"icon.png"];
    if ([fm fileExistsAtPath:path]) {
        [DXPicker pick:DXS(@"dx_instance_icon") items:@[DXS(@"dx_instance_photo"), DXS(@"dx_instance_icon_reset")] subtitles:nil selected:-1 done:^(NSInteger index) {
            if (index) {
                [fm removeItemAtPath:path error:nil];
                [self rebuild];
            } else {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 0.6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self pickPhoto]; });
            }
        }];
        return;
    }
    [self pickPhoto];
}

- (void)pickPhoto {
    UIImagePickerController *vc = [UIImagePickerController new];
    vc.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    vc.allowsEditing = YES;
    vc.delegate = self;
    [DXTopVC() presentViewController:vc animated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info {
    [picker dismissViewControllerAnimated:YES completion:nil];
    UIImage *image = info[UIImagePickerControllerEditedImage] ?: info[UIImagePickerControllerOriginalImage];
    if (!image) return;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = 1;
    UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(256, 256) format:format] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [image drawInRect:CGRectMake(0, 0, 256, 256)];
    }];
    [fm createDirectoryAtPath:self.instance.dxDir withIntermediateDirectories:YES attributes:nil error:nil];
    [UIImagePNGRepresentation(small) writeToFile:[self.instance.dxDir stringByAppendingPathComponent:@"icon.png"] atomically:YES];
    [self rebuild];
}
@end
