// DX Launcher: общие средства интерфейса — тексты, цвета, шрифт, значки, диалоги, базовая страница.
#import <UIKit/UIKit.h>

// Текст из dx/strings-<язык>.json; %N$s и %N$d подставляются по номеру.
NSString *DXString(NSString *key, NSArray *args);
#define DXS(key, ...) DXString(key, @[__VA_ARGS__])

UIColor *DXHex(uint32_t rgb);
#define DXPurple DXHex(0xA855F7)
#define DXPurpleLight DXHex(0xC48CFF)
#define DXPurpleDark DXHex(0x7C3AED)
#define DXSurface DXHex(0x1A1328)
#define DXOutline DXHex(0x2F2445)
#define DXDim DXHex(0xA99BC2)
#define DXWhite DXHex(0xFFFFFF)
#define DXGreen DXHex(0x6EE7A0)
#define DXYellow DXHex(0xFBBF5A)
#define DXOrange DXHex(0xF0A35E)
#define DXBackground DXHex(0x120D1C)

UIFont *DXFont(CGFloat size, BOOL bold);
UIImage *DXIcon(NSString *name);            // цветной значок
UIImage *DXTemplateIcon(NSString *name);    // одноцветный, красится tintColor
UIColor *DXLoaderColor(NSString *loader);
NSString *DXLoaderName(NSString *loader);   // nil -> Vanilla
NSString *DXHumanSize(double bytes);

void DXBackgroundRun(void (^block)(void));
void DXMainRun(void (^block)(void));

UIViewController *DXTopVC(void);
void DXAlert(NSString *title, NSString *message);
void DXConfirm(NSString *title, NSString *message, NSString *ok, void (^done)(void));

@interface DXGradientView : UIView
- (void)setColors:(NSArray<UIColor *> *)colors horizontal:(BOOL)horizontal;
@end

@interface DXCard : UIView <UIGestureRecognizerDelegate>
@property(nonatomic) UIStackView *stack;
@property(nonatomic, copy) void (^onTap)(void);
- (void)setSelectedLook:(BOOL)selected;
@end

@interface DXButton : UIButton
@property(nonatomic) BOOL plain;         // без фона: значок или ссылка
@property(nonatomic, copy) void (^onTap)(void);
@end

@interface DXPage : UIViewController <UITextFieldDelegate>
@property(nonatomic, readonly) UIScrollView *scroll;
@property(nonatomic, readonly) UIStackView *root;
@property(nonatomic) CGFloat bottomInset;

- (void)build;                 // переопределяется страницами
- (void)rebuild;               // очистить и построить заново
- (BOOL)alive;                 // страница ещё на экране навигации
- (void)open:(UIViewController *)page;

- (void)header:(NSString *)title sub:(NSString *)sub;
- (UILabel *)section:(NSString *)title;
- (DXCard *)card;
- (DXCard *)cardSelected:(BOOL)selected;
- (DXCard *)subCardIn:(DXCard *)parent;
- (UILabel *)text:(NSString *)text size:(CGFloat)size color:(UIColor *)color bold:(BOOL)bold in:(DXCard *)card;
- (UILabel *)title:(NSString *)text in:(DXCard *)card;
- (UILabel *)dim:(NSString *)text in:(DXCard *)card;
- (UILabel *)mono:(NSString *)text in:(DXCard *)card;
- (UILabel *)badge:(NSString *)text color:(UIColor *)color in:(DXCard *)card;
- (DXButton *)button:(NSString *)title in:(DXCard *)card tap:(void (^)(void))tap;
- (void)buttons:(NSArray<NSString *> *)titles in:(DXCard *)card tap:(void (^)(NSInteger index, DXButton *button))tap;
- (UISwitch *)toggle:(NSString *)title desc:(NSString *)desc on:(BOOL)on in:(DXCard *)card change:(void (^)(BOOL on))change;
- (UISlider *)slider:(float)value min:(float)min max:(float)max step:(float)step in:(DXCard *)card
               label:(NSString *(^)(float value))label change:(void (^)(float value))change;
- (UITextField *)field:(NSString *)value hint:(NSString *)hint in:(DXCard *)card done:(void (^)(NSString *text))done;
- (void)choice:(NSString *)title value:(NSString *)value in:(DXCard *)card tap:(void (^)(void))tap;
- (void)chips:(NSArray<NSString *> *)titles selected:(NSInteger)selected in:(DXCard *)card tap:(void (^)(NSInteger index))tap;
- (UIProgressView *)progressIn:(DXCard *)card;
@end

// Выбор из списка с поиском.
@interface DXPicker : UITableViewController <UISearchResultsUpdating>
+ (void)pick:(NSString *)title items:(NSArray<NSString *> *)items subtitles:(NSArray<NSString *> *)subtitles
    selected:(NSInteger)selected done:(void (^)(NSInteger index))done;
@end

UILabel *DXMakeLabel(NSString *text, CGFloat size, UIColor *color, BOOL bold);
UILabel *DXMakeBadge(NSString *text, UIColor *color);
void DXPin(UIView *child, UIView *parent, UIEdgeInsets insets);
