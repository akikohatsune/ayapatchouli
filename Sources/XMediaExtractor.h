#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, XMediaType) {
    XMediaTypeUnknown = 0,
    XMediaTypePhoto = 1,
    XMediaTypeGIF = 2,
    XMediaTypeVideo = 3
};

@interface XMediaVariant : NSObject
@property (nonatomic, copy) NSString *urlString;
@property (nonatomic, copy, nullable) NSString *contentType;
@property (nonatomic, assign) NSInteger bitrate;
@property (nonatomic, copy, readonly) NSString *displayTitle;
@end

@interface XMediaItem : NSObject
@property (nonatomic, assign) XMediaType type;
@property (nonatomic, copy, nullable) NSString *bestURLString;
@property (nonatomic, strong) NSArray<XMediaVariant *> *variants;
@property (nonatomic, strong, nullable) UIImage *fallbackImage;
@end

@interface XMediaExtractor : NSObject

/// Extracts the currently displayed photo, GIF, or video from T1SlideshowViewController.
+ (nullable XMediaItem *)extractMediaFromSlideshowController:(UIViewController *)slideshowVC;

/// Upgrades a Twitter pbs.twimg.com image URL to request original quality (name=orig).
+ (NSString *)originalQualityImageURLString:(NSString *)urlString;

@end

NS_ASSUME_NONNULL_END
