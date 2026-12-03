#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// ============================================================================
// XAdBlocker v1.1.0 — Multi-layer X (Twitter) iOS Ad Blocker
// Layers:
//   1. GraphQL / URT JSON filtering (Home, Replies, Search, Explore, Pre-roll)
//   2. ObjC Timeline ViewModel filtering (TFNItemsDataViewController / URT)
//   3. Dynamic Video Pre-roll Ad Manager hooks
//   4. Network-level promoted / external ad SDK blocking
// ============================================================================

// ----------------------------------------------------------------------------
// 1. GraphQL / URT JSON Response Filtering (works for ObjC & Swift URT!)
// ----------------------------------------------------------------------------

static BOOL XABEntryIDIsPromoted(id _Nullable entryIdVal) {
    if (![entryIdVal isKindOfClass:[NSString class]]) return NO;
    NSString *lower = [(NSString *)entryIdVal lowercaseString];
    if ([lower hasPrefix:@"cursor-"]) return NO;
    return [lower containsString:@"promoted-tweet"] ||
           [lower containsString:@"promotedtweet"] ||
           [lower containsString:@"promoted-trend"] ||
           [lower containsString:@"promoted_trend"] ||
           [lower containsString:@"promoted-user"] ||
           [lower containsString:@"promoted-module"] ||
           [lower containsString:@"promoted-conversation"] ||
           [lower hasPrefix:@"promoted-"] ||
           [lower containsString:@"google-ad"] ||
           [lower containsString:@"native-ad"];
}

static BOOL XABDictIsPromotedURTItem(NSDictionary *dict) {
    if (![dict isKindOfClass:[NSDictionary class]]) return NO;

    if (XABEntryIDIsPromoted(dict[@"entryId"]) || XABEntryIDIsPromoted(dict[@"entry_id"])) {
        return YES;
    }

    if (dict[@"promotedMetadata"] && dict[@"promotedMetadata"] != [NSNull null]) {
        return YES;
    }
    if (dict[@"promoted_metadata"] && dict[@"promoted_metadata"] != [NSNull null]) {
        return YES;
    }
    if (dict[@"adMetadataContainer"] && dict[@"adMetadataContainer"] != [NSNull null]) {
        return YES;
    }

    id content = dict[@"content"];
    if ([content isKindOfClass:[NSDictionary class]]) {
        NSDictionary *cDict = (NSDictionary *)content;
        id itemContent = cDict[@"itemContent"];
        if ([itemContent isKindOfClass:[NSDictionary class]]) {
            NSDictionary *ic = (NSDictionary *)itemContent;
            if ((ic[@"promotedMetadata"] && ic[@"promotedMetadata"] != [NSNull null]) ||
                (ic[@"adMetadataContainer"] && ic[@"adMetadataContainer"] != [NSNull null])) {
                return YES;
            }
            id tweetResults = ic[@"tweet_results"];
            if ([tweetResults isKindOfClass:[NSDictionary class]]) {
                id res = ((NSDictionary *)tweetResults)[@"result"];
                if ([res isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *rDict = (NSDictionary *)res;
                    if (rDict[@"promotedMetadata"] && rDict[@"promotedMetadata"] != [NSNull null]) {
                        return YES;
                    }
                }
            }
        }
        id clientEventInfo = cDict[@"clientEventInfo"];
        if ([clientEventInfo isKindOfClass:[NSDictionary class]]) {
            NSDictionary *cei = (NSDictionary *)clientEventInfo;
            id comp = cei[@"component"];
            if ([comp isKindOfClass:[NSString class]]) {
                NSString *cl = [(NSString *)comp lowercaseString];
                if ([cl isEqualToString:@"promoted"] || [cl isEqualToString:@"google_native_ad"]) {
                    return YES;
                }
            }
            id details = cei[@"details"];
            if ([details isKindOfClass:[NSDictionary class]]) {
                id td = ((NSDictionary *)details)[@"timelinesDetails"];
                if ([td isKindOfClass:[NSDictionary class]]) {
                    id inj = ((NSDictionary *)td)[@"injectionType"];
                    if ([inj isKindOfClass:[NSString class]] &&
                        [[(NSString *)inj lowercaseString] containsString:@"promoted"]) {
                        return YES;
                    }
                }
            }
        }
    }

    id item = dict[@"item"];
    if ([item isKindOfClass:[NSDictionary class]]) {
        if (XABDictIsPromotedURTItem((NSDictionary *)item)) {
            return YES;
        }
        id itemContent = ((NSDictionary *)item)[@"itemContent"];
        if ([itemContent isKindOfClass:[NSDictionary class]]) {
            NSDictionary *ic = (NSDictionary *)itemContent;
            if ((ic[@"promotedMetadata"] && ic[@"promotedMetadata"] != [NSNull null]) ||
                (ic[@"adMetadataContainer"] && ic[@"adMetadataContainer"] != [NSNull null])) {
                return YES;
            }
        }
    }

    return NO;
}

static id XABSanitizeJSONObject(id obj, NSInteger depth, BOOL *modified) {
    if (!obj || depth > 10) return obj;

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *mut = nil;

        // Strip video pre-roll ad payloads
        for (NSString *adKey in @[@"preroll_metadata", @"prerollMetadata", @"ad_breaks"]) {
            if (dict[adKey] && dict[adKey] != [NSNull null]) {
                if (!mut) mut = [dict mutableCopy];
                [mut removeObjectForKey:adKey];
                *modified = YES;
            }
        }

        // Filter URT entry/item arrays
        for (NSString *listKey in @[@"entries", @"items", @"moduleItems"]) {
            id listVal = (mut ? mut[listKey] : dict[listKey]);
            if ([listVal isKindOfClass:[NSArray class]]) {
                NSArray *arr = (NSArray *)listVal;
                NSMutableArray *filtered = nil;
                for (NSUInteger i = 0; i < arr.count; i++) {
                    id elem = arr[i];
                    if ([elem isKindOfClass:[NSDictionary class]] && XABDictIsPromotedURTItem((NSDictionary *)elem)) {
                        if (!filtered) {
                            filtered = [[arr subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                        }
                        *modified = YES;
                        continue;
                    }
                    // Also recurse into module entries (e.g. conversationthread / carousel)
                    id cleanElem = elem;
                    if ([elem isKindOfClass:[NSDictionary class]]) {
                        BOOL elemMod = NO;
                        cleanElem = XABSanitizeJSONObject(elem, depth + 1, &elemMod);
                        if (elemMod) {
                            if (!filtered) {
                                filtered = [[arr subarrayWithRange:NSMakeRange(0, i)] mutableCopy];
                            }
                            *modified = YES;
                        }
                    }
                    if (filtered) {
                        [filtered addObject:cleanElem];
                    }
                }
                if (filtered) {
                    if (!mut) mut = [dict mutableCopy];
                    mut[listKey] = filtered;
                }
            }
        }

        // Recurse into known X GraphQL / URT container keys
        static NSArray<NSString *> *containerKeys = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            containerKeys = @[
                @"data", @"home", @"home_timeline_urt", @"timeline", @"timeline_v2",
                @"instructions", @"threaded_conversation_with_injections_v2",
                @"search_by_raw_query", @"search_timeline", @"explore_page", @"body",
                @"user", @"result", @"content", @"entry", @"addEntries", @"globalObjects"
            ];
        });

        for (NSString *key in containerKeys) {
            id child = (mut ? mut[key] : dict[key]);
            if ([child isKindOfClass:[NSDictionary class]] || [child isKindOfClass:[NSArray class]]) {
                BOOL childMod = NO;
                id cleaned = XABSanitizeJSONObject(child, depth + 1, &childMod);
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
        if (arr.count == 0 || arr.count > 120) return arr;
        NSMutableArray *mut = nil;
        for (NSUInteger i = 0; i < arr.count; i++) {
            id item = arr[i];
            if ([item isKindOfClass:[NSDictionary class]]) {
                BOOL itemMod = NO;
                id cleaned = XABSanitizeJSONObject(item, depth + 1, &itemMod);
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
    if (!result || data.length < 128) {
        return result;
    }
    @try {
        if ([result isKindOfClass:[NSDictionary class]]) {
            BOOL modified = NO;
            id cleaned = XABSanitizeJSONObject(result, 0, &modified);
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
// 2. ObjC Timeline ViewModel Filtering
// ----------------------------------------------------------------------------

@protocol XABTrackableItem <NSObject>
@optional
- (BOOL)isPromoted;
- (BOOL)isPromotedContent;
- (BOOL)isAd;
- (BOOL)isGoogleNativeAd;
- (id)promotedContent;
- (id)promotedMetadata;
- (id)adMetadataContainer;
- (id)entryID;
- (id)entryId;
- (id)status;
- (id)statusViewModel;
@end

static BOOL XABObjectIsPromoted(id _Nullable obj) {
    if (!obj) return NO;

    NSString *clsName = NSStringFromClass([obj class]);
    if ([clsName containsString:@"Promoted"] ||
        [clsName containsString:@"GoogleNativeAd"] ||
        [clsName containsString:@"NativeAdViewModel"] ||
        [clsName containsString:@"AdItemViewModel"] ||
        [clsName containsString:@"Sponsored"]) {
        return YES;
    }

    @try {
        if ([obj respondsToSelector:@selector(isPromoted)] && [(id<XABTrackableItem>)obj isPromoted]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isPromotedContent)] && [(id<XABTrackableItem>)obj isPromotedContent]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isAd)] && [(id<XABTrackableItem>)obj isAd]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(isGoogleNativeAd)] && [(id<XABTrackableItem>)obj isGoogleNativeAd]) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(promotedContent)]) {
            id promo = [(id<XABTrackableItem>)obj promotedContent];
            if (promo != nil && promo != [NSNull null]) {
                return YES;
            }
        }
        if ([obj respondsToSelector:@selector(promotedMetadata)]) {
            id pm = [(id<XABTrackableItem>)obj promotedMetadata];
            if (pm != nil && pm != [NSNull null]) {
                return YES;
            }
        }
        if ([obj respondsToSelector:@selector(adMetadataContainer)]) {
            id am = [(id<XABTrackableItem>)obj adMetadataContainer];
            if (am != nil && am != [NSNull null]) {
                return YES;
            }
        }
        if ([obj respondsToSelector:@selector(entryID)] && XABEntryIDIsPromoted([(id<XABTrackableItem>)obj entryID])) {
            return YES;
        }
        if ([obj respondsToSelector:@selector(entryId)] && XABEntryIDIsPromoted([(id<XABTrackableItem>)obj entryId])) {
            return YES;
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

%hook TFNItemsDataViewController

- (void)setSections:(NSArray *)sections {
    %orig(XABFilterPromotedSections(sections));
}

- (void)setSections:(NSArray *)sections restoreScrollPosition:(BOOL)restore {
    %orig(XABFilterPromotedSections(sections), restore);
}

- (void)updateSections:(NSArray *)sections {
    %orig(XABFilterPromotedSections(sections));
}

- (void)updateSections:(NSArray *)sections completion:(id)completion {
    %orig(XABFilterPromotedSections(sections), completion);
}

- (void)updateSections:(NSArray *)sections withRowAnimation:(UITableViewRowAnimation)animation {
    %orig(XABFilterPromotedSections(sections), animation);
}

- (void)updateSections:(NSArray *)sections withRowAnimation:(UITableViewRowAnimation)animation completion:(id)completion {
    %orig(XABFilterPromotedSections(sections), animation, completion);
}

- (void)updateSections:(NSArray *)sections reconfigureItemIdentifiers:(id)ids withRowAnimation:(UITableViewRowAnimation)animation completion:(id)completion {
    %orig(XABFilterPromotedSections(sections), ids, animation, completion);
}

%end

// ----------------------------------------------------------------------------
// 3. Video Pre-roll & Dynamic Ad Controllers (Frida-verified on X v12.46.1)
// ----------------------------------------------------------------------------

%hook TAFDynamicVideoAdManager

- (void)fetchAdForStatusID:(id)statusID
              impressionID:(id)impID
               liveEventID:(id)liveID
                    scribe:(id)scribe
           displayLocation:(NSInteger)loc
         completionHandler:(void (^)(id, NSError *))completion {
    if (completion) {
        completion(nil, nil);
    }
}

- (void)prefetchDynamicAdsForVideoAdsTweetsIfNeeded:(id)tweets
                                      withAccountID:(id)accountID
                                      userReference:(id)userRef
                                             scribe:(id)scribe
                                  includeLongVideos:(BOOL)includeLong
                                auditAllowedUserIDs:(id)allowed {
    return;
}

%end

%hook TAVTwitterDynamicAdProvider

- (void)provideAdWithCompletion:(void (^)(id, NSError *))completion {
    if (completion) {
        completion(nil, nil);
    }
}

%end

// ----------------------------------------------------------------------------
// 4. Network-Level Ad / Pre-roll Blocking
// ----------------------------------------------------------------------------

static BOOL XABShouldBlockURL(NSURL * _Nullable url) {
    NSString *host = url.host.lowercaseString;
    if (host.length == 0) return NO;

    if ([host hasSuffix:@"doubleclick.net"] ||
        [host hasSuffix:@"googlesyndication.com"] ||
        [host hasSuffix:@"googleadservices.com"] ||
        [host hasSuffix:@"imasdk.googleapis.com"]) {
        return YES;
    }

    NSString *path = url.path.lowercaseString;
    if ([path containsString:@"/promoted_content/"] ||
        [path containsString:@"/1.1/ads/"] ||
        [path containsString:@"/video/preroll"]) {
        return YES;
    }
    return NO;
}

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (XABShouldBlockURL(request.URL)) {
        NSURLRequest *blankReq = [NSURLRequest requestWithURL:[NSURL URLWithString:@"about:blank"]];
        NSURLSessionDataTask *task = %orig(blankReq, completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (XABShouldBlockURL(url)) {
        NSURLSessionDataTask *task = %orig([NSURL URLWithString:@"about:blank"], completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

%end
