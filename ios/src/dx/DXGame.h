// DX Launcher: сборки, версии, загрузчики модов и параметры запуска.
#import <Foundation/Foundation.h>

extern NSString *const DXInstancesChanged;
extern NSString *const DXVersionsChanged;

@interface DXInstance : NSObject
@property(nonatomic, readonly) NSString *name;
+ (NSArray<DXInstance *> *)all;
+ (DXInstance *)selected;
+ (DXInstance *)named:(NSString *)name;
+ (NSString *)freeName:(NSString *)base;
+ (DXInstance *)create:(NSString *)name version:(NSString *)versionId icon:(NSString *)loader;
- (void)select;
- (void)save;
- (BOOL)renameTo:(NSString *)name;
- (void)removeWithFiles:(BOOL)files;

- (id)value:(NSString *)key;                      // поле профиля лаунчера
- (void)setValue:(id)value key:(NSString *)key;   // nil удаляет поле
- (id)dx:(NSString *)key;                         // поле DX
- (void)setDx:(id)value key:(NSString *)key;

@property(nonatomic) NSString *versionId;
@property(nonatomic, readonly) NSString *mcVersion, *loader, *releaseTime;
@property(nonatomic, readonly) int javaVersion;
@property(nonatomic, readonly) BOOL installed;
@property(nonatomic, readonly) NSString *gameDir, *dxDir, *modsDir;
@property(nonatomic) BOOL shared;
+ (void)isolateAll;                     // «Отдельные папки»: каждой сборке своя, общие файлы копируются
@property(nonatomic, readonly) NSString *profile;         // SAFE, BALANCED, EXTREME
@property(nonatomic, readonly) NSArray<NSString *> *patches;
@property(nonatomic, readonly) NSString *renderer;        // с учётом настроек лаунчера
@property(nonatomic, readonly) NSString *userArgs;
@property(nonatomic, readonly) int xmx, xms;
- (NSString *)clientJar;
@end

int DXTotalMemory(void);
int DXAvailableMemory(void);
int DXMaxSafeMemory(void);
int DXRecommendedMemory(BOOL modded);

NSArray<NSString *> *DXProfilePatches(NSString *profile);
NSArray<NSString *> *DXJvmFlags(NSString *profile, int java, NSString *userArgs);
NSString *DXRendererName(NSString *key);

NSComparisonResult DXCompareVersions(NSString *a, NSString *b);
BOOL DXVersionUnsupported(NSString *mc);    // версии на SDL, которых движок iOS не запускает
NSString *DXResolveVersion(NSString *versionId);
NSArray<NSDictionary *> *DXRemoteVersions(void);
// Список версий Mojang: сначала сохранённый, потом свежий из сети. done приходит в главном потоке, когда списком можно пользоваться.
void DXLoadVersions(void (^done)(void));
BOOL DXVersionsLoading(void);
// VPN для JIT (Clash Mi, LocalDevVPN, WireGuard) мешает скачивать, но без него StikDebug не включит JIT.
// YES: показано окно, done придёт после ответа и должен повторить действие. NO: можно продолжать сразу.
BOOL DXVPNActive(void);
NSArray<NSString *> *DXVPNAppKeys(void);     // значения general.dx_vpn_app
NSString *DXVPNAppName(NSString *key);
BOOL DXAskVPNOff(void (^done)(void));
BOOL DXAskVPNOn(void (^done)(void));
void DXVPNOffInGame(void);              // из glfwInit, поток игры: JIT уже получен, VPN больше не нужен
void DXPrepareEmbeddium(NSString *gameDir, NSArray<NSString *> *mods, NSString *renderer);
void DXDownloadFinished(void);          // файлы выбранной сборки скачаны и проверены
NSString *DXVersionsError(void);        // nil, если последняя загрузка удалась
NSString *DXVersionJsonPath(NSString *versionId);

// Загрузчики. Вызывать из фонового потока.
NSArray<NSString *> *DXLoaderVersions(NSString *loader, NSString *mc, NSError **error);
NSString *DXInstallMetaLoader(NSString *loader, NSString *mc, NSString *version, NSError **error); // Fabric, Quilt: id версии
NSString *DXInstallerUrl(NSString *loader, NSString *mc, NSString *version);
// Файлы, которые должен создать установщик Forge/NeoForge (пути внутри libraries). nil: файл установщика повреждён.
NSArray<NSString *> *DXInstallerOutputs(NSString *jar);
// Скачивает всё, что установщик качал бы сам, и проверяет SHA-1. *offline: установщик обойдётся без интернета.
// network = NO: только проверить; если чего-то не хватает, *needsNetwork = YES.
BOOL DXPrepareInstaller(NSString *jar, BOOL network, void (^progress)(NSInteger done, NSInteger total), BOOL *offline, BOOL *needsNetwork, NSError **error);
// Все файлы на месте: установщик работает на Java 17 без окна и без интернета.
// Java 8 на iOS 27 падает во время установки (Native memory allocation … for Chunk::new).
extern BOOL DXInstallerOffline;
BOOL DXInstallerFinished(void);         // NO: установщик вышел, но файлов нет. Ждёт нажатия, не из главного потока
// Скачивает игру целиком (клиент, библиотеки, ресурсы); готовое пропускает. Из фонового потока.
BOOL DXPrepareGame(NSString *versionId, void (^progress)(NSInteger done, NSInteger total), BOOL (^cancelled)(void), NSError **error);
BOOL DXOutputsReady(NSArray<NSString *> *outputs);
NSString *DXExpectedVersionId(NSString *loader, NSString *mc, NSString *version);
NSString *DXDownloadInstaller(NSString *loader, NSString *mc, NSString *version, NSError **error);

// Запуск: вызывается из JavaLauncher.m.
void DXLaunchClick(void);
int DXLaunchXmx(int fallback);
int DXLaunchXms(int xmx);
NSString *DXLaunchUserArgs(void);
NSString *DXLaunchAgent(NSDictionary *version, NSString *gameDir, NSString *renderer);
BOOL DXRunsOnJava17(NSString *mainClass);
void DXLaunchFlags(NSDictionary *version, NSString *gameDir, NSString *renderer, NSString *javaHome, int xmx, int *argc, const char **argv);
void DXLaunchOptions(NSString *gameDir);
