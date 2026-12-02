#import "XMediaExtractor.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

@implementation XMediaVariant

- (NSString *)displayTitle {
    NSString *resolution = [self xmm_parseResolutionFromURL:self.urlString];
    NSString *bitrateStr = nil;
    if (self.bitrate > 0) {
        if (self.bitrate >= 1000000) {
            bitrateStr = [NSString stringWithFormat:@"%.1f Mbps", self.bitrate / 1000000.0];
        } else {
            bitrateStr = [NSString stringWithFormat:@"%ld kbps", (long)(self.bitrate / 1000)];
        }
    }

    if (resolution && bitrateStr) {
        return [NSString stringWithFormat:@"%@ (%@)", resolution, bitrateStr];
    } else if (resolution) {
        return resolution;
    } else if (bitrateStr) {
        return [NSString stringWithFormat:@"MP4 (%@)", bitrateStr];
    }
    return @"MP4";
}

- (nullable NSString *)xmm_parseResolutionFromURL:(NSString *)urlString {
    if (urlString.length == 0) return nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"/(\\d{2,4})x(\\d{2,4})/"
                                                                           options:0
                                                                             error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:urlString
                                                    options:0
                                                      range:NSMakeRange(0, urlString.length)];
    if (match && match.numberOfRanges >= 3) {
        NSString *w = [urlString substringWithRange:[match rangeAtIndex:1]];
        NSString *h = [urlString substringWithRange:[match rangeAtIndex:2]];
        return [NSString stringWithFormat:@"%@×%@", w, h];
    }
    return nil;
}

@end

@implementation XMediaItem

- (instancetype)init {
    self = [super init];
    if (self) {
        _variants = @[];
    }
    return self;
}

@end

#pragma mark - Safe Runtime Helpers

static id _Nullable XMMValueForKey(id _Nullable obj, NSString *key) {
    if (!obj || key.length == 0) return nil;
    @try {
        return [obj valueForKey:key];
    } @catch (__unused NSException *e) {
        return nil;
    }
}

static id _Nullable XMMFirstValueForKeys(id _Nullable obj, NSArray<NSString *> *keys) {
    if (!obj) return nil;
    for (NSString *key in keys) {
        id val = XMMValueForKey(obj, key);
        if (val) return val;
    }
    return nil;
}

static NSString * _Nullable XMMStringFromValue(id _Nullable val) {
    if ([val isKindOfClass:[NSString class]]) {
        NSString *s = (NSString *)val;
        return s.length > 0 ? s : nil;
    }
    if ([val isKindOfClass:[NSURL class]]) {
        NSString *s = ((NSURL *)val).absoluteString;
        return s.length > 0 ? s : nil;
    }
    return nil;
}

static BOOL XMMIsMediaEntityObject(id _Nullable obj) {
    if (!obj) return NO;
    NSString *clsName = NSStringFromClass([obj class]);
    if ([clsName containsString:@"EntityMedia"] || [clsName containsString:@"MediaEntity"]) {
        return YES;
    }
    if ([obj respondsToSelector:NSSelectorFromString(@"videoInfo")] ||
        [obj respondsToSelector:NSSelectorFromString(@"mediaURL")] ||
        [obj respondsToSelector:NSSelectorFromString(@"mediaURLHttps")]) {
        return YES;
    }
    return NO;
}

static id _Nullable XMMFindMediaEntityDeep(id _Nullable root, NSInteger maxDepth, NSHashTable *visited) {
    if (!root || maxDepth < 0) return nil;
    if ([visited containsObject:root]) return nil;
    [visited addObject:root];

    if (XMMIsMediaEntityObject(root)) {
        return root;
    }

    // Handle arrays/sets (e.g., mediaEntities, slides)
    if ([root isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)root;
        NSUInteger limit = MIN(arr.count, (NSUInteger)6);
        for (NSUInteger i = 0; i < limit; i++) {
            id found = XMMFindMediaEntityDeep(arr[i], maxDepth - 1, visited);
            if (found) return found;
        }
        return nil;
    }

    // Skip Foundation value types & system UI primitives
    if ([root isKindOfClass:[NSString class]] ||
        [root isKindOfClass:[NSNumber class]] ||
        [root isKindOfClass:[NSData class]] ||
        [root isKindOfClass:[NSURL class]] ||
        [root isKindOfClass:[UIColor class]] ||
        [root isKindOfClass:[UIFont class]] ||
        [root isKindOfClass:[UIImage class]]) {
        return nil;
    }

    if (maxDepth == 0) return nil;

    // 1. Check common high-signal property keys first
    NSArray<NSString *> *priorityKeys = @[
        @"currentSlide", @"activeSlide", @"mediaEntity", @"currentMediaEntity",
        @"media", @"entity", @"mediaAsset", @"viewModel", @"statusViewModel",
        @"status", @"currentStatus", @"tweet", @"mediaEntities", @"entities",
        @"slides", @"slideViewModels", @"content", @"item", @"currentItem"
    ];
    for (NSString *key in priorityKeys) {
        id val = XMMValueForKey(root, key);
        if (val) {
            id found = XMMFindMediaEntityDeep(val, maxDepth - 1, visited);
            if (found) return found;
        }
    }

    // 2. Scan ObjC object ivars on Twitter/T1/TFS/Swift classes
    NSString *clsName = NSStringFromClass([root class]);
    BOOL isAppClass = [clsName hasPrefix:@"T1"] ||
                      [clsName hasPrefix:@"TFN"] ||
                      [clsName hasPrefix:@"TFS"] ||
                      [clsName hasPrefix:@"TAV"] ||
                      [clsName hasPrefix:@"_Tt"] ||
                      [clsName containsString:@"Twitter"] ||
                      [clsName containsString:@"Slideshow"] ||
                      [clsName containsString:@"Immersive"];
    if (!isAppClass) return nil;

    Class cls = [root class];
    int classHops = 0;
    while (cls && cls != [NSObject class] && cls != [UIView class] && cls != [UIViewController class] && classHops < 3) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            const char *typeEnc = ivar_getTypeEncoding(ivars[i]);
            if (!typeEnc || typeEnc[0] != '@') continue;
            const char *name = ivar_getName(ivars[i]);
            if (!name) continue;
            NSString *ivarName = [NSString stringWithUTF8String:name];
            // Only traverse promising ivars to stay fast
            NSString *lower = ivarName.lowercaseString;
            if ([lower containsString:@"media"] ||
                [lower containsString:@"slide"] ||
                [lower containsString:@"status"] ||
                [lower containsString:@"entity"] ||
                [lower containsString:@"viewmodel"] ||
                [lower containsString:@"video"] ||
                [lower containsString:@"item"] ||
                [lower containsString:@"asset"] ||
                [lower containsString:@"tweet"]) {
                id val = object_getIvar(root, ivars[i]);
                if (val) {
                    id found = XMMFindMediaEntityDeep(val, maxDepth - 1, visited);
                    if (found) {
                        free(ivars);
                        return found;
                    }
                }
            }
        }
        if (ivars) free(ivars);
        cls = class_getSuperclass(cls);
        classHops++;
    }

    return nil;
}

@implementation XMediaExtractor

+ (NSString *)originalQualityImageURLString:(NSString *)urlString {
    if (urlString.length == 0) return urlString;

    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    if (!components) return urlString;

    if (![components.host containsString:@"twimg.com"]) {
        return urlString;
    }

    NSMutableArray<NSURLQueryItem *> *items = [components.queryItems mutableCopy] ?: [NSMutableArray array];
    BOOL hasName = NO;
    for (NSUInteger i = 0; i < items.count; i++) {
        if ([items[i].name isEqualToString:@"name"]) {
            items[i] = [NSURLQueryItem queryItemWithName:@"name" value:@"orig"];
            hasName = YES;
            break;
        }
    }
    if (!hasName) {
        [items addObject:[NSURLQueryItem queryItemWithName:@"name" value:@"orig"]];
    }
    components.queryItems = items;
    return components.URL.absoluteString ?: urlString;
}

+ (nullable XMediaItem *)extractMediaFromSlideshowController:(UIViewController *)slideshowVC {
    if (!slideshowVC) return nil;

    // 1. Direct slide lookup (T1SlideshowViewController)
    id currentSlide = XMMFirstValueForKeys(slideshowVC, @[
        @"currentSlide",
        @"activeSlide",
        @"selectedSlide"
    ]);

    if (!currentSlide) {
        NSArray *slides = XMMFirstValueForKeys(slideshowVC, @[@"slides", @"slideViewModels"]);
        NSNumber *idxNum = XMMFirstValueForKeys(slideshowVC, @[@"currentSlideIndex", @"selectedSlideIndex", @"currentIndex"]);
        if ([slides isKindOfClass:[NSArray class]] && idxNum) {
            NSInteger idx = idxNum.integerValue;
            if (idx >= 0 && idx < (NSInteger)slides.count) {
                currentSlide = slides[idx];
            }
        }
    }

    if (currentSlide) {
        NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        id entity = XMMFindMediaEntityDeep(currentSlide, 3, visited);
        XMediaItem *item = [self xmm_parseMediaEntity:entity slide:currentSlide];
        if (item && (item.bestURLString.length > 0 || item.variants.count > 0)) {
            return item;
        }
    }

    // 2. Check center visible UICollectionViewCell (for X Immersive Video / vertical feed viewers)
    UIView *centerCell = [self xmm_findCenterVisibleCollectionCellInView:slideshowVC.view];
    if (centerCell) {
        NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        id entity = XMMFindMediaEntityDeep(centerCell, 4, visited);
        XMediaItem *item = [self xmm_parseMediaEntity:entity slide:centerCell];
        if (item && (item.bestURLString.length > 0 || item.variants.count > 0)) {
            return item;
        }
    }

    // 3. Deep scan slideshowVC and its child view controllers
    NSMutableArray<UIViewController *> *vcsToScan = [NSMutableArray arrayWithObject:slideshowVC];
    if (slideshowVC.childViewControllers.count > 0) {
        [vcsToScan addObjectsFromArray:slideshowVC.childViewControllers];
    }

    for (UIViewController *vc in vcsToScan) {
        NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        id entity = XMMFindMediaEntityDeep(vc, 4, visited);
        XMediaItem *item = [self xmm_parseMediaEntity:entity slide:currentSlide];
        if (item && (item.bestURLString.length > 0 || item.variants.count > 0)) {
            return item;
        }
    }

    // 4. Fallback: inspect view hierarchy for active AVPlayer or largest UIImageView
    return [self xmm_fallbackExtractFromView:slideshowVC.view];
}

+ (nullable UIView *)xmm_findCenterVisibleCollectionCellInView:(UIView *)rootView {
    if (!rootView) return nil;
    CGPoint rootCenter = CGPointMake(CGRectGetMidX(rootView.bounds), CGRectGetMidY(rootView.bounds));

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if (view.hidden || view.alpha < 0.01) continue;

        if ([view isKindOfClass:[UICollectionView class]]) {
            UICollectionView *cv = (UICollectionView *)view;
            CGPoint ptInCV = [cv convertPoint:rootCenter fromView:rootView];
            NSIndexPath *idxPath = [cv indexPathForItemAtPoint:ptInCV];
            if (idxPath) {
                UICollectionViewCell *cell = [cv cellForItemAtIndexPath:idxPath];
                if (cell) return cell;
            }
            if (cv.visibleCells.count == 1) {
                return cv.visibleCells.firstObject;
            }
        }

        if (view.subviews.count > 0) {
            [queue addObjectsFromArray:view.subviews];
        }
    }
    return nil;
}

+ (nullable XMediaItem *)xmm_parseMediaEntity:(id _Nullable)mediaEntity slide:(id _Nullable)slide {
    if (!mediaEntity && !slide) return nil;

    XMediaItem *item = [[XMediaItem alloc] init];

    id videoInfo = XMMFirstValueForKeys(mediaEntity, @[@"videoInfo", @"mediaVideoInfo"]);
    NSArray *rawVariants = XMMFirstValueForKeys(videoInfo, @[@"variants", @"videoVariants"]);

    if ([rawVariants isKindOfClass:[NSArray class]] && rawVariants.count > 0) {
        NSMutableArray<XMediaVariant *> *mp4Variants = [NSMutableArray array];
        BOOL looksLikeGIF = NO;

        for (id raw in rawVariants) {
            NSString *urlStr = XMMStringFromValue(XMMFirstValueForKeys(raw, @[@"url", @"URL", @"urlString"]));
            NSString *contentType = XMMStringFromValue(XMMFirstValueForKeys(raw, @[@"contentType", @"mimeType"]));
            NSNumber *bitrateNum = XMMFirstValueForKeys(raw, @[@"bitrate", @"bitRate"]);

            if (urlStr.length == 0) continue;

            if ([urlStr containsString:@"tweet_video"]) {
                looksLikeGIF = YES;
            }

            BOOL isMP4 = [contentType.lowercaseString containsString:@"mp4"] ||
                         [urlStr.lowercaseString containsString:@".mp4"];
            if (!isMP4) continue;

            XMediaVariant *variant = [[XMediaVariant alloc] init];
            variant.urlString = urlStr;
            variant.contentType = contentType ?: @"video/mp4";
            variant.bitrate = bitrateNum ? bitrateNum.integerValue : 0;
            [mp4Variants addObject:variant];
        }

        if (mp4Variants.count > 0) {
            [mp4Variants sortUsingComparator:^NSComparisonResult(XMediaVariant *a, XMediaVariant *b) {
                if (a.bitrate > b.bitrate) return NSOrderedAscending;
                if (a.bitrate < b.bitrate) return NSOrderedDescending;
                return NSOrderedSame;
            }];

            id mediaTypeVal = XMMFirstValueForKeys(mediaEntity, @[@"mediaType", @"type"]);
            if ([mediaTypeVal isKindOfClass:[NSNumber class]]) {
                if ([mediaTypeVal integerValue] == 2) {
                    looksLikeGIF = YES;
                }
            } else if ([mediaTypeVal isKindOfClass:[NSString class]]) {
                if ([[mediaTypeVal lowercaseString] containsString:@"gif"]) {
                    looksLikeGIF = YES;
                }
            }

            item.type = looksLikeGIF ? XMediaTypeGIF : XMediaTypeVideo;
            item.variants = [mp4Variants copy];
            item.bestURLString = mp4Variants.firstObject.urlString;
            return item;
        }
    }

    NSString *photoURL = XMMStringFromValue(XMMFirstValueForKeys(mediaEntity, @[
        @"mediaURL",
        @"mediaURLHttps",
        @"imageURL",
        @"url"
    ]));

    if (photoURL.length == 0) {
        photoURL = XMMStringFromValue(XMMFirstValueForKeys(slide, @[
            @"imageURLString",
            @"imageURL",
            @"mediaURL"
        ]));
    }

    if (photoURL.length > 0) {
        item.type = XMediaTypePhoto;
        item.bestURLString = [self originalQualityImageURLString:photoURL];
        return item;
    }

    id img = XMMFirstValueForKeys(slide, @[@"image", @"displayImage"]);
    if ([img isKindOfClass:[UIImage class]]) {
        item.type = XMediaTypePhoto;
        item.fallbackImage = (UIImage *)img;
        return item;
    }

    return nil;
}

+ (nullable XMediaItem *)xmm_fallbackExtractFromView:(UIView *)rootView {
    if (!rootView) return nil;

    NSString *foundVideoURL = nil;
    UIImage *bestImage = nil;
    CGFloat bestImageArea = 0;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if (view.hidden || view.alpha < 0.01) continue;

        if (!foundVideoURL && [view.layer isKindOfClass:[AVPlayerLayer class]]) {
            AVPlayer *player = ((AVPlayerLayer *)view.layer).player;
            AVAsset *asset = player.currentItem.asset;
            if ([asset isKindOfClass:[AVURLAsset class]]) {
                NSString *urlStr = ((AVURLAsset *)asset).URL.absoluteString;
                if ([urlStr.lowercaseString containsString:@".mp4"]) {
                    foundVideoURL = urlStr;
                }
            }
        }

        if (!foundVideoURL && [view respondsToSelector:@selector(player)]) {
            id player = XMMValueForKey(view, @"player");
            if ([player isKindOfClass:[AVPlayer class]]) {
                AVAsset *asset = ((AVPlayer *)player).currentItem.asset;
                if ([asset isKindOfClass:[AVURLAsset class]]) {
                    NSString *urlStr = ((AVURLAsset *)asset).URL.absoluteString;
                    if ([urlStr.lowercaseString containsString:@".mp4"]) {
                        foundVideoURL = urlStr;
                    }
                }
            }
        }

        if ([view isKindOfClass:[UIImageView class]]) {
            UIImageView *iv = (UIImageView *)view;
            if (iv.image) {
                CGFloat area = iv.bounds.size.width * iv.bounds.size.height;
                if (area > bestImageArea) {
                    bestImageArea = area;
                    bestImage = iv.image;
                }
            }
        }

        if (view.subviews.count > 0) {
            [queue addObjectsFromArray:view.subviews];
        }
    }

    if (foundVideoURL.length > 0) {
        XMediaItem *item = [[XMediaItem alloc] init];
        item.type = [foundVideoURL containsString:@"tweet_video"] ? XMediaTypeGIF : XMediaTypeVideo;
        item.bestURLString = foundVideoURL;
        XMediaVariant *v = [[XMediaVariant alloc] init];
        v.urlString = foundVideoURL;
        v.contentType = @"video/mp4";
        item.variants = @[v];
        return item;
    }

    if (bestImage) {
        XMediaItem *item = [[XMediaItem alloc] init];
        item.type = XMediaTypePhoto;
        item.fallbackImage = bestImage;
        return item;
    }

    return nil;
}

@end
