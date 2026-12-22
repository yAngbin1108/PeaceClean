//
//  pc_gameball.m
//  PeaceClean
//
//  在游戏进程(ShadowTrackerExtra)里注入 / 卸载 PeaceCleanBall.dylib（悬浮球 + 清理面板）。
//
//  注入：把 PeaceClean.app 里的 PeaceCleanBall.dylib 拷到游戏可读的路径
//        （游戏沙盒 Documents），然后在游戏 RemoteCall 会话里：
//          remote_write(trojanMem, path) + dlopen(path, RTLD_GLOBAL)
//  卸载：拿到 dlopen 的 handle 后，远程 dlsym(handle, "pcball_shutdown") 并调用它。
//

#import "pc_gameball.h"
#import "pc_gameclean.h"
#import "remote_objc.h"
#import "ARCCompat.h"
#import "TaskRop/RemoteCall.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <string.h>
#import <stdio.h>
#import <stdarg.h>
#include <unistd.h>
#include <time.h>

static void *gBallHandle = NULL;   // dlopen 返回的 handle（在游戏进程地址空间里的值）
static char gBallMsg[512] = "";
static char gGameDocs[512] = "";

static void gb_log(const char *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    vsnprintf(gBallMsg, sizeof(gBallMsg), fmt, ap);
    va_end(ap);
    printf("[BALL] %s\n", gBallMsg);
}

const char *pc_ball_last_message(void) { return gBallMsg; }
bool pc_ball_is_injected(void) { return gBallHandle != NULL; }

// 拿到游戏进程 HOME 字符串（通过远程 NSHomeDirectory）
static bool gb_game_home(char *out, size_t outLen) {
    if (!out || outLen == 0) return false;
    out[0] = 0;
    RemoteCall *rc = (__bridge RemoteCall *)pc_gameclean_remote_call();
    if (!rc) return false;
    void *prev = arc_switch_remote_call((__bridge void *)rc);

    uint64_t pNSHome = (uint64_t)(uintptr_t)dlsym(RTLD_DEFAULT, "NSHomeDirectory");
    bool ok = false;
    if (pNSHome) {
        uint64_t homeStr = do_remote_call_stable_addr(R_TIMEOUT, pNSHome, "NSHomeDirectory", 0,0,0,0,0,0,0,0);
        if (homeStr && r_read_nsstring(homeStr, out, outLen)) ok = true;
    }
    arc_switch_remote_call(prev);
    return ok;
}

bool pc_ball_inject(void) {
    if (gBallHandle) return true;
    RemoteCall *rc = (__bridge RemoteCall *)pc_gameclean_remote_call();
    if (!rc) { gb_log("game session not ready"); return false; }

    // 1. 找 PeaceClean.app 里的 PeaceCleanBall.dylib
    NSString *bundle = [NSBundle mainBundle].bundlePath;
    NSString *src = [bundle stringByAppendingPathComponent:@"Frameworks/PeaceCleanBall.dylib"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:src]) {
        src = [bundle stringByAppendingPathComponent:@"PeaceCleanBall.dylib"];
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:src]) {
        gb_log("PeaceCleanBall.dylib not found in bundle");
        return false;
    }

    // 2. 拷到游戏可读的目录：游戏沙盒 Documents
    char home[512] = {0};
    if (!gb_game_home(home, sizeof(home))) { gb_log("cannot get game HOME"); return false; }
    NSString *dstDir = [NSString stringWithFormat:@"%s/Documents", home];
    strncpy(gGameDocs, dstDir.UTF8String ?: "", sizeof(gGameDocs)-1);
    NSString *dst = [dstDir stringByAppendingPathComponent:@"PeaceCleanBall.dylib"];
    NSError *err = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:dstDir withIntermediateDirectories:YES attributes:nil error:nil];
    if ([[NSFileManager defaultManager] fileExistsAtPath:dst]) {
        [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
    }
    BOOL copied = [[NSFileManager defaultManager] copyItemAtPath:src toPath:dst error:&err];
    if (!copied) {
        gb_log("copy dylib failed: %s", err.localizedDescription.UTF8String ?: "?");
        return false;
    }

    // 3. 在游戏进程里 dlopen(dst)
    void *prev = arc_switch_remote_call((__bridge void *)rc);
    uint64_t mem = rc.trojanMem;
    bool ok = false;
    if (mem) {
        [rc remote_write:mem string:dst.UTF8String];
        uint64_t h = RemoteArbCallWithTimeout(8, rc, dlopen, mem, RTLD_GLOBAL);
        if (h) {
            gBallHandle = (void *)(uintptr_t)h;
            ok = true;
        }
    }
    arc_switch_remote_call(prev);
    if (ok) gb_log("PeaceCleanBall.dylib injected");
    else gb_log("dlopen PeaceCleanBall.dylib failed");
    return ok;
}

bool pc_ball_shutdown_remote(void) {
    RemoteCall *rc = (__bridge RemoteCall *)pc_gameclean_remote_call();
    if (!rc || !gBallHandle) return false;
    void *prev = arc_switch_remote_call((__bridge void *)rc);

    bool ok = false;
    uint64_t handle = (uint64_t)(uintptr_t)gBallHandle;
    uint64_t mem = rc.trojanMem;
    if (mem) {
        [rc remote_write:mem string:"pcball_shutdown"];
        uint64_t pSym = RemoteArbCallWithTimeout(5, rc, dlsym, handle, mem);
        if (pSym) {
            RemoteArbCallWithTimeout(5, rc, (void *)(uintptr_t)pSym, 0, 0, 0, 0, 0, 0, 0);
            ok = true;
        }
    }
    arc_switch_remote_call(prev);
    if (ok) gBallHandle = NULL;
    gb_log(ok ? "ball shutdown sent" : "ball shutdown failed");
    return ok;
}

// 写心跳文件（/tmp 和游戏 Documents 各一份），dylib 看门狗读文件的 mtime 判断 PeaceClean 是否还活着
void pc_ball_heartbeat(void)
{
    char buf[64];
    snprintf(buf, sizeof(buf), "%d %ld", (int)getpid(), (long)time(NULL));
    FILE *f = fopen("/tmp/.peaceclean_host_pid", "w");
    if (f) { fputs(buf, f); fclose(f); }
    if (gGameDocs[0]) {
        char p2[768];
        snprintf(p2, sizeof(p2), "%s/.peaceclean_host_pid", gGameDocs);
        f = fopen(p2, "w");
        if (f) { fputs(buf, f); fclose(f); }
    }
}

// 检查游戏内面板写下的「卸载」标记，然后远程执行 dlclose 把 PeaceCleanBall.dylib 卸载
bool pc_ball_unload_if_requested(void)
{
    if (!gBallHandle) return false;
    const char *marker = "/tmp/.peaceclean_ball_unload";
    char marker2[768] = {0};
    if (gGameDocs[0]) snprintf(marker2, sizeof(marker2), "%s/.peaceclean_ball_unload", gGameDocs);

    BOOL has = [[NSFileManager defaultManager] fileExistsAtPath:[NSString stringWithUTF8String:marker]];
    if (!has && marker2[0]) has = [[NSFileManager defaultManager] fileExistsAtPath:[NSString stringWithUTF8String:marker2]];
    if (!has) return false;

    [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:marker] error:nil];
    if (marker2[0]) [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:marker2] error:nil];

    RemoteCall *rc = (__bridge RemoteCall *)pc_gameclean_remote_call();
    if (!rc) return false;
    void *prev = arc_switch_remote_call((__bridge void *)rc);
    uint64_t handle = (uint64_t)(uintptr_t)gBallHandle;
    uint64_t mem = rc.trojanMem;
    bool ok = false;
    if (mem) {
        // 先确保窗口已移除
        [rc remote_write:mem string:"pcball_shutdown"];
        uint64_t pShut = RemoteArbCallWithTimeout(5, rc, dlsym, handle, mem);
        if (pShut) RemoteArbCallWithTimeout(5, rc, (void *)(uintptr_t)pShut, 0, 0, 0, 0, 0, 0, 0);
        // 再 dlclose 卸载
        uint64_t r = RemoteArbCallWithTimeout(5, rc, dlclose, handle);
        ok = (r == 0);
    }
    arc_switch_remote_call(prev);
    gBallHandle = NULL;
    gb_log(ok ? "ball dylib unloaded" : "ball dylib unload attempted");
    return true;
}
