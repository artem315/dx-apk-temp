#import <CommonCrypto/CommonDigest.h>
#import "DXKit.h"
#import "DXNet.h"

NSError *DXError(NSString *message) {
    return [NSError errorWithDomain:@"DX" code:1 userInfo:@{NSLocalizedDescriptionKey: message ?: @""}];
}

static NSString *DXUserAgent(void) {
    return [NSString stringWithFormat:@"DX-Launcher-iOS/%@", NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"1"];
}

static NSURLSession *DXSession(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        c.timeoutIntervalForRequest = 30;
        c.HTTPMaximumConnectionsPerHost = 8;
        session = [NSURLSession sessionWithConfiguration:c];
    });
    return session;
}

NSData *DXFetch(NSString *url, NSDictionary *headers, NSData *body, NSError **error) {
    NSURL *u = url.length ? [NSURL URLWithString:url] : nil;
    if (!u) {
        if (error) *error = DXError(DXS(@"dx_err_network"));
        return nil;
    }
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:u];
    [request setValue:DXUserAgent() forHTTPHeaderField:@"User-Agent"];
    [headers enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) { [request setValue:v forHTTPHeaderField:k]; }];
    if (body) {
        request.HTTPMethod = @"POST";
        request.HTTPBody = body;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }
    __block NSData *result;
    __block NSError *failure;
    dispatch_semaphore_t wait = dispatch_semaphore_create(0);
    [[DXSession() dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *e) {
        NSInteger code = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 200;
        if (e) failure = e;
        else if (code < 200 || code >= 300) failure = DXError([NSString stringWithFormat:@"%@ (HTTP %ld)", DXS(@"dx_err_http"), (long)code]);
        else result = data;
        dispatch_semaphore_signal(wait);
    }] resume];
    dispatch_semaphore_wait(wait, DISPATCH_TIME_FOREVER);
    if (!result && error) *error = failure;
    return result;
}

static id DXParse(NSData *data, NSError **error) {
    if (!data) return nil;
    return [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error];
}

id DXFetchJSON(NSString *url, NSDictionary *headers, NSError **error) {
    return DXParse(DXFetch(url, headers, nil, error), error);
}

id DXPostJSON(NSString *url, NSDictionary *headers, id body, NSError **error) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:body options:0 error:error];
    return data ? DXParse(DXFetch(url, headers, data, error), error) : nil;
}

#pragma mark - Скачивание файла

@interface DXDownloader : NSObject <NSURLSessionDataDelegate>
@property NSString *part;
@property NSFileHandle *file;
@property long long done, total;
@property NSError *failure;
@property NSInteger status;
@property dispatch_semaphore_t wait;
@property(copy) void (^progress)(long long, long long);
@property(copy) BOOL (^cancelled)(void);
@end

@implementation DXDownloader

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveResponse:(NSURLResponse *)r
 completionHandler:(void (^)(NSURLSessionResponseDisposition))handler {
    self.status = [r isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)r).statusCode : 200;
    if (self.status != 200 && self.status != 206) {
        self.failure = DXError([NSString stringWithFormat:@"%@ (HTTP %ld)", DXS(@"dx_err_http"), (long)self.status]);
        handler(NSURLSessionResponseCancel);
        return;
    }
    if (self.status == 200) {
        // Сервер не умеет докачку: начинаем файл сначала.
        self.done = 0;
        [NSFileManager.defaultManager createFileAtPath:self.part contents:nil attributes:nil];
    }
    self.file = [NSFileHandle fileHandleForWritingAtPath:self.part];
    if (!self.file) {
        self.failure = DXError(DXS(@"dx_err_storage"));
        handler(NSURLSessionResponseCancel);
        return;
    }
    [self.file seekToEndReturningOffset:nil error:nil];
    if (self.total <= 0 && r.expectedContentLength > 0) self.total = self.done + r.expectedContentLength;
    handler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)t didReceiveData:(NSData *)data {
    if (self.cancelled && self.cancelled()) {
        self.failure = DXError(DXS(@"dx_err_cancelled"));
        [t cancel];
        return;
    }
    if (![self.file writeData:data error:nil]) {
        self.failure = DXError(DXS(@"dx_err_storage"));
        [t cancel];
        return;
    }
    self.done += data.length;
    if (self.progress) self.progress(self.done, self.total);
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)e {
    [self.file closeAndReturnError:nil];
    if (e && !self.failure) self.failure = e;
    dispatch_semaphore_signal(self.wait);
}

@end

BOOL DXDownload(NSString *url, NSString *path, NSString *hashName, NSString *hash, long long size,
                void (^progress)(long long, long long), BOOL (^cancelled)(void), NSError **error) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (hash.length && [fm fileExistsAtPath:path] && [DXHashFile(path, hashName) caseInsensitiveCompare:hash] == NSOrderedSame) return YES;
    [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *u = url.length ? [NSURL URLWithString:url] ?:
        [NSURL URLWithString:[url stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLFragmentAllowedCharacterSet]] : nil;
    if (!u) {
        if (error) *error = DXError(DXS(@"dx_err_network"));
        return NO;
    }

    DXDownloader *d = [DXDownloader new];
    d.part = [path stringByAppendingString:@".part"];
    d.total = size;
    d.progress = progress;
    d.cancelled = cancelled;
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    c.timeoutIntervalForRequest = 60;
    for (int attempt = 0; attempt < 3; attempt++) {
        if (cancelled && cancelled()) {
            d.failure = DXError(DXS(@"dx_err_cancelled"));
            break;
        }
        // После отключения VPN сеть появляется не сразу.
        if (attempt) [NSThread sleepForTimeInterval:attempt * 2];
        long long have = [[fm attributesOfItemAtPath:d.part error:nil] fileSize];
        if (size > 0 && have > size) {
            [fm removeItemAtPath:d.part error:nil];
            have = 0;
        }
        d.done = have;
        d.failure = nil;
        d.file = nil;
        d.wait = dispatch_semaphore_create(0);
        if (size <= 0 || have < size) {
            NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:u];
            [request setValue:DXUserAgent() forHTTPHeaderField:@"User-Agent"];
            // Без сжатия, иначе размер и Range не совпадут с файлом.
            [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
            if (have > 0) [request setValue:[NSString stringWithFormat:@"bytes=%lld-", have] forHTTPHeaderField:@"Range"];
            NSURLSession *session = [NSURLSession sessionWithConfiguration:c delegate:d delegateQueue:nil];
            [[session dataTaskWithRequest:request] resume];
            dispatch_semaphore_wait(d.wait, DISPATCH_TIME_FOREVER);
            [session finishTasksAndInvalidate];
        }
        if (cancelled && cancelled()) {
            d.failure = DXError(DXS(@"dx_err_cancelled"));
            break;
        }
        if (d.failure) {
            if (d.status == 416) [fm removeItemAtPath:d.part error:nil];
            else if (d.status == 403 || d.status == 404) break;
            continue;
        }
        long long got = [[fm attributesOfItemAtPath:d.part error:nil] fileSize];
        if (size > 0 && got != size) {
            d.failure = DXError(DXS(@"dx_err_size"));
            if (got > size) [fm removeItemAtPath:d.part error:nil];
            continue;
        }
        if (hash.length && [DXHashFile(d.part, hashName) caseInsensitiveCompare:hash] != NSOrderedSame) {
            d.failure = DXError([NSString stringWithFormat:@"%@: %@", path.lastPathComponent, DXS(@"dx_err_hash")]);
            [fm removeItemAtPath:d.part error:nil];
            continue;
        }
        [fm removeItemAtPath:path error:nil];
        NSError *move;
        if ([fm moveItemAtPath:d.part toPath:path error:&move]) return YES;
        d.failure = move;
        break;
    }
    if (error) *error = d.failure ?: DXError(DXS(@"dx_err_network"));
    return NO;
}

#pragma mark - Хеши

NSString *DXHex2(NSData *data) {
    NSMutableString *s = [NSMutableString stringWithCapacity:data.length * 2];
    const uint8_t *p = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) [s appendFormat:@"%02x", p[i]];
    return s;
}

NSData *DXFromHex(NSString *hex) {
    if (hex.length % 2) return nil;
    NSMutableData *data = [NSMutableData new];
    for (NSUInteger i = 0; i < hex.length; i += 2) {
        unsigned value;
        NSString *pair = [hex substringWithRange:NSMakeRange(i, 2)];
        NSScanner *scanner = [NSScanner scannerWithString:pair];
        if (![scanner scanHexInt:&value] || !scanner.atEnd) return nil;
        uint8_t b = (uint8_t)value;
        [data appendBytes:&b length:1];
    }
    return data;
}

typedef struct { int kind; CC_SHA1_CTX a; CC_SHA256_CTX b; CC_SHA512_CTX c; } DXHashCtx;

static void DXHashInit(DXHashCtx *x, NSString *name) {
    x->kind = [name isEqualToString:@"sha512"] ? 3 : [name isEqualToString:@"sha256"] ? 2 : 1;
    if (x->kind == 1) CC_SHA1_Init(&x->a);
    else if (x->kind == 2) CC_SHA256_Init(&x->b);
    else CC_SHA512_Init(&x->c);
}
static void DXHashUpdate(DXHashCtx *x, NSData *d) {
    if (x->kind == 1) CC_SHA1_Update(&x->a, d.bytes, (CC_LONG)d.length);
    else if (x->kind == 2) CC_SHA256_Update(&x->b, d.bytes, (CC_LONG)d.length);
    else CC_SHA512_Update(&x->c, d.bytes, (CC_LONG)d.length);
}
static NSString *DXHashFinal(DXHashCtx *x) {
    uint8_t out[64];
    int n = x->kind == 1 ? 20 : x->kind == 2 ? 32 : 64;
    if (x->kind == 1) CC_SHA1_Final(out, &x->a);
    else if (x->kind == 2) CC_SHA256_Final(out, &x->b);
    else CC_SHA512_Final(out, &x->c);
    return DXHex2([NSData dataWithBytes:out length:n]);
}

NSString *DXHashFile(NSString *path, NSString *name) {
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!file) return @"";
    DXHashCtx ctx;
    DXHashInit(&ctx, name);
    while (YES) {
        @autoreleasepool {
            NSData *chunk = [file readDataUpToLength:1 << 20 error:nil];
            if (!chunk.length) break;
            DXHashUpdate(&ctx, chunk);
        }
    }
    [file closeAndReturnError:nil];
    return DXHashFinal(&ctx);
}

NSString *DXHashData(NSData *data, NSString *name) {
    DXHashCtx ctx;
    DXHashInit(&ctx, name);
    DXHashUpdate(&ctx, data);
    return DXHashFinal(&ctx);
}

#pragma mark - JSON и пути

static id DXGet(id object, NSString *key, Class type) {
    id v = [object isKindOfClass:NSDictionary.class] ? object[key] : nil;
    return [v isKindOfClass:type] ? v : nil;
}
NSString *DXStr(id o, NSString *k) { return DXGet(o, k, NSString.class); }
NSDictionary *DXObj(id o, NSString *k) { return DXGet(o, k, NSDictionary.class); }
NSArray *DXArr(id o, NSString *k) { return DXGet(o, k, NSArray.class); }
long long DXNum(id o, NSString *k) { return [DXGet(o, k, NSNumber.class) longLongValue]; }

id DXReadJSON(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
}

BOOL DXWriteJSON(id object, NSString *path) {
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:NSJSONWritingPrettyPrinted | NSJSONWritingWithoutEscapingSlashes error:nil];
    return [data writeToFile:path atomically:YES];
}

NSString *DXSafePath(NSString *root, NSString *rel) {
    rel = [rel stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if (!rel.length || [rel hasPrefix:@"/"] || [rel containsString:@"\0"]) return nil;
    for (NSString *part in [rel componentsSeparatedByString:@"/"]) {
        if ([part isEqualToString:@".."] || [part containsString:@":"]) return nil;
    }
    return [root stringByAppendingPathComponent:rel];
}

BOOL DXInternetWorks(void) {
    NSURLSessionConfiguration *c = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    c.timeoutIntervalForRequest = c.timeoutIntervalForResource = 6;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:c];
    dispatch_group_t group = dispatch_group_create();
    NSObject *lock = [NSObject new];
    __block NSInteger failed = 0;
    for (NSString *host in @[@"piston-meta.mojang.com", @"libraries.minecraft.net", @"resources.download.minecraft.net", @"maven.minecraftforge.net", @"maven.neoforged.net", @"meta.fabricmc.net", @"api.modrinth.com"]) {
        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", host]]];
        request.HTTPMethod = @"HEAD";
        [request setValue:DXUserAgent() forHTTPHeaderField:@"User-Agent"];
        dispatch_group_enter(group);
        // Любой ответ сервера годится: важны связь и сертификат.
        [[session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *e) {
            if (e) {
                NSLog(@"[DX] %@: %@", host, e.localizedDescription);
                @synchronized (lock) { failed++; }
            }
            dispatch_group_leave(group);
        }] resume];
    }
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    [session finishTasksAndInvalidate];
    return failed == 0;
}
