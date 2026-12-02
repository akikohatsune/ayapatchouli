#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface XMediaDownloader : NSObject

+ (instancetype)sharedDownloader;

/// Downloads an image from URL and saves it directly to Photos.
- (void)downloadImageFromURLString:(NSString *)urlString;

/// Downloads a video or GIF (MP4) from URL and saves it directly to Photos.
- (void)downloadVideoFromURLString:(NSString *)urlString isGIF:(BOOL)isGIF;

/// Saves an already-loaded UIImage directly to Photos (fallback).
- (void)saveImageToPhotos:(UIImage *)image;

/// Displays a brief non-blocking toast message on the active window.
- (void)showToast:(NSString *)message isError:(BOOL)isError;

@end

NS_ASSUME_NONNULL_END
