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

static BOOL XMMIsAvatarOrProfileURL(NSString * _Nullable urlStr) {
    if (urlStr.length == 0) return NO;
    NSString *lower = urlStr.lowercaseString;
    return [lower containsString:@"profile_images"] ||
           [lower containsString:@"profile_banners"] ||
           [lower containsString:@"default_profile"];
}

static BOOL XMMHasVideoVariants(id _Nullable obj) {
    if (!obj) return NO;
    id videoInfo = XMMFirstValueForKeys(obj, @[@"videoInfo", @"mediaVideoInfo"]);
    if (!videoInfo) return NO;
    NSArray *variants = XMMFirstValueForKeys(videoInfo, @[@"variants", @"videoVariants"]);
    return [variants isKindOfClass:[NSArray class]] && variants.count > 0;
}

static BOOL XMMIsPhotoMediaEntity(id _Nullable obj) {
    if (!obj) return NO;
    NSString *clsName = NSStringFromClass([obj class]);
    if (![clsName containsString:@"EntityMedia"] && ![clsName containsString:@"MediaEntity"]) {
        return NO;
    }
    NSString *url = XMMStringFromValue(XMMFirstValueForKeys(obj, @[@"mediaURL", @"mediaURLHttps", @"imageURL"]));
    return url.length > 0 && !XMMIsAvatarOrProfileURL(url);
}

static BOOL XMMIsScannableAppClass(Class cls) {
    if (!cls) return NO;
    NSString *clsName = NSStringFromClass(cls);
    return [clsName hasPrefix:@"T1"] ||
           [clsName hasPrefix:@"TFN"] ||
           [clsName hasPrefix:@"TFS"] ||
           [clsName hasPrefix:@"TAV"] ||
           [clsName hasPrefix:@"_Tt"] ||
           [clsName containsString:@"Twitter"] ||
           [clsName containsString:@"Slideshow"] ||
           [clsName containsString:@"Immersive"] ||
           [clsName containsString:@"Player"] ||
           [clsName containsString:@"Media"];
}

static id _Nullable XMMFindEntityDeep(id _Nullable root,
                                      BOOL videoOnly,
                                      NSInteger maxDepth,
                                      NSHashTable *visited,
                                      NSInteger *visitBudget) {
    if (!root || maxDepth < 0 || *visitBudget <= 0) return nil;
    if ([visited containsObject:root]) return nil;
    [visited addObject:root];
    (*visitBudget)--;

    if (XMMHasVideoVariants(root)) {
        return root;
    }
    if (!videoOnly && XMMIsPhotoMediaEntity(root)) {
        return root;
    }

    if ([root isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)root;
        NSUInteger limit = MIN(arr.count, (NSUInteger)8);
        for (NSUInteger i = 0; i < limit; i++) {
            id found = XMMFindEntityDeep(arr[i], videoOnly, maxDepth - 1, visited, visitBudget);
            if (found) return found;
        }
        return nil;
    }

    if ([root isKindOfClass:[NSSet class]]) {
        NSUInteger count = 0;
        for (id elem in (NSSet *)root) {
            if (++count > 8) break;
            id found = XMMFindEntityDeep(elem, videoOnly, maxDepth - 1, visited, visitBudget);
            if (found) return found;
        }
        return nil;
    }

    if ([root isKindOfClass:[NSString class]] ||
        [root isKindOfClass:[NSNumber class]] ||
        [root isKindOfClass:[NSData class]] ||
        [root isKindOfClass:[NSURL class]] ||
        [root isKindOfClass:[UIColor class]] ||
        [root isKindOfClass:[UIFont class]] ||
        [root isKindOfClass:[UIImage class]] ||
        [root isKindOfClass:[NSLayoutConstraint class]] ||
        [root isKindOfClass:[CALayer class]]) {
        return nil;
    }

    if (maxDepth == 0) return nil;

    // 1. Check high-signal property keys first
    NSArray<NSString *> *priorityKeys = @[
        @"currentSlide", @"activeSlide", @"mediaEntity", @"currentMediaEntity",
        @"mediaEntities", @"videoInfo", @"media", @"entity", @"mediaAsset",
        @"viewModel", @"statusViewModel", @"status", @"currentStatus", @"tweet",
        @"player", @"session", @"sessionProducer", @"currentSession",
        @"mediaEntitySessionProducible", @"videoContext", @"context",
        @"slides", @"slideViewModels", @"content", @"item", @"currentItem",
        @"dataSource", @"delegate"
    ];
    for (NSString *key in priorityKeys) {
        id val = XMMValueForKey(root, key);
        if (val) {
            id found = XMMFindEntityDeep(val, videoOnly, maxDepth - 1, visited, visitBudget);
            if (found) return found;
        }
    }

    // 2. Scan ObjC object ivars on app classes (excluding user/avatar/delegate traps)
    Class cls = [root class];
    if (!XMMIsScannableAppClass(cls)) return nil;

    int classHops = 0;
    while (cls && cls != [NSObject class] && cls != [UIView class] && cls != [UIViewController class] && classHops < 4) {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(cls, &count);
        for (unsigned int i = 0; i < count; i++) {
            if (*visitBudget <= 0) break;
            const char *typeEnc = ivar_getTypeEncoding(ivars[i]);
            if (!typeEnc || typeEnc[0] != '@') continue;
            const char *name = ivar_getName(ivars[i]);
            if (!name) continue;
            NSString *lower = [[NSString stringWithUTF8String:name] lowercaseString];

            // Skip irrelevant UI / account / avatar fields
            if ([lower containsString:@"avatar"] ||
                [lower containsString:@"profile"] ||
                [lower containsString:@"account"] ||
                [lower containsString:@"constraint"] ||
                [lower containsString:@"button"] ||
                [lower containsString:@"label"] ||
                [lower containsString:@"gesture"] ||
                [lower containsString:@"color"] ||
                [lower containsString:@"font"]) {
                continue;
            }

            id val = object_getIvar(root, ivars[i]);
            if (val) {
                id found = XMMFindEntityDeep(val, videoOnly, maxDepth - 1, visited, visitBudget);
                if (found) {
                    free(ivars);
                    return found;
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

static NSCache<NSString *, XMediaItem *> *XMMVideoVariantCache(void) {
    static NSCache<NSString *, XMediaItem *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 200;
    });
    return cache;
}

static NSString * _Nullable XMMExtractTwimgMediaID(NSString * _Nullable urlStr) {
    if (urlStr.length < 16) return nil;
    static NSRegularExpression *regex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        regex = [NSRegularExpression regularExpressionWithPattern:@"/(?:ext_tw_video|amplify_video|tweet_video|ext_tw_video_thumb|amplify_video_thumb)/(\\d{10,22})"
                                                          options:0
                                                            error:nil];
    });
    NSTextCheckingResult *match = [regex firstMatchInString:urlStr options:0 range:NSMakeRange(0, urlStr.length)];
    if (match && match.numberOfRanges >= 2) {
        return [urlStr substringWithRange:[match rangeAtIndex:1]];
    }
    return nil;
}

static void XMMIngestJSONRecursive(id _Nullable obj, NSInteger depth, NSInteger *budget) {
    if (!obj || depth > 14 || *budget <= 0) return;
    (*budget)--;

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        id videoInfo = dict[@"video_info"];
        if ([videoInfo isKindOfClass:[NSDictionary class]]) {
            id variantsObj = ((NSDictionary *)videoInfo)[@"variants"];
            if ([variantsObj isKindOfClass:[NSArray class]] && [(NSArray *)variantsObj count] > 0) {
                NSMutableArray<XMediaVariant *> *mp4s = [NSMutableArray array];
                NSString *mediaId = nil;
                BOOL isGIF = NO;
                for (id raw in (NSArray *)variantsObj) {
                    if (![raw isKindOfClass:[NSDictionary class]]) continue;
                    NSDictionary *vDict = (NSDictionary *)raw;
                    NSString *u = [vDict[@"url"] isKindOfClass:[NSString class]] ? vDict[@"url"] : nil;
                    NSString *ct = [vDict[@"content_type"] isKindOfClass:[NSString class]] ? vDict[@"content_type"] : nil;
                    NSNumber *br = [vDict[@"bitrate"] isKindOfClass:[NSNumber class]] ? vDict[@"bitrate"] : nil;
                    if (u.length == 0) continue;
                    if (!mediaId) mediaId = XMMExtractTwimgMediaID(u);
                    if ([u containsString:@"tweet_video"]) isGIF = YES;
                    if ([ct.lowercaseString containsString:@"mp4"] || [u.lowercaseString containsString:@".mp4"]) {
                        XMediaVariant *v = [[XMediaVariant alloc] init];
                        v.urlString = u;
                        v.contentType = ct ?: @"video/mp4";
                        v.bitrate = br ? br.integerValue : 0;
                        [mp4s addObject:v];
                    }
                }
                if (mediaId.length > 0 && mp4s.count > 0) {
                    [mp4s sortUsingComparator:^NSComparisonResult(XMediaVariant *a, XMediaVariant *b) {
                        if (a.bitrate > b.bitrate) return NSOrderedAscending;
                        if (a.bitrate < b.bitrate) return NSOrderedDescending;
                        return NSOrderedSame;
                    }];
                    XMediaItem *item = [[XMediaItem alloc] init];
                    item.type = isGIF ? XMediaTypeGIF : XMediaTypeVideo;
                    item.variants = [mp4s copy];
                    item.bestURLString = mp4s.firstObject.urlString;
                    [XMMVideoVariantCache() setObject:item forKey:mediaId];
                }
            }
        }
        for (id key in dict) {
            if (*budget <= 0) break;
            id val = dict[key];
            if ([val isKindOfClass:[NSDictionary class]] || [val isKindOfClass:[NSArray class]]) {
                XMMIngestJSONRecursive(val, depth + 1, budget);
            }
        }
    } else if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        NSUInteger limit = MIN(arr.count, (NSUInteger)80);
        for (NSUInteger i = 0; i < limit; i++) {
            if (*budget <= 0) break;
            id elem = arr[i];
            if ([elem isKindOfClass:[NSDictionary class]] || [elem isKindOfClass:[NSArray class]]) {
                XMMIngestJSONRecursive(elem, depth + 1, budget);
            }
        }
    }
}

+ (void)ingestJSONObject:(id)jsonObject {
    if (!jsonObject) return;
    NSInteger budget = 2500;
    XMMIngestJSONRecursive(jsonObject, 0, &budget);
}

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

    // Build ordered list of scan targets (most specific to currently visible media first)
    NSMutableArray *targets = [NSMutableArray array];

    // 1. Current slide (T1SlideshowViewController)
    id currentSlide = XMMFirstValueForKeys(slideshowVC, @[@"currentSlide", @"activeSlide", @"selectedSlide"]);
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
    if (currentSlide) [targets addObject:currentSlide];

    // 2. Visible video player views on screen (e.g. TAVPlayerView, T1PlayerView)
    NSArray<UIView *> *playerViews = [self xmm_findVisiblePlayerViewsInView:slideshowVC.view];
    [targets addObjectsFromArray:playerViews];

    // 3. Center visible UICollectionViewCell (X Immersive Video feed)
    UIView *centerCell = [self xmm_findCenterVisibleCollectionCellInView:slideshowVC.view];
    if (centerCell) [targets addObject:centerCell];

    // 4. The VC itself and its child VCs
    [targets addObject:slideshowVC];
    if (slideshowVC.childViewControllers.count > 0) {
        [targets addObjectsFromArray:slideshowVC.childViewControllers];
    }

    // PASS 1: Prioritize finding a Video/GIF entity (with videoInfo.variants) across all targets!
    for (id target in targets) {
        NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        NSInteger budget = 350;
        id videoEntity = XMMFindEntityDeep(target, YES, 6, visited, &budget);
        if (videoEntity) {
            XMediaItem *item = [self xmm_parseMediaEntity:videoEntity slide:currentSlide];
            if (item && (item.bestURLString.length > 0 || item.variants.count > 0)) {
                return item;
            }
        }
    }

    // PASS 2: Look for a Photo entity (excluding profile/avatar URLs)
    for (id target in targets) {
        NSHashTable *visited = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
        NSInteger budget = 250;
        id photoEntity = XMMFindEntityDeep(target, NO, 5, visited, &budget);
        if (photoEntity) {
            XMediaItem *item = [self xmm_parseMediaEntity:photoEntity slide:currentSlide];
            if (item && item.bestURLString.length > 0) {
                return item;
            }
        }
    }

    // PASS 3: View hierarchy fallback (AVPlayer MP4 or large non-avatar UIImageView)
    return [self xmm_fallbackExtractFromView:slideshowVC.view hasPlayerViews:(playerViews.count > 0)];
}

+ (NSArray<UIView *> *)xmm_findVisiblePlayerViewsInView:(UIView *)rootView {
    if (!rootView) return @[];
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    CGRect rootBounds = rootView.bounds;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if (view.hidden || view.alpha < 0.01) continue;

        NSString *clsName = NSStringFromClass([view class]);
        BOOL looksLikePlayer = [clsName containsString:@"PlayerView"] ||
                               [clsName containsString:@"TAVPlayer"] ||
                               [clsName containsString:@"VideoView"] ||
                               [view.layer isKindOfClass:[AVPlayerLayer class]];
        if (looksLikePlayer) {
            CGRect frameInRoot = [view convertRect:view.bounds toView:rootView];
            if (CGRectIntersectsRect(frameInRoot, rootBounds) &&
                frameInRoot.size.width > 120 && frameInRoot.size.height > 120) {
                [result addObject:view];
            }
        }

        if (view.subviews.count > 0) {
            [queue addObjectsFromArray:view.subviews];
        }
    }
    return result;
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

    if (photoURL.length == 0 || XMMIsAvatarOrProfileURL(photoURL)) {
        photoURL = XMMStringFromValue(XMMFirstValueForKeys(slide, @[
            @"imageURLString",
            @"imageURL",
            @"mediaURL"
        ]));
    }

    if (photoURL.length > 0 && !XMMIsAvatarOrProfileURL(photoURL)) {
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

+ (nullable XMediaItem *)xmm_fallbackExtractFromView:(UIView *)rootView hasPlayerViews:(BOOL)hasPlayerViews {
    if (!rootView) return nil;

    NSString *foundVideoURL = nil;
    XMediaItem *cachedVideoItem = nil;
    UIImage *bestImage = nil;
    CGFloat bestImageArea = 0;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:rootView];
    while (queue.count > 0) {
        UIView *view = queue.firstObject;
        [queue removeObjectAtIndex:0];

        if (view.hidden || view.alpha < 0.01) continue;

        if (!cachedVideoItem && !foundVideoURL && [view.layer isKindOfClass:[AVPlayerLayer class]]) {
            AVPlayer *player = ((AVPlayerLayer *)view.layer).player;
            AVAsset *asset = player.currentItem.asset;
            if ([asset isKindOfClass:[AVURLAsset class]]) {
                NSString *urlStr = ((AVURLAsset *)asset).URL.absoluteString;
                NSString *mediaId = XMMExtractTwimgMediaID(urlStr);
                if (mediaId.length > 0) {
                    cachedVideoItem = [XMMVideoVariantCache() objectForKey:mediaId];
                }
                if (!cachedVideoItem && [urlStr.lowercaseString containsString:@".mp4"]) {
                    foundVideoURL = urlStr;
                }
            }
        }

        if (!cachedVideoItem && !foundVideoURL && [view respondsToSelector:@selector(player)]) {
            id player = XMMValueForKey(view, @"player");
            if ([player isKindOfClass:[AVPlayer class]]) {
                AVAsset *asset = ((AVPlayer *)player).currentItem.asset;
                if ([asset isKindOfClass:[AVURLAsset class]]) {
                    NSString *urlStr = ((AVURLAsset *)asset).URL.absoluteString;
                    NSString *mediaId = XMMExtractTwimgMediaID(urlStr);
                    if (mediaId.length > 0) {
                        cachedVideoItem = [XMMVideoVariantCache() objectForKey:mediaId];
                    }
                    if (!cachedVideoItem && [urlStr.lowercaseString containsString:@".mp4"]) {
                        foundVideoURL = urlStr;
                    }
                }
            }
        }

        // Only consider UIImageView fallback if this is NOT a video player screen
        // and explicitly exclude small / circular user avatar image views.
        if (!hasPlayerViews && [view isKindOfClass:[UIImageView class]]) {
            UIImageView *iv = (UIImageView *)view;
            CGFloat w = iv.bounds.size.width;
            CGFloat h = iv.bounds.size.height;
            CGFloat minDim = MIN(w, h);
            BOOL looksLikeAvatar = (minDim < 120.0) ||
                                   (iv.layer.cornerRadius >= (minDim / 2.0 - 2.0) && iv.layer.masksToBounds) ||
                                   [NSStringFromClass([iv class]).lowercaseString containsString:@"avatar"];
            if (iv.image && !looksLikeAvatar) {
                CGFloat area = w * h;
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

    if (cachedVideoItem) {
        return cachedVideoItem;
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
