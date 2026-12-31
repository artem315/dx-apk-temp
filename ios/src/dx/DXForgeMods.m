#import "DXForgeMods.h"

static NSString *DXTrim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

// Значение TOML: строка в кавычках или слово до комментария. Многострочный текст (описания) пропускается отдельно.
static NSString *DXTomlValue(NSString *s) {
    s = DXTrim(s);
    if (!s.length) return @"";
    unichar quote = [s characterAtIndex:0];
    if (quote == '"' || quote == '\'') {
        for (NSUInteger n = 1; n < s.length; n++) {
            unichar c = [s characterAtIndex:n];
            if (c == '\\' && quote == '"') n++;
            else if (c == quote) return [s substringWithRange:NSMakeRange(1, n - 1)];
        }
        return @"";
    }
    return DXTrim([s componentsSeparatedByString:@"#"].firstObject);
}

static NSString *DXTomlKey(NSString *s) {
    return [DXTrim(s) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
}

NSArray<NSDictionary *> *DXForgeParse(NSString *toml, NSString *jarVersion) {
    NSMutableArray<NSMutableDictionary *> *mods = [NSMutableArray new], *deps = [NSMutableArray new];
    NSMutableDictionary *now = nil;
    NSString *skip = nil;
    for (NSString *raw in [toml componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if (skip) {
            if ([raw rangeOfString:skip].length) skip = nil;
            continue;
        }
        NSString *line = DXTrim(raw);
        if (!line.length || [line hasPrefix:@"#"]) continue;
        if ([line hasPrefix:@"["]) {
            now = nil;
            NSRange end = [line rangeOfString:@"]]"];
            if (![line hasPrefix:@"[["] || !end.length) continue;
            NSString *name = DXTrim([line substringWithRange:NSMakeRange(2, end.location - 2)]);
            if ([name isEqualToString:@"mods"]) {
                now = [NSMutableDictionary new];
                [mods addObject:now];
            } else if ([name hasPrefix:@"dependencies."]) {
                now = [NSMutableDictionary dictionaryWithObject:DXTomlKey([name substringFromIndex:13]) forKey:@"owner"];
                [deps addObject:now];
            }
            continue;
        }
        NSRange eq = [line rangeOfString:@"="];
        if (!eq.length) continue;
        NSString *value = [line substringFromIndex:NSMaxRange(eq)];
        BOOL block = NO;
        for (NSString *q in @[@"'''", @"\"\"\""]) {
            NSRange open = [value rangeOfString:q];
            if (!open.length) continue;
            block = YES;
            if (![[value substringFromIndex:NSMaxRange(open)] rangeOfString:q].length) skip = q;
            break;
        }
        if (now && !block) now[DXTomlKey([line substringToIndex:eq.location])] = DXTomlValue(value);
    }
    NSMutableArray *out = [NSMutableArray new];
    for (NSDictionary *m in mods) {
        NSString *modId = m[@"modId"], *version = m[@"version"];
        if (![modId length]) continue;
        if ([version isEqualToString:@"${file.jarVersion}"]) version = jarVersion;
        if (!version.length || [version rangeOfString:@"${"].length) version = @"?";
        NSMutableDictionary *depends = [NSMutableDictionary new], *breaks = [NSMutableDictionary new];
        for (NSDictionary *d in deps) {
            NSString *other = d[@"modId"], *type = [d[@"type"] lowercaseString];
            if (![d[@"owner"] isEqualToString:modId] || ![other length] || [[d[@"side"] uppercaseString] isEqualToString:@"SERVER"]) continue;
            NSString *range = d[@"versionRange"] ?: @"";
            if ([type isEqualToString:@"incompatible"]) breaks[other] = range;
            // Необязательный мод тоже обязан быть подходящей версии, если он установлен.
            else if ([type isEqualToString:@"optional"] || [d[@"mandatory"] isEqualToString:@"false"]) depends[other] = @{@"optional": range};
            else if (![type isEqualToString:@"discouraged"]) depends[other] = range;
        }
        NSString *name = m[@"displayName"];
        [out addObject:@{@"id": modId, @"version": version, @"name": name.length ? name : modId, @"depends": depends, @"breaks": breaks}];
    }
    return out;
}

// Части версии: @[разделитель, число или слово]. Как в Maven: «1.20.1-0.5.8.b» → 1 . 20 . 1 - 0 . 5 . 8 . b
static NSArray<NSArray *> *DXMavenParts(NSString *v) {
    v = [v.lowercaseString componentsSeparatedByString:@"+"].firstObject;
    NSMutableArray *out = [NSMutableArray new];
    NSString *sep = @".";
    for (NSUInteger n = 0; n < v.length;) {
        unichar c = [v characterAtIndex:n];
        if (c == '.' || c == '-' || c == '_') {
            sep = c == '.' ? @"." : @"-";
            n++;
            continue;
        }
        BOOL digit = c >= '0' && c <= '9';
        NSUInteger start = n;
        while (n < v.length) {
            unichar d = [v characterAtIndex:n];
            if (d == '.' || d == '-' || d == '_' || (d >= '0' && d <= '9') != digit) break;
            n++;
        }
        NSString *part = [v substringWithRange:NSMakeRange(start, n - start)];
        [out addObject:@[sep, digit ? @(part.longLongValue) : part]];
        sep = @"-";                                                     // переход между буквами и цифрами — тоже граница
    }
    return out;
}

static int DXQualifier(NSString *s) {
    NSUInteger at = [@[@"alpha", @"beta", @"milestone", @"rc", @"snapshot", @"", @"sp"] indexOfObject:s];
    if ([s isEqualToString:@"a"]) at = 0;
    if ([s isEqualToString:@"b"]) at = 1;
    if ([s isEqualToString:@"cr"]) at = 3;
    if ([@[@"ga", @"final", @"release"] containsObject:s]) at = 5;
    return at == NSNotFound ? 7 : (int)at;
}

// Сравнение одной части с пустотой: «1.0» = «1», «1-beta» < «1», «1.1» > «1».
static int DXPartSign(id p) {
    if ([p isKindOfClass:NSNumber.class]) return [p longLongValue] > 0;
    int q = DXQualifier(p);
    return q < 5 ? -1 : q > 5;
}

static int DXMavenCompare(NSString *a, NSString *b) {
    NSArray *x = DXMavenParts(a), *y = DXMavenParts(b);
    for (NSUInteger n = 0; n < MAX(x.count, y.count); n++) {
        NSArray *p = n < x.count ? x[n] : nil, *q = n < y.count ? y[n] : nil;
        int r;
        if (!p || !q) {
            r = p ? DXPartSign(p[1]) : -DXPartSign(q[1]);
        } else {
            BOOL pn = [p[1] isKindOfClass:NSNumber.class], qn = [q[1] isKindOfClass:NSNumber.class];
            if (pn != qn) r = pn ? 1 : -1;
            else if (pn) {
                BOOL pd = [p[0] isEqualToString:@"."], qd = [q[0] isEqualToString:@"."];
                r = pd != qd ? (pd ? 1 : -1) : [p[1] longLongValue] < [q[1] longLongValue] ? -1 : [p[1] longLongValue] > [q[1] longLongValue];
            } else {
                int i = DXQualifier(p[1]), j = DXQualifier(q[1]);
                r = i != j ? (i < j ? -1 : 1) : i == 7 ? (int)[p[1] compare:q[1]] : 0;
            }
        }
        if (r) return r;
    }
    return 0;
}

int DXMavenFits(NSString *version, NSString *range) {
    range = DXTrim(range);
    if (!range.length || [range isEqualToString:@"*"]) return 1;
    if (!version.length || [version isEqualToString:@"?"] || [range rangeOfString:@"${"].length) return -1;
    unichar first = [range characterAtIndex:0];
    if (first != '[' && first != '(') return 1;                         // «1.0» без скобок — только рекомендация
    NSScanner *s = [NSScanner scannerWithString:range];
    s.charactersToBeSkipped = nil;
    NSCharacterSet *ends = [NSCharacterSet characterSetWithCharactersInString:@"])"];
    while (!s.isAtEnd) {
        NSString *open = nil, *body = nil, *close = nil;
        [s scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@", "] intoString:NULL];
        if (s.isAtEnd) break;
        [s scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"[("] intoString:&open];
        [s scanUpToCharactersFromSet:ends intoString:&body];
        [s scanCharactersFromSet:ends intoString:&close];
        if (open.length != 1 || close.length != 1) return -1;
        NSArray *edge = [body ?: @"" componentsSeparatedByString:@","];
        NSString *low = DXTrim(edge.firstObject), *high = DXTrim(edge.lastObject);
        if (edge.count > 2) return -1;
        BOOL in = YES;
        if (low.length) {
            int r = DXMavenCompare(version, low);
            in = [open isEqualToString:@"["] ? r >= 0 : r > 0;
        }
        if (in && high.length) {
            int r = DXMavenCompare(version, high);
            in = [close isEqualToString:@"]"] ? r <= 0 : r < 0;
        }
        if (in) return 1;
    }
    return 0;
}
