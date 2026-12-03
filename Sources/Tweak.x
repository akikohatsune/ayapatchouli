#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "XMediaExtractor.h"
#import "XMediaDownloader.h"

static BOOL XMMIsMediaViewerController(UIViewController *vc) {
    if (!vc) return NO;
    if ([vc isKindOfClass:[UINavigationController class]] ||
        [vc isKindOfClass:[UITabBarController class]] ||
        [vc isKindOfClass:[UIPageViewController class]] ||
        [vc isKindOfClass:[UIAlertController class]]) {
        return NO;
    }

    NSString *clsName = NSStringFromClass([vc class]);
    NSString *lower = clsName.lowercaseString;

    // Exclude internal helper/chrome/transition/sheet/header/container controllers
    if ([lower containsString:@"chrome"] ||
        [lower containsString:@"overlay"] ||
        [lower containsString:@"transition"] ||
        [lower containsString:@"actionsheet"] ||
        [lower containsString:@"repliessheet"] ||
        [lower containsString:@"sheet"] ||
        [lower containsString:@"tray"] ||
        [lower containsString:@"header"] ||
        [lower containsString:@"taggeduser"] ||
        [lower containsString:@"website"] ||
        [lower containsString:@"appstore"] ||
        [lower containsString:@"survey"] ||
        [lower containsString:@"popover"] ||
        [lower containsString:@"preview"] ||
        [lower containsString:@"picker"] ||
        [lower containsString:@"composer"]) {
        return NO;
    }

    // Match X's full-screen photo/GIF/video viewers (Frida-verified on X v12.46.1 + legacy)
    if ([clsName isEqualToString:@"T1ImmersiveFullScreenViewController"] ||
        [clsName isEqualToString:@"T1ImmersiveViewController"] ||
        [lower containsString:@"attachmentviewerviewcontroller"] ||
        [lower containsString:@"slideshow"] ||
        [lower containsString:@"immersive"] ||
        [lower containsString:@"mediaviewer"] ||
        [lower containsString:@"mediabrowser"] ||
        [lower containsString:@"imageviewer"] ||
        [lower containsString:@"photoviewer"] ||
        [lower containsString:@"photobrowser"] ||
        [lower containsString:@"videoviewer"] ||
        [lower containsString:@"videobrowser"] ||
        [lower containsString:@"fullscreenmedia"] ||
        [lower containsString:@"mediagallery"]) {
        return YES;
    }

    return NO;
}

static BOOL XMMHasTopRightControlInView(UIView *rootView) {
    if (!rootView) return NO;
    CGFloat w = rootView.bounds.size.width;
    if (w < 200) return NO;
    CGFloat safeTop = rootView.safeAreaInsets.top;
    CGRect targetZone = CGRectMake(w - 72.0, safeTop, 72.0, 64.0);

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    while (queue.count > 0) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (v.hidden || v.alpha < 0.05 || v.tag == 0x584D4D) continue;

        if ([v isKindOfClass:[UIControl class]]) {
            CGRect frameInRoot = [v convertRect:v.bounds toView:rootView];
            if (!CGRectIsEmpty(frameInRoot) && CGRectIntersectsRect(frameInRoot, targetZone)) {
                return YES;
            }
        }
        if (v.subviews.count > 0) {
            [queue addObjectsFromArray:v.subviews];
        }
    }
    return NO;
}

@interface UIViewController (XMediaMenu)
@property (nonatomic, strong) UIButton *xmm_moreButton;
@property (nonatomic, strong) NSLayoutConstraint *xmm_trailingConstraint;
- (void)xmm_setupMoreButtonIfNeeded;
- (void)xmm_updateButtonPosition;
- (void)xmm_setMoreButtonHidden:(BOOL)hidden animated:(BOOL)animated;
- (NSArray<UIMenuElement *> *)xmm_buildMenuElements;
@end

%hook UIViewController

%property (nonatomic, strong) UIButton *xmm_moreButton;
%property (nonatomic, strong) NSLayoutConstraint *xmm_trailingConstraint;

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    if (XMMIsMediaViewerController(self)) {
        [self xmm_setupMoreButtonIfNeeded];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (XMMIsMediaViewerController(self)) {
        [self xmm_setupMoreButtonIfNeeded];
        [self xmm_updateButtonPosition];
    }
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (self.xmm_moreButton && self.xmm_moreButton.superview == self.view) {
        [self.view bringSubviewToFront:self.xmm_moreButton];
    }
}

%new
- (void)xmm_setupMoreButtonIfNeeded {
    if (self.xmm_moreButton) {
        if (self.xmm_moreButton.superview != self.view) {
            [self.view addSubview:self.xmm_moreButton];
        }
        [self.view bringSubviewToFront:self.xmm_moreButton];
        return;
    }

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.tag = 0x584D4D;
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.62];
    btn.tintColor = [UIColor whiteColor];
    btn.layer.cornerRadius = 18.0;
    btn.layer.borderWidth = 0.75;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.25].CGColor;
    btn.layer.zPosition = 9999.0;
    btn.accessibilityLabel = @"Tuỳ chọn tải media";

    UIImageSymbolConfiguration *symConfig = [UIImageSymbolConfiguration configurationWithPointSize:16.0
                                                                                            weight:UIImageSymbolWeightSemibold];
    UIImage *icon = [UIImage systemImageNamed:@"list.bullet" withConfiguration:symConfig];
    [btn setImage:icon forState:UIControlStateNormal];

    __weak typeof(self) weakSelf = self;
    UIDeferredMenuElement *dynamicItems = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *elements)) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            completion(@[]);
            return;
        }
        completion([strongSelf xmm_buildMenuElements]);
    }];

    btn.menu = [UIMenu menuWithTitle:@"" children:@[dynamicItems]];
    btn.showsMenuAsPrimaryAction = YES;

    [self.view addSubview:btn];
    NSLayoutConstraint *trailing = [btn.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16.0];
    self.xmm_trailingConstraint = trailing;

    [NSLayoutConstraint activateConstraints:@[
        [btn.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        trailing,
        [btn.widthAnchor constraintEqualToConstant:36.0],
        [btn.heightAnchor constraintEqualToConstant:36.0]
    ]];

    self.xmm_moreButton = btn;
    [self.view bringSubviewToFront:btn];
}

%new
- (void)xmm_updateButtonPosition {
    if (!self.xmm_moreButton || !self.xmm_trailingConstraint) return;
    // Shift left if X already places a button in the top-right corner (e.g., immersive video)
    BOOL hasExisting = XMMHasTopRightControlInView(self.view);
    self.xmm_trailingConstraint.constant = hasExisting ? -64.0 : -16.0;
    [self.view bringSubviewToFront:self.xmm_moreButton];
}

%new
- (void)xmm_setMoreButtonHidden:(BOOL)hidden animated:(BOOL)animated {
    UIButton *btn = self.xmm_moreButton;
    if (!btn) return;

    void (^applyState)(void) = ^{
        btn.alpha = hidden ? 0.0 : 1.0;
    };

    if (!hidden) {
        btn.hidden = NO;
    }

    if (animated) {
        [UIView animateWithDuration:0.2 animations:applyState completion:^(BOOL finished) {
            if (hidden) btn.hidden = YES;
        }];
    } else {
        applyState();
        btn.hidden = hidden;
    }
}

%new
- (NSArray<UIMenuElement *> *)xmm_buildMenuElements {
    XMediaItem *item = [XMediaExtractor extractMediaFromSlideshowController:self];
    NSMutableArray<UIMenuElement *> *elements = [NSMutableArray array];

    if (!item) {
        UIAction *unavailable = [UIAction actionWithTitle:@"Không tìm thấy media"
                                                    image:[UIImage systemImageNamed:@"exclamationmark.triangle"]
                                               identifier:nil
                                                  handler:^(__kindof UIAction *action) {}];
        unavailable.attributes = UIMenuElementAttributesDisabled;

        __weak typeof(self) weakSelf = self;
        UIAction *copyDebug = [UIAction actionWithTitle:@"Sao chép thông tin debug"
                                                  image:[UIImage systemImageNamed:@"ladybug"]
                                             identifier:nil
                                                handler:^(__kindof UIAction *action) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            if (strongSelf) {
                [parts addObject:[NSString stringWithFormat:@"VC=%@", NSStringFromClass([strongSelf class])]];
                for (UIViewController *child in strongSelf.childViewControllers) {
                    [parts addObject:[NSString stringWithFormat:@"Child=%@", NSStringFromClass([child class])]];
                }
            }
            [UIPasteboard generalPasteboard].string = [parts componentsJoinedByString:@" | "];
            [[XMediaDownloader sharedDownloader] showToast:@"Đã sao chép debug info" isError:NO];
        }];
        return @[unavailable, copyDebug];
    }

    if (item.type == XMediaTypePhoto) {
        if (item.bestURLString.length > 0) {
            NSString *photoURL = item.bestURLString;
            UIAction *downloadPhoto = [UIAction actionWithTitle:@"Tải ảnh (Chất lượng gốc)"
                                                          image:[UIImage systemImageNamed:@"arrow.down.circle"]
                                                     identifier:nil
                                                        handler:^(__kindof UIAction *action) {
                [[XMediaDownloader sharedDownloader] downloadImageFromURLString:photoURL];
            }];
            [elements addObject:downloadPhoto];

            UIAction *copyLink = [UIAction actionWithTitle:@"Sao chép link ảnh"
                                                     image:[UIImage systemImageNamed:@"doc.on.doc"]
                                                identifier:nil
                                                   handler:^(__kindof UIAction *action) {
                [UIPasteboard generalPasteboard].string = photoURL;
                [[XMediaDownloader sharedDownloader] showToast:@"Đã sao chép link ảnh" isError:NO];
            }];
            [elements addObject:copyLink];
        } else if (item.fallbackImage) {
            UIImage *img = item.fallbackImage;
            UIAction *saveFallback = [UIAction actionWithTitle:@"Lưu ảnh vào Thư viện"
                                                         image:[UIImage systemImageNamed:@"arrow.down.circle"]
                                                    identifier:nil
                                                       handler:^(__kindof UIAction *action) {
                [[XMediaDownloader sharedDownloader] saveImageToPhotos:img];
            }];
            [elements addObject:saveFallback];
        }
    } else if (item.type == XMediaTypeGIF) {
        NSString *gifURL = item.bestURLString;
        if (gifURL.length > 0) {
            UIAction *downloadGIF = [UIAction actionWithTitle:@"Tải GIF (Lưu dạng Video)"
                                                        image:[UIImage systemImageNamed:@"arrow.down.circle"]
                                                   identifier:nil
                                                      handler:^(__kindof UIAction *action) {
                [[XMediaDownloader sharedDownloader] downloadVideoFromURLString:gifURL isGIF:YES];
            }];
            [elements addObject:downloadGIF];

            UIAction *copyLink = [UIAction actionWithTitle:@"Sao chép link GIF"
                                                     image:[UIImage systemImageNamed:@"doc.on.doc"]
                                                identifier:nil
                                                   handler:^(__kindof UIAction *action) {
                [UIPasteboard generalPasteboard].string = gifURL;
                [[XMediaDownloader sharedDownloader] showToast:@"Đã sao chép link GIF" isError:NO];
            }];
            [elements addObject:copyLink];
        }
    } else if (item.type == XMediaTypeVideo) {
        NSString *bestURL = item.bestURLString;
        if (bestURL.length > 0) {
            UIAction *downloadBest = [UIAction actionWithTitle:@"Tải video (Chất lượng cao nhất)"
                                                         image:[UIImage systemImageNamed:@"arrow.down.circle"]
                                                    identifier:nil
                                                       handler:^(__kindof UIAction *action) {
                [[XMediaDownloader sharedDownloader] downloadVideoFromURLString:bestURL isGIF:NO];
            }];
            [elements addObject:downloadBest];
        }

        if (item.variants.count > 1) {
            NSMutableArray<UIAction *> *qualityActions = [NSMutableArray array];
            for (XMediaVariant *variant in item.variants) {
                NSString *vURL = variant.urlString;
                UIAction *qAction = [UIAction actionWithTitle:variant.displayTitle
                                                        image:[UIImage systemImageNamed:@"film"]
                                                   identifier:nil
                                                      handler:^(__kindof UIAction *action) {
                    [[XMediaDownloader sharedDownloader] downloadVideoFromURLString:vURL isGIF:NO];
                }];
                [qualityActions addObject:qAction];
            }
            UIMenu *qualityMenu = [UIMenu menuWithTitle:@"Chọn độ phân giải"
                                                  image:[UIImage systemImageNamed:@"slider.horizontal.3"]
                                             identifier:nil
                                                options:0
                                               children:qualityActions];
            [elements addObject:qualityMenu];
        }

        if (bestURL.length > 0) {
            UIAction *copyLink = [UIAction actionWithTitle:@"Sao chép link video"
                                                     image:[UIImage systemImageNamed:@"doc.on.doc"]
                                                identifier:nil
                                                   handler:^(__kindof UIAction *action) {
                [UIPasteboard generalPasteboard].string = bestURL;
                [[XMediaDownloader sharedDownloader] showToast:@"Đã sao chép link video" isError:NO];
            }];
            [elements addObject:copyLink];
        }
    }

    return elements;
}

%end

// Sync chrome fade on classic T1SlideshowViewController if present
@interface T1SlideshowViewController : UIViewController
@end

%hook T1SlideshowViewController

- (void)_t1_setChromeHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig;
    [self xmm_setMoreButtonHidden:hidden animated:animated];
}

- (void)setChromeHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig;
    [self xmm_setMoreButtonHidden:hidden animated:animated];
}

- (void)setControlsHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig;
    [self xmm_setMoreButtonHidden:hidden animated:animated];
}

%end

// Cache video MP4 variants from GraphQL/API JSON on a background queue
// so HLS (.m3u8) Immersive Video players still offer full MP4 resolution downloads.
static dispatch_queue_t XMMJSONIngestQueue(void) {
    static dispatch_queue_t q = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        q = dispatch_queue_create("com.ayapatchouli.xmediamenu.json", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

%hook NSJSONSerialization

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    id result = %orig;
    if (result && data.length >= 256 &&
        ([result isKindOfClass:[NSDictionary class]] || [result isKindOfClass:[NSArray class]])) {
        dispatch_async(XMMJSONIngestQueue(), ^{
            @try {
                [XMediaExtractor ingestJSONObject:result];
            } @catch (__unused NSException *e) {
            }
        });
    }
    return result;
}

%end
