// Runs other programs (yt-dlp, ffmpeg, ffprobe) and hands what they print back to Blood.
//
// Arguments arrive as one block of NUL-separated strings and go to the program as they are:
// no shell ever sees them. Each program gets its own process group, so stopping it also stops
// whatever it started (yt-dlp runs ffmpeg).
#import <Foundation/Foundation.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>

extern char **environ;

enum { PROCS = 64 };

typedef struct {
    pid_t pid;           // 0: this slot is free
    int exited;
    int code;
    int open_pipes;
    NSMutableData *out;  // stdout
    NSMutableData *err;  // stderr
} Proc;

static Proc procs[PROCS];
static NSLock *lock;
static NSString *extra_path;

static void setup(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
}

// Folders put in front of PATH for every program started here, so yt-dlp finds ffmpeg.
void leech_proc_path(const uint8_t *path, size_t len) {
    setup();
    [lock lock];
    extra_path = [[NSString alloc] initWithBytes:path length:len encoding:NSUTF8StringEncoding];
    [lock unlock];
}

static void pump(int slot, int fd, bool is_err) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        uint8_t buf[16384];
        for (;;) {
            ssize_t n = read(fd, buf, sizeof buf);
            if (n > 0) {
                [lock lock];
                [(is_err ? procs[slot].err : procs[slot].out) appendBytes:buf length:(NSUInteger)n];
                [lock unlock];
            } else if (n == 0 || errno != EINTR) {
                break;
            }
        }
        close(fd);
        [lock lock];
        procs[slot].open_pipes--;
        [lock unlock];
    });
}

// Starts a program. `args` holds the program and its arguments, each ended by a NUL. Returns a
// handle above 0, or 0 when it could not start.
uint64_t leech_proc_start(const uint8_t *args, size_t len) {
    setup();
    NSMutableArray<NSData *> *parts = [NSMutableArray new];
    size_t from = 0;
    for (size_t i = 0; i < len; i++) {
        if (args[i] == 0) {
            [parts addObject:[NSData dataWithBytes:args + from length:i - from + 1]];
            from = i + 1;
        }
    }
    if (parts.count == 0) return 0;
    char **argv = calloc(parts.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < parts.count; i++) argv[i] = (char *)parts[i].bytes;

    // The same environment, with our folders first on PATH and Python told not to hold lines back.
    NSMutableDictionary<NSString *, NSString *> *env = [NSProcessInfo.processInfo.environment mutableCopy];
    [lock lock];
    NSString *front = extra_path ?: @"";
    [lock unlock];
    NSString *path = env[@"PATH"] ?: @"/usr/bin:/bin";
    env[@"PATH"] = [NSString stringWithFormat:@"%@%@/opt/homebrew/bin:/usr/local/bin:%@", front, front.length ? @":" : @"", path];
    env[@"PYTHONUNBUFFERED"] = @"1";
    env[@"PYTHONIOENCODING"] = @"utf-8";
    NSMutableArray<NSData *> *vars = [NSMutableArray new];
    for (NSString *key in env) {
        [vars addObject:[[NSString stringWithFormat:@"%@=%@", key, env[key]] dataUsingEncoding:NSUTF8StringEncoding]];
    }
    char **envp = calloc(vars.count + 1, sizeof(char *));
    NSMutableArray<NSMutableData *> *keep = [NSMutableArray new];
    for (NSUInteger i = 0; i < vars.count; i++) {
        NSMutableData *z = [vars[i] mutableCopy];
        [z appendBytes:"" length:1];
        [keep addObject:z];
        envp[i] = (char *)z.bytes;
    }

    int out[2], err[2];
    if (pipe(out) != 0) { free(argv); free(envp); return 0; }
    if (pipe(err) != 0) { close(out[0]); close(out[1]); free(argv); free(envp); return 0; }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, out[1], 1);
    posix_spawn_file_actions_adddup2(&actions, err[1], 2);
    posix_spawn_file_actions_addclose(&actions, out[0]);
    posix_spawn_file_actions_addclose(&actions, err[0]);
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawnattr_setpgroup(&attr, 0);

    [lock lock];
    int slot = -1;
    for (int i = 0; i < PROCS; i++) {
        if (procs[i].pid == 0) { slot = i; break; }
    }
    pid_t pid = 0;
    int failed = slot < 0 ? 1 : posix_spawnp(&pid, argv[0], &actions, &attr, argv, envp);
    if (!failed) {
        procs[slot] = (Proc){ .pid = pid, .open_pipes = 2, .out = [NSMutableData new], .err = [NSMutableData new] };
    }
    [lock unlock];
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    close(out[1]);
    close(err[1]);
    free(argv);
    free(envp);
    (void)keep;
    if (failed) {
        close(out[0]);
        close(err[0]);
        return 0;
    }
    pump(slot, out[0], false);
    pump(slot, err[0], true);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int status = 0;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
        [lock lock];
        procs[slot].code = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
        procs[slot].exited = 1;
        [lock unlock];
    });
    return (uint64_t)slot + 1;
}

// Moves up to `cap` bytes of what the program printed into `into`. `which`: 0 stdout, 1 stderr.
size_t leech_proc_read(uint64_t handle, uint64_t which, uint8_t *into, size_t cap) {
    if (handle == 0 || handle > PROCS) return 0;
    [lock lock];
    Proc *p = &procs[handle - 1];
    NSMutableData *data = which ? p->err : p->out;
    size_t n = data.length < cap ? data.length : cap;
    if (n) {
        memcpy(into, data.bytes, n);
        [data replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0];
    }
    [lock unlock];
    return n;
}

// -1 while it runs or still has output to read. Otherwise its exit code, 128 + signal if killed.
int64_t leech_proc_status(uint64_t handle) {
    if (handle == 0 || handle > PROCS) return 127;
    [lock lock];
    Proc *p = &procs[handle - 1];
    int64_t code = (p->pid && p->exited && p->open_pipes == 0 && p->out.length == 0 && p->err.length == 0) ? p->code : -1;
    if (!p->pid) code = 127;
    [lock unlock];
    return code;
}

// Asks the program and everything it started to stop: an interrupt first, so yt-dlp keeps its
// partial file, then a kill two seconds later for whatever is still there.
void leech_proc_stop(uint64_t handle) {
    if (handle == 0 || handle > PROCS) return;
    [lock lock];
    Proc *p = &procs[handle - 1];
    pid_t pid = p->exited ? 0 : p->pid;
    [lock unlock];
    if (pid <= 0) return;
    kill(-pid, SIGINT);
    int slot = (int)handle - 1;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [lock lock];
        bool still = procs[slot].pid == pid && !procs[slot].exited;
        [lock unlock];
        if (still) kill(-pid, SIGKILL);
    });
}

// Forgets a finished program so its slot can be used again.
void leech_proc_free(uint64_t handle) {
    if (handle == 0 || handle > PROCS) return;
    [lock lock];
    Proc *p = &procs[handle - 1];
    if (p->exited) *p = (Proc){0};
    [lock unlock];
}

// At quit: nothing we started may outlive the app.
void leech_proc_stop_all(void) {
    setup();
    [lock lock];
    for (int i = 0; i < PROCS; i++) {
        if (procs[i].pid && !procs[i].exited) kill(-procs[i].pid, SIGTERM);
    }
    [lock unlock];
}
