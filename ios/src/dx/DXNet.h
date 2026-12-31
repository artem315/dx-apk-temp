// DX Launcher: сеть, хеши, JSON. Функции синхронные, вызывать только из фонового потока.
#import <Foundation/Foundation.h>

NSError *DXError(NSString *message);

NSData *DXFetch(NSString *url, NSDictionary *headers, NSData *body, NSError **error);
BOOL DXInternetWorks(void);             // отвечают ли серверы игры; до 6 секунд, из фонового потока
id DXFetchJSON(NSString *url, NSDictionary *headers, NSError **error);
id DXPostJSON(NSString *url, NSDictionary *headers, id body, NSError **error);

// Скачивание с докачкой (.part), проверкой размера и хеша. hashName: sha1, sha256, sha512 или nil.
BOOL DXDownload(NSString *url, NSString *path, NSString *hashName, NSString *hash, long long size,
                void (^progress)(long long done, long long total), BOOL (^cancelled)(void), NSError **error);

NSString *DXHashFile(NSString *path, NSString *hashName);
NSString *DXHashData(NSData *data, NSString *hashName);
NSString *DXHex2(NSData *data);
NSData *DXFromHex(NSString *hex);

// Безопасное чтение JSON: чужой тип или null дают nil.
NSString *DXStr(id object, NSString *key);
NSDictionary *DXObj(id object, NSString *key);
NSArray *DXArr(id object, NSString *key);
long long DXNum(id object, NSString *key);

id DXReadJSON(NSString *path);
BOOL DXWriteJSON(id object, NSString *path);
// Путь внутри папки root или nil, если rel пытается выйти наружу.
// Задания по 6 сразу; первая ошибка останавливает остальные.
BOOL DXFetchAll(NSArray<BOOL (^)(NSError **)> *jobs, void (^progress)(NSInteger done), NSError **error);
NSString *DXSafePath(NSString *root, NSString *rel);
