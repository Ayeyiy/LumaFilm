#import "LibRawBridge.h"
#import <CoreGraphics/CoreGraphics.h>
#import <libraw/libraw.h>

#import <memory>
#import <new>

static NSError *LibRawMakeError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"LumaFilm.LibRaw"
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"LibRaw decode failed"}];
}

@implementation LibRawBridge

+ (NSString *)versionString {
    return [NSString stringWithUTF8String:LIBRAW_VERSION_STR] ?: @"0.21.4";
}

+ (nullable UIImage *)decode:(NSData *)data error:(NSError * _Nullable * _Nullable)error {
    if (data.length < 32) {
        if (error) *error = LibRawMakeError(LIBRAW_DATA_ERROR, @"RAW data is empty or truncated.");
        return nil;
    }

    std::unique_ptr<LibRaw> raw(new (std::nothrow) LibRaw());
    if (!raw) {
        if (error) *error = LibRawMakeError(LIBRAW_UNSUFFICIENT_MEMORY, @"Could not allocate the LibRaw decoder.");
        return nil;
    }

    int ret = raw->open_buffer(data.bytes, data.length);
    if (ret != LIBRAW_SUCCESS) {
        if (error) *error = LibRawMakeError(ret, [NSString stringWithFormat:@"LibRaw: %s", libraw_strerror(ret)]);
        return nil;
    }

    // Match the desktop rawpy reference: as-shot white balance, camera colour
    // matrix, sRGB primaries + sRGB gamma, 16-bit per channel.
    raw->imgdata.params.use_camera_wb = 1;
    raw->imgdata.params.use_auto_wb = 0;
    raw->imgdata.params.output_color = 1;   // sRGB
    raw->imgdata.params.output_bps = 16;
    raw->imgdata.params.no_auto_bright = 0;

    ret = raw->unpack();
    if (ret != LIBRAW_SUCCESS) {
        if (error) *error = LibRawMakeError(ret, [NSString stringWithFormat:@"LibRaw unpack: %s", libraw_strerror(ret)]);
        return nil;
    }

    ret = raw->dcraw_process();
    if (ret != LIBRAW_SUCCESS) {
        if (error) *error = LibRawMakeError(ret, [NSString stringWithFormat:@"LibRaw process: %s", libraw_strerror(ret)]);
        return nil;
    }

    int memError = LIBRAW_SUCCESS;
    libraw_processed_image_t *processed = raw->dcraw_make_mem_image(&memError);
    if (!processed || memError != LIBRAW_SUCCESS) {
        if (processed) LibRaw::dcraw_clear_mem(processed);
        if (error) *error = LibRawMakeError(memError ?: LIBRAW_OUT_OF_ORDER_CALL, @"LibRaw: could not export the processed image.");
        return nil;
    }

    if (processed->type != LIBRAW_IMAGE_BITMAP || processed->colors != 3 || processed->bits != 16) {
        LibRaw::dcraw_clear_mem(processed);
        if (error) *error = LibRawMakeError(LIBRAW_UNSUPPORTED_THUMBNAIL, @"LibRaw returned an unexpected image layout.");
        return nil;
    }

    const size_t width = processed->width;
    const size_t height = processed->height;
    const size_t pixelCount = width * height;
    if (width == 0 || height == 0 || processed->data_size < pixelCount * 6) {
        LibRaw::dcraw_clear_mem(processed);
        if (error) *error = LibRawMakeError(LIBRAW_DATA_ERROR, @"LibRaw returned an empty image.");
        return nil;
    }

    // RGBA16 (little-endian) for CoreGraphics; LibRaw delivers packed RGB16.
    NSMutableData *rgba = [NSMutableData dataWithLength:pixelCount * 8];
    if (!rgba) {
        LibRaw::dcraw_clear_mem(processed);
        if (error) *error = LibRawMakeError(LIBRAW_UNSUFFICIENT_MEMORY, @"Not enough memory for the decoded RAW image.");
        return nil;
    }
    const uint16_t *src = reinterpret_cast<const uint16_t *>(processed->data);
    uint16_t *dst = reinterpret_cast<uint16_t *>(rgba.mutableBytes);
    for (size_t i = 0; i < pixelCount; ++i) {
        dst[i * 4 + 0] = src[i * 3 + 0];
        dst[i * 4 + 1] = src[i * 3 + 1];
        dst[i * 4 + 2] = src[i * 3 + 2];
        dst[i * 4 + 3] = 0xFFFF;
    }
    LibRaw::dcraw_clear_mem(processed);

    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
    CGBitmapInfo bitmapInfo = (CGBitmapInfo)(kCGBitmapByteOrder16Little | kCGImageAlphaNoneSkipLast);
    CGImageRef cgImage = CGImageCreate(width, height, 16, 64, width * 8, space, bitmapInfo, provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    if (!cgImage) {
        if (error) *error = LibRawMakeError(LIBRAW_UNSUFFICIENT_MEMORY, @"Could not build a CGImage for the decoded RAW image.");
        return nil;
    }
    UIImage *image = [UIImage imageWithCGImage:cgImage scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cgImage);
    return image;
}

@end
