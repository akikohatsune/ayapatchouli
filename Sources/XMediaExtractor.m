#import "XMediaExtractor.h"
#import <AVFoundation/AVFoundation.h>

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
    // Matches patterns like /1280x720/ or /avc1/720x1280/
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

@implementation XMediaExtractor

+ (NSString *)originalQualityImageURLString:(NSString *)urlString {
    if (urlString.length == 0) return urlString;

    NSURLComponents *components = [NSURLComponents componentsWithString:urlString];
    if (!components) return urlString;

    // Only rewrite Twitter image CDN URLs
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

    // 1. Try locating the current slide object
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

    // 2. Try locating TFSTwitterEntityMedia from slide or viewController/viewModel
    id mediaEntity = XMMFirstValueForKeys(currentSlide, @[
        @"mediaEntity",
        @"media",
        @"entity",
        @"mediaAsset",
        @"statusMedia"
    ]);

    if (!mediaEntity) {
        mediaEntity = XMMFirstValueForKeys(slideshowVC, @[
            @"currentMediaEntity",
            @"mediaEntity"
        ]);
    }

    if (!mediaEntity) {
        id viewModel = XMMFirstValueForKeys(slideshowVC, @[@"viewModel", @"slideshowViewModel", @"dataSource"]);
        if (viewModel) {
            mediaEntity = XMMFirstValueForKeys(viewModel, @[@"currentMediaEntity", @"mediaEntity"]);
            if (!mediaEntity) {
                NSArray *entities = XMMFirstValueForKeys(viewModel, @[@"mediaEntities", @"slides"]);
                NSNumber *idxNum = XMMFirstValueForKeys(slideshowVC, @[@"currentSlideIndex", @"selectedSlideIndex"]);
                if ([entities isKindOfClass:[NSArray class]] && entities.count > 0) {
                    NSInteger idx = idxNum ? idxNum.integerValue : 0;
                    if (idx < 0 || idx >= (NSInteger)entities.count) idx = 0;
                    id candidate = entities[idx];
                    mediaEntity = XMMFirstValueForKeys(candidate, @[@"mediaEntity", @"media", @"entity"]) ?: candidate;
                }
            }
        }
    }

    // 3. Parse TFSTwitterEntityMedia if found
    XMediaItem *item = [self xmm_parseMediaEntity:mediaEntity slide:currentSlide];
    if (item && (item.bestURLString.length > 0 || item.variants.count > 0)) {
        return item;
    }

    // 4. Fallback: inspect view hierarchy for active AVPlayer (video/GIF) or UIImageView (photo)
    return [self xmm_fallbackExtractFromView:slideshowVC.view];
}

+ (nullable XMediaItem *)xmm_parseMediaEntity:(id _Nullable)mediaEntity slide:(id _Nullable)slide {
    XMediaItem *item = [[XMediaItem alloc] init];

    // Check video / GIF variants via videoInfo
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
            // Sort highest bitrate first
            [mp4Variants sortUsingComparator:^NSComparisonResult(XMediaVariant *a, XMediaVariant *b) {
                if (a.bitrate > b.bitrate) return NSOrderedAscending;
                if (a.bitrate < b.bitrate) return NSOrderedDescending;
                return NSOrderedSame;
            }];

            // Detect GIF vs Video via mediaType or tweet_video URL
            id mediaTypeVal = XMMFirstValueForKeys(mediaEntity, @[@"mediaType", @"type"]);
            if ([mediaTypeVal isKindOfClass:[NSNumber class]]) {
                // TFSTwitterEntityMediaType: 1=Image, 2=AnimatedGIF, 3=Video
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

    // Otherwise check photo URL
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

    // Check if slide directly holds a UIImage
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

        // Check AVPlayerLayer on view.layer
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

        // Check custom player views exposing a `player` property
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

        // Track largest visible UIImageView as photo fallback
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
