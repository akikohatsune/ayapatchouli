#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <SDL2/SDL.h>
#import <SDL2/SDL_syswm.h>

#include "ios_bridge.hpp"
#include <atomic>
#include <cmath>
#include <unistd.h>

// Must match enum TouhouButton in src/Controller.hpp
static constexpr uint16_t kBtnShoot = 1 << 0;
static constexpr uint16_t kBtnBomb  = 1 << 1;
static constexpr uint16_t kBtnFocus = 1 << 2;
static constexpr uint16_t kBtnMenu  = 1 << 3;
static constexpr uint16_t kBtnUp    = 1 << 4;
static constexpr uint16_t kBtnDown  = 1 << 5;
static constexpr uint16_t kBtnLeft  = 1 << 6;
static constexpr uint16_t kBtnRight = 1 << 7;
static constexpr uint16_t kBtnSkip  = 1 << 8;

static std::atomic<uint16_t> g_StickBits{0};
static std::atomic<uint16_t> g_ActionBits{0};
static std::atomic<bool> g_AutoShoot{false};

@interface TH06StickView : UIView
@property (nonatomic, strong) UIView *baseCircle;
@property (nonatomic, strong) UIView *knobCircle;
@property (nonatomic, strong) UITouch *activeTouch;
@property (nonatomic, assign) CGPoint anchorPoint;
@end

@implementation TH06StickView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.multipleTouchEnabled = NO;
        self.backgroundColor = [UIColor clearColor];

        _baseCircle = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 128, 128)];
        _baseCircle.layer.cornerRadius = 64;
        _baseCircle.layer.borderWidth = 2.0;
        _baseCircle.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
        _baseCircle.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
        _baseCircle.userInteractionEnabled = NO;
        [self addSubview:_baseCircle];

        _knobCircle = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 52, 52)];
        _knobCircle.layer.cornerRadius = 26;
        _knobCircle.backgroundColor = [UIColor colorWithRed:0.90 green:0.22 blue:0.28 alpha:0.70];
        _knobCircle.layer.borderWidth = 1.5;
        _knobCircle.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.65].CGColor;
        _knobCircle.userInteractionEnabled = NO;
        [self addSubview:_knobCircle];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (!self.activeTouch) {
        CGPoint center = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
        self.anchorPoint = center;
        self.baseCircle.center = center;
        self.knobCircle.center = center;
    }
}

- (void)updateWithPoint:(CGPoint)pt {
    CGFloat dx = pt.x - self.anchorPoint.x;
    CGFloat dy = pt.y - self.anchorPoint.y;
    CGFloat dist = hypot(dx, dy);
    CGFloat maxRadius = 56.0;

    if (dist > maxRadius) {
        dx = dx * (maxRadius / dist);
        dy = dy * (maxRadius / dist);
    }
    self.knobCircle.center = CGPointMake(self.anchorPoint.x + dx, self.anchorPoint.y + dy);

    // Deadzone + 8-way directional sectors (22.5 deg half-width for crisp diagonals)
    uint16_t bits = 0;
    if (dist >= 10.0) {
        CGFloat angle = atan2(dy, dx); // -pi .. pi (0 = right, pi/2 = down)
        CGFloat deg = angle * 180.0 / M_PI;
        if (deg < 0) deg += 360.0;

        if (deg >= 337.5 || deg < 22.5) {
            bits = kBtnRight;
        } else if (deg < 67.5) {
            bits = kBtnRight | kBtnDown;
        } else if (deg < 112.5) {
            bits = kBtnDown;
        } else if (deg < 157.5) {
            bits = kBtnLeft | kBtnDown;
        } else if (deg < 202.5) {
            bits = kBtnLeft;
        } else if (deg < 247.5) {
            bits = kBtnLeft | kBtnUp;
        } else if (deg < 292.5) {
            bits = kBtnUp;
        } else {
            bits = kBtnRight | kBtnUp;
        }
    }
    g_StickBits.store(bits, std::memory_order_relaxed);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.activeTouch) {
        self.activeTouch = [touches anyObject];
        CGPoint pt = [self.activeTouch locationInView:self];
        // Float anchor to where thumb lands for natural bullet-hell micro-dodging
        self.anchorPoint = pt;
        self.baseCircle.center = pt;
        self.knobCircle.center = pt;
        self.baseCircle.alpha = 1.0;
        [self updateWithPoint:pt];
    }
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.activeTouch && [touches containsObject:self.activeTouch]) {
        [self updateWithPoint:[self.activeTouch locationInView:self]];
    }
}

- (void)resetStick {
    self.activeTouch = nil;
    g_StickBits.store(0, std::memory_order_relaxed);
    CGPoint center = CGPointMake(self.bounds.size.width * 0.5, self.bounds.size.height * 0.5);
    self.anchorPoint = center;
    self.baseCircle.center = center;
    self.knobCircle.center = center;
    self.baseCircle.alpha = 0.75;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.activeTouch && [touches containsObject:self.activeTouch]) {
        [self resetStick];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.activeTouch && [touches containsObject:self.activeTouch]) {
        [self resetStick];
    }
}

@end

@interface TH06PadButton : UIView
@property (nonatomic, assign) uint16_t buttonMask;
@property (nonatomic, assign) BOOL isToggle;
@property (nonatomic, assign) BOOL toggledOn;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIColor *baseColor;
@property (nonatomic, strong) UIImpactFeedbackGenerator *haptic;
@end

@implementation TH06PadButton

- (instancetype)initWithTitle:(NSString *)title mask:(uint16_t)mask color:(UIColor *)color isToggle:(BOOL)isToggle {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _buttonMask = mask;
        _isToggle = isToggle;
        _baseColor = color;
        _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        self.multipleTouchEnabled = NO;
        self.layer.borderWidth = 1.5;
        self.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.5].CGColor;
        self.backgroundColor = [color colorWithAlphaComponent:0.42];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.text = title;
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.adjustsFontSizeToFitWidth = YES;
        _titleLabel.userInteractionEnabled = NO;
        [self addSubview:_titleLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = MIN(self.bounds.size.width, self.bounds.size.height) * 0.5;
    self.titleLabel.frame = CGRectInset(self.bounds, 4, 2);
}

- (void)setPressedVisual:(BOOL)pressed {
    self.backgroundColor = [self.baseColor colorWithAlphaComponent:(pressed ? 0.85 : 0.42)];
    self.transform = pressed ? CGAffineTransformMakeScale(0.93, 0.93) : CGAffineTransformIdentity;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.haptic impactOccurred];
    if (self.isToggle) {
        self.toggledOn = !self.toggledOn;
        g_AutoShoot.store(self.toggledOn, std::memory_order_relaxed);
        [self setPressedVisual:self.toggledOn];
    } else {
        g_ActionBits.fetch_or(self.buttonMask, std::memory_order_relaxed);
        [self setPressedVisual:YES];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.isToggle) {
        g_ActionBits.fetch_and((uint16_t)~self.buttonMask, std::memory_order_relaxed);
        [self setPressedVisual:NO];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!self.isToggle) {
        g_ActionBits.fetch_and((uint16_t)~self.buttonMask, std::memory_order_relaxed);
        [self setPressedVisual:NO];
    }
}

@end

@interface TH06TouchOverlayView : UIView
@property (nonatomic, strong) TH06StickView *stickView;
@property (nonatomic, strong) TH06PadButton *shootBtn;
@property (nonatomic, strong) TH06PadButton *bombBtn;
@property (nonatomic, strong) TH06PadButton *focusBtn;
@property (nonatomic, strong) TH06PadButton *autoBtn;
@property (nonatomic, strong) TH06PadButton *skipBtn;
@property (nonatomic, strong) TH06PadButton *menuBtn;
@end

@implementation TH06TouchOverlayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.multipleTouchEnabled = YES;

        _stickView = [[TH06StickView alloc] initWithFrame:CGRectZero];
        [self addSubview:_stickView];

        _shootBtn = [[TH06PadButton alloc] initWithTitle:@"SHOT" mask:kBtnShoot
                                                   color:[UIColor colorWithRed:0.86 green:0.18 blue:0.24 alpha:1.0]
                                                isToggle:NO];
        _bombBtn  = [[TH06PadButton alloc] initWithTitle:@"BOMB" mask:kBtnBomb
                                                   color:[UIColor colorWithRed:0.88 green:0.56 blue:0.12 alpha:1.0]
                                                isToggle:NO];
        _focusBtn = [[TH06PadButton alloc] initWithTitle:@"SLOW" mask:kBtnFocus
                                                   color:[UIColor colorWithRed:0.16 green:0.54 blue:0.88 alpha:1.0]
                                                isToggle:NO];
        _autoBtn  = [[TH06PadButton alloc] initWithTitle:@"AUTO" mask:0
                                                   color:[UIColor colorWithRed:0.58 green:0.24 blue:0.78 alpha:1.0]
                                                isToggle:YES];
        _skipBtn  = [[TH06PadButton alloc] initWithTitle:@"SKIP" mask:kBtnSkip
                                                   color:[UIColor colorWithWhite:0.35 alpha:1.0]
                                                isToggle:NO];
        _menuBtn  = [[TH06PadButton alloc] initWithTitle:@"MENU" mask:kBtnMenu
                                                   color:[UIColor colorWithWhite:0.28 alpha:1.0]
                                                isToggle:NO];

        [self addSubview:_shootBtn];
        [self addSubview:_bombBtn];
        [self addSubview:_focusBtn];
        [self addSubview:_autoBtn];
        [self addSubview:_skipBtn];
        [self addSubview:_menuBtn];
    }
    return self;
}

// Pass touches outside controls through to SDL
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return (hit == self) ? nil : hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    UIEdgeInsets safe = UIEdgeInsetsZero;
    if (@available(iOS 11.0, *)) {
        safe = self.safeAreaInsets;
    }

    BOOL isPortrait = (h >= w);
    if (isPortrait) {
        // Top 4:3 is the Touhou 6 game viewport; bottom area is dedicated touch deck
        CGFloat gameBottom = safe.top + (w * 0.75);
        CGFloat deckTop = gameBottom + 8.0;
        CGFloat deckHeight = MAX(180.0, h - safe.bottom - deckTop);

        // Top utility strip right under the 4:3 screen
        CGFloat utilY = deckTop + 4.0;
        self.menuBtn.frame = CGRectMake(14.0, utilY, 58.0, 30.0);
        self.skipBtn.frame = CGRectMake(80.0, utilY, 58.0, 30.0);
        self.autoBtn.frame = CGRectMake(w - 72.0, utilY, 58.0, 30.0);

        CGFloat padTop = utilY + 38.0;
        CGFloat padHeight = MAX(140.0, (deckTop + deckHeight) - padTop - 8.0);

        // Left half: generous floating stick zone
        self.stickView.frame = CGRectMake(8.0, padTop, w * 0.48, padHeight);

        // Right half: ergonomic diamond/cluster (SHOT large, BOMB & SLOW easy thumb reach)
        CGFloat rx = w * 0.52;
        CGFloat rw = w * 0.46;
        CGFloat cy = padTop + padHeight * 0.52;

        CGFloat shootSize = 72.0;
        CGFloat secSize = 60.0;

        self.shootBtn.frame = CGRectMake(rx + rw - shootSize - 8.0, cy - shootSize * 0.5, shootSize, shootSize);
        self.bombBtn.frame  = CGRectMake(rx + 6.0, cy - secSize - 4.0, secSize, secSize);
        self.focusBtn.frame = CGRectMake(rx + 6.0, cy + 8.0, secSize, secSize);
    } else {
        // Landscape: 4:3 game centered, controls on left and right margins
        CGFloat leftX = safe.left + 8.0;
        CGFloat rightEdge = w - safe.right - 8.0;

        self.menuBtn.frame = CGRectMake(leftX, safe.top + 8.0, 56.0, 28.0);
        self.skipBtn.frame = CGRectMake(leftX + 62.0, safe.top + 8.0, 56.0, 28.0);
        self.autoBtn.frame = CGRectMake(rightEdge - 56.0, safe.top + 8.0, 56.0, 28.0);

        CGFloat stickSize = MIN(170.0, h * 0.58);
        self.stickView.frame = CGRectMake(leftX, h - safe.bottom - stickSize - 10.0, stickSize, stickSize);

        CGFloat shootSize = 66.0;
        CGFloat secSize = 54.0;
        CGFloat bottomY = h - safe.bottom - 14.0;

        self.shootBtn.frame = CGRectMake(rightEdge - shootSize, bottomY - shootSize, shootSize, shootSize);
        self.bombBtn.frame  = CGRectMake(rightEdge - shootSize - secSize - 10.0, bottomY - secSize - 4.0, secSize, secSize);
        self.focusBtn.frame = CGRectMake(rightEdge - secSize - 4.0, bottomY - shootSize - secSize - 12.0, secSize, secSize);
    }
}

@end

static TH06TouchOverlayView *g_OverlayView = nil;

extern "C" int TH06_InitIOS(void) {
    @autoreleasepool {
        // 1. Keep screen awake while playing
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIApplication sharedApplication].idleTimerDisabled = YES;
        });

        // 2. Configure audio session so game audio plays cleanly
        AVAudioSession *session = [AVAudioSession sharedInstance];
        [session setCategory:AVAudioSessionCategoryPlayback error:nil];
        [session setActive:YES error:nil];

        // 3. Switch working directory to app's writable Documents folder
        NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
        NSString *docsDir = paths.firstObject;
        if (docsDir) {
            NSFileManager *fm = [NSFileManager defaultManager];
            [fm createDirectoryAtPath:docsDir withIntermediateDirectories:YES attributes:nil error:nil];
            chdir(docsDir.UTF8String);

            // Copy bundled fallback font if not already present in Documents
            NSString *bundledFont = [[NSBundle mainBundle] pathForResource:@"NotoSans-Regular" ofType:@"ttf"];
            if (bundledFont) {
                NSString *dstFont = [docsDir stringByAppendingPathComponent:@"NotoSans-Regular.ttf"];
                if (![fm fileExistsAtPath:dstFont]) {
                    [fm copyItemAtPath:bundledFont toPath:dstFont error:nil];
                }
            }

            // Check if any Touhou 6 .DAT archive exists in Documents
            NSArray<NSString *> *contents = [fm contentsOfDirectoryAtPath:docsDir error:nil];
            BOOL hasDat = NO;
            for (NSString *name in contents) {
                if ([[name.pathExtension lowercaseString] isEqualToString:@"dat"]) {
                    hasDat = YES;
                    break;
                }
            }
            if (!hasDat) {
                SDL_ShowSimpleMessageBox(
                    SDL_MESSAGEBOX_INFORMATION,
                    "Touhou 6 (EoSD) - Thieu file game / Missing Data",
                    "Hay chep cac file du lieu Touhou 6 (v1.02h) vao:\n"
                    "Tep (Files) -> Tren iPhone -> Touhou 6\n\n"
                    "Cac file can thiet:\n"
                    "- 紅魔郷CM.DAT, ED.DAT, IN.DAT, MD.DAT, ST.DAT, TL.DAT\n"
                    "- Thu muc bgm/ (nhac WAV)\n"
                    "- (Tuy chon) msgothic.ttc\n\n"
                    "Copy your Touhou 6 v1.02h .DAT files & bgm/ folder into\n"
                    "Files -> On My iPhone -> Touhou 6, then relaunch.",
                    NULL
                );
                return 0;
            }
        }
        return 1;
    }
}

extern "C" void TH06_AttachTouchOverlay(SDL_Window *window) {
    if (!window) return;
    SDL_SysWMinfo wmInfo;
    SDL_VERSION(&wmInfo.version);
    if (!SDL_GetWindowWMInfo(window, &wmInfo)) {
        return;
    }
    UIWindow *uiWindow = wmInfo.info.uikit.window;
    if (!uiWindow) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *hostView = uiWindow.rootViewController.view ?: uiWindow;
        if (g_OverlayView) {
            [g_OverlayView removeFromSuperview];
        }
        g_OverlayView = [[TH06TouchOverlayView alloc] initWithFrame:hostView.bounds];
        [hostView addSubview:g_OverlayView];
        [g_OverlayView setNeedsLayout];
    });
}

extern "C" void TH06_UpdateTouchOverlayLayout(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_OverlayView && g_OverlayView.superview) {
            g_OverlayView.frame = g_OverlayView.superview.bounds;
            [g_OverlayView setNeedsLayout];
        }
    });
}

extern "C" uint16_t TH06_GetTouchButtons(void) {
    uint16_t bits = g_StickBits.load(std::memory_order_relaxed) |
                    g_ActionBits.load(std::memory_order_relaxed);
    if (g_AutoShoot.load(std::memory_order_relaxed)) {
        bits |= kBtnShoot;
    }
    return bits;
}

extern "C" int TH06_GetTopSafeInsetPixels(void) {
    __block int insetPx = 0;
    auto compute = ^{
        CGFloat scale = [UIScreen mainScreen].scale;
        CGFloat topPt = 20.0;
        if (@available(iOS 11.0, *)) {
            UIWindow *win = g_OverlayView.window ?: [UIApplication sharedApplication].keyWindow;
            if (win) {
                topPt = win.safeAreaInsets.top;
            }
        }
        insetPx = (int)llround(topPt * scale);
    };
    if ([NSThread isMainThread]) {
        compute();
    } else {
        dispatch_sync(dispatch_get_main_queue(), compute);
    }
    return insetPx;
}
