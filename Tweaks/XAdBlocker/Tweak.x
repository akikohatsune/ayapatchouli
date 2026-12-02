#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

@protocol XABTrackableItem <NSObject>
@optional
- (BOOL)isPromoted;
- (BOOL)isAd;
- (id)promotedContent;
- (id)status;
- (id)statusViewModel;
@end

static BOOL XABObjectIsPromoted(id _Nullable obj) {
    if (!obj) return NO;

    NSString *clsName = NSStringFromClass([obj class]);
    if ([clsName containsString:@"Promoted"] ||
        [clsName containsString:@"GoogleNativeAd"] ||
        [clsName containsString:@"NativeAdViewModel"] ||
        [clsName containsString:@"AdItemViewModel"]) {
        return YES;
    }

    @try {
        if ([obj respondsToSelector:@selector(isPromoted)] && [(id<XABTrackableItem>)obj isPromoted]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isAd)] && [(id<XABTrackableItem>)obj isAd]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(promotedContent)]) {
            id promo = [(id<XABTrackableItem>)obj promotedContent];
            if (promo != nil) {
                return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }

    return NO;
}

static BOOL XABIsPromotedTimelineItem(id _Nullable item) {
    if (!item) return NO;
    if (XABObjectIsPromoted(item)) return YES;

    @try {
        if ([item respondsToSelector:@selector(status)]) {
            id status = [(id<XABTrackableItem>)item status];
            if (XABObjectIsPromoted(status)) return YES;
        }
        if ([item respondsToSelector:@selector(statusViewModel)]) {
            id svm = [(id<XABTrackableItem>)item statusViewModel];
            if (XABObjectIsPromoted(svm)) return YES;
            if ([svm respondsToSelector:@selector(status)]) {
                id status = [(id<XABTrackableItem>)svm status];
                if (XABObjectIsPromoted(status)) return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }

    return NO;
}

static NSArray *XABFilterPromotedSections(NSArray *sections) {
    if (![sections isKindOfClass:[NSArray class]] || sections.count == 0) {
        return sections;
    }

    BOOL modified = NO;
    NSMutableArray *filteredSections = [NSMutableArray arrayWithCapacity:sections.count];

    for (id section in sections) {
        if ([section isKindOfClass:[NSArray class]]) {
            NSArray *items = (NSArray *)section;
            NSMutableArray *cleanItems = [NSMutableArray arrayWithCapacity:items.count];
            for (id item in items) {
                if (XABIsPromotedTimelineItem(item)) {
                    modified = YES;
                    continue;
                }
                [cleanItems addObject:item];
            }
            if (cleanItems.count > 0 || items.count == 0) {
                [filteredSections addObject:cleanItems];
            } else {
                modified = YES;
            }
        } else {
            [filteredSections addObject:section];
        }
    }

    return modified ? filteredSections : sections;
}

// Filters Promoted Tweets, Reply Ads, Search Ads, and Promoted Trends
%hook TFNItemsDataViewController

- (void)setSections:(NSArray *)sections {
    %orig(XABFilterPromotedSections(sections));
}

%end

// Disables dynamic pre-roll video ads when present
%hook TFNTwitterDynamicVideoAdManager

- (BOOL)isDynamicAdEnabled {
    return NO;
}

%end
