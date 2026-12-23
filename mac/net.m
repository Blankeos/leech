// The network and the disk, for Blood: downloads with progress, small text replies, file
// checksums, thumbnails and free space.
//
// Blood polls from the main thread, so nothing here waits for the network. Work runs on
// NSURLSession and GCD; every getter only takes a lock and reads a slot. Handles are slot numbers
// plus one, 0 means "could not start". Addresses are never logged.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <CommonCrypto/CommonDigest.h>
#include <sys/mount.h>

enum {
    FETCHES = 16,
    TEXT_MAX = 1 << 20,
    THUMBS = 256,
    THUMB_SIDE_MAX = 4096,
    THUMB_BYTES_MAX = 32 << 20,
    THUMB_FETCHES = 4,
};

typedef struct {
    int used;
    NSURLSessionTask *task;
    int64_t status;       // what leech_fetch_status says
    int64_t outcome;      // decided before the task ends (file moved, cancelled, too big), else -1
    uint64_t done;
    uint64_t total;
    NSString *path;       // where a file download ends up; nil for a text reply
    NSMutableData *text;  // the reply so far, for a text fetch
} Fetch;

typedef struct {
    int used;
    uint64_t gen;  // tells a late worker that its slot was freed and given to someone else
    int64_t status;
    uint64_t w;
    uint64_t h;
    NSData *pixels;
} Thumb;

static Fetch fetches[FETCHES];
static Thumb thumbs[THUMBS];
static uint64_t thumb_gen;
static NSLock *lock;
static NSURLSession *session;
static NSOperationQueue *thumb_queue;

static NSString *text(const uint8_t *s, uint64_t len) {
    return [[NSString alloc] initWithBytes:s length:(NSUInteger)len encoding:NSUTF8StringEncoding] ?: @"";
}

// Copies as much of `d` as fits, never cutting a UTF-8 character in half.
static uint64_t put(NSData *d, uint8_t *out, uint64_t cap) {
    const uint8_t *bytes = d.bytes;
    uint64_t n = d.length < cap ? d.length : cap;
    while (n > 0 && n < d.length && (bytes[n] & 0xC0) == 0x80) n--;
    if (n) memcpy(out, bytes, n);
    return n;
}

static NSString *hex(const uint8_t digest[CC_SHA256_DIGEST_LENGTH]) {
    NSMutableString *s = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [s appendFormat:@"%02x", digest[i]];
    return s;
}

static NSURL *https_url(NSString *s) {
    NSURL *url = [NSURL URLWithString:s];
    if (!url || url.host.length == 0) return nil;
    return [url.scheme.lowercaseString isEqualToString:@"https"] ? url : nil;
}

// Which status a failed transfer gets: 1 offline, 3 the disk refused, 4 cancelled, 5 the rest.
static int64_t status_for(NSError *error) {
    if ([error.domain isEqualToString:NSPOSIXErrorDomain]) {
        return (error.code == ENOSPC || error.code == EACCES || error.code == EROFS || error.code == EDQUOT) ? 3 : 5;
    }
    if (![error.domain isEqualToString:NSURLErrorDomain]) return 5;
    switch (error.code) {
        case NSURLErrorCancelled:
            return 4;
        case NSURLErrorNotConnectedToInternet:
        case NSURLErrorCannotFindHost:
        case NSURLErrorDNSLookupFailed:
        case NSURLErrorCannotConnectToHost:
        case NSURLErrorNetworkConnectionLost:
        case NSURLErrorTimedOut:
        case NSURLErrorInternationalRoamingOff:
        case NSURLErrorDataNotAllowed:
        case NSURLErrorCallIsActive:
            return 1;
        case NSURLErrorCannotCreateFile:
        case NSURLErrorCannotOpenFile:
        case NSURLErrorCannotWriteToFile:
        case NSURLErrorCannotCloseFile:
        case NSURLErrorCannotRemoveFile:
        case NSURLErrorCannotMoveFile:
            return 3;
        default:
            return 5;
    }
}

static bool http_ok(NSURLResponse *response) {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) return false;
    NSInteger code = ((NSHTTPURLResponse *)response).statusCode;
    return code >= 200 && code < 300;
}

// Puts a finished download where it was asked for. The file appears under its real name in one
// step, so nobody ever sees half of it.
static bool place(NSURL *from, NSString *path) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *part = [path stringByAppendingString:@".leech-part"];
    if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]) return false;
    [fm removeItemAtPath:part error:nil];
    if (![fm moveItemAtURL:from toURL:[NSURL fileURLWithPath:part] error:nil]) return false;
    if (rename(part.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
        [fm removeItemAtPath:part error:nil];
        return false;
    }
    return true;
}

// The slot a task belongs to, or -1 once it was freed. Call with the lock held.
static int slot_of(NSURLSessionTask *task) {
    for (int i = 0; i < FETCHES; i++) {
        if (fetches[i].used && fetches[i].task == task) return i;
    }
    return -1;
}

@interface LeechFetcher : NSObject <NSURLSessionDownloadDelegate, NSURLSessionDataDelegate>
@end

@implementation LeechFetcher

// A redirect may only lead to another https address.
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))done {
    (void)s; (void)task; (void)response;
    done([request.URL.scheme.lowercaseString isEqualToString:@"https"] ? request : nil);
}

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)task didWriteData:(int64_t)n totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)expected {
    (void)s; (void)n;
    [lock lock];
    int slot = slot_of(task);
    if (slot >= 0) {
        fetches[slot].done = (uint64_t)written;
        fetches[slot].total = expected > 0 ? (uint64_t)expected : 0;
    }
    [lock unlock];
}

- (void)URLSession:(NSURLSession *)s downloadTask:(NSURLSessionDownloadTask *)task didFinishDownloadingToURL:(NSURL *)location {
    (void)s;
    [lock lock];
    int slot = slot_of(task);
    NSString *path = slot >= 0 ? fetches[slot].path : nil;
    bool wanted = slot >= 0 && fetches[slot].outcome < 0;
    [lock unlock];
    if (!wanted || !path) return;
    int64_t outcome = !http_ok(task.response) ? 2 : place(location, path) ? 0 : 3;
    [lock lock];
    if (slot_of(task) == slot && fetches[slot].outcome < 0) fetches[slot].outcome = outcome;
    [lock unlock];
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))done {
    (void)s;
    [lock lock];
    int slot = slot_of(task);
    if (slot >= 0 && response.expectedContentLength > 0) fetches[slot].total = (uint64_t)response.expectedContentLength;
    [lock unlock];
    done(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    (void)s;
    bool too_big = false;
    [lock lock];
    int slot = slot_of(task);
    if (slot >= 0 && fetches[slot].text) {
        Fetch *f = &fetches[slot];
        if (f->text.length + data.length > TEXT_MAX) {
            too_big = true;
            if (f->outcome < 0) f->outcome = 5;
        } else {
            [f->text appendData:data];
            f->done = f->text.length;
        }
    }
    [lock unlock];
    if (too_big) [task cancel];
}

- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    (void)s;
    [lock lock];
    int slot = slot_of(task);
    if (slot >= 0) {
        Fetch *f = &fetches[slot];
        if (f->outcome >= 0) f->status = f->outcome;
        else if (error) f->status = status_for(error);
        else if (!http_ok(task.response)) f->status = 2;
        else f->status = f->path ? 5 : 0;
        if (f->status == 0) {
            if (f->path) f->done = (uint64_t)task.countOfBytesReceived;
            f->total = f->done;
        }
    }
    [lock unlock];
}

@end

static void setup(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSLock new];
        // Nothing is kept between runs and nothing says who is asking.
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        config.HTTPAdditionalHeaders = @{ @"User-Agent": @"Leech", @"Accept-Language": @"en" };
        config.HTTPCookieStorage = nil;
        config.HTTPShouldSetCookies = NO;
        config.URLCache = nil;
        config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        config.timeoutIntervalForRequest = 30;
        session = [NSURLSession sessionWithConfiguration:config delegate:[LeechFetcher new] delegateQueue:nil];
        thumb_queue = [NSOperationQueue new];
        thumb_queue.maxConcurrentOperationCount = THUMB_FETCHES;
        thumb_queue.qualityOfService = NSQualityOfServiceUtility;
    });
}

static uint64_t fetch_begin(NSURL *url, NSString *path) {
    if (!url) return 0;
    [lock lock];
    int slot = -1;
    for (int i = 0; i < FETCHES; i++) {
        if (!fetches[i].used) { slot = i; break; }
    }
    NSURLSessionTask *task = nil;
    if (slot >= 0) {
        task = path ? [session downloadTaskWithURL:url] : [session dataTaskWithURL:url];
        fetches[slot] = (Fetch){ .used = 1, .task = task, .status = -1, .outcome = -1, .path = path, .text = path ? nil : [NSMutableData new] };
    }
    [lock unlock];
    [task resume];
    return (uint64_t)slot + 1;
}

// Downloads an https address into the file `path`, making its folders. The file only appears, or
// replaces an older one, when all of it has arrived.
uint64_t leech_fetch_start(const uint8_t *url, uint64_t url_len, const uint8_t *path, uint64_t path_len) {
    setup();
    NSString *to = text(path, path_len);
    if (!to.isAbsolutePath) return 0;
    return fetch_begin(https_url(text(url, url_len)), to);
}

// Fetches a small reply (at most 1 MB) into memory, to be read with leech_fetch_text.
uint64_t leech_fetch_text_start(const uint8_t *url, uint64_t url_len) {
    setup();
    return fetch_begin(https_url(text(url, url_len)), nil);
}

// -1 still running, 0 finished fine, 1 offline, 2 the server said no, 3 could not write the file,
// 4 cancelled, 5 anything else (also a wrong handle, or a text reply above 1 MB).
int64_t leech_fetch_status(uint64_t h) {
    if (h == 0 || h > FETCHES) return 5;
    [lock lock];
    int64_t status = fetches[h - 1].used ? fetches[h - 1].status : 5;
    [lock unlock];
    return status;
}

uint64_t leech_fetch_done(uint64_t h) {
    if (h == 0 || h > FETCHES) return 0;
    [lock lock];
    uint64_t n = fetches[h - 1].used ? fetches[h - 1].done : 0;
    [lock unlock];
    return n;
}

// How many bytes are expected, 0 while the server has not said.
uint64_t leech_fetch_total(uint64_t h) {
    if (h == 0 || h > FETCHES) return 0;
    [lock lock];
    uint64_t n = fetches[h - 1].used ? fetches[h - 1].total : 0;
    [lock unlock];
    return n;
}

// Copies the reply of a finished text fetch, from its start, as often as asked.
uint64_t leech_fetch_text(uint64_t h, uint8_t *out, uint64_t cap) {
    if (h == 0 || h > FETCHES) return 0;
    [lock lock];
    Fetch *f = &fetches[h - 1];
    uint64_t n = (f->used && f->status == 0 && f->text) ? put(f->text, out, cap) : 0;
    [lock unlock];
    return n;
}

void leech_fetch_cancel(uint64_t h) {
    if (h == 0 || h > FETCHES) return;
    [lock lock];
    Fetch *f = &fetches[h - 1];
    NSURLSessionTask *task = nil;
    if (f->used && f->status < 0 && f->outcome < 0) {
        f->outcome = 4;
        task = f->task;
    }
    [lock unlock];
    [task cancel];
}

// Gives the slot back. A fetch that is still running is stopped first.
void leech_fetch_free(uint64_t h) {
    if (h == 0 || h > FETCHES) return;
    [lock lock];
    NSURLSessionTask *task = fetches[h - 1].status < 0 ? fetches[h - 1].task : nil;
    fetches[h - 1] = (Fetch){0};
    [lock unlock];
    [task cancel];
}

// The SHA-256 of a file as 64 lowercase hex characters, read in pieces so a big file costs no
// memory. 0 when the file cannot be read or `cap` is under 64.
uint64_t leech_sha256(const uint8_t *path, uint64_t path_len, uint8_t *out, uint64_t cap) {
    if (cap < CC_SHA256_DIGEST_LENGTH * 2) return 0;
    int fd = open(text(path, path_len).fileSystemRepresentation, O_RDONLY);
    if (fd < 0) return 0;
    CC_SHA256_CTX ctx;
    CC_SHA256_Init(&ctx);
    uint8_t buf[1 << 16];
    ssize_t n;
    for (;;) {
        n = read(fd, buf, sizeof buf);
        if (n > 0) CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
        else if (n == 0 || errno != EINTR) break;
    }
    close(fd);
    if (n < 0) return 0;
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    memcpy(out, hex(digest).UTF8String, CC_SHA256_DIGEST_LENGTH * 2);
    return CC_SHA256_DIGEST_LENGTH * 2;
}

// Where the decoded pixels of one picture at one size are kept between runs.
static NSString *thumb_cache_path(NSString *key, uint64_t w, uint64_t h) {
    NSString *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject.path;
    if (!caches) return nil;
    NSData *bytes = [key dataUsingEncoding:NSUTF8StringEncoding];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    NSString *name = [NSString stringWithFormat:@"%@_%llux%llu.rgba", hex(digest), w, h];
    return [[caches stringByAppendingPathComponent:@"Leech/thumbs"] stringByAppendingPathComponent:name];
}

// Turns an encoded picture into w x h straight RGBA, top row first: scaled to fill, the overflow
// cut off evenly on both sides.
static NSData *thumb_decode(NSData *encoded, uint64_t w, uint64_t h) {
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)encoded, NULL);
    if (!source) return nil;
    // Asking for a reduced copy lets ImageIO decode a large photo small, and turns it upright. The
    // copy is kept just big enough that its short side still covers the longer side asked for.
    CGImageRef image = NULL;
    NSDictionary *info = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, NULL));
    double pw = [info[(id)kCGImagePropertyPixelWidth] doubleValue], ph = [info[(id)kCGImagePropertyPixelHeight] doubleValue];
    if (pw > 0 && ph > 0) {
        double longest = fmax(pw, ph), shortest = fmin(pw, ph);
        double needed = fmin(longest, ceil(longest * (double)(w > h ? w : h) / shortest));
        NSDictionary *options = @{
            (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize: @(needed),
        };
        image = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    }
    if (!image) image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return nil;
    double iw = (double)CGImageGetWidth(image), ih = (double)CGImageGetHeight(image);
    NSMutableData *pixels = [NSMutableData dataWithLength:(NSUInteger)(w * h * 4)];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = (iw > 0 && ih > 0) ? CGBitmapContextCreate(pixels.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast) : NULL;
    CGColorSpaceRelease(space);
    if (!ctx) {
        CGImageRelease(image);
        return nil;
    }
    double scale = fmax((double)w / iw, (double)h / ih);
    double dw = iw * scale, dh = ih * scale;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(((double)w - dw) / 2, ((double)h - dh) / 2, dw, dh), image);
    CGContextRelease(ctx);
    CGImageRelease(image);
    // Core Graphics multiplies colour by alpha; undo that.
    uint8_t *p = pixels.mutableBytes;
    for (uint64_t i = 0; i < w * h; i++, p += 4) {
        unsigned a = p[3];
        if (a == 0 || a == 255) continue;
        for (int c = 0; c < 3; c++) {
            unsigned v = (p[c] * 255u + a / 2) / a;
            p[c] = (uint8_t)(v > 255 ? 255 : v);
        }
    }
    return pixels;
}

// Fetches a picture and waits for it. Only ever called from the thumbnail queue.
static NSData *thumb_download(NSURL *url) {
    dispatch_semaphore_t arrived = dispatch_semaphore_create(0);
    __block NSData *result = nil;
    [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (!error && http_ok(response) && data.length <= THUMB_BYTES_MAX) result = data;
        dispatch_semaphore_signal(arrived);
    }] resume];
    dispatch_semaphore_wait(arrived, DISPATCH_TIME_FOREVER);
    return result;
}

static bool thumb_wanted(int slot, uint64_t gen) {
    [lock lock];
    bool wanted = thumbs[slot].used && thumbs[slot].gen == gen;
    [lock unlock];
    return wanted;
}

static void thumb_finish(int slot, uint64_t gen, NSData *pixels) {
    [lock lock];
    if (thumbs[slot].used && thumbs[slot].gen == gen) {
        thumbs[slot].pixels = pixels;
        thumbs[slot].status = pixels ? 0 : 1;
    }
    [lock unlock];
}

// Starts getting a picture ready at w x h pixels. `url` is an https address, a file:// address or
// an absolute path. Decoded pictures are kept in the Caches folder, so each is fetched once.
uint64_t leech_thumb_start(const uint8_t *url, uint64_t url_len, uint64_t w, uint64_t h) {
    setup();
    if (w == 0 || h == 0 || w > THUMB_SIDE_MAX || h > THUMB_SIDE_MAX) return 0;
    NSString *address = text(url, url_len);
    NSURL *remote = https_url(address);
    NSString *local = nil;
    if (address.isAbsolutePath) local = address;
    else if (!remote) {
        NSURL *file = [NSURL URLWithString:address];
        if (file.isFileURL) local = file.path;
    }
    if (!remote && !local) return 0;

    [lock lock];
    int slot = -1;
    for (int i = 0; i < THUMBS; i++) {
        if (!thumbs[i].used) { slot = i; break; }
    }
    uint64_t gen = ++thumb_gen;
    if (slot >= 0) thumbs[slot] = (Thumb){ .used = 1, .gen = gen, .status = -1, .w = w, .h = h };
    [lock unlock];
    if (slot < 0) return 0;

    NSUInteger size = (NSUInteger)(w * h * 4);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // A local file is remembered together with its date and size, so an edited one is redone.
        NSString *key = address;
        if (local) {
            NSDictionary *info = [NSFileManager.defaultManager attributesOfItemAtPath:local error:nil];
            key = [NSString stringWithFormat:@"%@|%f|%llu", local, info.fileModificationDate.timeIntervalSince1970, info.fileSize];
        }
        NSString *cache = thumb_cache_path(key, w, h);
        NSData *kept = cache ? [NSData dataWithContentsOfFile:cache] : nil;
        if (kept.length == size) {
            thumb_finish(slot, gen, kept);
            return;
        }
        void (^make)(void) = ^{
            if (!thumb_wanted(slot, gen)) return;
            NSData *encoded = local ? [NSData dataWithContentsOfFile:local] : thumb_download(remote);
            NSData *pixels = encoded ? thumb_decode(encoded, w, h) : nil;
            if (pixels && cache) {
                [NSFileManager.defaultManager createDirectoryAtPath:cache.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
                [pixels writeToFile:cache atomically:YES];
            }
            thumb_finish(slot, gen, pixels);
        };
        if (local) make();
        else [thumb_queue addOperationWithBlock:make];
    });
    return (uint64_t)slot + 1;
}

// -1 pending, 0 ready, 1 failed.
int64_t leech_thumb_status(uint64_t h) {
    if (h == 0 || h > THUMBS) return 1;
    [lock lock];
    int64_t status = thumbs[h - 1].used ? thumbs[h - 1].status : 1;
    [lock unlock];
    return status;
}

// Copies the w*h*4 bytes of a ready picture. 0 when it is not ready or does not fit.
uint64_t leech_thumb_read(uint64_t h, uint8_t *out, uint64_t cap) {
    if (h == 0 || h > THUMBS) return 0;
    [lock lock];
    NSData *pixels = thumbs[h - 1].used ? thumbs[h - 1].pixels : nil;
    [lock unlock];
    if (!pixels || pixels.length > cap) return 0;
    memcpy(out, pixels.bytes, pixels.length);
    return pixels.length;
}

void leech_thumb_free(uint64_t h) {
    if (h == 0 || h > THUMBS) return;
    [lock lock];
    thumbs[h - 1] = (Thumb){0};
    [lock unlock];
}

// How many bytes the user can still put on the volume that holds `path`. The path need not exist
// yet: the nearest folder above it that does is asked. -1 when nobody knows.
int64_t leech_disk_free(const uint8_t *path, uint64_t len) {
    NSString *at = text(path, len).stringByStandardizingPath;
    if (!at.isAbsolutePath) return -1;
    NSFileManager *fm = NSFileManager.defaultManager;
    while (![fm fileExistsAtPath:at] && at.length > 1) at = at.stringByDeletingLastPathComponent;
    NSNumber *room = nil;
    [[NSURL fileURLWithPath:at] getResourceValue:&room forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:nil];
    if (room.longLongValue > 0) return room.longLongValue;
    struct statfs fs;
    if (statfs(at.fileSystemRepresentation, &fs) != 0) return -1;
    return (int64_t)fs.f_bavail * (int64_t)fs.f_bsize;
}
