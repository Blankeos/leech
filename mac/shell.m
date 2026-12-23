// The Mac's own furniture, for Blood: file panels, things dropped on the window, notifications,
// the Dock tile, small sounds, staying awake, the menu bar and the wish to quit.
//
// Everything here is called from Blood's main thread and comes straight back, except the panels,
// which wait for the person. Sounds are made on a queue of their own. Nothing here needs the app
// to be a bundle: what only a bundle may do is quietly skipped.
#import <AppKit/AppKit.h>
#import <AVFAudio/AVFAudio.h>
#import <UserNotifications/UserNotifications.h>
#import <objc/runtime.h>

static NSString *text(const uint8_t *s, uint64_t len) {
    return [[NSString alloc] initWithBytes:s length:(NSUInteger)len encoding:NSUTF8StringEncoding] ?: @"";
}

// Copies as much of `s` as fits, never cutting a UTF-8 character in half.
static uint64_t put(NSString *s, uint8_t *out, uint64_t cap) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *bytes = d.bytes;
    uint64_t n = d.length < cap ? d.length : cap;
    while (n > 0 && n < d.length && (bytes[n] & 0xC0) == 0x80) n--;
    if (n) memcpy(out, bytes, n);
    return n;
}

// Copies a path whole or not at all: the front part of a path is some other file.
static uint64_t put_path(NSString *s, uint8_t *out, uint64_t cap) {
    return (s && strlen(s.UTF8String) <= cap) ? put(s, out, cap) : 0;
}

// The app's one real window (a file panel is a window too, but not this one).
static NSWindow *window(void) {
    for (NSWindow *w in NSApp.windows) {
        if ((w.styleMask & NSWindowStyleMaskTitled) && ![w isKindOfClass:NSPanel.class]) return w;
    }
    return nil;
}

static uint64_t menu_command;
static uint64_t quitting;

// Receives what AppKit can only send to an object: menu choices, panel questions and, when
// nobody else is the app's delegate, the request to quit.
@interface LeechShell : NSObject <NSApplicationDelegate, NSOpenSavePanelDelegate>
@property NSString *extension;
@end

@implementation LeechShell

- (void)settings:(id)sender {
    (void)sender;
    menu_command = 1;
}

- (void)about:(id)sender {
    (void)sender;
    menu_command = 2;
}

// Greys out files of the wrong kind in the file panel. Folders stay, to be walked through.
- (BOOL)panel:(id)sender shouldEnableURL:(NSURL *)url {
    (void)sender;
    if (self.extension.length == 0) return YES;
    NSNumber *folder = nil;
    [url getResourceValue:&folder forKey:NSURLIsDirectoryKey error:nil];
    return folder.boolValue || [url.pathExtension caseInsensitiveCompare:self.extension] == NSOrderedSame;
}

// The first request to quit is only noted, so Blood can stop its downloads, save and leave by
// itself. Asking again quits at once, in case that never happens.
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    (void)app;
    if (quitting) return NSTerminateNow;
    quitting = 1;
    return NSTerminateCancel;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    (void)app;
    return YES;
}

@end

static LeechShell *shell(void) {
    static LeechShell *one;
    if (!one) one = [LeechShell new];
    return one;
}

// --- Panels

// Asks for a folder, starting in `start` when given. Writes its path, or returns 0 when the
// person backed out.
uint64_t leech_pick_folder(const uint8_t *start, uint64_t start_len, uint8_t *out, uint64_t cap) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"Choose";
    if (start_len) panel.directoryURL = [NSURL fileURLWithPath:text(start, start_len).stringByExpandingTildeInPath isDirectory:YES];
    if ([panel runModal] != NSModalResponseOK) return 0;
    return put_path(panel.URL.path, out, cap);
}

// Asks for one existing file. `ext` narrows the choice to one extension, like `json`; empty
// allows any file, a program included.
uint64_t leech_pick_file(const uint8_t *ext, uint64_t ext_len, uint8_t *out, uint64_t cap) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.canChooseFiles = YES;
    panel.allowsMultipleSelection = NO;
    panel.resolvesAliases = YES;
    NSString *wanted = text(ext, ext_len);
    if ([wanted hasPrefix:@"."]) wanted = [wanted substringFromIndex:1];
    LeechShell *filter = [LeechShell new];
    filter.extension = wanted;
    panel.delegate = filter;
    if ([panel runModal] != NSModalResponseOK) return 0;
    return put_path(panel.URL.path, out, cap);
}

// Asks where to save, with `name` already filled in. Writes the chosen path or returns 0.
uint64_t leech_save_file(const uint8_t *name, uint64_t name_len, uint8_t *out, uint64_t cap) {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.canCreateDirectories = YES;
    panel.nameFieldStringValue = text(name, name_len);
    if ([panel runModal] != NSModalResponseOK) return 0;
    return put_path(panel.URL.path, out, cap);
}

// --- Things dropped on the window

static uint64_t drop_hover;
static NSString *drop_text;

// What a drag carries that Leech can use: web links, one per line, or else its plain text.
// Files are not for us.
static NSString *drop_payload(NSPasteboard *board) {
    if ([board availableTypeFromArray:@[NSPasteboardTypeFileURL]]) return nil;
    NSMutableArray<NSString *> *links = [NSMutableArray new];
    for (NSURL *url in [board readObjectsForClasses:@[NSURL.class] options:nil]) {
        NSString *scheme = url.scheme.lowercaseString;
        if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) [links addObject:url.absoluteString];
    }
    if (links.count) return [links componentsJoinedByString:@"\n"];
    NSString *words = [[board stringForType:NSPasteboardTypeString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return words.length ? words : nil;
}

static NSDragOperation drop_entered(id self, SEL sel, id<NSDraggingInfo> drag) {
    (void)self; (void)sel;
    drop_hover = drop_payload(drag.draggingPasteboard) != nil;
    return drop_hover ? NSDragOperationCopy : NSDragOperationNone;
}

static NSDragOperation drop_updated(id self, SEL sel, id<NSDraggingInfo> drag) {
    (void)self; (void)sel; (void)drag;
    return drop_hover ? NSDragOperationCopy : NSDragOperationNone;
}

static void drop_left(id self, SEL sel, id<NSDraggingInfo> drag) {
    (void)self; (void)sel; (void)drag;
    drop_hover = 0;
}

static BOOL drop_prepare(id self, SEL sel, id<NSDraggingInfo> drag) {
    (void)self; (void)sel; (void)drag;
    return drop_hover != 0;
}

static BOOL drop_perform(id self, SEL sel, id<NSDraggingInfo> drag) {
    (void)self; (void)sel;
    NSString *got = drop_payload(drag.draggingPasteboard);
    drop_hover = 0;
    if (!got) return NO;
    drop_text = got;
    return YES;
}

// Teaches the window's content view to take dragged links and text. The view belongs to the `ui`
// library and keeps every mouse and key event: it only learns to answer the drag questions it
// did not answer before, and nothing is laid over it.
void leech_drop_setup(void) {
    NSView *view = window().contentView;
    if (!view) return;
    static const void *done_key = &done_key;
    if (objc_getAssociatedObject(view, done_key)) return;
    objc_setAssociatedObject(view, done_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // A class of the app's own gets the methods directly. A stock AppKit class would hand them
    // to every view of its kind, so there this one view gets a subclass made for it.
    Class cls = object_getClass(view);
    if ([NSBundle bundleForClass:cls] != NSBundle.mainBundle) {
        const char *name = [[NSString stringWithFormat:@"LeechDrop_%s", class_getName(cls)] UTF8String];
        Class made = objc_getClass(name);
        if (!made) {
            made = objc_allocateClassPair(cls, name, 0);
            if (made) objc_registerClassPair(made);
        }
        if (!made) return;
        object_setClass(view, made);
        cls = made;
    }
    NSString *asks = [NSString stringWithFormat:@"%s@:@", @encode(NSDragOperation)];
    NSString *says = [NSString stringWithFormat:@"%s@:@", @encode(BOOL)];
    struct { SEL sel; IMP imp; const char *types; } methods[] = {
        { @selector(draggingEntered:), (IMP)drop_entered, asks.UTF8String },
        { @selector(draggingUpdated:), (IMP)drop_updated, asks.UTF8String },
        { @selector(draggingExited:), (IMP)drop_left, "v@:@" },
        { @selector(draggingEnded:), (IMP)drop_left, "v@:@" },
        { @selector(prepareForDragOperation:), (IMP)drop_prepare, says.UTF8String },
        { @selector(performDragOperation:), (IMP)drop_perform, says.UTF8String },
    };
    for (size_t i = 0; i < sizeof methods / sizeof methods[0]; i++) {
        // Left alone when the view, or a class between it and NSView, already has its own answer.
        bool theirs = class_getMethodImplementation(cls, methods[i].sel) != class_getMethodImplementation(NSView.class, methods[i].sel);
        if (!theirs) class_addMethod(cls, methods[i].sel, methods[i].imp, methods[i].types);
    }
    [view registerForDraggedTypes:@[NSPasteboardTypeURL, NSPasteboardTypeString]];
}

// 1 while something usable is being dragged over the window.
uint64_t leech_drop_hover(void) { return drop_hover; }

// The text of the last drop, once. 0 until the next one.
uint64_t leech_drop_take(uint8_t *out, uint64_t cap) {
    if (!drop_text) return 0;
    uint64_t n = put(drop_text, out, cap);
    drop_text = nil;
    return n;
}

// --- Notifications

static bool bundled(void) { return NSBundle.mainBundle.bundleIdentifier.length > 0; }

// Asks once for leave to show notifications. Only an app bundle may ask.
void leech_notify_setup(void) {
    static bool asked;
    if (asked || !bundled()) return;
    asked = true;
    @try {
        [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert completionHandler:^(BOOL granted, NSError *error) {
            (void)granted; (void)error;
        }];
    } @catch (NSException *e) {
        (void)e;
    }
}

// Shows a silent notification. Does nothing when unbundled or when the person said no.
void leech_notify(const uint8_t *title, uint64_t tl, const uint8_t *body, uint64_t bl) {
    if (!bundled()) return;
    @try {
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = text(title, tl);
        content.body = text(body, bl);
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:content trigger:nil];
        [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:request withCompletionHandler:nil];
    } @catch (NSException *e) {
        (void)e;
    }
}

// --- Dock

// The app's icon with a thin bar across its foot.
@interface LeechDockView : NSView
@property double fraction;
@end

@implementation LeechDockView

- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    NSRect all = self.bounds;
    [NSApp.applicationIconImage drawInRect:all fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    double w = all.size.width;
    NSRect track = NSMakeRect(w * 0.14, all.size.height * 0.11, w * 0.72, w * 0.07);
    double r = track.size.height / 2;
    [[NSColor colorWithWhite:0 alpha:0.62] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:track xRadius:r yRadius:r] fill];
    NSRect inner = NSInsetRect(track, w * 0.012, w * 0.012);
    NSRect fill = inner;
    fill.size.width = fmax(inner.size.height, inner.size.width * self.fraction);
    [[NSColor colorWithSRGBRed:0.86 green:0.12 blue:0.16 alpha:1] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:fill xRadius:fill.size.height / 2 yRadius:fill.size.height / 2] fill];
}

@end

// Draws download progress (0 to 1) on the Dock tile; a negative value brings the plain icon
// back. Called every frame: the tile is only redrawn when the bar would move.
void leech_dock_progress(double fraction) {
    enum { STEPS = 200 };
    static int shown = -1;
    int step = fraction < 0 || fraction != fraction ? -1 : (int)lround(fmin(fraction, 1) * STEPS);
    if (step == shown) return;
    shown = step;
    NSDockTile *tile = NSApp.dockTile;
    if (step < 0) {
        tile.contentView = nil;
    } else {
        LeechDockView *view = (LeechDockView *)tile.contentView;
        if (![view isKindOfClass:LeechDockView.class]) {
            view = [[LeechDockView alloc] initWithFrame:NSMakeRect(0, 0, tile.size.width, tile.size.height)];
            tile.contentView = view;
        }
        view.fraction = (double)step / STEPS;
    }
    [tile display];
}

// Puts a small label on the Dock icon; empty takes it away.
void leech_dock_badge(const uint8_t *label, uint64_t len) {
    static NSString *shown;
    NSString *wanted = len ? text(label, len) : @"";
    if ([wanted isEqualToString:shown ?: @""]) return;
    shown = wanted;
    NSApp.dockTile.badgeLabel = wanted.length ? wanted : nil;
}

// --- Sounds

enum { SOUNDS = 3, VOICES = 4 };
static const double RATE = 44100;
static const double QUIET_AFTER = 4;  // seconds without a sound before the engine is stopped

static dispatch_queue_t sound_queue;
static AVAudioFormat *sound_format;
static AVAudioPCMBuffer *sound_buffers[SOUNDS];
static AVAudioEngine *engine;
static AVAudioPlayerNode *voices[VOICES];
static int next_voice;
static double last_sound;
static double no_device_until;
static id device_watch;

static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }

// One soft tone that starts at `t0`: it swells within `attack` seconds, dies away over `decay`,
// and slides from `f0` towards `f1`. `overtones` adds a little body above the base tone.
static void tone(float *out, int frames, double t0, double f0, double f1, double slide, double attack, double decay, double gain, double overtones) {
    double phase = 0;
    for (int i = (int)(t0 * RATE); i < frames; i++) {
        double t = (double)i / RATE - t0;
        double f = f1 + (f0 - f1) * exp(-t / slide);
        phase += 2 * M_PI * f / RATE;
        double body = sin(phase) + overtones * (0.35 * sin(2 * phase) + 0.12 * sin(3 * phase));
        out[i] += (float)(gain * (1 - exp(-t / attack)) * exp(-t / decay) * body);
    }
}

// Builds one of the three sounds. 0: a drip, two small rising drops. 1: a heartbeat, two low
// pulses. 2: a thud, one low knock with a little dull noise at its start.
static AVAudioPCMBuffer *render(int which) {
    double seconds = which == 0 ? 0.24 : which == 1 ? 0.38 : 0.20;
    int frames = (int)(seconds * RATE);
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:sound_format frameCapacity:(AVAudioFrameCount)frames];
    buffer.frameLength = (AVAudioFrameCount)frames;
    float *out = buffer.floatChannelData[0];
    memset(out, 0, sizeof(float) * (size_t)frames);
    if (which == 0) {
        tone(out, frames, 0.00, 560, 1280, 0.050, 0.004, 0.040, 0.20, 0);
        tone(out, frames, 0.09, 840, 1720, 0.045, 0.004, 0.032, 0.08, 0);
    } else if (which == 1) {
        tone(out, frames, 0.00, 104, 62, 0.030, 0.007, 0.050, 0.42, 1);
        tone(out, frames, 0.17, 88, 54, 0.030, 0.007, 0.046, 0.30, 1);
    } else {
        tone(out, frames, 0.00, 150, 52, 0.022, 0.003, 0.038, 0.40, 0.6);
        uint32_t seed = 0x1eec4;
        double low = 0;
        for (int i = 0; i < frames; i++) {
            seed = seed * 1664525u + 1013904223u;
            double white = (double)(seed >> 8) / 8388608.0 - 1;
            low += 0.06 * (white - low);
            double t = (double)i / RATE;
            out[i] += (float)(0.5 * low * (1 - exp(-t / 0.002)) * exp(-t / 0.014));
        }
    }
    // The last few milliseconds glide to silence, so the end never clicks.
    int tail = (int)(0.010 * RATE);
    for (int i = 0; i < tail; i++) out[frames - tail + i] *= (float)(tail - i) / (float)tail;
    return buffer;
}

// macOS 27 replaced these two calls with ones that report an error instead of throwing; older
// systems only have the throwing ones. Either way a failure ends up as "no sound".
static bool wire(AVAudioEngine *to, AVAudioPlayerNode *voice) {
    if (@available(macOS 27.0, *)) return [to connect:voice to:to.mainMixerNode format:sound_format error:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [to connect:voice to:to.mainMixerNode format:sound_format];
#pragma clang diagnostic pop
    return true;
}

static bool start(AVAudioPlayerNode *voice) {
    if (@available(macOS 27.0, *)) return [voice playAndReturnError:nil];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [voice play];
#pragma clang diagnostic pop
    return true;
}

static void engine_down(void) {
    if (device_watch) [NSNotificationCenter.defaultCenter removeObserver:device_watch];
    device_watch = nil;
    @try {
        [engine stop];
    } @catch (NSException *e) {
        (void)e;
    }
    engine = nil;
    for (int i = 0; i < VOICES; i++) voices[i] = nil;
}

// Makes sure the engine runs. False when there is nothing to play through; then it is not tried
// again for a while. Runs on the sound queue.
static bool engine_up(void) {
    if (engine.isRunning) return true;
    if (now() < no_device_until) return false;
    @try {
        if (!engine) {
            AVAudioEngine *fresh = [AVAudioEngine new];
            AVAudioFormat *device = [fresh.outputNode outputFormatForBus:0];
            if (device.sampleRate <= 0 || device.channelCount == 0) {
                no_device_until = now() + 5;
                return false;
            }
            bool wired = true;
            for (int i = 0; i < VOICES; i++) {
                voices[i] = [AVAudioPlayerNode new];
                [fresh attachNode:voices[i]];
                wired = wire(fresh, voices[i]) && wired;
            }
            if (!wired) {
                for (int i = 0; i < VOICES; i++) voices[i] = nil;
                no_device_until = now() + 5;
                return false;
            }
            engine = fresh;
            // Headphones plugged in or pulled out: start over with the new device next time.
            device_watch = [NSNotificationCenter.defaultCenter addObserverForName:AVAudioEngineConfigurationChangeNotification object:fresh queue:nil usingBlock:^(NSNotification *note) {
                (void)note;
                dispatch_async(sound_queue, ^{
                    if (engine == fresh) engine_down();
                });
            }];
        }
        NSError *error = nil;
        if ([engine startAndReturnError:&error]) return true;
    } @catch (NSException *e) {
        (void)e;
    }
    engine_down();
    no_device_until = now() + 5;
    return false;
}

// Plays a short made-up sound: 0 a drip (a link was added), 1 a heartbeat (a download finished),
// 2 a thud (a download failed). `pan` runs from -1, left, to 1, right. The engine starts with the
// first sound and stops again when it has been quiet for a few seconds.
void leech_sound(uint64_t which, double pan) {
    if (which >= SOUNDS) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sound_queue = dispatch_queue_create("leech.sound", DISPATCH_QUEUE_SERIAL);
    });
    float side = (float)fmax(-1, fmin(1, pan == pan ? pan : 0));
    dispatch_async(sound_queue, ^{
        if (!sound_format) {
            sound_format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:1];
            for (int i = 0; i < SOUNDS; i++) sound_buffers[i] = render(i);
        }
        if (!engine_up()) return;
        @try {
            AVAudioPlayerNode *voice = voices[next_voice];
            next_voice = (next_voice + 1) % VOICES;
            voice.pan = side;
            [voice scheduleBuffer:sound_buffers[which] atTime:nil options:AVAudioPlayerNodeBufferInterrupts completionHandler:nil];
            if (!start(voice)) {
                engine_down();
                return;
            }
        } @catch (NSException *e) {
            (void)e;
            engine_down();
            return;
        }
        last_sound = now();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(QUIET_AFTER * NSEC_PER_SEC)), sound_queue, ^{
            if (engine && now() - last_sound >= QUIET_AFTER - 0.05) engine_down();
        });
    });
}

// --- Staying awake

// Keeps the Mac from falling asleep by itself, and the app from being slowed down in the
// background, while downloads run. Asking twice for the same thing changes nothing.
void leech_awake(uint64_t on) {
    static id<NSObject> held;
    if (on && !held) {
        held = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:@"Downloading"];
    } else if (!on && held) {
        [NSProcessInfo.processInfo endActivity:held];
        held = nil;
    }
}

// --- Quitting

// Starts listening for the wish to quit. When the `ui` library already has an app delegate, it
// stays; then the app's last moments and the window closing are all that can be seen.
static void quit_watch(void) {
    static bool watching;
    if (watching || !NSApp) return;
    watching = true;
    if (!NSApp.delegate) NSApp.delegate = shell();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        (void)note;
        quitting = 1;
    }];
    [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        NSWindow *closing = note.object;
        if ((closing.styleMask & NSWindowStyleMaskTitled) && ![closing isKindOfClass:NSPanel.class]) quitting = 1;
    }];
}

// 1 once the person has asked to quit or closed the window: time to stop downloads, save, leave.
uint64_t leech_quitting(void) {
    quit_watch();
    return quitting;
}

// --- Menu bar

static NSMenuItem *item(NSMenu *menu, NSString *title, SEL action, NSString *key) {
    return [menu addItemWithTitle:title action:action keyEquivalent:key];
}

// Installs the menu bar: Leech, Edit and Window. Settings and About are handed to Blood through
// leech_menu_take; the rest is AppKit's own doing.
void leech_menu_setup(void) {
    if (!NSApp) return;
    quit_watch();
    // The fields are drawn by Blood, so the extras macOS adds to these menus would do nothing.
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ @"NSDisabledDictationMenuItem": @YES, @"NSDisabledCharacterPaletteMenuItem": @YES }];
    NSWindow.allowsAutomaticWindowTabbing = NO;

    NSMenu *bar = [NSMenu new];

    NSMenu *app = [[NSMenu alloc] initWithTitle:@"Leech"];
    item(app, @"About Leech", @selector(about:), @"").target = shell();
    [app addItem:NSMenuItem.separatorItem];
    item(app, @"Settings…", @selector(settings:), @",").target = shell();
    [app addItem:NSMenuItem.separatorItem];
    item(app, @"Hide Leech", @selector(hide:), @"h");
    item(app, @"Hide Others", @selector(hideOtherApplications:), @"h").keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    item(app, @"Show All", @selector(unhideAllApplications:), @"");
    [app addItem:NSMenuItem.separatorItem];
    item(app, @"Quit Leech", @selector(terminate:), @"q");
    item(bar, @"Leech", NULL, @"").submenu = app;

    NSMenu *edit = [[NSMenu alloc] initWithTitle:@"Edit"];
    item(edit, @"Undo", @selector(undo:), @"z");
    item(edit, @"Redo", @selector(redo:), @"Z");
    [edit addItem:NSMenuItem.separatorItem];
    item(edit, @"Cut", @selector(cut:), @"x");
    item(edit, @"Copy", @selector(copy:), @"c");
    item(edit, @"Paste", @selector(paste:), @"v");
    item(edit, @"Select All", @selector(selectAll:), @"a");
    item(bar, @"Edit", NULL, @"").submenu = edit;

    NSMenu *win = [[NSMenu alloc] initWithTitle:@"Window"];
    item(win, @"Minimise", @selector(performMiniaturize:), @"m");
    item(win, @"Zoom", @selector(performZoom:), @"");
    item(bar, @"Window", NULL, @"").submenu = win;

    NSApp.mainMenu = bar;
    NSApp.windowsMenu = win;
}

// The menu choice Blood has to act on, once: 1 Settings, 2 About, 0 nothing new.
uint64_t leech_menu_take(void) {
    uint64_t command = menu_command;
    menu_command = 0;
    return command;
}
