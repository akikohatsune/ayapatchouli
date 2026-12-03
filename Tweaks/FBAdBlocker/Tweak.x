#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

// ============================================================================
// FBAdBlocker v1.3.0 — Multi-layer Facebook iOS Ad Blocker
// Layers:
//   1. GraphQL / JSON response filtering (Feed, Reels, Watch, Stories, AdBreaks)
//   2. ComponentKit / RichText / ASTextNode renderer & accessibility inspection
//   3. Model-level sponsoredData / isSponsored inspection
//   4. UICollectionViewLayout collapse (no blank gaps) + cell hiding
//   5. Video Ad Break & Instream Ad controller hooks
//   6. Network-level ad telemetry & external ad domain blocking
// ============================================================================

@protocol FBABTextKitContext <NSObject>
@optional
- (void)performBlockWithLockedTextKitComponents:(void (^)(NSLayoutManager *layoutManager, NSTextStorage *textStorage, NSTextContainer *textContainer))block;
- (NSAttributedString *)attributedString;
@end

@protocol FBABTextKitRenderer <NSObject>
@optional
- (id<FBABTextKitContext>)context;
- (NSAttributedString *)attributedString;
@end

@protocol FBABTextLike <NSObject>
@optional
- (id<FBABTextKitRenderer>)renderer;
- (NSAttributedString *)attributedString;
- (NSAttributedString *)attributedText;
- (id)string;
- (NSString *)text;
@end

@protocol FBABModelLike <NSObject>
@optional
- (id)sponsoredData;
- (BOOL)isSponsored;
- (BOOL)isSponsoredValue;
- (id)adID;
- (id)adId;
- (id)model;
- (id)viewModel;
- (id)component;
@end

static const void *kFBABCellIsAdKey = &kFBABCellIsAdKey;
static const void *kFBABSponsoredSectionsKey = &kFBABSponsoredSectionsKey;
static const void *kFBABInvalidatePendingKey = &kFBABInvalidatePendingKey;

// ----------------------------------------------------------------------------
// 1. Sponsored Text Detection (invisible chars + decoy font/alpha + spaced)
// ----------------------------------------------------------------------------

static NSCharacterSet *FBABInvisibleCharSet(void) {
    static NSCharacterSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *m = [NSMutableCharacterSet new];
        [m addCharactersInString:@"\u200B\u200C\u200D\u200E\u200F\uFEFF\u00AD\u2060\u180E\u034F\u061C"];
        set = [m copy];
    });
    return set;
}

static NSCharacterSet *FBABSegmentSeparators(void) {
    static NSCharacterSet *set = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        set = [NSCharacterSet characterSetWithCharactersInString:@",\n\r\u00B7\u2022|·•"];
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
            @"paid partnership",
            @"quan hệ đối tác có trả phí",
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

static NSArray<NSString *> *FBABCompactSponsoredKeywords(void) {
    static NSArray<NSString *> *compact = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        compact = @[
            @"sponsored",
            @"đượctàitrợ",
            @"quảngcáo",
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
    return compact;
}

static NSString *FBABStripInvisible(NSString *raw) {
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:FBABInvisibleCharSet()];
    return [[parts componentsJoinedByString:@""]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *FBABRemoveAllSpaces(NSString *raw) {
    NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [parts componentsJoinedByString:@""];
}

static BOOL FBABSegmentMatchesSponsored(NSString *segment) {
    NSString *cleaned = FBABStripInvisible(segment);
    if (cleaned.length == 0 || cleaned.length > 48) {
        return NO;
    }
    NSString *lower = [cleaned lowercaseString];
    for (NSString *kw in FBABSponsoredKeywords()) {
        if ([lower isEqualToString:kw]) {
            return YES;
        }
        if ([lower hasPrefix:kw] && lower.length <= kw.length + 18) {
            unichar nextChar = [lower characterAtIndex:kw.length];
            if (nextChar == ' ' || nextChar == '.' || nextChar == ':' || nextChar == '-' || nextChar == ',') {
                return YES;
            }
        }
    }

    // Handle spaced-out obfuscation like "S p o n s o r e d"
    NSString *compact = FBABRemoveAllSpaces(lower);
    if (compact.length >= 2 && compact.length <= 24 && compact.length != lower.length) {
        for (NSString *ckw in FBABCompactSponsoredKeywords()) {
            if ([compact isEqualToString:ckw]) {
                return YES;
            }
        }
    }

    return NO;
}

static BOOL FBABStringIsSponsoredBadge(NSString * _Nullable raw) {
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0 || raw.length > 320) {
        return NO;
    }

    if (raw.length <= 56 && FBABSegmentMatchesSponsored(raw)) {
        return YES;
    }

    NSArray<NSString *> *segments = [raw componentsSeparatedByCharactersInSet:FBABSegmentSeparators()];
    NSUInteger limit = MIN(segments.count, (NSUInteger)12);
    for (NSUInteger i = 0; i < limit; i++) {
        if (FBABSegmentMatchesSponsored(segments[i])) {
            return YES;
        }
    }
    return NO;
}

static BOOL FBABAttributedStringIsSponsored(NSAttributedString * _Nullable attr) {
    if (![attr isKindOfClass:[NSAttributedString class]] || attr.length == 0 || attr.length > 320) {
        return NO;
    }
    if (FBABStringIsSponsoredBadge(attr.string)) {
        return YES;
    }

    // Defeat decoy-character obfuscation (0pt font, transparent color, or negative tracking)
    if (attr.length <= 160) {
        NSMutableString *visible = [NSMutableString stringWithCapacity:attr.length];
        NSString *full = attr.string;
        [attr enumerateAttributesInRange:NSMakeRange(0, attr.length)
                                 options:0
                              usingBlock:^(NSDictionary<NSAttributedStringKey, id> *attrs, NSRange range, BOOL *stop) {
            UIFont *font = attrs[NSFontAttributeName];
            if ([font isKindOfClass:[UIFont class]] && font.pointSize < 2.0) {
                return;
            }
            UIColor *color = attrs[NSForegroundColorAttributeName];
            if ([color isKindOfClass:[UIColor class]]) {
                CGFloat alpha = 1.0;
                if ([color getWhite:NULL alpha:&alpha] || [color getRed:NULL green:NULL blue:NULL alpha:&alpha]) {
                    if (alpha < 0.05) {
                        return;
                    }
                }
            }
            [visible appendString:[full substringWithRange:range]];
        }];
        if (visible.length > 0 && visible.length != attr.length && FBABStringIsSponsoredBadge(visible)) {
            return YES;
        }
    }
    return NO;
}

static BOOL FBABRendererIsSponsored(id _Nullable renderer) {
    if (!renderer) return NO;
    @try {
        if ([renderer respondsToSelector:@selector(attributedString)]) {
            NSAttributedString *attr = [(id<FBABTextKitRenderer>)renderer attributedString];
            if (FBABAttributedStringIsSponsored(attr)) {
                return YES;
            }
        }
        if ([renderer respondsToSelector:@selector(context)]) {
            id<FBABTextKitContext> ctx = [(id<FBABTextKitRenderer>)renderer context];
            if (ctx) {
                if ([ctx respondsToSelector:@selector(attributedString)]) {
                    NSAttributedString *attr = [ctx attributedString];
                    if (FBABAttributedStringIsSponsored(attr)) {
                        return YES;
                    }
                }
                if ([ctx respondsToSelector:@selector(performBlockWithLockedTextKitComponents:)]) {
                    __block BOOL matched = NO;
                    [ctx performBlockWithLockedTextKitComponents:^(NSLayoutManager *lm, NSTextStorage *ts, NSTextContainer *tc) {
                        if (ts && FBABAttributedStringIsSponsored(ts)) {
                            matched = YES;
                        }
                    }];
                    if (matched) return YES;
                }
            }
        }
    } @catch (__unused NSException *e) {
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
           [clsName containsString:@"FBAdPreview"] ||
           [clsName containsString:@"AdsStory"] ||
           [clsName containsString:@"SponsoredStory"];
}

static BOOL FBABObjectLooksLikeSponsoredModel(id _Nullable obj, NSInteger depth) {
    if (!obj || depth > 2) return NO;
    if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]]) return NO;

    @try {
        if ([obj respondsToSelector:@selector(isSponsored)] && [(id<FBABModelLike>)obj isSponsored]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isSponsoredValue)] && [(id<FBABModelLike>)obj isSponsoredValue]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(sponsoredData)]) {
            id sd = [(id<FBABModelLike>)obj sponsoredData];
            if (sd && sd != [NSNull null]) {
                return YES;
            }
        }
        if ([obj respondsToSelector:@selector(adID)]) {
            id adId = [(id<FBABModelLike>)obj adID];
            if (adId && adId != [NSNull null] && (![adId isKindOfClass:[NSString class]] || [(NSString *)adId length] > 0)) {
                return YES;
            }
        }
        if ([obj respondsToSelector:@selector(adId)]) {
            id adId = [(id<FBABModelLike>)obj adId];
            if (adId && adId != [NSNull null] && (![adId isKindOfClass:[NSString class]] || [(NSString *)adId length] > 0)) {
                return YES;
            }
        }
        if (depth < 2) {
            if ([obj respondsToSelector:@selector(model)]) {
                id m = [(id<FBABModelLike>)obj model];
                if (m && m != obj && FBABObjectLooksLikeSponsoredModel(m, depth + 1)) return YES;
            }
            if ([obj respondsToSelector:@selector(viewModel)]) {
                id vm = [(id<FBABModelLike>)obj viewModel];
                if (vm && vm != obj && FBABObjectLooksLikeSponsoredModel(vm, depth + 1)) return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }
    return NO;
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

    id adData = dict[@"ad_data"];
    if (adData && adData != [NSNull null]) {
        return YES;
    }

    id adId = dict[@"ad_id"];
    if (adId && adId != [NSNull null]) {
        if (![adId isKindOfClass:[NSString class]] || [(NSString *)adId length] > 0) {
            return YES;
        }
    }

    id isSponsored = dict[@"is_sponsored"] ?: dict[@"is_sponsored_ad"] ?: dict[@"sponsored"];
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
        if ([t containsString:@"Sponsored"] || [t isEqualToString:@"AdUnit"] || [t containsString:@"InstreamVideoAd"]) {
            return YES;
        }
    }

    for (NSString *subKey in @[@"node", @"story", @"feed_unit", @"comet_sections"]) {
        id sub = dict[subKey];
        if ([sub isKindOfClass:[NSDictionary class]] && FBABDictionaryIsSponsoredNode((NSDictionary *)sub)) {
            return YES;
        }
    }

    return NO;
}

static id FBABSanitizeJSONObject(id obj, NSInteger depth, BOOL *modified) {
    if (!obj || depth > 8) return obj;

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *mut = nil;

        // Strip video ad break arrays directly
        for (NSString *adBreakKey in @[@"ad_breaks", @"instream_video_ads", @"instream_video_ad_breaks"]) {
            id val = dict[adBreakKey];
            if ([val isKindOfClass:[NSArray class]] && [(NSArray *)val count] > 0) {
                if (!mut) mut = [dict mutableCopy];
                mut[adBreakKey] = @[];
                *modified = YES;
            }
        }

        for (NSString *listKey in @[@"edges", @"nodes", @"items", @"feed_edges", @"feed_units"]) {
            id listObj = (mut ? mut[listKey] : dict[listKey]);
            if ([listObj isKindOfClass:[NSArray class]]) {
                NSArray *arr = (NSArray *)listObj;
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
                    mut[listKey] = filtered;
                }
            }
        }

        static NSArray<NSString *> *wrapperKeys = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            wrapperKeys = @[
                @"data", @"viewer", @"news_feed", @"feed", @"video_home",
                @"watch", @"reels", @"reels_feed", @"stories", @"video_stories",
                @"unified_stories_buckets", @"short_form_video_context",
                @"node", @"result", @"payload"
            ];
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
// 3. ComponentKit Renderer + Accessibility + Layer + View Tree Inspection
// ----------------------------------------------------------------------------

static BOOL FBABAccessibilityElementsContainSponsored(UIView *view) {
    if (!view) return NO;
    @try {
        if (FBABStringIsSponsoredBadge(view.accessibilityLabel)) {
            return YES;
        }
        if (FBABStringIsSponsoredBadge(view.accessibilityValue)) {
            return YES;
        }
        NSArray *elements = view.accessibilityElements;
        if ([elements isKindOfClass:[NSArray class]] && elements.count > 0) {
            NSUInteger limit = MIN(elements.count, (NSUInteger)16);
            for (NSUInteger i = 0; i < limit; i++) {
                id elem = elements[i];
                if ([elem respondsToSelector:@selector(accessibilityLabel)]) {
                    NSString *lbl = [elem accessibilityLabel];
                    if (FBABStringIsSponsoredBadge(lbl)) {
                        return YES;
                    }
                }
            }
        } else {
            NSInteger count = [view accessibilityElementCount];
            if (count > 0 && count != NSNotFound) {
                NSInteger limit = MIN(count, (NSInteger)16);
                for (NSInteger i = 0; i < limit; i++) {
                    id elem = [view accessibilityElementAtIndex:i];
                    if ([elem respondsToSelector:@selector(accessibilityLabel)]) {
                        NSString *lbl = [elem accessibilityLabel];
                        if (FBABStringIsSponsoredBadge(lbl)) {
                            return YES;
                        }
                    }
                }
            }
        }
    } @catch (__unused NSException *e) {
    }
    return NO;
}

static BOOL FBABLayerContainsSponsoredBadge(CALayer *layer, NSInteger depth, NSInteger *budget) {
    if (!layer || depth > 9 || *budget <= 0) return NO;
    (*budget)--;

    NSString *clsName = NSStringFromClass([layer class]);
    if (FBABClassNameLooksLikeAd(clsName)) {
        return YES;
    }

    @try {
        if ([layer respondsToSelector:@selector(renderer)]) {
            if (FBABRendererIsSponsored([(id<FBABTextLike>)layer renderer])) {
                return YES;
            }
        }
        if ([layer respondsToSelector:@selector(attributedString)]) {
            if (FBABAttributedStringIsSponsored([(id<FBABTextLike>)layer attributedString])) {
                return YES;
            }
        }
        if ([layer respondsToSelector:@selector(string)]) {
            id str = [(id<FBABTextLike>)layer string];
            if ([str isKindOfClass:[NSString class]] && FBABStringIsSponsoredBadge((NSString *)str)) {
                return YES;
            } else if ([str isKindOfClass:[NSAttributedString class]] && FBABAttributedStringIsSponsored((NSAttributedString *)str)) {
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
    if (!view || depth > 12 || *budget <= 0) return NO;
    (*budget)--;

    NSString *clsName = NSStringFromClass([view class]);
    if (FBABClassNameLooksLikeAd(clsName)) {
        return YES;
    }

    if (FBABAccessibilityElementsContainSponsored(view)) {
        return YES;
    }

    if (depth <= 2 && FBABObjectLooksLikeSponsoredModel(view, 0)) {
        return YES;
    }

    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        if (FBABStringIsSponsoredBadge(lbl.text) ||
            FBABAttributedStringIsSponsored(lbl.attributedText)) {
            return YES;
        }
    } else if ([view isKindOfClass:[UITextView class]]) {
        UITextView *tv = (UITextView *)view;
        if (FBABStringIsSponsoredBadge(tv.text) ||
            FBABAttributedStringIsSponsored(tv.attributedText)) {
            return YES;
        }
    } else {
        @try {
            if ([view respondsToSelector:@selector(renderer)]) {
                if (FBABRendererIsSponsored([(id<FBABTextLike>)view renderer])) {
                    return YES;
                }
            }
            if ([view respondsToSelector:@selector(attributedString)]) {
                if (FBABAttributedStringIsSponsored([(id<FBABTextLike>)view attributedString])) {
                    return YES;
                }
            }
            if ([view respondsToSelector:@selector(attributedText)]) {
                if (FBABAttributedStringIsSponsored([(id<FBABTextLike>)view attributedText])) {
                    return YES;
                }
            }
            if ([view respondsToSelector:@selector(text)]) {
                id t = [(id<FBABTextLike>)view text];
                if ([t isKindOfClass:[NSString class]] && FBABStringIsSponsoredBadge((NSString *)t)) {
                    return YES;
                }
            }
        } @catch (__unused NSException *e) {
        }
    }

    if (view.layer) {
        NSInteger ownLayerBudget = 1;
        if (FBABLayerContainsSponsoredBadge(view.layer, 9, &ownLayerBudget)) {
            return YES;
        }
        if (view.layer.sublayers.count > 0) {
            NSInteger layerBudget = 32;
            for (CALayer *sub in view.layer.sublayers) {
                if (sub.delegate == nil || ![sub.delegate isKindOfClass:[UIView class]]) {
                    if (FBABLayerContainsSponsoredBadge(sub, 0, &layerBudget)) {
                        return YES;
                    }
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
    while (v && hops < 6) {
        if ([v isKindOfClass:[UICollectionView class]]) {
            return (UICollectionView *)v;
        }
        v = v.superview;
        hops++;
    }
    return nil;
}

static UICollectionViewCell *FBABEnclosingCollectionViewCell(UIView * _Nullable view) {
    UIView *v = view;
    int hops = 0;
    while (v && hops < 16) {
        if ([v isKindOfClass:[UICollectionViewCell class]]) {
            return (UICollectionViewCell *)v;
        }
        v = v.superview;
        hops++;
    }
    return nil;
}

static BOOL FBABIsVerticalFeedCollectionView(UICollectionView * _Nullable cv) {
    if (!cv) return NO;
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

static NSMutableIndexSet *FBABSponsoredSectionsForCV(UICollectionView *cv, BOOL create) {
    if (!cv) return nil;
    NSMutableIndexSet *set = objc_getAssociatedObject(cv, kFBABSponsoredSectionsKey);
    if (!set && create) {
        set = [NSMutableIndexSet new];
        objc_setAssociatedObject(cv, kFBABSponsoredSectionsKey, set, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return set;
}

static void FBABHideCell(UICollectionViewCell *cell) {
    objc_setAssociatedObject(cell, kFBABCellIsAdKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    cell.hidden = YES;
    cell.alpha = 0.0;
    cell.userInteractionEnabled = NO;
    cell.clipsToBounds = YES;
    CGRect f = cell.frame;
    if (f.size.height > 1.0) {
        f.size.height = 0.01;
        cell.frame = f;
    }
}

static void FBABRestoreCell(UICollectionViewCell *cell) {
    objc_setAssociatedObject(cell, kFBABCellIsAdKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (cell.hidden && cell.alpha == 0.0) {
        cell.hidden = NO;
        cell.alpha = 1.0;
        cell.userInteractionEnabled = YES;
    }
}

static void FBABScheduleLayoutInvalidateIfNeeded(UICollectionView *cv) {
    if (!cv || !cv.window) return;
    NSNumber *pending = objc_getAssociatedObject(cv, kFBABInvalidatePendingKey);
    if (pending.boolValue) return;
    objc_setAssociatedObject(cv, kFBABInvalidatePendingKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UICollectionView *weakCV = cv;
    dispatch_async(dispatch_get_main_queue(), ^{
        UICollectionView *strongCV = weakCV;
        if (!strongCV) return;
        objc_setAssociatedObject(strongCV, kFBABInvalidatePendingKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        @try {
            [strongCV.collectionViewLayout invalidateLayout];
        } @catch (__unused NSException *e) {
        }
    });
}

static void FBABMarkCellAndSectionAsAd(UICollectionViewCell *cell) {
    UICollectionView *cv = FBABParentCollectionView(cell);
    if (!FBABIsVerticalFeedCollectionView(cv)) {
        return;
    }
    FBABHideCell(cell);
    NSIndexPath *ip = [cv indexPathForCell:cell];
    if (ip && [cv numberOfSections] > 1) {
        NSMutableIndexSet *set = FBABSponsoredSectionsForCV(cv, YES);
        BOOL newlyAdded = ![set containsIndex:ip.section];
        [set addIndex:ip.section];
        for (UICollectionViewCell *other in cv.visibleCells) {
            if (other == cell) continue;
            NSIndexPath *otherIP = [cv indexPathForCell:other];
            if (otherIP && otherIP.section == ip.section) {
                FBABHideCell(other);
            }
        }
        if (newlyAdded) {
            FBABScheduleLayoutInvalidateIfNeeded(cv);
        }
    }
}

static void FBABMarkLayerEnclosingCellAsAd(CALayer * _Nullable layer) {
    __weak CALayer *weakLayer = layer;
    dispatch_async(dispatch_get_main_queue(), ^{
        CALayer *cur = weakLayer;
        int hops = 0;
        while (cur && hops < 24) {
            if ([cur.delegate isKindOfClass:[UIView class]]) {
                UICollectionViewCell *cell = FBABEnclosingCollectionViewCell((UIView *)cur.delegate);
                if (cell) {
                    FBABMarkCellAndSectionAsAd(cell);
                }
                break;
            }
            cur = cur.superlayer;
            hops++;
        }
    });
}

static void FBABMarkViewEnclosingCellAsAd(UIView * _Nullable view) {
    __weak UIView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strongView = weakView;
        if (!strongView) return;
        UICollectionViewCell *cell = FBABEnclosingCollectionViewCell(strongView);
        if (cell) {
            FBABMarkCellAndSectionAsAd(cell);
        }
    });
}

static void FBABEvaluateAndHideCell(UICollectionViewCell *cell) {
    UICollectionView *cv = FBABParentCollectionView(cell);
    if (!FBABIsVerticalFeedCollectionView(cv)) {
        return;
    }

    NSIndexPath *ip = [cv indexPathForCell:cell];
    NSMutableIndexSet *sponsoredSections = FBABSponsoredSectionsForCV(cv, NO);
    if (ip && sponsoredSections && [sponsoredSections containsIndex:ip.section]) {
        FBABHideCell(cell);
        return;
    }

    if (FBABObjectLooksLikeSponsoredModel(cell, 0)) {
        FBABMarkCellAndSectionAsAd(cell);
        return;
    }

    NSInteger budget = 240;
    BOOL isAd = FBABViewContainsSponsoredBadge(cell.contentView, 0, &budget);
    if (isAd) {
        FBABMarkCellAndSectionAsAd(cell);
    } else {
        FBABRestoreCell(cell);
    }
}

// Direct Facebook v588+ text layer/view hooks (Frida-verified: FBRichTextLayer & FBRichTextView)
%hook FBRichTextLayer

- (void)setAttributedString:(NSAttributedString *)attributedString {
    %orig;
    if (FBABAttributedStringIsSponsored(attributedString)) {
        FBABMarkLayerEnclosingCellAsAd((CALayer *)self);
    }
}

%end

%hook FBRichTextView

- (void)setAttributedString:(NSAttributedString *)attributedString {
    %orig;
    if (FBABAttributedStringIsSponsored(attributedString)) {
        FBABMarkViewEnclosingCellAsAd((UIView *)self);
    }
}

- (void)setText:(NSString *)text {
    %orig;
    if (FBABStringIsSponsoredBadge(text)) {
        FBABMarkViewEnclosingCellAsAd((UIView *)self);
    }
}

%end

// Legacy ComponentKit fallback for older Facebook versions
%hook CKTextComponentLayer

- (void)setRenderer:(id)renderer {
    %orig;
    if (renderer && FBABRendererIsSponsored(renderer)) {
        FBABMarkLayerEnclosingCellAsAd((CALayer *)self);
    }
}

%end

%hook CKTextComponentView

- (void)setRenderer:(id)renderer {
    %orig;
    if (renderer && FBABRendererIsSponsored(renderer)) {
        FBABMarkViewEnclosingCellAsAd((UIView *)self);
    }
}

%end

// Collapse sponsored section layout attributes to prevent blank feed gaps
static void FBABCollapseLayoutAttributesIfSponsored(UICollectionView * _Nullable cv, UICollectionViewLayoutAttributes * _Nullable attrs) {
    if (!cv || !attrs || attrs.representedElementCategory != UICollectionElementCategoryCell) return;
    NSMutableIndexSet *set = FBABSponsoredSectionsForCV(cv, NO);
    if (set.count == 0) return;
    if (attrs.indexPath && [set containsIndex:attrs.indexPath.section]) {
        CGRect f = attrs.frame;
        f.size.height = 0.01;
        attrs.frame = f;
        attrs.hidden = YES;
        attrs.alpha = 0.0;
    }
}

%hook IGListCollectionViewLayout

- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)rect {
    NSArray<UICollectionViewLayoutAttributes *> *list = %orig;
    UICollectionView *cv = [(UICollectionViewLayout *)self collectionView];
    NSMutableIndexSet *set = FBABSponsoredSectionsForCV(cv, NO);
    if (set.count > 0 && list.count > 0) {
        for (UICollectionViewLayoutAttributes *attrs in list) {
            FBABCollapseLayoutAttributesIfSponsored(cv, attrs);
        }
    }
    return list;
}

- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewLayoutAttributes *attrs = %orig;
    FBABCollapseLayoutAttributesIfSponsored([(UICollectionViewLayout *)self collectionView], attrs);
    return attrs;
}

%end

%hook UICollectionViewFlowLayout

- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)rect {
    NSArray<UICollectionViewLayoutAttributes *> *list = %orig;
    UICollectionView *cv = self.collectionView;
    NSMutableIndexSet *set = FBABSponsoredSectionsForCV(cv, NO);
    if (set.count > 0 && list.count > 0) {
        for (UICollectionViewLayoutAttributes *attrs in list) {
            FBABCollapseLayoutAttributesIfSponsored(cv, attrs);
        }
    }
    return list;
}

- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewLayoutAttributes *attrs = %orig;
    FBABCollapseLayoutAttributesIfSponsored(self.collectionView, attrs);
    return attrs;
}

%end

%hook UICollectionView

- (void)reloadData {
    NSMutableIndexSet *set = FBABSponsoredSectionsForCV(self, NO);
    [set removeAllIndexes];
    %orig;
}

- (void)layoutSubviews {
    %orig;
    NSMutableIndexSet *set = FBABSponsoredSectionsForCV(self, NO);
    if (set.count > 0 && FBABIsVerticalFeedCollectionView(self)) {
        for (UICollectionViewCell *cell in self.visibleCells) {
            NSIndexPath *ip = [self indexPathForCell:cell];
            if (ip && [set containsIndex:ip.section]) {
                FBABHideCell(cell);
            }
        }
    }
}

%end

%hook UICollectionViewCell

- (void)prepareForReuse {
    %orig;
    NSNumber *wasAd = objc_getAssociatedObject(self, kFBABCellIsAdKey);
    if (wasAd.boolValue) {
        FBABRestoreCell(self);
    }
}

- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)layoutAttributes {
    %orig;
    NSNumber *isAd = objc_getAssociatedObject(self, kFBABCellIsAdKey);
    if (isAd.boolValue) {
        FBABHideCell(self);
    }
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        FBABEvaluateAndHideCell(self);
        __weak UICollectionViewCell *weakCell = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            UICollectionViewCell *strongCell = weakCell;
            if (strongCell && strongCell.window) {
                FBABEvaluateAndHideCell(strongCell);
            }
        });
    }
}

- (void)layoutSubviews {
    %orig;
    if (self.window && self.bounds.size.height > 20.0) {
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
// 4. Video Ad Break & Instream Ad Controllers (Frida-verified on FB v588.1.0)
// ----------------------------------------------------------------------------

%hook FBInstreamAdController
- (void)startTrackingIfNeeded { return; }
- (void)resumeAdBreakVideo { return; }
- (void)playFullscreenEntrypointAdIfPossible { return; }
- (void)setShouldShowAdPod:(BOOL)show { %orig(NO); }
%end

%hook FBInstreamAdControllerManager
- (void)registerController:(id)controller videoID:(id)videoID { return; }
%end

%hook FBInstreamAdVODCommercialBreakController
- (void)_startMidRollAd { return; }
- (void)playFullscreenEntrypointAdIfPossible { return; }
- (void)fetchFullscreenEntrypointAdWithIsPrefetch:(BOOL)isPrefetch { return; }
- (void)startTapAdsIfPossible { return; }
- (void)startEventTriggeredNIIfPossible { return; }
- (BOOL)shouldStartPreRollFetchingFromSource:(id)src isPrefetch:(BOOL)p entryVideoInlineWatchTime:(double)t1 entryVideoSocialPlayerWatchTime:(double)t2 { return NO; }
- (void)fetchPreRollAdFromSource:(id)src isPrefetch:(BOOL)p entryVideoInlineWatchTime:(double)t1 entryVideoSocialPlayerWatchTime:(double)t2 { return; }
%end

%hook FBInstreamAdLiveCommercialBreakController
- (BOOL)isAdPodsEnabled { return NO; }
- (void)_startPreAdTransition { return; }
- (void)_startUnifiedAd { return; }
- (void)_startMidRollAd { return; }
- (void)startTapAdsIfPossible { return; }
- (void)startEventTriggeredNIIfPossible { return; }
- (BOOL)shouldStartPreRollFetchingFromSource:(id)src isPrefetch:(BOOL)p entryVideoInlineWatchTime:(double)t1 entryVideoSocialPlayerWatchTime:(double)t2 { return NO; }
- (void)fetchPreRollAdFromSource:(id)src isPrefetch:(BOOL)p entryVideoInlineWatchTime:(double)t1 entryVideoSocialPlayerWatchTime:(double)t2 { return; }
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
        [path containsString:@"/video_ad_break"] ||
        [path containsString:@"/ad_impression"] ||
        [path containsString:@"/ads_logging"] ||
        [path containsString:@"/sponsored_logging"]) {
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
