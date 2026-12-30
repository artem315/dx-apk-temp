// DX Launcher: страницы интерфейса.
#import "DXKit.h"
#import "DXNet.h"
#import "DXGame.h"

@class LauncherNavigationController;

// Страница, которая показывает выбранную сборку.
@interface DXInstancePage : DXPage
@property(nonatomic) DXInstance *instance;
- (BOOL)requireInstance;                       // карточка «сначала выберите сборку», если её нет
- (void)featureOff:(NSString *)pref title:(NSString *)titleKey;
@end

@interface DXHomeViewController : DXPage
@end
@interface DXNewInstancePage : DXPage
@end
@interface DXInstanceEditor : DXInstancePage
@end
@interface DXVersionPage : DXPage
@property(nonatomic) NSString *selected;
@property(nonatomic, copy) void (^done)(NSString *version);
@end

@interface DXPerformancePage : DXInstancePage
@end
@interface DXRenderersPage : DXInstancePage
@end
@interface DXOptimizerPage : DXInstancePage
@end
@interface DXBenchmarkPage : DXInstancePage
@end
@interface DXCorePage : DXInstancePage
@end
@interface DXJavaPage : DXInstancePage
@end

@interface DXModsPage : DXInstancePage
@end
@interface DXModpacksPage : DXPage
@end
@interface DXShadersPage : DXInstancePage
@end
@interface DXPacksPage : DXPage
@end
@interface DXSettingsPage : DXPage
@end

LauncherNavigationController *DXNav(void);
void DXPlay(void);
BOOL DXJITBlocked(void);                        // подпись без get-task-allow: отладчик не подключится
void DXShowAccounts(UIView *source, void (^done)(void));
void DXRunInstaller(DXInstance *instance);     // официальный установщик Forge или NeoForge
void DXOpenGameFolder(DXInstance *instance);
void DXShareLog(UIView *source);
void DXPickFile(NSArray<NSString *> *extensions, void (^done)(NSString *path));
void DXShowText(NSString *title, NSString *text);

// Ставит загрузчик в сборку. Forge и NeoForge: скачивает установщик и записывает его в сборку, запуск отдельно.
// Вызывать из фонового потока.
BOOL DXInstallLoader(DXInstance *instance, NSString *loader, NSString *mc, NSString *version, NSError **error);
