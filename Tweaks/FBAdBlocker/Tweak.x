#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// ============================================================================
// FBAdBlocker — Lightweight Ad Blocker for Facebook iOS (Dopamine Rootless)
// ============================================================================

@protocol FBABTextLayerLike <NSObject>
@optional
- (NSAttributedString *)attributedString;
- (id)string;
- (NSString *)text;
@end

static const void *kFBABCellIsAdKey = &kFBABCellIsAdKey;

// ----------------------------------------------------------------------------
// 1. Sponsored Text Detection (handles zero-width obfuscation & localization)
// ----------------------------------------------------------------------------

static NSCharacterSet *FBABInvisibleCharSet(void) {
    static NSCharacterSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *m = [NSMutableCharacterSet new];
        // Zero-width space, ZWNJ, ZWJ, BOM, soft hyphen, word joiner
        [m addCharactersInString:@"\u200B\u200C\u200D\uFEFF\u00AD\u2060\u180E"];
        set = [m copy];
    });
    return set;
}

static NSArray<NSString *> *FBABSponsoredKeywords(void) {
    static NSArray<NSString *> *keywords = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        keywords = @[
            @"sponsored",
            @"được tài trợ",
            @"quảng cáo",
            @"スポンサー",
            @"赞助内容",
            @"贊助",
            @"sponsorisé",
            @"publicidad",
            @"gesponsert",
            @"patrocinado",
            @"реклама",
            @"광고"
        ];
    });
    return keywords;
}

static BOOL FBABStringIsSponsoredBadge(NSString * _Nullable raw) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0 || raw.length > 64) {
        return NO;
    }

    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:FBABInvisibleCharSet()];
    NSString *cleaned = [[parts componentsJoinedByString:@""]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (cleaned.length == 0 || cleaned.length > 36) {
        return NO;
    }

    NSString *lower = [cleaned lowercaseString];
    for (NSString *kw in FBABSponsoredKeywords()) {
        if ([lower isEqualToString:kw]) {
            return YES;
        }
        // Match header subtitle format like "Được tài trợ · " or "Sponsored · "
        if ([lower hasPrefix:kw] && lower.length <= kw.length + 12) {
            unichar nextChar = [lower characterAtIndex:kw.length];
            if (nextChar == ' ' || nextChar == 0x00B7 || nextChar == 0x2022 || nextChar == ',') {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL FBABClassNameLooksLikeAd(NSString * _Nullable clsName) {
    if (clsName.length == 0) return NO;
    return [clsName containsString:@"SponsoredFeed"] ||
           [clsName containsString:@"FBSponsored"] ||
           [clsName containsString:@"FeedAdStory"] ||
           [clsName containsString:@"FBAdStory"] ||
           [clsName containsString:@"FBInstreamAd"] ||
           [clsName containsString:@"FBVideoAdBreak"] ||
           [clsName containsString:@"FBCommercialBreak"] ||
           [clsName containsString:@"FBAdPreview"];
}

// ----------------------------------------------------------------------------
// 2. GraphQL / JSON Response Filtering
// ----------------------------------------------------------------------------

static BOOL FBABDictionaryIsSponsoredNode(NSDictionary *dict) {
    if (![dict isKindOfClass:[NSDictionary class]]) return NO;

    id sponsoredData = dict[@"sponsored_data"];
    if (sponsoredData && sponsoredData != [NSNull null]) {
        return YES;
    }

    id adId = dict[@"ad_id"];
    if (adId && adId != [NSNull null]) {
        if (![adId isKindOfClass:[NSString class]] || [(NSString *)adId length] > 0) {
            return YES;
        }
    }

    id isSponsored = dict[@"is_sponsored"];
    if ([isSponsored isKindOfClass:[NSNumber class]] && [(NSNumber *)isSponsored boolValue]) {
        return YES;
    }

    id category = dict[@"category"];
    if ([category isKindOfClass:[NSString class]] &&
        [[(NSString *)category uppercaseString] isEqualToString:@"SPONSORED"]) {
        return YES;
    }

    id typeName = dict[@"__typename"];
    if ([typeName isKindOfClass:[NSString class]]) {
        NSString *t = (NSString *)typeName;
        if ([t containsString:@"Sponsored"] || [t isEqualToString:@"AdUnit"]) {
            return YES;
        }
    }

    id node = dict[@"node"];
    if ([node isKindOfClass:[NSDictionary class]]) {
        if (FBABDictionaryIsSponsoredNode((NSDictionary *)node)) {
            return YES;
        }
    }

    return NO;
}

static id FBABSanitizeJSONObject(id obj, NSInteger depth, BOOL *modified) {
    if (!obj || depth > 8) return obj;

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        // Only dive into dictionaries that look like GraphQL feed/story/reel containers
        id edges = dict[@"edges"];
        id nodes = dict[@"nodes"];
        NSMutableDictionary *mut = nil;

        if ([edges isKindOfClass:[NSArray class]]) {
            NSArray *arr = (NSArray *)edges;
            NSMutableArray *filtered = nil;
            for (NSUInteger i = 0; i < arr.count; i++) {
                id item = arr[i];
                if ([item isKindOfClass:[NSDictionary class]] && FBABDictionaryIsSponsoredNode((NSDictionary *)item)) {
                    if (!filtered) {
                        filtered = [[arr subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                    }
                    *modified = YES;
                    continue;
                }
                if (filtered) {
                    [filtered addObject:item];
                }
            }
            if (filtered) {
                mut = [dict mutableCopy];
                mut[@"edges"] = filtered;
            }
        }

        if ([nodes isKindOfClass:[NSArray class]]) {
            NSArray *arr = (NSArray *)nodes;
            NSMutableArray *filtered = nil;
            for (NSUInteger i = 0; i < arr.count; i++) {
                id item = arr[i];
                if ([item isKindOfClass:[NSDictionary class]] && FBABDictionaryIsSponsoredNode((NSDictionary *)item)) {
                    if (!filtered) {
                        filtered = [[arr subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                    }
                    *modified = YES;
                    continue;
                }
                if (filtered) {
                    [filtered addObject:item];
                }
            }
            if (filtered) {
                if (!mut) mut = [dict mutableCopy];
                mut[@"nodes"] = filtered;
            }
        }

        // Recurse into known GraphQL wrapper keys only (fast, low overhead)
        static NSArray<NSString *> *wrapperKeys = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            wrapperKeys = @[@"data", @"viewer", @"news_feed", @"feed", @"video_home",
                            @"watch", @"reels", @"stories", @"unified_stories_buckets",
                            @"node", @"result", @"payload"];
        });

        for (NSString *key in wrapperKeys) {
            id child = (mut ? mut[key] : dict[key]);
            if ([child isKindOfClass:[NSDictionary class]] || [child isKindOfClass:[NSArray class]]) {
                BOOL childMod = NO;
                id cleaned = FBABSanitizeJSONObject(child, depth + 1, &childMod);
                if (childMod) {
                    if (!mut) mut = [dict mutableCopy];
                    mut[key] = cleaned;
                    *modified = YES;
                }
            }
        }

        return mut ?: dict;
    }

    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        if (arr.count == 0 || arr.count > 100) return arr;
        NSMutableArray *mut = nil;
        for (NSUInteger i = 0; i < arr.count; i++) {
            id item = arr[i];
            if ([item isKindOfClass:[NSDictionary class]]) {
                BOOL itemMod = NO;
                id cleaned = FBABSanitizeJSONObject(item, depth + 1, &itemMod);
                if (itemMod) {
                    if (!mut) mut = [arr mutableCopy];
                    mut[i] = cleaned;
                    *modified = YES;
                }
            }
        }
        return mut ?: arr;
    }

    return obj;
}

%hook NSJSONSerialization

+ (id)JSONObjectWithData:(NSData *)data options:(NSJSONReadingOptions)opt error:(NSError **)error {
    id result = %orig;
    if (!result || data.length < 64) {
        return result;
    }
    @try {
        if ([result isKindOfClass:[NSDictionary class]]) {
            BOOL modified = NO;
            id cleaned = FBABSanitizeJSONObject(result, 0, &modified);
            if (modified) {
                return cleaned;
            }
        }
    } @catch (__unused NSException *e) {
    }
    return result;
}

%end

// ----------------------------------------------------------------------------
// 3. View & Layer Tree Inspection for ComponentKit / Pando Sponsored Feed Cells
// ----------------------------------------------------------------------------

static BOOL FBABLayerContainsSponsoredBadge(CALayer *layer, NSInteger depth, NSInteger *budget) {
    if (!layer || depth > 8 || *budget <= 0) return NO;
    (*budget)--;

    NSString *clsName = NSStringFromClass([layer class]);
    if (FBABClassNameLooksLikeAd(clsName)) {
        return YES;
    }

    @try {
        if ([layer respondsToSelector:@selector(attributedString)]) {
            NSAttributedString *attr = [(id<FBABTextLayerLike>)layer attributedString];
            if ([attr isKindOfClass:[NSAttributedString class]] && FBABStringIsSponsoredBadge(attr.string)) {
                return YES;
            }
        }
        if ([layer respondsToSelector:@selector(string)]) {
            id str = [(id<FBABTextLayerLike>)layer string];
            if ([str isKindOfClass:[NSString class]] && FBABStringIsSponsoredBadge((NSString *)str)) {
                return YES;
            } else if ([str isKindOfClass:[NSAttributedString class]] && FBABStringIsSponsoredBadge([(NSAttributedString *)str string])) {
                return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }

    NSArray<CALayer *> *sublayers = layer.sublayers;
    for (CALayer *sub in sublayers) {
        if (*budget <= 0) break;
        if (FBABLayerContainsSponsoredBadge(sub, depth + 1, budget)) {
            return YES;
        }
    }
    return NO;
}

static BOOL FBABViewContainsSponsoredBadge(UIView *view, NSInteger depth, NSInteger *budget) {
    if (!view || depth > 9 || *budget <= 0) return NO;
    (*budget)--;

    NSString *clsName = NSStringFromClass([view class]);
    if (FBABClassNameLooksLikeAd(clsName)) {
        return YES;
    }

    if (FBABStringIsSponsoredBadge(view.accessibilityLabel)) {
        return YES;
    }

    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        if (FBABStringIsSponsoredBadge(lbl.text) ||
            FBABStringIsSponsoredBadge(lbl.attributedText.string)) {
            return YES;
        }
    } else if ([view respondsToSelector:@selector(attributedString)]) {
        @try {
            NSAttributedString *attr = [(id<FBABTextLayerLike>)view attributedString];
            if ([attr isKindOfClass:[NSAttributedString class]] && FBABStringIsSponsoredBadge(attr.string)) {
                return YES;
            }
        } @catch (__unused NSException *e) {
        }
    }

    // Check ComponentKit text layers directly attached to this view's layer
    if (view.layer.sublayers.count > 0) {
        NSInteger layerBudget = 24;
        for (CALayer *sub in view.layer.sublayers) {
            if (sub.delegate == nil || ![sub.delegate isKindOfClass:[UIView class]]) {
                if (FBABLayerContainsSponsoredBadge(sub, 0, &layerBudget)) {
                    return YES;
                }
            }
        }
    }

    for (UIView *subview in view.subviews) {
        if (*budget <= 0) break;
        if (FBABViewContainsSponsoredBadge(subview, depth + 1, budget)) {
            return YES;
        }
    }
    return NO;
}

static UICollectionView *FBABParentCollectionView(UIView *view) {
    UIView *v = view.superview;
    int hops = 0;
    while (v && hops < 5) {
        if ([v isKindOfClass:[UICollectionView class]]) {
            return (UICollectionView *)v;
        }
        v = v.superview;
        hops++;
    }
    return nil;
}

static BOOL FBABIsVerticalFeedCollectionView(UICollectionView * _Nullable cv) {
    if (!cv) return NO;
    // Never collapse full-screen paging views (Stories / Reels viewer)
    if (cv.isPagingEnabled) return NO;
    if ([cv.collectionViewLayout isKindOfClass:[UICollectionViewFlowLayout class]]) {
        UICollectionViewFlowLayout *fl = (UICollectionViewFlowLayout *)cv.collectionViewLayout;
        if (fl.scrollDirection == UICollectionViewScrollDirectionHorizontal) {
            return NO;
        }
    }
    CGFloat screenW = UIScreen.mainScreen.bounds.size.width;
    return cv.bounds.size.width >= screenW * 0.85;
}

static void FBABEvaluateAndHideCell(UICollectionViewCell *cell) {
    UICollectionView *cv = FBABParentCollectionView(cell);
    if (!FBABIsVerticalFeedCollectionView(cv)) {
        return;
    }

    NSInteger budget = 140;
    BOOL isAd = FBABViewContainsSponsoredBadge(cell.contentView, 0, &budget);
    objc_setAssociatedObject(cell, kFBABCellIsAdKey, @(isAd), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (isAd) {
        cell.hidden = YES;
        cell.alpha = 0.0;
        cell.userInteractionEnabled = NO;
        cell.clipsToBounds = YES;
        CGRect f = cell.frame;
        if (f.size.height > 1.0) {
            f.size.height = 0.01;
            cell.frame = f;
        }
    } else if (cell.hidden && cell.alpha == 0.0) {
        cell.hidden = NO;
        cell.alpha = 1.0;
        cell.userInteractionEnabled = YES;
    }
}

%hook UICollectionViewCell

- (void)prepareForReuse {
    %orig;
    NSNumber *wasAd = objc_getAssociatedObject(self, kFBABCellIsAdKey);
    if (wasAd.boolValue) {
        objc_setAssociatedObject(self, kFBABCellIsAdKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        self.hidden = NO;
        self.alpha = 1.0;
        self.userInteractionEnabled = YES;
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.window && self.bounds.size.height > 40.0) {
        FBABEvaluateAndHideCell(self);
    }
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes {
    UICollectionViewLayoutAttributes *attrs = %orig;
    NSNumber *isAd = objc_getAssociatedObject(self, kFBABCellIsAdKey);
    if (isAd.boolValue) {
        CGRect f = attrs.frame;
        f.size.height = 0.01;
        attrs.frame = f;
        attrs.hidden = YES;
        attrs.alpha = 0.0;
    }
    return attrs;
}

%end

// ----------------------------------------------------------------------------
// 4. Video Ad Break & Instream Ad Controllers (Logos skips missing classes safely)
// ----------------------------------------------------------------------------

%hook FBVideoAdBreakController
- (BOOL)isAdBreakEnabled { return NO; }
- (BOOL)canShowAdBreak { return NO; }
- (void)startAdBreak { return; }
%end

%hook FBInstreamAdController
- (BOOL)shouldShowAd { return NO; }
- (void)startAd { return; }
%end

%hook FBVideoCommercialBreakController
- (BOOL)isCommercialBreakEnabled { return NO; }
- (void)startCommercialBreak { return; }
%end

// ----------------------------------------------------------------------------
// 5. Network-Level Ad Telemetry / External Ad Network Blocking
// ----------------------------------------------------------------------------

static BOOL FBABShouldBlockURL(NSURL * _Nullable url) {
    NSString *host = url.host.lowercaseString;
    if (host.length == 0) return NO;

    if ([host hasSuffix:@"doubleclick.net"] ||
        [host hasSuffix:@"googlesyndication.com"] ||
        [host hasSuffix:@"googleadservices.com"] ||
        [host isEqualToString:@"an.facebook.com"] ||
        [host isEqualToString:@"pixel.facebook.com"]) {
        return YES;
    }

    NSString *path = url.path.lowercaseString;
    if ([path containsString:@"/ad_break"] ||
        [path containsString:@"/ad_impression"] ||
        [path containsString:@"/ads_logging"]) {
        return YES;
    }
    return NO;
}

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (FBABShouldBlockURL(request.URL)) {
        NSURLRequest *blankReq = [NSURLRequest requestWithURL:[NSURL URLWithString:@"about:blank"]];
        NSURLSessionDataTask *task = %orig(blankReq, completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (FBABShouldBlockURL(url)) {
        NSURLSessionDataTask *task = %orig([NSURL URLWithString:@"about:blank"], completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

%end
