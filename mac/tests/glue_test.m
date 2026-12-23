// Tries the Objective-C glue for real, without the Blood side: the network, the disk, the sound
// device and the Dock of this Mac. Run it with mac/tests/run.sh.
//
// It makes one quiet sound of each kind, fetches a few small files, and cleans up after itself:
// a temporary folder, and the thumbnails it added to the Caches folder.
#import <AppKit/AppKit.h>

uint64_t leech_fetch_start(const uint8_t *url, uint64_t url_len, const uint8_t *path, uint64_t path_len);
uint64_t leech_fetch_text_start(const uint8_t *url, uint64_t url_len);
int64_t leech_fetch_status(uint64_t h);
uint64_t leech_fetch_done(uint64_t h);
uint64_t leech_fetch_total(uint64_t h);
uint64_t leech_fetch_text(uint64_t h, uint8_t *out, uint64_t cap);
void leech_fetch_cancel(uint64_t h);
void leech_fetch_free(uint64_t h);
uint64_t leech_sha256(const uint8_t *path, uint64_t path_len, uint8_t *out, uint64_t cap);
uint64_t leech_thumb_start(const uint8_t *url, uint64_t url_len, uint64_t w, uint64_t h);
int64_t leech_thumb_status(uint64_t h);
uint64_t leech_thumb_read(uint64_t h, uint8_t *out, uint64_t cap);
void leech_thumb_free(uint64_t h);
int64_t leech_disk_free(const uint8_t *path, uint64_t len);

static NSString *const SMALL_FILE = @"https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/LICENSE";
static NSString *const REDIRECTED = @"https://github.com/yt-dlp/yt-dlp/releases/latest/download/SHA2-256SUMS";
static NSString *const MISSING = @"https://raw.githubusercontent.com/yt-dlp/yt-dlp/master/NO_SUCH_FILE";
static NSString *const NO_HOST = @"https://leech-glue-test.invalid/file";
static NSString *const PICTURE = @"https://upload.wikimedia.org/wikipedia/commons/thumb/4/47/PNG_transparency_demonstration_1.png/120px-PNG_transparency_demonstration_1.png";

static int passed, failed;
static NSString *tmp;

static void check(bool ok, NSString *what, NSString *detail) {
    if (ok) passed++;
    else failed++;
    printf("%s  %s%s%s\n", ok ? "ok  " : "FAIL", what.UTF8String, detail.length ? ": " : "", detail.UTF8String ?: "");
}

static const uint8_t *b(NSString *s) { return (const uint8_t *)s.UTF8String; }
static uint64_t n(NSString *s) { return strlen(s.UTF8String); }

// Keeps the run loop turning, the way the app's own loop does, until `done` or the time is up.
static bool wait_for(double seconds, bool (^done)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done()) {
        if (end.timeIntervalSinceNow < 0) return false;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return true;
}

static int64_t fetch_end(uint64_t h) {
    wait_for(40, ^bool { return leech_fetch_status(h) != -1; });
    return leech_fetch_status(h);
}

static int64_t thumb_end(uint64_t h) {
    wait_for(40, ^bool { return leech_thumb_status(h) != -1; });
    return leech_thumb_status(h);
}

static NSString *shasum(NSString *path) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/shasum"];
    task.arguments = @[@"-a", @"256", path];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    if (![task launchAndReturnError:nil]) return @"";
    NSData *out = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    NSString *line = [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
    return [line componentsSeparatedByString:@" "].firstObject ?: @"";
}

static void test_fetch(void) {
    printf("\n-- fetch\n");
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *path = [tmp stringByAppendingPathComponent:@"made/on/the/way/file.txt"];

    uint64_t h = leech_fetch_start(b(SMALL_FILE), n(SMALL_FILE), b(path), n(path));
    check(h != 0, @"a download starts", nil);
    check(leech_fetch_status(h) == -1, @"it reports running at first", nil);
    int64_t status = fetch_end(h);
    uint64_t size = [fm attributesOfItemAtPath:path error:nil].fileSize;
    check(status == 0, @"a small https file arrives", [NSString stringWithFormat:@"status %lld", status]);
    check(size > 500 && leech_fetch_done(h) == size && leech_fetch_total(h) == size, @"bytes done and expected match the file",
          [NSString stringWithFormat:@"file %llu, done %llu, total %llu", size, leech_fetch_done(h), leech_fetch_total(h)]);
    NSString *first = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    check([first containsString:@"free and unencumbered"], @"the file holds what the server sent", nil);
    leech_fetch_free(h);

    h = leech_fetch_start(b(REDIRECTED), n(REDIRECTED), b(path), n(path));
    status = fetch_end(h);
    NSString *second = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    check(status == 0 && [second containsString:@"yt-dlp_macos"], @"a redirected download replaces the older file",
          [NSString stringWithFormat:@"status %lld, %lu bytes", status, (unsigned long)second.length]);
    check(![fm fileExistsAtPath:[path stringByAppendingString:@".leech-part"]], @"no partial file is left behind", nil);
    leech_fetch_free(h);

    h = leech_fetch_text_start(b(REDIRECTED), n(REDIRECTED));
    status = fetch_end(h);
    static uint8_t reply[1 << 16];
    uint64_t got = leech_fetch_text(h, reply, sizeof reply);
    NSString *sums = [[NSString alloc] initWithBytes:reply length:got encoding:NSUTF8StringEncoding];
    check(status == 0 && got > 0 && got == leech_fetch_done(h) && [sums isEqualToString:second], @"a text reply arrives in memory, the same bytes as the file",
          [NSString stringWithFormat:@"status %lld, %llu bytes", status, got]);
    check(leech_fetch_text(h, reply, 10) == 10 && leech_fetch_text(h, reply, sizeof reply) == got, @"a short buffer gets the start, and it can be read again", nil);
    leech_fetch_free(h);
    check(leech_fetch_text(h, reply, sizeof reply) == 0, @"a freed handle gives nothing", nil);

    NSString *nowhere = [tmp stringByAppendingPathComponent:@"missing.bin"];
    h = leech_fetch_start(b(MISSING), n(MISSING), b(nowhere), n(nowhere));
    status = fetch_end(h);
    check(status == 2 && ![fm fileExistsAtPath:nowhere], @"a 404 download is status 2 and writes no file", [NSString stringWithFormat:@"status %lld", status]);
    leech_fetch_free(h);
    h = leech_fetch_text_start(b(MISSING), n(MISSING));
    status = fetch_end(h);
    check(status == 2 && leech_fetch_text(h, reply, sizeof reply) == 0, @"a 404 text reply is status 2 and gives no text", [NSString stringWithFormat:@"status %lld", status]);
    leech_fetch_free(h);

    h = leech_fetch_text_start(b(NO_HOST), n(NO_HOST));
    status = fetch_end(h);
    check(status == 1 || status == 5, @"a host that does not exist", [NSString stringWithFormat:@"status %lld", status]);
    leech_fetch_free(h);

    NSString *blocked = [tmp stringByAppendingPathComponent:@"blocked.bin"];
    bool refused = true;
    for (NSString *bad in @[@"http://example.com/", @"ftp://example.com/x", @"file:///etc/hosts", @"example.com/x", @"", @"https://"]) {
        if (leech_fetch_start(b(bad), n(bad), b(blocked), n(blocked)) || leech_fetch_text_start(b(bad), n(bad))) refused = false;
    }
    check(refused && ![fm fileExistsAtPath:blocked], @"anything but https is refused", nil);
    check(leech_fetch_start(b(SMALL_FILE), n(SMALL_FILE), b(@"relative.bin"), 12) == 0, @"a relative file path is refused", nil);

    NSString *stopped = [tmp stringByAppendingPathComponent:@"stopped.bin"];
    h = leech_fetch_start(b(SMALL_FILE), n(SMALL_FILE), b(stopped), n(stopped));
    leech_fetch_cancel(h);
    status = fetch_end(h);
    check(status == 4 && ![fm fileExistsAtPath:stopped], @"a cancelled download is status 4 and writes no file", [NSString stringWithFormat:@"status %lld", status]);
    leech_fetch_free(h);

    bool reused = true;
    for (int i = 0; i < 100; i++) {
        h = leech_fetch_text_start(b(NO_HOST), n(NO_HOST));
        if (!h) reused = false;
        leech_fetch_free(h);
    }
    check(reused, @"freed slots are handed out again", nil);
    uint64_t held[40];
    int given = 0;
    for (int i = 0; i < 40; i++) {
        held[i] = leech_fetch_text_start(b(NO_HOST), n(NO_HOST));
        if (held[i]) given++;
    }
    for (int i = 0; i < 40; i++) leech_fetch_free(held[i]);
    check(given > 0 && given < 40, @"a full table answers 0 instead of growing", [NSString stringWithFormat:@"%d of 40 started", given]);

    printf("\n-- sha256\n");
    uint8_t sum[64];
    got = leech_sha256(b(path), n(path), sum, sizeof sum);
    NSString *ours = [[NSString alloc] initWithBytes:sum length:got encoding:NSASCIIStringEncoding];
    NSString *theirs = shasum(path);
    check(got == 64 && [ours isEqualToString:theirs], @"matches shasum -a 256", ours);
    NSString *empty = [tmp stringByAppendingPathComponent:@"empty"];
    [NSData.data writeToFile:empty atomically:YES];
    got = leech_sha256(b(empty), n(empty), sum, sizeof sum);
    ours = [[NSString alloc] initWithBytes:sum length:got encoding:NSASCIIStringEncoding];
    check([ours isEqualToString:@"e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"], @"an empty file has the known sum", nil);
    check(leech_sha256(b(nowhere), n(nowhere), sum, sizeof sum) == 0 && leech_sha256(b(path), n(path), sum, 63) == 0, @"a missing file or a short buffer gives 0", nil);
}

// A 40 x 20 picture: the top half solid red, the bottom half blue at half strength.
static bool write_picture(NSString *path) {
    enum { W = 40, H = 20 };
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:W pixelsHigh:H bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bitmapFormat:NSBitmapFormatAlphaNonpremultiplied bytesPerRow:W * 4 bitsPerPixel:32];
    uint8_t *p = rep.bitmapData;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++, p += 4) {
            bool top = y < H / 2;
            p[0] = top ? 255 : 0;
            p[1] = 0;
            p[2] = top ? 0 : 255;
            p[3] = top ? 255 : 128;
        }
    }
    return [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

static bool near(int a, int b) { return abs(a - b) <= 6; }

static void test_thumbs(void) {
    printf("\n-- thumbnails\n");
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = [[fm URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject.path stringByAppendingPathComponent:@"Leech/thumbs"];
    NSSet<NSString *> *before = [NSSet setWithArray:[fm contentsOfDirectoryAtPath:folder error:nil] ?: @[]];
    NSArray<NSString *> * (^added)(void) = ^{
        NSMutableArray<NSString *> *names = [NSMutableArray new];
        for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:nil]) {
            if (![before containsObject:name]) [names addObject:name];
        }
        return names;
    };

    NSString *png = [tmp stringByAppendingPathComponent:@"picture.png"];
    check(write_picture(png), @"a local test picture is written", nil);
    static uint8_t px[96 * 54 * 4];

    uint64_t h = leech_thumb_start(b(png), n(png), 10, 10);
    int64_t status = thumb_end(h);
    uint64_t got = leech_thumb_read(h, px, sizeof px);
    check(h && status == 0 && got == 10 * 10 * 4, @"a local picture decodes to the size asked for", [NSString stringWithFormat:@"status %lld, %llu bytes", status, got]);
    const uint8_t *top = px + (1 * 10 + 5) * 4, *bottom = px + (8 * 10 + 5) * 4;
    check(near(top[0], 255) && near(top[1], 0) && near(top[2], 0) && near(top[3], 255), @"the top row comes first",
          [NSString stringWithFormat:@"a top pixel is %d %d %d %d", top[0], top[1], top[2], top[3]]);
    check(near(bottom[0], 0) && near(bottom[2], 255) && near(bottom[3], 128), @"colour is not multiplied by alpha",
          [NSString stringWithFormat:@"a bottom pixel is %d %d %d %d", bottom[0], bottom[1], bottom[2], bottom[3]]);
    check(leech_thumb_read(h, px, 10 * 10 * 4 - 1) == 0, @"a buffer that is too small gets nothing", nil);
    leech_thumb_free(h);
    check(leech_thumb_status(h) == 1 && leech_thumb_read(h, px, sizeof px) == 0, @"a freed handle gives nothing", nil);

    // Tall and narrow from a wide picture: only the middle columns survive, at full height.
    NSString *as_url = [NSURL fileURLWithPath:png].absoluteString;
    h = leech_thumb_start(b(as_url), n(as_url), 4, 16);
    status = thumb_end(h);
    got = leech_thumb_read(h, px, sizeof px);
    const uint8_t *high = px + (2 * 4 + 1) * 4, *low = px + (13 * 4 + 2) * 4;
    check(status == 0 && got == 4 * 16 * 4 && near(high[0], 255) && near(high[3], 255) && near(low[2], 255) && near(low[3], 128),
          @"a file:// address works, cropped to fill a tall shape", nil);
    leech_thumb_free(h);

    NSString *gone = [tmp stringByAppendingPathComponent:@"no-picture.png"];
    NSString *words = [tmp stringByAppendingPathComponent:@"made/on/the/way/file.txt"];
    uint64_t a = leech_thumb_start(b(gone), n(gone), 8, 8), c = leech_thumb_start(b(words), n(words), 8, 8);
    check(thumb_end(a) == 1 && thumb_end(c) == 1, @"a missing file and a file that is no picture fail", nil);
    leech_thumb_free(a);
    leech_thumb_free(c);
    NSString *plain = @"http://example.com/a.png";
    check(leech_thumb_start(b(plain), n(plain), 8, 8) == 0 && leech_thumb_start(b(png), n(png), 0, 8) == 0 && leech_thumb_start(b(png), n(png), 8, 5000) == 0,
          @"plain http and impossible sizes are refused", nil);

    NSUInteger local_files = added().count;
    check(local_files == 2, @"each local size was kept in the Caches folder", [NSString stringWithFormat:@"%lu new files", (unsigned long)local_files]);

    NSDate *began = NSDate.date;
    h = leech_thumb_start(b(PICTURE), n(PICTURE), 96, 54);
    status = thumb_end(h);
    double fetched_in = -began.timeIntervalSinceNow;
    got = leech_thumb_read(h, px, sizeof px);
    uint64_t solid = 0, clear = 0;
    for (uint64_t i = 0; i < got; i += 4) {
        if (px[i + 3] == 255) solid++;
        if (px[i + 3] == 0) clear++;
    }
    check(status == 0 && got == sizeof px, @"a picture from the web decodes to 96 x 54", [NSString stringWithFormat:@"status %lld, %llu bytes, %.0f ms", status, got, fetched_in * 1000]);
    check(solid > 100 && clear > 100, @"it has both solid and see-through pixels, as that picture does", [NSString stringWithFormat:@"%llu solid, %llu clear", solid, clear]);
    leech_thumb_free(h);

    NSString *kept = nil;
    for (NSString *name in added()) {
        if ([name hasSuffix:@"_96x54.rgba"]) kept = [folder stringByAppendingPathComponent:name];
    }
    check(kept && [fm attributesOfItemAtPath:kept error:nil].fileSize == sizeof px, @"its pixels were kept in the Caches folder", kept.lastPathComponent);
    // Proof that the second call reads the kept file and not the network: the file is repainted,
    // and the repainted bytes are what comes back.
    NSMutableData *paint = [NSMutableData dataWithLength:sizeof px];
    memset(paint.mutableBytes, 0x7f, paint.length);
    if (kept) [paint writeToFile:kept atomically:YES];
    began = NSDate.date;
    h = leech_thumb_start(b(PICTURE), n(PICTURE), 96, 54);
    status = thumb_end(h);
    double cached_in = -began.timeIntervalSinceNow;
    got = leech_thumb_read(h, px, sizeof px);
    check(status == 0 && got == sizeof px && memcmp(px, paint.bytes, sizeof px) == 0, @"the second call is answered from the kept file",
          [NSString stringWithFormat:@"%.1f ms", cached_in * 1000]);
    leech_thumb_free(h);

    // More pictures than may be fetched at once: all of them still finish.
    enum { MANY = 12 };
    uint64_t many[MANY];
    bool all = true;
    for (int i = 0; i < MANY; i++) many[i] = leech_thumb_start(b(PICTURE), n(PICTURE), 20 + (uint64_t)i, 20);
    for (int i = 0; i < MANY; i++) {
        if (!many[i] || thumb_end(many[i]) != 0) all = false;
        leech_thumb_free(many[i]);
    }
    check(all, @"twelve at once all finish", nil);

    for (NSString *name in added()) [fm removeItemAtPath:[folder stringByAppendingPathComponent:name] error:nil];
    check(added().count == 0, @"the test's thumbnails are removed again", nil);
}

static void test_disk(void) {
    printf("\n-- disk\n");
    int64_t here = leech_disk_free(b(tmp), n(tmp));
    NSString *deep = [tmp stringByAppendingPathComponent:@"not/made/yet/file.mp4"];
    int64_t there = leech_disk_free(b(deep), n(deep));
    check(here > 0, @"free space is known", [NSString stringWithFormat:@"%.2f GB", (double)here / 1e9]);
    check(there > 0 && llabs(there - here) < 512 << 20, @"a path that does not exist yet asks its nearest folder", nil);
    check(leech_disk_free(b(@"relative"), 8) == -1, @"a relative path is unknown", nil);
}

int main(void) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        char made[] = "/tmp/leech-glue-XXXXXX";
        if (!mkdtemp(made)) return 2;
        tmp = @(made);
        test_fetch();
        test_thumbs();
        test_disk();
        [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
        printf("\n%d passed, %d failed\n", passed, failed);
        return failed ? 1 : 0;
    }
}
