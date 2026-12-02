#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

@protocol XMMTrackableItem <NSObject>
@optional
- (BOOL)isPromoted;
- (BOOL)isAd;
- (id)promotedContent;
- (id)status;
- (id)statusViewModel;
@end

static BOOL XMMObjectIsPromoted(id _Nullable obj) {
    if (!obj) return NO;

    NSString *clsName = NSStringFromClass([obj class]);
    if ([clsName containsString:@"Promoted"] ||
        [clsName containsString:@"GoogleNativeAd"] ||
        [clsName containsString:@"NativeAdViewModel"] ||
        [clsName containsString:@"AdItemViewModel"]) {
        return YES;
    }

    @try {
        if ([obj respondsToSelector:@selector(isPromoted)] && [(id<XMMTrackableItem>)obj isPromoted]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isAd)] && [(id<XMMTrackableItem>)obj isAd]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(promotedContent)]) {
            id promo = [(id<XMMTrackableItem>)obj promotedContent];
            if (promo != nil) {
                return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }

    return NO;
}

static BOOL XMMIsPromotedTimelineItem(id _Nullable item) {
    if (!item) return NO;
    if (XMMObjectIsPromoted(item)) return YES;

    @try {
        if ([item respondsToSelector:@selector(status)]) {
            id status = [(id<XMMTrackableItem>)item status];
            if (XMMObjectIsPromoted(status)) return YES;
        }
        if ([item respondsToSelector:@selector(statusViewModel)]) {
            id svm = [(id<XMMTrackableItem>)item statusViewModel];
            if (XMMObjectIsPromoted(svm)) return YES;
            if ([svm respondsToSelector:@selector(status)]) {
                id status = [(id<XMMTrackableItem>)svm status];
                if (XMMObjectIsPromoted(status)) return YES;
            }
        }
    } @catch (__unused NSException *e) {
    }

    return NO;
}

static NSArray *XMMFilterPromotedSections(NSArray *sections) {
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
                if (XMMIsPromotedTimelineItem(item)) {
                    modified = YES;
                    continue;
                }
                [cleanItems addObject:item];
            }
            if (cleanItems.count > 0 || items.count == 0) {
                [filteredSections addObject:cleanItems];
            } else {
                // Entire section was an ad-only section; drop it cleanly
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
    %orig(XMMFilterPromotedSections(sections));
}

%end

// Disables dynamic pre-roll video ads when present
%hook TFNTwitterDynamicVideoAdManager

- (BOOL)isDynamicAdEnabled {
    return NO;
}

%end
