// The parts of the Mac that `ui` has no door for.
#import <AppKit/AppKit.h>

static NSString *text(const uint8_t *s, size_t len) {
    return [[NSString alloc] initWithBytes:s length:len encoding:NSUTF8StringEncoding] ?: @"";
}

// Copies `s` into `out` as UTF-8 and returns its length, or 0 when it does not fit.
static size_t put(NSString *s, uint8_t *out, size_t cap) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || d.length > cap) return 0;
    memcpy(out, d.bytes, d.length);
    return d.length;
}

static NSWindow *window(void) {
    for (NSWindow *w in NSApp.windows) {
        if (w.styleMask & NSWindowStyleMaskTitled) return w;
    }
    return nil;
}

// 1 when any part of the window can be seen.
uint64_t leech_window_visible(void) {
    NSWindow *w = window();
    return w && w.isVisible && !w.isMiniaturized && (w.occlusionState & NSWindowOcclusionStateVisible);
}

uint64_t leech_reduce_motion(void) { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

// The window opens where it was left, with a title bar that melts into the content.
void leech_window_setup(void) {
    NSWindow *w = window();
    w.titlebarAppearsTransparent = YES;
    w.titleVisibility = NSWindowTitleHidden;
    w.styleMask |= NSWindowStyleMaskFullSizeContentView;
    w.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    [w setFrameAutosaveName:@"Leech"];
}

// A well-known folder: 0 home, 1 Downloads, 2 Movies, 3 the app's own support folder.
size_t leech_folder(uint64_t which, uint8_t *out, size_t cap) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *path = NSHomeDirectory();
    if (which == 1) path = [fm URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject.path;
    if (which == 2) path = [fm URLsForDirectory:NSMoviesDirectory inDomains:NSUserDomainMask].firstObject.path;
    if (which == 3) {
        path = [[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject.path stringByAppendingPathComponent:@"Leech"];
        [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return put(path ?: @"", out, cap);
}

// Where the app's own logo is: inside the bundle, or in `assets` beside a bare binary or the folder it
// was started from. Empty when it cannot be found.
size_t leech_logo(uint8_t *out, size_t cap) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *path = [NSBundle.mainBundle pathForResource:@"icon" ofType:@"icns"];
    if (!path) {
        NSString *beside = [[NSBundle.mainBundle.executablePath stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
        NSArray<NSString *> *tries = @[[beside stringByAppendingPathComponent:@"assets/icon.icns"],
                                       [fm.currentDirectoryPath stringByAppendingPathComponent:@"assets/icon.icns"]];
        for (NSString *one in tries) if ([fm fileExistsAtPath:one]) { path = one; break; }
    }
    return put(path ?: @"", out, cap);
}

// Changes every time something new is copied, so the clipboard is only read when it has changed.
uint64_t leech_clipboard_count(void) { return (uint64_t)NSPasteboard.generalPasteboard.changeCount; }

void leech_reveal(const uint8_t *path, size_t len) {
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:text(path, len)]]];
}

void leech_open(const uint8_t *path, size_t len) {
    NSString *s = text(path, len);
    NSURL *url = [s hasPrefix:@"http"] ? [NSURL URLWithString:s] : [NSURL fileURLWithPath:s];
    if (url) [NSWorkspace.sharedWorkspace openURL:url];
}
