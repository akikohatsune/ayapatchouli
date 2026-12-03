#import "XMediaDownloader.h"
#import <Photos/Photos.h>

@interface XMediaDownloader () <NSURLSessionDownloadDelegate>
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong, nullable) NSURLSessionDownloadTask *activeTask;
@property (nonatomic, assign) BOOL activeTaskIsVideo;
@property (nonatomic, assign) BOOL activeTaskIsGIF;

// Floating HUD views
@property (nonatomic, strong, nullable) UIView *hudView;
@property (nonatomic, strong, nullable) UILabel *hudLabel;
@property (nonatomic, strong, nullable) UIActivityIndicatorView *hudSpinner;
@property (nonatomic, strong, nullable) UIButton *hudCancelButton;
@property (nonatomic, strong, nullable) dispatch_block_t dismissWorkItem;
@end

@implementation XMediaDownloader

+ (instancetype)sharedDownloader {
    static XMediaDownloader *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration defaultSessionConfiguration];
        config.timeoutIntervalForRequest = 30.0;
        config.timeoutIntervalForResource = 300.0;
        config.HTTPAdditionalHeaders = @{
            @"User-Agent": @"Mozilla/5.0 (iPhone; CPU iPhone OS 15_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        };
        _session = [NSURLSession sessionWithConfiguration:config delegate:self delegateQueue:nil];
    }
    return self;
}

#pragma mark - Public API

- (void)downloadImageFromURLString:(NSString *)urlString {
    [self xmm_startDownloadWithURLString:urlString isVideo:NO isGIF:NO];
}

- (void)downloadVideoFromURLString:(NSString *)urlString isGIF:(BOOL)isGIF {
    [self xmm_startDownloadWithURLString:urlString isVideo:YES isGIF:isGIF];
}

- (void)saveImageToPhotos:(UIImage *)image {
    if (!image) {
        [self showToast:@"Không có ảnh để lưu" isError:YES];
        return;
    }

    [self xmm_ensurePhotoLibraryPermission:^(BOOL granted) {
        if (!granted) {
            [self showToast:@"Chưa cấp quyền lưu vào Ảnh" isError:YES];
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:image];
        } completionHandler:^(BOOL success, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (success) {
                    [self xmm_hapticSuccess:YES];
                    [self showToast:@"Đã lưu ảnh vào Thư viện" isError:NO];
                } else {
                    [self xmm_hapticSuccess:NO];
                    [self showToast:@"Lỗi lưu ảnh" isError:YES];
                }
            });
        }];
    }];
}

#pragma mark - Download Logic

- (void)xmm_startDownloadWithURLString:(NSString *)urlString isVideo:(BOOL)isVideo isGIF:(BOOL)isGIF {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        [self showToast:@"Link media không hợp lệ" isError:YES];
        return;
    }

    [self xmm_ensurePhotoLibraryPermission:^(BOOL granted) {
        if (!granted) {
            [self showToast:@"Hãy cấp quyền Ảnh cho X trong Cài đặt" isError:YES];
            return;
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.activeTask) {
                [self.activeTask cancel];
                self.activeTask = nil;
            }

            self.activeTaskIsVideo = isVideo;
            self.activeTaskIsGIF = isGIF;

            NSString *label = isVideo ? (isGIF ? @"Đang tải GIF..." : @"Đang tải video...") : @"Đang tải ảnh...";
            [self xmm_showProgressHUD:label];

            self.activeTask = [self.session downloadTaskWithURL:url];
            [self.activeTask resume];
        });
    }];
}

- (void)xmm_cancelActiveDownload {
    if (self.activeTask) {
        [self.activeTask cancel];
        self.activeTask = nil;
    }
    [self showToast:@"Đã huỷ tải xuống" isError:NO];
}

#pragma mark - NSURLSessionDownloadDelegate

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
      didWriteData:(int64_t)bytesWritten
 totalBytesWritten:(int64_t)totalBytesWritten
totalBytesExpectedToWrite:(int64_t)totalBytesExpectedToWrite {
    if (downloadTask != self.activeTask) return;

    if (totalBytesExpectedToWrite > 0) {
        NSInteger percent = (NSInteger)((double)totalBytesWritten / (double)totalBytesExpectedToWrite * 100.0);
        if (percent > 100) percent = 100;
        NSString *prefix = self.activeTaskIsVideo ? (self.activeTaskIsGIF ? @"Đang tải GIF" : @"Đang tải video") : @"Đang tải ảnh";
        NSString *text = [NSString stringWithFormat:@"%@… %ld%%", prefix, (long)percent];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.hudLabel.text = text;
        });
    }
}

- (void)URLSession:(NSURLSession *)session
      downloadTask:(NSURLSessionDownloadTask *)downloadTask
didFinishDownloadingToURL:(NSURL *)location {
    if (downloadTask != self.activeTask) return;

    if ([downloadTask.response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger statusCode = ((NSHTTPURLResponse *)downloadTask.response).statusCode;
        if (statusCode < 200 || statusCode >= 300) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeTask = nil;
                [self xmm_hapticSuccess:NO];
                [self showToast:[NSString stringWithFormat:@"Lỗi máy chủ (HTTP %ld)", (long)statusCode] isError:YES];
            });
            return;
        }
    }

    BOOL isVideo = self.activeTaskIsVideo;
    BOOL isGIF = self.activeTaskIsGIF;

    if (isVideo) {
        // PHAssetChangeRequest requires a recognized video extension (.mp4)
        NSString *tempFilename = [NSString stringWithFormat:@"xmm_%@.mp4", [NSUUID UUID].UUIDString];
        NSURL *destURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:tempFilename]];

        NSError *moveError = nil;
        [[NSFileManager defaultManager] removeItemAtURL:destURL error:nil];
        BOOL copied = [[NSFileManager defaultManager] copyItemAtURL:location toURL:destURL error:&moveError];

        if (!copied) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeTask = nil;
                [self xmm_hapticSuccess:NO];
                [self showToast:@"Lỗi xử lý tệp video" isError:YES];
            });
            return;
        }

        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromVideoAtFileURL:destURL];
        } completionHandler:^(BOOL success, NSError * _Nullable error) {
            [[NSFileManager defaultManager] removeItemAtURL:destURL error:nil];
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeTask = nil;
                if (success) {
                    [self xmm_hapticSuccess:YES];
                    [self showToast:(isGIF ? @"Đã lưu GIF vào Ảnh" : @"Đã lưu video vào Ảnh") isError:NO];
                } else {
                    [self xmm_hapticSuccess:NO];
                    [self showToast:@"Không thể lưu video vào Ảnh" isError:YES];
                }
            });
        }];
    } else {
        NSData *imageData = [NSData dataWithContentsOfURL:location];
        if (imageData.length == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeTask = nil;
                [self xmm_hapticSuccess:NO];
                [self showToast:@"Dữ liệu ảnh trống" isError:YES];
            });
            return;
        }

        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            PHAssetCreationRequest *req = [PHAssetCreationRequest creationRequestForAsset];
            [req addResourceWithType:PHAssetResourceTypePhoto data:imageData options:nil];
        } completionHandler:^(BOOL success, NSError * _Nullable error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                self.activeTask = nil;
                if (success) {
                    [self xmm_hapticSuccess:YES];
                    [self showToast:@"Đã lưu ảnh vào Ảnh" isError:NO];
                } else {
                    [self xmm_hapticSuccess:NO];
                    [self showToast:@"Không thể lưu ảnh vào Ảnh" isError:YES];
                }
            });
        }];
    }
}

- (void)URLSession:(NSURLSession *)session
              task:(NSURLSessionTask *)task
didCompleteWithError:(nullable NSError *)error {
    if (task != self.activeTask || !error) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        self.activeTask = nil;
        if (error.code == NSURLErrorCancelled) {
            return;
        }
        [self xmm_hapticSuccess:NO];
        [self showToast:@"Tải xuống thất bại" isError:YES];
    });
}

#pragma mark - Photos Permission

- (void)xmm_ensurePhotoLibraryPermission:(void (^)(BOOL granted))completion {
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelAddOnly];
    if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
        completion(YES);
        return;
    }

    if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly handler:^(PHAuthorizationStatus newStatus) {
            BOOL ok = (newStatus == PHAuthorizationStatusAuthorized || newStatus == PHAuthorizationStatusLimited);
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(ok);
            });
        }];
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        completion(NO);
    });
}

#pragma mark - Floating HUD / Toast UI

- (nullable UIWindow *)xmm_activeKeyWindow {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive &&
            [scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *window in ws.windows) {
                if (window.isKeyWindow) return window;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
    return nil;
}

- (void)xmm_ensureHUDInWindow:(UIWindow *)window {
    if (!self.hudView) {
        UIView *container = [[UIView alloc] init];
        container.translatesAutoresizingMaskIntoConstraints = NO;
        container.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.9];
        container.layer.cornerRadius = 20.0;
        container.layer.borderWidth = 0.5;
        container.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
        container.layer.shadowColor = [UIColor blackColor].CGColor;
        container.layer.shadowOpacity = 0.35;
        container.layer.shadowRadius = 10.0;
        container.layer.shadowOffset = CGSizeMake(0, 4);

        UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spinner.color = [UIColor whiteColor];
        spinner.translatesAutoresizingMaskIntoConstraints = NO;

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
        label.numberOfLines = 1;

        UIButton *cancelBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        cancelBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [cancelBtn setTitle:@"Huỷ" forState:UIControlStateNormal];
        [cancelBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        cancelBtn.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
        [cancelBtn addTarget:self action:@selector(xmm_cancelActiveDownload) forControlEvents:UIControlEventTouchUpInside];

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[spinner, label, cancelBtn]];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.axis = UILayoutConstraintAxisHorizontal;
        stack.alignment = UIStackViewAlignmentCenter;
        stack.spacing = 10.0;

        [container addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:container.topAnchor constant:10.0],
            [stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor constant:-10.0],
            [stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:16.0],
            [stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-16.0]
        ]];

        self.hudView = container;
        self.hudSpinner = spinner;
        self.hudLabel = label;
        self.hudCancelButton = cancelBtn;
    }

    if (self.hudView.superview != window) {
        [self.hudView removeFromSuperview];
        [window addSubview:self.hudView];
        [NSLayoutConstraint activateConstraints:@[
            [self.hudView.centerXAnchor constraintEqualToAnchor:window.centerXAnchor],
            [self.hudView.topAnchor constraintEqualToAnchor:window.safeAreaLayoutGuide.topAnchor constant:58.0],
            [self.hudView.widthAnchor constraintLessThanOrEqualToAnchor:window.widthAnchor constant:-32.0]
        ]];
    }
    [window bringSubviewToFront:self.hudView];
}

- (void)xmm_showProgressHUD:(NSString *)text {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.dismissWorkItem) {
            dispatch_block_cancel(self.dismissWorkItem);
            self.dismissWorkItem = nil;
        }

        UIWindow *window = [self xmm_activeKeyWindow];
        if (!window) return;

        [self xmm_ensureHUDInWindow:window];
        self.hudSpinner.hidden = NO;
        [self.hudSpinner startAnimating];
        self.hudCancelButton.hidden = NO;
        self.hudLabel.textColor = [UIColor whiteColor];
        self.hudLabel.text = text;

        self.hudView.alpha = 0.0;
        self.hudView.transform = CGAffineTransformMakeTranslation(0, -8);
        [UIView animateWithDuration:0.2 animations:^{
            self.hudView.alpha = 1.0;
            self.hudView.transform = CGAffineTransformIdentity;
        }];
    });
}

- (void)showToast:(NSString *)message isError:(BOOL)isError {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.dismissWorkItem) {
            dispatch_block_cancel(self.dismissWorkItem);
            self.dismissWorkItem = nil;
        }

        UIWindow *window = [self xmm_activeKeyWindow];
        if (!window) return;

        [self xmm_ensureHUDInWindow:window];
        [self.hudSpinner stopAnimating];
        self.hudSpinner.hidden = YES;
        self.hudCancelButton.hidden = YES;
        self.hudLabel.textColor = isError ? [UIColor systemRedColor] : [UIColor whiteColor];
        self.hudLabel.text = isError ? [NSString stringWithFormat:@"✕ %@", message] : [NSString stringWithFormat:@"✓ %@", message];

        [UIView animateWithDuration:0.2 animations:^{
            self.hudView.alpha = 1.0;
            self.hudView.transform = CGAffineTransformIdentity;
        }];

        __weak typeof(self) weakSelf = self;
        dispatch_block_t work = dispatch_block_create(0, ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            [UIView animateWithDuration:0.25 animations:^{
                strongSelf.hudView.alpha = 0.0;
            } completion:^(BOOL finished) {
                if (finished && strongSelf.hudView.alpha == 0.0) {
                    [strongSelf.hudView removeFromSuperview];
                }
            }];
        });
        self.dismissWorkItem = work;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), work);
    });
}

- (void)xmm_hapticSuccess:(BOOL)success {
    UINotificationFeedbackGenerator *gen = [[UINotificationFeedbackGenerator alloc] init];
    [gen notificationOccurred:success ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeError];
}

@end
