#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// 1. Disable heavy Scribe / Telemetry event logging & SQLite disk writes while scrolling
%hook TFNTwitterScribe

- (void)logAction:(id)action page:(id)page section:(id)section component:(id)component element:(id)element parameters:(id)parameters {
    return;
}

- (void)logEvent:(id)event parameters:(id)parameters {
    return;
}

- (void)logImpressions:(id)impressions {
    return;
}

- (void)logPerformanceEvent:(id)event duration:(double)duration impressionId:(id)impId metadata:(id)metadata size:(long long)size {
    return;
}

%end

%hook TFSScribe

- (void)enqueueEvent:(id)event {
    return;
}

- (void)enqueueImpression:(id)impression eventName:(id)eventName query:(id)query {
    return;
}

%end

// 2. Disable LivePipeline & real-time engagement counter relayouts that cause scroll micro-stutters
%hook T1StatusLiveEngagementManager

- (BOOL)isEnabled {
    return NO;
}

%end

%hook T1LivePipelineClient

- (BOOL)isEnabled {
    return NO;
}

%end

%hook TLPClient

- (void)subscribeWithConfig:(id)config topic:(id)topic delegate:(id)delegate {
    return;
}

%end

// 3. Disable built-in frame/performance profiler overhead
%hook TFNPerformanceMetric

- (void)start {
    return;
}

- (void)stop {
    return;
}

- (void)report {
    return;
}

%end

// 4. Keep NSURLCache memory footprint lean to reduce Jetsam/RAM stutters on iOS 15
%ctor {
    @autoreleasepool {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                          object:nil
                                                           queue:[NSOperationQueue mainQueue]
                                                      usingBlock:^(__unused NSNotification *note) {
            NSURLCache *cache = [NSURLCache sharedURLCache];
            if (cache.memoryCapacity > 16 * 1024 * 1024) {
                cache.memoryCapacity = 16 * 1024 * 1024;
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
