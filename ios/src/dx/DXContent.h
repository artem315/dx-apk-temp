// DX Launcher: Modrinth, CurseForge, моды сборки, модпаки, нативный код модов. Сетевые функции — из фонового потока.
#import <Foundation/Foundation.h>
#import "DXGame.h"

// ---- Modrinth
NSArray<NSDictionary *> *DXModrinthSearch(NSString *query, NSString *type, NSString *mc, NSString *loader, NSString *category, NSString *sort, NSError **error);
NSArray<NSDictionary *> *DXModrinthVersions(NSString *project, NSString *mc, NSString *loader, NSError **error);
NSDictionary *DXModrinthFile(NSDictionary *version);
BOOL DXModrinthDownload(NSDictionary *file, NSString *path, NSError **error);

// ---- CurseForge (ключ пользователя)
BOOL DXCurseKeyOk(NSString *key);
NSArray<NSDictionary *> *DXCurseSearch(NSString *query, BOOL modpacks, NSString *mc, NSString *loader, NSError **error);
NSArray<NSDictionary *> *DXCurseFiles(long long project, NSString *mc, NSString *loader, NSError **error);
// 1 — скачан, 0 — ошибка, -1 — автор запретил скачивание
int DXCurseDownload(NSDictionary *file, NSString *path, NSError **error);

// ---- Моды сборки
@interface DXMod : NSObject
@property(nonatomic) NSString *path, *title, *sha1, *project, *versionId, *number;
@property(nonatomic) BOOL enabled;
@property(nonatomic) NSDictionary *update;
@end

@interface DXModStore : NSObject
- (instancetype)initWithInstance:(DXInstance *)instance;
- (instancetype)initWithMods:(NSString *)mods dx:(NSString *)dx mc:(NSString *)mc loader:(NSString *)loader;
// Меняет версии модов, которые не подходят друг другу; старые файлы остаются в резервных копиях.
// Возвращает список изменений (пустой, если менять нечего) или nil, если подходящих версий нет.
- (NSString *)fixProblems:(void (^)(NSString *step))step error:(NSError **)error;
- (NSArray<DXMod *> *)list:(NSError **)networkError;
- (NSInteger)checkUpdates:(NSArray<DXMod *> *)mods error:(NSError **)error;
- (BOOL)setEnabled:(BOOL)enabled mod:(DXMod *)mod error:(NSError **)error;
- (BOOL)remove:(DXMod *)mod error:(NSError **)error;
- (BOOL)update:(DXMod *)mod error:(NSError **)error;
- (NSString *)install:(NSDictionary *)version error:(NSError **)error;       // Modrinth, с зависимостями
- (NSString *)installCurse:(NSDictionary *)file error:(NSError **)error;
- (NSArray<NSString *> *)backups;
- (BOOL)restore:(NSString *)backup error:(NSError **)error;
@end

// ---- Совместимость модов Fabric по их fabric.mod.json (depends и breaks)
NSArray<NSDictionary *> *DXModProblems(NSString *modsDir, NSString *loader, NSString *mc);
NSString *DXModProblemText(NSDictionary *problem);
int DXVersionFits(NSString *version, id rule);          // 1 — подходит, 0 — нет, -1 — непонятный формат

// Нативный код в jar модов: @{mod, library, platforms, optional}
NSArray<NSDictionary *> *DXNativeScan(NSString *modsDir);

// ---- Модпаки
@interface DXModpackResult : NSObject
@property(nonatomic) DXInstance *instance;
@property(nonatomic) NSArray<NSString *> *blocked;
@end
DXModpackResult *DXInstallModpack(NSString *zip, NSString *title, void (^progress)(NSString *text, float value), NSError **error);

// Распаковка с проверкой путей; prefix отбрасывается. Возвращает число файлов или -1.
NSInteger DXUnzip(NSString *zip, NSString *prefix, NSString *dir, BOOL (^cancelled)(void), NSError **error);

// Java .properties
NSMutableDictionary<NSString *, NSString *> *DXLoadProperties(NSString *path);
BOOL DXSaveProperties(NSDictionary<NSString *, NSString *> *values, NSString *path, NSString *comment);
