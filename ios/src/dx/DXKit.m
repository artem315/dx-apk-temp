#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "DXKit.h"

#pragma mark - Тексты, цвета, значки

static NSDictionary *DXStrings(void) {
    static NSDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *lang = [NSLocale.preferredLanguages.firstObject componentsSeparatedByString:@"-"].firstObject;
        NSString *name = [@[@"ru", @"uk", @"be", @"kk"] containsObject:lang ?: @""] ? @"ru" : @"en";
        NSString *path = [NSString stringWithFormat:@"%@/dx/strings-%@.json", NSBundle.mainBundle.bundlePath, name];
        NSData *data = [NSData dataWithContentsOfFile:path];
        table = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (!table) table = @{};
    });
    return table;
}

NSString *DXString(NSString *key, NSArray *args) {
    NSString *format = DXStrings()[key];
    if (!format) return key;
    static NSRegularExpression *regex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"%(?:(%)|(\\d)\\$[sd@])" options:0 error:nil];
    });
    NSMutableString *out = [NSMutableString new];
    __block NSUInteger last = 0;
    [regex enumerateMatchesInString:format options:0 range:NSMakeRange(0, format.length)
        usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
        [out appendString:[format substringWithRange:NSMakeRange(last, m.range.location - last)]];
        if ([m rangeAtIndex:1].location != NSNotFound) {
            [out appendString:@"%"];
        } else {
            NSUInteger index = [format substringWithRange:[m rangeAtIndex:2]].integerValue - 1;
            [out appendString:index < args.count ? [args[index] description] : @""];
        }
        last = NSMaxRange(m.range);
    }];
    [out appendString:[format substringFromIndex:last]];
    return out;
}

UIColor *DXHex(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

UIFont *DXFont(CGFloat size, BOOL bold) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"dx/NotoSans-Bold.ttf"];
        CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, NULL);
    });
    UIFont *font = bold ? [UIFont fontWithName:@"NotoSans-Bold" size:size] : nil;
    return font ?: [UIFont systemFontOfSize:size weight:bold ? UIFontWeightBold : UIFontWeightRegular];
}

UIImage *DXIcon(NSString *name) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    UIImage *image = [cache objectForKey:name];
    if (!image) {
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithFormat:@"%@/dx/icons/%@.png", NSBundle.mainBundle.bundlePath, name]];
        image = data ? [UIImage imageWithData:data scale:3] : nil;
        if (image) [cache setObject:image forKey:name];
    }
    return image;
}

UIImage *DXTemplateIcon(NSString *name) {
    return [DXIcon(name) imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

UIColor *DXLoaderColor(NSString *loader) {
    NSDictionary *colors = @{@"fabric": @0xDBB98A, @"forge": @0x8FA6C9, @"quilt": @0xC792EA, @"neoforge": @0xF0A35E};
    NSNumber *color = loader ? colors[loader] : nil;
    return color ? DXHex(color.unsignedIntValue) : DXGreen;
}

NSString *DXLoaderName(NSString *loader) {
    NSDictionary *names = @{@"fabric": @"Fabric", @"forge": @"Forge", @"quilt": @"Quilt", @"neoforge": @"NeoForge"};
    return (loader ? names[loader] : nil) ?: @"Vanilla";
}

NSString *DXHumanSize(double bytes) {
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

#pragma mark - Потоки и диалоги

void DXBackgroundRun(void (^block)(void)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), block);
}

void DXMainRun(void (^block)(void)) {
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}

UIViewController *DXTopVC(void) {
    UIWindow *window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow || !window) window = w;
        }
    }
    UIViewController *vc = window.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

void DXAlert(NSString *title, NSString *message) {
    DXMainRun(^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_ok") style:UIAlertActionStyleDefault handler:nil]];
        [DXTopVC() presentViewController:alert animated:YES completion:nil];
    });
}

void DXConfirm(NSString *title, NSString *message, NSString *ok, void (^done)(void)) {
    DXMainRun(^{
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:DXS(@"dx_cancel") style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:ok ?: DXS(@"dx_ok") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            done();
        }]];
        [DXTopVC() presentViewController:alert animated:YES completion:nil];
    });
}

#pragma mark - Мелкие элементы

void DXPin(UIView *child, UIView *parent, UIEdgeInsets i) {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    if (child.superview != parent) [parent addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.topAnchor constraintEqualToAnchor:parent.topAnchor constant:i.top],
        [child.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:i.left],
        [parent.bottomAnchor constraintEqualToAnchor:child.bottomAnchor constant:i.bottom],
        [parent.trailingAnchor constraintEqualToAnchor:child.trailingAnchor constant:i.right]
    ]];
}

UILabel *DXMakeLabel(NSString *text, CGFloat size, UIColor *color, BOOL bold) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = DXFont(size, bold);
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

@interface DXBadgeLabel : UILabel
@end
@implementation DXBadgeLabel
- (CGSize)intrinsicContentSize {
    CGSize s = [super intrinsicContentSize];
    return CGSizeMake(s.width + 14, s.height + 4);
}
- (void)drawTextInRect:(CGRect)rect {
    [super drawTextInRect:CGRectInset(rect, 7, 2)];
}
@end

UILabel *DXMakeBadge(NSString *text, UIColor *color) {
    DXBadgeLabel *label = [DXBadgeLabel new];
    label.text = text;
    label.font = DXFont(11, YES);
    label.textColor = color;
    label.backgroundColor = [color colorWithAlphaComponent:0x28 / 255.0];
    label.layer.cornerRadius = 6;
    label.clipsToBounds = YES;
    [label setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return label;
}

@implementation DXGradientView
+ (Class)layerClass { return CAGradientLayer.class; }
- (void)setColors:(NSArray<UIColor *> *)colors horizontal:(BOOL)horizontal {
    NSMutableArray *list = [NSMutableArray new];
    for (UIColor *c in colors) [list addObject:(id)c.CGColor];
    CAGradientLayer *layer = (CAGradientLayer *)self.layer;
    layer.colors = list;
    layer.startPoint = CGPointMake(0, horizontal ? 0.5 : 0);
    layer.endPoint = CGPointMake(1, horizontal ? 0.5 : 1);
}
@end

@implementation DXCard

- (instancetype)init {
    self = [super init];
    self.layer.cornerRadius = 16;
    self.stack = [UIStackView new];
    self.stack.axis = UILayoutConstraintAxisVertical;
    self.stack.spacing = 6;
    DXPin(self.stack, self, UIEdgeInsetsMake(14, 14, 14, 14));
    [self setSelectedLook:NO];
    return self;
}

- (void)setSelectedLook:(BOOL)selected {
    self.backgroundColor = selected ? DXHex(0x2E1D4D) : DXSurface;
    self.layer.borderColor = (selected ? DXPurple : DXOutline).CGColor;
    self.layer.borderWidth = selected ? 2 : 1;
}

- (void)setOnTap:(void (^)(void))onTap {
    _onTap = [onTap copy];
    if (!onTap || self.gestureRecognizers.count) return;
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)];
    tap.delegate = self;
    [self addGestureRecognizer:tap];
    self.accessibilityTraits |= UIAccessibilityTraitButton;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    // Кнопки, переключатели и вложенные карточки обрабатывают касание сами.
    for (UIView *v = touch.view; v && v != self; v = v.superview) {
        if ([v isKindOfClass:UIControl.class] || ([v isKindOfClass:DXCard.class] && ((DXCard *)v).onTap)) return NO;
    }
    return YES;
}

- (void)tapped {
    self.alpha = 0.6;
    [UIView animateWithDuration:0.25 animations:^{ self.alpha = 1; }];
    if (self.onTap) self.onTap();
}

@end

@interface DXButton ()
@property(nonatomic) DXGradientView *gradient;
@end

@implementation DXButton

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.gradient = [DXGradientView new];
    self.gradient.userInteractionEnabled = NO;
    self.gradient.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self insertSubview:self.gradient atIndex:0];
    self.layer.cornerRadius = 14;
    self.clipsToBounds = YES;
    self.titleLabel.font = DXFont(14, YES);
    self.titleLabel.numberOfLines = 2;
    self.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.titleLabel.minimumScaleFactor = 0.7;
    [self setTitleColor:DXWhite forState:UIControlStateNormal];
    [self setTitleColor:DXDim forState:UIControlStateDisabled];
    NSLayoutConstraint *height = [self.heightAnchor constraintGreaterThanOrEqualToConstant:48];
    height.priority = 999;
    height.active = YES;
    [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventPrimaryActionTriggered];
    [self refresh];
    return self;
}

- (void)tapped { if (self.onTap) self.onTap(); }
- (void)setHighlighted:(BOOL)v { [super setHighlighted:v]; [self refresh]; }
- (void)setEnabled:(BOOL)v { [super setEnabled:v]; [self refresh]; }
- (void)layoutSubviews {
    [super layoutSubviews];
    self.gradient.frame = self.bounds;
    [self sendSubviewToBack:self.gradient];
}
- (void)setPlain:(BOOL)v { _plain = v; self.gradient.hidden = v; [self refresh]; }
- (void)refresh {
    self.alpha = self.plain && self.highlighted ? 0.5 : 1;
    NSArray *colors = !self.enabled ? @[DXHex(0x3A2A55), DXHex(0x4A3470)]
        : self.highlighted ? @[DXHex(0x6427C9), DXHex(0x8B3FD6)] : @[DXPurpleDark, DXPurple];
    [self.gradient setColors:colors horizontal:YES];
}

@end

#pragma mark - Страница

@interface DXPage ()
@property(nonatomic) UIScrollView *scroll;
@property(nonatomic) UIStackView *root;
@property(nonatomic) CGFloat keyboardInset;
@end

static const void *DXFieldDoneKey = &DXFieldDoneKey;

@implementation DXPage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = DXBackground;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;

    self.scroll = [UIScrollView new];
    self.scroll.alwaysBounceVertical = YES;
    self.scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.scroll.delaysContentTouches = NO;
    DXPin(self.scroll, self.view, UIEdgeInsetsZero);

    self.root = [UIStackView new];
    self.root.axis = UILayoutConstraintAxisVertical;
    self.root.spacing = 8;
    self.root.translatesAutoresizingMaskIntoConstraints = NO;
    [self.scroll addSubview:self.root];
    UILayoutGuide *content = self.scroll.contentLayoutGuide, *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [self.root.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-32];
    wide.priority = 900;
    [NSLayoutConstraint activateConstraints:@[
        [self.root.topAnchor constraintEqualToAnchor:content.topAnchor constant:12],
        [self.root.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-24],
        [self.root.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.root.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:16],
        [self.root.widthAnchor constraintLessThanOrEqualToConstant:720],
        [content.widthAnchor constraintEqualToAnchor:self.scroll.frameLayoutGuide.widthAnchor],
        wide
    ]];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(keyboard:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [self rebuild];
}

- (void)keyboard:(NSNotification *)n {
    CGRect frame = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat cover = CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(frame) - self.view.safeAreaInsets.bottom;
    self.keyboardInset = MAX(0, cover);
    [self applyInsets];
}

- (void)setBottomInset:(CGFloat)bottomInset {
    _bottomInset = bottomInset;
    [self applyInsets];
}

- (void)applyInsets {
    UIEdgeInsets insets = UIEdgeInsetsMake(0, 0, MAX(self.bottomInset, self.keyboardInset), 0);
    self.scroll.contentInset = insets;
    self.scroll.verticalScrollIndicatorInsets = insets;
}

- (void)didMoveToParentViewController:(UIViewController *)parent {
    [super didMoveToParentViewController:parent];
    // Блоки кнопок держат страницу; после закрытия они больше не нужны.
    if (!parent) [self clear];
}

- (BOOL)alive { return self.isViewLoaded && self.parentViewController != nil; }

- (void)clear {
    for (UIView *v in self.root.arrangedSubviews.copy) [v removeFromSuperview];
}

- (void)build {}

- (void)rebuild {
    if (!self.isViewLoaded) return;
    CGPoint offset = self.scroll.contentOffset;
    [self clear];
    [self build];
    [self.view layoutIfNeeded];
    CGFloat bottom = MAX(-self.scroll.adjustedContentInset.top,
        self.scroll.contentSize.height + self.scroll.adjustedContentInset.bottom - self.scroll.bounds.size.height);
    self.scroll.contentOffset = CGPointMake(0, MIN(offset.y, bottom));
}

- (void)open:(UIViewController *)page {
    [self.navigationController pushViewController:page animated:YES];
}

- (BOOL)shouldAutorotate { return YES; }

#pragma mark Блоки

- (void)header:(NSString *)title sub:(NSString *)sub {
    DXGradientView *hero = [DXGradientView new];
    [hero setColors:@[DXHex(0x3A1F66), DXHex(0x22143A), DXHex(0x150F22)] horizontal:NO];
    hero.layer.cornerRadius = 20;
    hero.layer.borderWidth = 1;
    hero.layer.borderColor = DXHex(0x4C3A6B).CGColor;
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 4;
    [stack addArrangedSubview:DXMakeLabel(title, 22, DXWhite, YES)];
    if (sub.length) [stack addArrangedSubview:DXMakeLabel(sub, 13, DXDim, NO)];
    DXPin(stack, hero, UIEdgeInsetsMake(16, 16, 16, 16));
    [self.root addArrangedSubview:hero];
}

- (UILabel *)section:(NSString *)title {
    UILabel *label = DXMakeLabel(title, 17, DXWhite, YES);
    label.accessibilityTraits = UIAccessibilityTraitHeader;
    UIView *last = self.root.arrangedSubviews.lastObject;
    if (last) [self.root setCustomSpacing:20 afterView:last];
    [self.root addArrangedSubview:label];
    return label;
}

- (DXCard *)card { return [self cardSelected:NO]; }

- (DXCard *)cardSelected:(BOOL)selected {
    DXCard *card = [DXCard new];
    [card setSelectedLook:selected];
    [self.root addArrangedSubview:card];
    return card;
}

- (DXCard *)subCardIn:(DXCard *)parent {
    DXCard *card = [DXCard new];
    card.backgroundColor = DXHex(0x241A38);
    [parent.stack addArrangedSubview:card];
    return card;
}

- (UILabel *)text:(NSString *)text size:(CGFloat)size color:(UIColor *)color bold:(BOOL)bold in:(DXCard *)card {
    UILabel *label = DXMakeLabel(text, size, color, bold);
    [card.stack addArrangedSubview:label];
    return label;
}

- (UILabel *)title:(NSString *)text in:(DXCard *)card { return [self text:text size:15 color:DXWhite bold:YES in:card]; }
- (UILabel *)dim:(NSString *)text in:(DXCard *)card { return [self text:text size:13 color:DXDim bold:NO in:card]; }

- (UILabel *)mono:(NSString *)text in:(DXCard *)card {
    UILabel *label = [self text:text size:11 color:DXPurpleLight bold:NO in:card];
    label.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    return label;
}

- (UILabel *)badge:(NSString *)text color:(UIColor *)color in:(DXCard *)card {
    UILabel *badge = DXMakeBadge(text, color);
    badge.numberOfLines = 1;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[badge, [UIView new]]];
    [card.stack addArrangedSubview:row];
    return badge;
}

- (DXButton *)button:(NSString *)title in:(DXCard *)card tap:(void (^)(void))tap {
    DXButton *b = [DXButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    b.onTap = tap;
    [card.stack addArrangedSubview:b];
    return b;
}

- (void)buttons:(NSArray<NSString *> *)titles in:(DXCard *)card tap:(void (^)(NSInteger, DXButton *))tap {
    UIStackView *row = [UIStackView new];
    row.spacing = 8;
    row.distribution = UIStackViewDistributionFillEqually;
    [titles enumerateObjectsUsingBlock:^(NSString *title, NSUInteger i, BOOL *stop) {
        DXButton *b = [DXButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:title forState:UIControlStateNormal];
        __weak DXButton *weak = b;
        b.onTap = ^{ tap(i, weak); };
        [row addArrangedSubview:b];
    }];
    [card.stack addArrangedSubview:row];
}

- (UISwitch *)toggle:(NSString *)title desc:(NSString *)desc on:(BOOL)on in:(DXCard *)card change:(void (^)(BOOL))change {
    UIStackView *texts = [UIStackView new];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    [texts addArrangedSubview:DXMakeLabel(title, 14, DXWhite, YES)];
    if (desc.length) [texts addArrangedSubview:DXMakeLabel(desc, 12, DXDim, NO)];
    UISwitch *sw = [UISwitch new];
    sw.on = on;
    sw.onTintColor = DXPurple;
    sw.accessibilityLabel = title;
    [sw setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [sw setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    __weak UISwitch *weak = sw;
    [sw addAction:[UIAction actionWithHandler:^(UIAction *a) { change(weak.on); }] forControlEvents:UIControlEventValueChanged];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[texts, sw]];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    [card.stack addArrangedSubview:row];
    return sw;
}

- (UISlider *)slider:(float)value min:(float)min max:(float)max step:(float)step in:(DXCard *)card
               label:(NSString *(^)(float))label change:(void (^)(float))change {
    UILabel *caption = [self text:label(value) size:14 color:DXWhite bold:YES in:card];
    UISlider *s = [UISlider new];
    s.minimumValue = min;
    s.maximumValue = MAX(max, min + step);
    s.value = value;
    s.minimumTrackTintColor = DXPurple;
    s.maximumTrackTintColor = DXOutline;
    __weak UISlider *weak = s;
    float (^snap)(void) = ^{ return fmaxf(min, fminf(max, roundf(weak.value / step) * step)); };
    [s addAction:[UIAction actionWithHandler:^(UIAction *a) { caption.text = label(snap()); }] forControlEvents:UIControlEventValueChanged];
    [s addAction:[UIAction actionWithHandler:^(UIAction *a) { change(snap()); }]
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [card.stack addArrangedSubview:s];
    return s;
}

- (UITextField *)field:(NSString *)value hint:(NSString *)hint in:(DXCard *)card done:(void (^)(NSString *))done {
    UITextField *f = [UITextField new];
    f.text = value;
    f.font = DXFont(15, NO);
    f.textColor = DXWhite;
    f.attributedPlaceholder = [[NSAttributedString alloc] initWithString:hint ?: @"" attributes:@{NSForegroundColorAttributeName: DXDim}];
    f.backgroundColor = DXBackground;
    f.layer.cornerRadius = 12;
    f.layer.borderWidth = 1;
    f.layer.borderColor = DXOutline.CGColor;
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
    f.leftViewMode = UITextFieldViewModeAlways;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    f.autocorrectionType = UITextAutocorrectionTypeNo;
    f.autocapitalizationType = UITextAutocapitalizationTypeNone;
    f.smartDashesType = UITextSmartDashesTypeNo;
    f.smartQuotesType = UITextSmartQuotesTypeNo;
    f.returnKeyType = UIReturnKeyDone;
    f.delegate = self;
    [f.heightAnchor constraintEqualToConstant:46].active = YES;
    objc_setAssociatedObject(f, DXFieldDoneKey, done, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [card.stack addArrangedSubview:f];
    return f;
}

- (BOOL)textFieldShouldReturn:(UITextField *)f {
    [f resignFirstResponder];
    return YES;
}

- (void)textFieldDidEndEditing:(UITextField *)f {
    void (^done)(NSString *) = objc_getAssociatedObject(f, DXFieldDoneKey);
    if (done && f.window) done([f.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
}

- (void)choice:(NSString *)title value:(NSString *)value in:(DXCard *)card tap:(void (^)(void))tap {
    DXCard *row = [DXCard new];
    row.backgroundColor = DXBackground;
    row.layer.cornerRadius = 12;
    row.stack.spacing = 2;
    [row.stack addArrangedSubview:DXMakeLabel(title, 12, DXDim, NO)];
    [row.stack addArrangedSubview:DXMakeLabel(value, 14, DXWhite, YES)];
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.down"]];
    arrow.tintColor = DXPurpleLight;
    arrow.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:arrow];
    [NSLayoutConstraint activateConstraints:@[
        [arrow.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [arrow.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-14]
    ]];
    row.onTap = tap;
    [card.stack addArrangedSubview:row];
}

- (void)chips:(NSArray<NSString *> *)titles selected:(NSInteger)selected in:(DXCard *)card tap:(void (^)(NSInteger))tap {
    const NSInteger columns = titles.count <= 3 ? titles.count : titles.count <= 6 && titles.count != 4 ? 3 : 4;
    UIStackView *row;
    for (NSInteger i = 0; i < (NSInteger)(titles.count + columns - 1) / columns * columns; i++) {
        if (i % columns == 0) {
            row = [UIStackView new];
            row.spacing = 8;
            row.distribution = UIStackViewDistributionFillEqually;
            [card.stack addArrangedSubview:row];
        }
        if (i >= (NSInteger)titles.count) {
            [row addArrangedSubview:[UIView new]];
            continue;
        }
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:titles[i] forState:UIControlStateNormal];
        b.titleLabel.font = DXFont(13, i == selected);
        b.titleLabel.numberOfLines = 2;
        b.titleLabel.textAlignment = NSTextAlignmentCenter;
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.6;
        [b setTitleColor:i == selected ? DXWhite : DXDim forState:UIControlStateNormal];
        b.backgroundColor = i == selected ? DXHex(0x2E1D4D) : UIColor.clearColor;
        b.layer.cornerRadius = 14;
        b.layer.borderWidth = i == selected ? 2 : 1;
        b.layer.borderColor = (i == selected ? DXPurple : DXOutline).CGColor;
        [b.heightAnchor constraintEqualToConstant:44].active = YES;
        [b addAction:[UIAction actionWithHandler:^(UIAction *a) { tap(i); }] forControlEvents:UIControlEventPrimaryActionTriggered];
        [row addArrangedSubview:b];
    }
}

- (UIProgressView *)progressIn:(DXCard *)card {
    UIProgressView *p = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    p.progressTintColor = DXPurple;
    p.trackTintColor = DXOutline;
    [card.stack addArrangedSubview:p];
    return p;
}

@end

#pragma mark - Список выбора

@interface DXPicker ()
@property(nonatomic) NSArray<NSString *> *items, *subtitles;
@property(nonatomic) NSArray<NSNumber *> *visible;
@property(nonatomic) NSInteger selected;
@property(nonatomic, copy) void (^done)(NSInteger);
@end

@implementation DXPicker

+ (void)pick:(NSString *)title items:(NSArray<NSString *> *)items subtitles:(NSArray<NSString *> *)subtitles
    selected:(NSInteger)selected done:(void (^)(NSInteger))done {
    DXPicker *p = [[DXPicker alloc] initWithStyle:UITableViewStylePlain];
    p.title = title;
    p.items = items;
    p.subtitles = subtitles;
    p.selected = selected;
    p.done = done;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.view.tintColor = DXPurpleLight;
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [DXTopVC() presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = DXBackground;
    self.tableView.separatorColor = DXOutline;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    if (self.items.count > 12) {
        UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
        search.searchResultsUpdater = self;
        search.obscuresBackgroundDuringPresentation = NO;
        search.searchBar.placeholder = DXS(@"dx_search");
        self.navigationItem.searchController = search;
        self.navigationItem.hidesSearchBarWhenScrolling = NO;
    }
    [self filter:@""];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSUInteger row = [self.visible indexOfObject:@(self.selected)];
    if (row != NSNotFound && row > 8) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    }
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)filter:(NSString *)query {
    NSMutableArray *list = [NSMutableArray new];
    [self.items enumerateObjectsUsingBlock:^(NSString *item, NSUInteger i, BOOL *stop) {
        if (!query.length || [item localizedCaseInsensitiveContainsString:query]) [list addObject:@(i)];
    }];
    self.visible = list;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)search { [self filter:search.searchBar.text]; }

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)section { return self.visible.count; }

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [t dequeueReusableCellWithIdentifier:@"c"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    NSInteger i = self.visible[path.row].integerValue;
    cell.backgroundColor = DXBackground;
    cell.textLabel.font = DXFont(15, YES);
    cell.textLabel.textColor = i == self.selected ? DXPurpleLight : DXWhite;
    cell.textLabel.text = self.items[i];
    cell.textLabel.numberOfLines = 0;
    cell.detailTextLabel.font = DXFont(12, NO);
    cell.detailTextLabel.textColor = DXDim;
    cell.detailTextLabel.numberOfLines = 0;
    cell.detailTextLabel.text = i < (NSInteger)self.subtitles.count ? self.subtitles[i] : nil;
    cell.accessoryType = i == self.selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)path {
    NSInteger i = self.visible[path.row].integerValue;
    void (^done)(NSInteger) = self.done;
    self.navigationItem.searchController.active = NO;
    [self dismissViewControllerAnimated:YES completion:^{ done(i); }];
}

@end
