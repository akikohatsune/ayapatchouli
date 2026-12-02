#import <UIKit/UIKit.h>
#import "XMediaExtractor.h"
#import "XMediaDownloader.h"

@interface T1SlideshowViewController : UIViewController
@property (nonatomic, strong) UIButton *xmm_moreButton;
- (void)xmm_setupMoreButton;
- (void)xmm_setMoreButtonHidden:(BOOL)hidden animated:(BOOL)animated;
- (NSArray<UIMenuElement *> *)xmm_buildMenuElements;
@end

%hook T1SlideshowViewController

%property (nonatomic, strong) UIButton *xmm_moreButton;

- (void)viewDidLoad {
    %orig;
    [self xmm_setupMoreButton];
}

- (void)viewDidLayoutSubviews {
    %orig;
    if (self.xmm_moreButton && self.xmm_moreButton.superview == self.view) {
        [self.view bringSubviewToFront:self.xmm_moreButton];
    }
}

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

%new
- (void)xmm_setupMoreButton {
    if (self.xmm_moreButton) return;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    btn.tintColor = [UIColor whiteColor];
    btn.layer.cornerRadius = 18.0;
    btn.layer.borderWidth = 0.5;
    btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.2].CGColor;
    btn.accessibilityLabel = @"Tuỳ chọn tải media";

    UIImageSymbolConfiguration *symConfig = [UIImageSymbolConfiguration configurationWithPointSize:16.0
                                                                                            weight:UIImageSymbolWeightBold];
    UIImage *icon = [UIImage systemImageNamed:@"ellipsis" withConfiguration:symConfig];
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
    [NSLayoutConstraint activateConstraints:@[
        [btn.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:12.0],
        [btn.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-16.0],
        [btn.widthAnchor constraintEqualToConstant:36.0],
        [btn.heightAnchor constraintEqualToConstant:36.0]
    ]];

    self.xmm_moreButton = btn;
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
        return @[unavailable];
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
