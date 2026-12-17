#import "ORTBridge.h"
#include <onnxruntime_cxx_api.h>
#include <memory>

static void failed(NSError **error, const std::exception &exception) {
    if (error) *error = [NSError errorWithDomain:@"ShiftLab.ONNX" code:1 userInfo:@{
        NSLocalizedDescriptionKey: [NSString stringWithUTF8String:exception.what()]
    }];
}

static NSData *predict(Ort::Session &session, NSData *input, int64_t w, int64_t h,
                       const char *name, const char *const *outputs, const std::vector<size_t> &counts, bool channelsLast = false) {
    if (w <= 0 || h <= 0 || w > 2048 || h > 2048 || input.length != 3*w*h*sizeof(float))
        throw std::runtime_error("Unexpected input dimensions.");
    const int64_t nchw[] = {1, 3, h, w}, nhwc[] = {1, h, w, 3};
    auto info = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    // ORT borrows the input, which remains alive until this synchronous run returns.
    auto value = Ort::Value::CreateTensor<float>(info, (float *)input.bytes, 3*w*h, channelsLast ? nhwc : nchw, 4);
    auto result = session.Run(Ort::RunOptions{nullptr}, &name, &value, 1, outputs, counts.size());
    NSMutableData *data = [NSMutableData data];
    for (size_t i = 0; i < result.size(); ++i) {
        auto type = result[i].GetTensorTypeAndShapeInfo();
        if (type.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
            type.GetElementCount() != counts[i]) throw std::runtime_error("Unexpected ONNX output.");
        [data appendBytes:result[i].GetTensorData<float>() length:counts[i]*sizeof(float)];
    }
    return data;
}

@implementation LabONNX {
    std::unique_ptr<Ort::Env> _env;
    std::unique_ptr<Ort::Session> _pose, _depth, _blaze;
    Ort::SessionOptions _options;
    NSString *_depthPath, *_blazePath;
}
- (instancetype)initWithPose:(NSString *)pose depth:(NSString *)depth blaze:(NSString *)blaze error:(NSError **)error {
    if (!(self = [super init])) return nil;
    try {
        _env = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_ERROR, "ShiftLab");
        _options.SetIntraOpNumThreads(3);
        _options.AddConfigEntry("session.intra_op.allow_spinning", "0");
        _pose = std::make_unique<Ort::Session>(*_env, pose.fileSystemRepresentation, _options);
        _depthPath = [depth copy];
        _blazePath = [blaze copy];
        return self;
    } catch (const std::exception &e) { failed(error, e); return nil; }
}
- (NSData *)runPose:(NSData *)input error:(NSError **)error {
    try {
        const char *names[] = {"simcc_x", "simcc_y"};
        return predict(*_pose, input, 192, 256, "input", names, {17*384, 17*512});
    } catch (const std::exception &e) { failed(error, e); return nil; }
}
- (NSData *)runDepth:(NSData *)input width:(NSInteger)w height:(NSInteger)h error:(NSError **)error {
    try {
        if (!_depth) _depth = std::make_unique<Ort::Session>(*_env, _depthPath.fileSystemRepresentation, _options);
        const char *names[] = {"predicted_depth"};
        return predict(*_depth, input, w, h, "pixel_values", names, {size_t(w)*size_t(h)});
    } catch (const std::exception &e) { failed(error, e); return nil; }
}
- (NSData *)runBlaze:(NSData *)input error:(NSError **)error {
    try {
        if (!_blaze) _blaze = std::make_unique<Ort::Session>(*_env, _blazePath.fileSystemRepresentation, _options);
        const char *names[] = {"Identity", "Identity_1", "Identity_4"};
        return predict(*_blaze, input, 256, 256, "input_1", names, {39*5, 1, 39*3}, true);
    } catch (const std::exception &e) { failed(error, e); return nil; }
}
@end
