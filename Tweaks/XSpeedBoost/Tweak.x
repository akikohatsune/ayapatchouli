#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// ============================================================================
// XSpeedBoost v1.1.0 — Performance & Scroll Smoothness Tweak for X (Twitter)
//   1. Disables Scribe / Telemetry logging & SQLite writes (ObjC + Network)
//   2. Disables LivePipeline / real-time counter relayouts during scrolling
//   3. Disables built-in performance/frame profiler overhead
//   4. Balanced NSURLCache tuning to avoid Jetsam & avatar re-decode stutters
// ============================================================================

// 1. Disable heavy Scribe / Telemetry event logging & SQLite disk writes (Frida-verified on X v12.46.1)
%hook TFNTwitterScribe

- (void)logAction:(id)action page:(id)page section:(id)section component:(id)component element:(id)element parameters:(id)parameters {
    return;
}

- (void)logAction:(id)action page:(id)page section:(id)section component:(id)component parameters:(id)parameters {
    return;
}

- (void)logEvent:(id)event parameters:(id)parameters {
    return;
}

- (void)logPerformanceEvent:(id)event size:(long long)size {
    return;
}

%end

%hook TFSScribe

- (void)enqueueEvent:(id)event {
    return;
}

- (void)enqueueEvent:(id)event timestamp:(id)ts {
    return;
}

- (void)enqueueImpression:(id)impression eventName:(id)eventName query:(id)query group:(id)group {
    return;
}

- (void)enqueueImpression:(id)impression eventName:(id)eventName query:(id)query group:(id)group timestamp:(id)ts {
    return;
}

%end

%hook TFNTwitterPromotedEventLogger

- (void)logEventWithParameters:(id)params {
    return;
}

- (void)logEventWithParameters:(id)params scribeContext:(id)ctx {
    return;
}

- (void)logImpressionEventIfNeededUsingInput:(id)input viewController:(id)vc extraParameters:(id)extra {
    return;
}

- (void)flush:(id)arg {
    return;
}

%end

// 2. Disable LivePipeline subscriptions that cause scroll micro-stutters (Frida-verified on X v12.46.1)
%hook TLPClient

- (void)subscribe:(id)subscription {
    return;
}

- (void)updateSubscriptions:(id)subs unsubscribe:(id)unsubs {
    return;
}

%end

// 4. Block background telemetry / live_pipeline HTTP spam (catches Swift callers too)
static BOOL XSBShouldBlockTelemetryURL(NSURL * _Nullable url) {
    NSString *path = url.path.lowercaseString;
    if (path.length == 0) return NO;

    return [path containsString:@"/1.1/jot/"] ||
           [path containsString:@"/i/api/1.1/jot/"] ||
           [path containsString:@"/1.1/live_pipeline/"] ||
           [path containsString:@"/i/api/1.1/live_pipeline/"] ||
           [path containsString:@"/1.1/promoted_content/log"];
}

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (XSBShouldBlockTelemetryURL(request.URL)) {
        NSURLRequest *blankReq = [NSURLRequest requestWithURL:[NSURL URLWithString:@"about:blank"]];
        NSURLSessionDataTask *task = %orig(blankReq, completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    if (XSBShouldBlockTelemetryURL(url)) {
        NSURLSessionDataTask *task = %orig([NSURL URLWithString:@"about:blank"], completionHandler);
        [task cancel];
        return task;
    }
    return %orig;
}

%end

// 5. Balanced NSURLCache memory cap (32 MB avoids re-decode stutter & Jetsam)
%ctor {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            NSURLCache *cache = [NSURLCache sharedURLCache];
            if (cache.memoryCapacity > 32 * 1024 * 1024) {
                cache.memoryCapacity = 32 * 1024 * 1024;
            }
        }];

        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidReceiveMemoryWarningNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            [[NSURLCache sharedURLCache] removeAllCachedResponses];
        }];
    }
}
