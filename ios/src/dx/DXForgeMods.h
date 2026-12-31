#import <Foundation/Foundation.h>

// Моды из META-INF/mods.toml или neoforge.mods.toml: id, version, name, depends и breaks (id → диапазон версий).
NSArray<NSDictionary *> *DXForgeParse(NSString *toml, NSString *jarVersion);
// Диапазон версий Maven, как в Forge: 1 — подходит, 0 — нет, -1 — непонятный формат.
int DXMavenFits(NSString *version, NSString *range);
