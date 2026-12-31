#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Thin Objective-C++ bridge over the vendored LibRaw 0.21.4 sources
/// (`LumaFilm/ThirdParty/LibRaw`, LGPL-2.1 / CDDL-1.0).
///
/// The "LibRAW" RAW decoder option in Settings routes RAW / DNG / ProRAW files
/// through this path instead of Core Image's `CIRAWFilter`. LibRaw runs the
/// same dcraw-style pipeline as the desktop rawpy verification: as-shot white
/// balance, camera color matrix, demosaic, sRGB output primaries and sRGB
/// gamma, 16-bit per channel.
@interface LibRawBridge : NSObject

/// Decodes RAW / DNG bytes into an opaque 16-bit sRGB `UIImage`.
/// Returns nil and fills `error` when LibRaw rejects the file.
+ (nullable UIImage *)decode:(NSData *)data error:(NSError * _Nullable * _Nullable)error;

/// LibRaw version string, e.g. "0.21.4".
+ (NSString *)versionString;

@end

NS_ASSUME_NONNULL_END
