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
uint64_t leech_pick_folder(const uint8_t *start, uint64_t start_len, uint8_t *out, uint64_t cap);
uint64_t leech_pick_file(const uint8_t *ext, uint64_t ext_len, uint8_t *out, uint64_t cap);
uint64_t leech_save_file(const uint8_t *name, uint64_t name_len, uint8_t *out, uint64_t cap);
void leech_drop_setup(void);
uint64_t leech_drop_hover(void);
uint64_t leech_drop_take(uint8_t *out, uint64_t cap);
void leech_notify_setup(void);
void leech_notify(const uint8_t *title, uint64_t tl, const uint8_t *body, uint64_t bl);
void leech_dock_progress(double fraction);
void leech_dock_badge(const uint8_t *text, uint64_t len);
void leech_sound(uint64_t which, double pan);
void leech_awake(uint64_t on);
void leech_menu_setup(void);
uint64_t leech_menu_take(void);
uint64_t leech_quitting(void);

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

// Stands in for the `ui` library's view: a class of the app's own that takes the mouse.
@interface TestCanvas : NSView
@property int clicks;
@end

@implementation TestCanvas
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    self.clicks++;
}
@end

// A view that already answers one drag question itself.
@interface TestOwnDrop : NSView
@end

@implementation TestOwnDrop
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)drag {
    (void)drag;
    return NSDragOperationLink;
}
@end

// As much of a drag as the glue looks at: the pasteboard it carries.
@interface TestDrag : NSObject
@property NSPasteboard *draggingPasteboard;
@end

@implementation TestDrag
@end

@interface TestDelegate : NSObject <NSApplicationDelegate>
@end

@implementation TestDelegate
@end

static id drag_with(NSArray<id<NSPasteboardWriting>> *things) {
    TestDrag *drag = [TestDrag new];
    drag.draggingPasteboard = [NSPasteboard pasteboardWithUniqueName];
    [drag.draggingPasteboard clearContents];
    if (things.count) [drag.draggingPasteboard writeObjects:things];
    return drag;
}

static NSString *taken(void) {
    uint8_t buf[512];
    return [[NSString alloc] initWithBytes:buf length:leech_drop_take(buf, sizeof buf) encoding:NSUTF8StringEncoding];
}

static NSWindow *make_window(void) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed = NO;
    return w;
}

// Nobody can drag in a test, so the view is asked the questions AppKit asks during a drag. That
// AppKit asks a view registered for these types is its documented behaviour, not ours to prove.
static void test_drop(NSWindow *w) {
    printf("\n-- drag and drop\n");
    id view = w.contentView;
    check([view class] == NSView.class, @"the window starts with a stock view", nil);
    leech_drop_setup();
    NSArray *types = [view registeredDraggedTypes];
    check([types containsObject:NSPasteboardTypeURL] && [types containsObject:NSPasteboardTypeString], @"the view is registered for links and text", nil);
    check([view class] != NSView.class && [view isKindOfClass:NSView.class] && w.contentView == view, @"a stock view gets a subclass of its own, in place",
          NSStringFromClass([view class]));

    id link = drag_with(@[[NSURL URLWithString:@"https://example.com/watch?v=1"], @"https://example.com/watch?v=1"]);
    check([view draggingEntered:link] == NSDragOperationCopy && leech_drop_hover() == 1, @"a dragged link is welcome and hover is 1", nil);
    check([view draggingUpdated:link] == NSDragOperationCopy, @"it stays welcome while it moves", nil);
    [view draggingExited:link];
    check(leech_drop_hover() == 0 && leech_drop_take((uint8_t[8]){0}, 8) == 0, @"leaving clears hover and drops nothing", nil);
    [view draggingEntered:link];
    bool performed = [view prepareForDragOperation:link] && [view performDragOperation:link];
    NSString *got = taken();
    check(performed && leech_drop_hover() == 0 && [got isEqualToString:@"https://example.com/watch?v=1"], @"a dropped link is handed over", got);
    check(leech_drop_take((uint8_t[8]){0}, 8) == 0, @"only once", nil);

    id words = drag_with(@[@"  https://a.example/1\nhttps://b.example/2\n"]);
    check([view draggingEntered:words] == NSDragOperationCopy && [view performDragOperation:words], @"dragged text is welcome", nil);
    got = taken();
    check([got isEqualToString:@"https://a.example/1\nhttps://b.example/2"], @"dropped text is handed over, trimmed", nil);

    id file = drag_with(@[[NSURL fileURLWithPath:@"/etc/hosts"]]);
    check([view draggingEntered:file] == NSDragOperationNone && leech_drop_hover() == 0 && ![view performDragOperation:file] && taken().length == 0,
          @"a dragged file is turned away", nil);
    id nothing = drag_with(@[]);
    check([view draggingEntered:nothing] == NSDragOperationNone && leech_drop_hover() == 0, @"an empty drag is turned away", nil);
    [view draggingEnded:nothing];

    NSView *other = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 10, 10)];
    check([other draggingEntered:link] == NSDragOperationNone && leech_drop_hover() == 0, @"other stock views are left as they were", nil);

    TestCanvas *canvas = [[TestCanvas alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    w.contentView = canvas;
    leech_drop_setup();
    leech_drop_setup();
    check([canvas class] == TestCanvas.class && w.contentView == canvas && canvas.subviews.count == 0, @"a view class of the app's own stays itself, with nothing laid over it", nil);
    check([canvas.superview hitTest:NSMakePoint(50, 50)] == canvas, @"a click in the window still lands on it", nil);
    check([canvas draggingEntered:link] == NSDragOperationCopy && leech_drop_hover() == 1 && [canvas performDragOperation:link] && [taken() hasPrefix:@"https://example.com/"],
          @"and it takes drops", nil);

    TestOwnDrop *own = [[TestOwnDrop alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    w.contentView = own;
    leech_drop_setup();
    check([own draggingEntered:link] == NSDragOperationLink && leech_drop_hover() == 0, @"a view's own drag answer is not replaced", nil);
    w.contentView = canvas;
}

static NSMenuItem *menu_item(NSString *menu, NSString *title) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        if ([top.submenu.title isEqualToString:menu]) return [top.submenu itemWithTitle:title];
    }
    return nil;
}

static NSEvent *key(NSString *chars, NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil
                          characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:0];
}

static void test_menu(void) {
    printf("\n-- menu\n");
    check(leech_menu_take() == 0, @"no command before anything was chosen", nil);
    leech_menu_setup();
    NSMutableArray<NSString *> *tops = [NSMutableArray new];
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) [tops addObject:top.submenu.title ?: @"?"];
    check([tops isEqualToArray:@[@"Leech", @"Edit", @"Window"]], @"the bar holds Leech, Edit and Window", [tops componentsJoinedByString:@", "]);

    NSMenuItem *settings = menu_item(@"Leech", @"Settings…"), *about = menu_item(@"Leech", @"About Leech"), *quit = menu_item(@"Leech", @"Quit Leech");
    check(settings && [settings.keyEquivalent isEqualToString:@","] && settings.keyEquivalentModifierMask == NSEventModifierFlagCommand, @"Settings… is on Command-comma", nil);
    [NSApp sendAction:settings.action to:settings.target from:settings];
    check(leech_menu_take() == 1 && leech_menu_take() == 0, @"choosing Settings gives command 1, once", nil);
    [NSApp sendAction:about.action to:about.target from:about];
    check(leech_menu_take() == 2 && leech_menu_take() == 0, @"choosing About gives command 2, once", nil);
    bool handled = [NSApp.mainMenu performKeyEquivalent:key(@",", NSEventModifierFlagCommand)];
    check(handled && leech_menu_take() == 1, @"pressing Command-comma gives command 1", nil);
    check(quit.action == @selector(terminate:) && quit.target == nil && [quit.keyEquivalent isEqualToString:@"q"], @"Quit goes to terminate: on Command-Q", nil);
    check(menu_item(@"Leech", @"Hide Leech").action == @selector(hide:), @"Hide is there", nil);

    NSDictionary<NSString *, NSString *> *edits = @{ @"Undo": @"z", @"Redo": @"Z", @"Cut": @"x", @"Copy": @"c", @"Paste": @"v", @"Select All": @"a" };
    bool all = true;
    for (NSString *title in edits) {
        NSMenuItem *it = menu_item(@"Edit", title);
        if (!it || ![it.keyEquivalent isEqualToString:edits[title]] || it.target != nil) all = false;
    }
    check(all && menu_item(@"Edit", @"Paste").action == @selector(paste:), @"Edit has the six standard items with their keys, sent to whatever has the focus", nil);
    check(menu_item(@"Window", @"Minimise").action == @selector(performMiniaturize:) && menu_item(@"Window", @"Zoom").action == @selector(performZoom:) && NSApp.windowsMenu.numberOfItems >= 2,
          @"Window has Minimise and Zoom", nil);
}

// How many pixels of the Dock tile's bottom strip are the bar's red.
static int bar_pixels(void) {
    NSView *view = NSApp.dockTile.contentView;
    if (!view) return -1;
    NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
    [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
    int count = 0;
    for (NSInteger y = rep.pixelsHigh * 3 / 4; y < rep.pixelsHigh; y++) {
        for (NSInteger x = 0; x < rep.pixelsWide; x++) {
            NSColor *c = [[rep colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
            if (c.redComponent > 0.7 && c.greenComponent < 0.25 && c.blueComponent < 0.3 && c.alphaComponent > 0.9) count++;
        }
    }
    return count;
}

static void test_dock(void) {
    printf("\n-- dock\n");
    leech_dock_progress(0.25);
    int quarter = bar_pixels();
    leech_dock_progress(0.75);
    int most = bar_pixels();
    leech_dock_progress(7);
    int full = bar_pixels();
    check(quarter > 0 && most > quarter * 2 && full > most, @"the tile shows a bar that grows with progress",
          [NSString stringWithFormat:@"%d, %d, %d red pixels at 25%%, 75%%, 100%%", quarter, most, full]);
    NSView *bar = NSApp.dockTile.contentView;
    leech_dock_progress(0.5);
    NSDate *began = NSDate.date;
    for (int i = 0; i < 1000000; i++) leech_dock_progress(0.5 + (i % 7) * 0.0001);
    double each = -began.timeIntervalSinceNow / 1e6;
    check(NSApp.dockTile.contentView == bar && each < 1e-6, @"an unchanged value costs next to nothing", [NSString stringWithFormat:@"%.0f ns a call", each * 1e9]);
    leech_dock_progress(-1);
    check(NSApp.dockTile.contentView == nil, @"a negative value brings the plain icon back", nil);
    leech_dock_progress(NAN);
    leech_dock_progress(-1);

    leech_dock_badge(b(@"3"), 1);
    check([NSApp.dockTile.badgeLabel isEqualToString:@"3"], @"a badge is set", nil);
    leech_dock_badge(b(@"3"), 1);
    leech_dock_badge(b(@""), 0);
    check(NSApp.dockTile.badgeLabel.length == 0, @"an empty badge clears it", nil);
}

static bool held_awake(void) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pmset"];
    task.arguments = @[@"-g", @"assertions"];
    NSPipe *pipe = [NSPipe pipe];
    task.standardOutput = pipe;
    if (![task launchAndReturnError:nil]) return false;
    NSString *all = [[NSString alloc] initWithData:[pipe.fileHandleForReading readDataToEndOfFile] encoding:NSUTF8StringEncoding];
    [task waitUntilExit];
    NSString *mine = [NSString stringWithFormat:@"pid %d(", getpid()];
    for (NSString *line in [all componentsSeparatedByString:@"\n"]) {
        if ([line containsString:mine] && [line containsString:@"PreventUserIdleSystemSleep"]) return true;
    }
    return false;
}

static void test_awake(void) {
    printf("\n-- awake\n");
    check(!held_awake(), @"nothing keeps the Mac awake at first", nil);
    leech_awake(1);
    leech_awake(1);
    check(held_awake(), @"on: macOS lists this process as preventing idle sleep", nil);
    leech_awake(0);
    check(!held_awake(), @"off, asked once after two ons: it is released", nil);
    leech_awake(0);
}

static void test_notify(void) {
    printf("\n-- notifications\n");
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    leech_notify_setup();
    leech_notify(b(@"Done"), 4, b(@"A video arrived"), 15);
    leech_notify_setup();
    check(bundle == nil, @"running without a bundle, asking and posting did nothing and did not crash", nil);
}

static void test_sound(void) {
    printf("\n-- sounds (three quiet ones are played)\n");
    leech_sound(0, -0.6);
    wait_for(0.5, ^bool { return false; });
    leech_sound(1, 0);
    wait_for(0.6, ^bool { return false; });
    leech_sound(2, 0.6);
    wait_for(0.5, ^bool { return false; });
    check(true, @"a drip, a heartbeat and a thud played", nil);
    leech_sound(3, 0);
    leech_sound(UINT64_MAX, 0);
    leech_sound(0, NAN);
    leech_sound(0, 99);
    for (int i = 0; i < 12; i++) leech_sound((uint64_t)i % 3, (double)i / 6 - 1);
    NSDate *began = NSDate.date;
    for (int i = 0; i < 1000; i++) leech_sound(7, 0);
    leech_sound(1, 0);
    double call = -began.timeIntervalSinceNow;
    wait_for(0.6, ^bool { return false; });
    check(call < 0.01, @"odd arguments and a burst of sounds did no harm, and the call returns at once", [NSString stringWithFormat:@"%.2f ms", call * 1000]);
    // Long enough for the engine to notice the silence and stop, then it has to start again.
    wait_for(5, ^bool { return false; });
    leech_sound(0, 0);
    wait_for(0.5, ^bool { return false; });
    check(true, @"a sound after a long silence played", nil);
}

// Runs this program again as a child that tries one thing which may end the process.
static int child(NSString *mode) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments[0]];
    task.arguments = @[mode];
    if (![task launchAndReturnError:nil]) return -1;
    [task waitUntilExit];
    return task.terminationStatus;
}

// The child's side of test_quit. The exit code says what happened: 0 is what should.
static int quit_case(NSString *mode) {
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
    if ([mode isEqualToString:@"close-window"]) {
        NSWindow *w = make_window();
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        if (leech_quitting()) return 10;
        [panel close];
        if (leech_quitting()) return 11;
        [w close];
        return leech_quitting() ? 0 : 12;
    }
    if ([mode isEqualToString:@"quit-twice"]) {
        if (leech_quitting()) return 10;
        [NSApp terminate:nil];
        if (!leech_quitting()) return 11;
        [NSApp terminate:nil];
        return 12;
    }
    if ([mode isEqualToString:@"other-delegate"]) {
        static TestDelegate *theirs;
        theirs = [TestDelegate new];
        NSApp.delegate = theirs;
        leech_menu_setup();
        if (leech_quitting()) return 10;
        if (NSApp.delegate != theirs) return 11;
        [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            _exit(leech_quitting() ? 0 : 12);
        }];
        [NSApp terminate:nil];
        return 13;
    }
    return 99;
}

static void test_quit(void) {
    printf("\n-- quitting\n");
    check(leech_quitting() == 0, @"not quitting at first", nil);
    int code = child(@"close-window");
    check(code == 0, @"closing the window means quitting, closing a file panel does not", [NSString stringWithFormat:@"child said %d", code]);
    code = child(@"quit-twice");
    check(code == 0, @"with no other delegate: the first Quit is noted and the app lives on, the second ends it", [NSString stringWithFormat:@"child said %d", code]);
    code = child(@"other-delegate");
    check(code == 0, @"with another delegate: it is left in place and quitting is seen as the app terminates", [NSString stringWithFormat:@"child said %d", code]);
    [NSApp terminate:nil];
    check(leech_quitting() == 1, @"here too, Quit was noted and the test is still running", nil);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1) return quit_case(@(argv[1]));
        setvbuf(stdout, NULL, _IOLBF, 0);
        char made[] = "/tmp/leech-glue-XXXXXX";
        if (!mkdtemp(made)) return 2;
        tmp = @(made);
        [NSApplication sharedApplication];
        NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;
        NSWindow *w = make_window();
        test_fetch();
        test_thumbs();
        test_disk();
        test_drop(w);
        test_menu();
        test_dock();
        test_awake();
        test_notify();
        test_sound();
        test_quit();
        // The panels need a person: naming them here only makes sure they are linked in.
        void *panels[] = { (void *)leech_pick_folder, (void *)leech_pick_file, (void *)leech_save_file };
        printf("\nnot tried: the %zu file panels and a real drag from another app, which need a person\n", sizeof panels / sizeof panels[0]);
        [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
        printf("\n%d passed, %d failed\n", passed, failed);
        return failed ? 1 : 0;
    }
}
