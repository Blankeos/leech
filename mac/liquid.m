// Runs the liquid shader on the GPU and hands the picture to `ui` as a texture.
//
// Blood owns the shader and every number it reads. This file only compiles the Metal source it is
// given, draws one triangle with it, and says how long that took.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <time.h>

enum { FRAMES = 3 };

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> pipeline;
// `ui` may still be showing the last picture while the next one is drawn.
static id<MTLTexture> targets[FRAMES];
static uint64_t turn;
static double gpu_seconds;

// A clock that never jumps and, unlike Blood's own on a Mac, keeps counting during sleep.
uint64_t leech_now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW); }

uint64_t leech_liquid_open(const uint8_t *msl, size_t len) {
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice();
        if (!device) return 0;
        NSString *source = [[NSString alloc] initWithBytes:msl length:len encoding:NSUTF8StringEncoding];
        MTLCompileOptions *options = [MTLCompileOptions new];
        options.mathMode = MTLMathModeSafe;
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithSource:source options:options error:&error];
        if (!library) {
            fprintf(stderr, "leech: %s\n", error.localizedDescription.UTF8String);
            return 0;
        }
        MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
        desc.vertexFunction = [library newFunctionWithName:@"shader_vs"];
        desc.fragmentFunction = [library newFunctionWithName:@"shader_fs"];
        desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
        pipeline = [device newRenderPipelineStateWithDescriptor:desc error:&error];
        queue = [device newCommandQueue];
        return pipeline && queue;
    }
}

// Draws one frame and returns the texture to show, or 0. The texture reads back as sRGB, which is
// what the shader writes.
uint64_t leech_liquid_draw(const uint8_t *frame, size_t frame_len, const uint8_t *params, size_t params_len, uint64_t w, uint64_t h) {
    @autoreleasepool {
        if (!pipeline || w == 0 || h == 0) return 0;
        uint64_t i = turn++ % FRAMES;
        id<MTLTexture> target = targets[i];
        if (target.width != w || target.height != h) {
            MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
            desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsagePixelFormatView;
            desc.storageMode = MTLStorageModePrivate;
            target = [device newTextureWithDescriptor:desc];
            targets[i] = target;
        }
        if (!target) return 0;
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target;
        pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> commands = [queue commandBuffer];
        id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
        [encoder setRenderPipelineState:pipeline];
        [encoder setFragmentBytes:frame length:frame_len atIndex:0];
        [encoder setFragmentBytes:params length:params_len atIndex:1];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [encoder endEncoding];
        [commands commit];
        // `ui` samples the texture from its own queue, so it has to be finished first.
        [commands waitUntilCompleted];
        gpu_seconds = commands.GPUEndTime - commands.GPUStartTime;
        static id<MTLTexture> view;
        view = [target newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB];
        return (uint64_t)(uintptr_t)(__bridge void *)view;
    }
}

uint64_t leech_liquid_gpu_us(void) { return (uint64_t)(gpu_seconds * 1e6); }
