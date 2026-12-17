#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface LabONNX : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithPose:(NSString *)pose depth:(NSString *)depth blaze:(NSString *)blaze error:(NSError **)error;
/// Float32 NCHW inputs, outputs in contiguous SimCC X then Y order or a single depth plane.
- (nullable NSData *)runPose:(NSData *)input error:(NSError **)error;
- (nullable NSData *)runDepth:(NSData *)input width:(NSInteger)width height:(NSInteger)height error:(NSError **)error;
/// Float32 RGB NHWC. Returns 39 image landmarks, confidence and 39 world landmarks.
- (nullable NSData *)runBlaze:(NSData *)input error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
