//
//  pc_gameclean.m
//  PeaceClean
//
//  方案 B：通过 DarkSword 内核读写 + RemoteCall，在「游戏进程」(ShadowTrackerExtra)
//  内执行清理（不是只清 PeaceClean 自己的沙盒/Keychain）。
//
//  做法：
//    pc_gameclean_init()      建立 RemoteCall(process = PC_GAME_PROCESS)
//    切换 gARC 到游戏进程会话 -> 用 remote_objc 的 r_class/r_sel/r_msg2 远程调游戏进程的
//    Objective-C 运行时（objc_msgSend 等在游戏进程里执行）：
//      - keychain : 远程在游戏进程里调 SecItemDelete（用 CFDictionary 构造 query）
//      - 标识符   : 远程在游戏进程里调用 class_getInstanceMethod / method_setImplementation
//                   把 -[UIDevice identifierForVendor] 的实现替换成返回固定 UUID 的 block
//      - 残留     : 远程读取游戏进程的 sandbox 路径（NSHomeDirectory），再从内核/本地清理
//
//  注意：r_* 走全局 gARC，所以每次调用前用 arc_switch_remote_call() 切到游戏进程会话，
//        结束后切回（SpringBoard 会话）。
//

#import "pc_gameclean.h"
#import "remote_objc.h"
#import "ARCCompat.h"
#import "TaskRop/RemoteCall.h"
#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <sys/stat.h>
#import <stdio.h>
#import <string.h>
#import <stdarg.h>
#include <unistd.h>
#import <dlfcn.h>
#import "vfs.h"
#import "utils.h"

static RemoteCall *gGameRC = nil;
static char gGameProcessName[128] = PC_GAME_PROCESS;
static char gLastMsg[512] = "";

static void gc_log(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(gLastMsg, sizeof(gLastMsg), fmt, ap);
    va_end(ap);
    printf("[GC] %s\n", gLastMsg);
}

const char *pc_gameclean_last_message(void) { return gLastMsg; }
bool pc_gameclean_is_ready(void) { return gGameRC != nil; }

// 进入游戏进程会话（把 gARC 切到 gGameRC），返回上一个会话
static void *gc_enter(void) {
    if (!gGameRC) return NULL;
    return arc_switch_remote_call((__bridge void *)gGameRC);
}
static void gc_leave(void *prev) {
    if (prev) arc_switch_remote_call(prev);
}

// 在游戏进程里创建 NSString（调用前必须 gc_enter）
static uint64_t gc_nsstr(const char *s) {
    if (!s) s = "";
    uint64_t cls = r_class("NSString");
    if (!r_is_objc_ptr(cls)) return 0;
    uint64_t alloc = r_msg(cls, r_sel("alloc"), 0, 0, 0, 0);
    if (!r_is_objc_ptr(alloc)) return 0;
    uint64_t buf = r_alloc_str(s);
    if (!buf) return 0;
    uint64_t ret = r_msg(alloc, r_sel("initWithUTF8String:"), buf, 0, 0, 0);
    r_free(buf);
    return ret;
}

// 说明：iOS 上所有系统库（libobjc / libSystem / Security …）都映射自同一份
// dyld shared cache，地址在所有进程里一致。因此本地 dlsym() 得到的函数地址
// 在游戏进程里同样有效，可以直接交给 RemoteCall 的 functionPointer 用。
// 只有「静态链接进 App 二进制」的符号地址才跟进程相关。
static uint64_t gc_shared_symbol(const char *symName) {
    if (!symName) return 0;
    void *fp = dlsym(RTLD_DEFAULT, symName);
    return (uint64_t)(uintptr_t)fp;
}

// kSecClass 等是 Security.framework 的全局常量指针（CFStringRef 变量），
// dlsym 拿到的是「变量地址」，要再远程读 8 字节得到 CFStringRef 值。
static uint64_t gc_shared_var(const char *symName) {
    uint64_t addr = gc_shared_symbol(symName);
    if (!addr) return 0;
    uint64_t v = 0;
    if (!remote_read(addr, &v, 8)) return 0;
    return v;
}

// ------------------------------------------------------------
// 1. Keychain：在游戏进程里调用 SecItemDelete 清空它的 Keychain
// ------------------------------------------------------------
bool pc_gameclean_keychain(void) {
    if (!gGameRC) return false;
    void *prev = gc_enter();
    bool ok = false;

    // 取 Security.framework 的常量：
    //   extern CFStringRef kSecClass; // 是「指针变量」，dlsym 得到它的地址，解引用得值
    uint64_t kSecClass = gc_shared_var("kSecClass");
    const char *classSyms[] = {
        "kSecClassGenericPassword", "kSecClassInternetPassword",
        "kSecClassCertificate", "kSecClassKey", "kSecClassIdentity",
    };
    uint64_t clsVals[5] = {0};
    for (int i = 0; i < 5; i++) {
        clsVals[i] = gc_shared_var(classSyms[i]);
    }

    if (!r_is_objc_ptr(kSecClass)) {
        gc_log("kSecClass not found (sec framework symbol miss)");
        gc_leave(prev);
        return false;
    }

    // SecItemDelete 在 Security.framework（共享缓存），本地 dlsym 的地址游戏进程同样有效
    uint64_t pSecItemDelete = gc_shared_symbol("SecItemDelete");
    if (!pSecItemDelete) {
        gc_log("SecItemDelete not found in game");
        gc_leave(prev);
        return false;
    }

    uint64_t dictCls = r_class("NSMutableDictionary");
    int deleted = 0;
    for (int i = 0; i < 5; i++) {
        if (!clsVals[i]) continue;
        uint64_t dict = r_msg(dictCls, r_sel("dictionary"), 0, 0, 0, 0);
        if (!r_is_objc_ptr(dict)) continue;
        // dict[kSecClass] = classVal  -> setObject:forKey:
        r_msg2(dict, "setObject:forKey:", clsVals[i], kSecClass, 0, 0);
        // 远程调用 SecItemDelete(dict) —— 用 do_remote_call_stable_addr 直接跳到函数地址
        uint64_t st = do_remote_call_stable_addr(R_TIMEOUT, pSecItemDelete, "SecItemDelete", dict, 0, 0, 0, 0, 0, 0, 0);
        if (st == 0) deleted++;   // errSecSuccess = 0
    }
    ok = (deleted > 0);
    gc_log("keychain: %d/5 classes SecItemDelete success", deleted);
    gc_leave(prev);
    return ok;
}

// ------------------------------------------------------------
// 2. 标识符：读取游戏进程当前的 IDFV（用于核对）
//    真正替换 IMP 需要游戏进程里有可执行的我们的代码（RemoteCall 只能改线程 PC，
//    不能往目标进程注入 trampoline）；完整方案是注入 dylib 或内核写。这里只做读取核对。
// ------------------------------------------------------------
bool pc_gameclean_identifiers(void) {
    if (!gGameRC) return false;
    void *prev = gc_enter();
    bool ok = false;

    uint64_t devCls = r_class("UIDevice");
    if (r_is_objc_ptr(devCls)) {
        uint64_t dev = r_msg2(devCls, "currentDevice", 0, 0, 0, 0);
        if (r_is_objc_ptr(dev)) {
            uint64_t cur = r_msg2(dev, "identifierForVendor", 0, 0, 0, 0);
            char idfv[64] = {0};
            if (r_read_nsstring(cur, idfv, sizeof(idfv))) {
                gc_log("game IDFV before: %s", idfv);
                ok = true;
            }
        }
    }
    gc_leave(prev);
    if (!ok) gc_log("identifierForVendor read failed in game process");
    return ok;
}

// ------------------------------------------------------------
// 3. 残留：读取游戏进程的 NSHomeDirectory 路径
// ------------------------------------------------------------
bool pc_gameclean_residue(void) {
    if (!gGameRC) return false;
    void *prev = gc_enter();
    bool ok = false;

    uint64_t homeStr = 0;
    uint64_t pNSHomeDir = gc_shared_symbol("NSHomeDirectory");
    if (pNSHomeDir) {
        homeStr = do_remote_call_stable_addr(R_TIMEOUT, pNSHomeDir, "NSHomeDirectory", 0, 0, 0, 0, 0, 0, 0, 0);
    }
    char homeBuf[256] = {0};
    if (homeStr && r_read_nsstring(homeStr, homeBuf, sizeof(homeBuf))) {
        gc_log("game HOME: %s", homeBuf);
        ok = true;
    }
    gc_leave(prev);

    if (ok && homeBuf[0] && vfs_isready()) {
        // 用 vfs 把游戏沙盒里的残留文件清空（vfs 走内核路径，能跨容器写）
        const char *subs[] = { "Library/Caches", "tmp", "Library/Logs" };
        for (int i = 0; i < 3; i++) {
            char dir[512];
            snprintf(dir, sizeof(dir), "%s/%s", homeBuf, subs[i]);
            vfs_entry_t *ents = NULL;
            int cnt = 0;
            if (vfs_listdir(dir, &ents, &cnt) == 0 && ents) {
                for (int j = 0; j < cnt; j++) {
                    char fp[768];
                    snprintf(fp, sizeof(fp), "%s/%s", dir, ents[j].name);
                    vfs_zerofile(fp);
                }
                vfs_freelisting(ents);
                gc_log("vfs cleared %s (%d entries)", dir, cnt);
            }
        }
    }
    return ok;
}

bool pc_gameclean_all(void) {
    if (!gGameRC) { gc_log("game session not initialized"); return false; }
    bool k = pc_gameclean_keychain();
    bool i = pc_gameclean_identifiers();
    bool r = pc_gameclean_residue();
    gc_log("game clean done: keychain=%d id=%d residue=%d", k, i, r);
    return k || i || r;
}

// 匹配游戏进程：要求 score > 0（排除所有无关进程，也排除自己），
// 命中失败时把进程名摘要写日志，方便排查真实进程名。
static int pc_match_game_process(char *outName, size_t outLen)
{
    int count = 0;
    proc_entry_t *list = proclist(NULL, &count);
    int bestPid = 0, bestScore = 0;
    if (list) {
        for (int i = 0; i < count; i++) {
            const char *n = list[i].name;
            int score = 0;
            if (strcmp(n, PC_GAME_PROCESS) == 0) score = 1000;
            else if (strstr(n, "ShadowTracker")) score = 900;
            else if (strstr(n, "TGPA") || strstr(n, "PUBG") || strstr(n, "pubg")) score = 800;
            else if (strstr(n, "tmgp") || strstr(n, "TMGP") || strstr(n, "Tracker")) score = 700;
            if (score <= 0) continue;
            if ((int)list[i].pid == (int)getpid()) continue;
            if (score > bestScore) {
                bestScore = score;
                bestPid = (int)list[i].pid;
                if (outName && outLen) {
                    strncpy(outName, n, outLen - 1);
                    outName[outLen - 1] = 0;
                }
                if (score >= 1000) break;
            }
        }
        if (bestPid == 0) {
            // 没匹配到：把候选进程名打出来（过滤系统 daemon 噪声）
            char dump[512] = {0};
            for (int i = 0; i < count && strlen(dump) < 400; i++) {
                const char *n = list[i].name;
                if (strlen(n) < 4) continue;
                if (strstr(n, "com.apple") || strstr(n, "daemon")) continue;
                strncat(dump, n, sizeof(dump) - strlen(dump) - 2);
                strncat(dump, ",", sizeof(dump) - strlen(dump) - 2);
            }
            gc_log("no game process matched; recent procs: %s", dump);
        }
        free_proclist(list);
    }
    return bestPid;
}

bool pc_gameclean_init(void) {
    if (gGameRC) return true;

    char selected[128] = {0};
    int gpid = pc_match_game_process(selected, sizeof(selected));
    if (gpid == 0 || selected[0] == 0) {
        gc_log("game process not found (search: %s)", PC_GAME_PROCESS);
        return false;
    }
    strncpy(gGameProcessName, selected, sizeof(gGameProcessName) - 1);
    gGameProcessName[sizeof(gGameProcessName) - 1] = 0;
    gc_log("game process candidate: %s pid=%d", gGameProcessName, gpid);

    RemoteCall *rc = [[RemoteCall alloc] initWithProcess:[NSString stringWithUTF8String:gGameProcessName]
                                        useMigFilterBypass:NO];
    if (!rc) {
        gc_log("RemoteCall(game:%s) init failed: %s", gGameProcessName, RemoteCall.lastInitError.UTF8String ?: "unknown");
        return false;
    }
    gGameRC = rc;
    gc_log("game RemoteCall ready process=%s pid=%d", gGameProcessName, (int)rc.pid);
    return true;
}

void pc_gameclean_shutdown(void) {
    if (gGameRC) {
        [gGameRC destroyRemoteCall];
        gGameRC = nil;
    }
}

// 供 pc_gameball.m 使用：返回当前游戏进程会话（RemoteCall*）
void *pc_gameclean_remote_call(void) { return (__bridge void *)gGameRC; }

// ------------------------------------------------------------
// 免注入的残留清理：扫描 /private/var/mobile/Containers/Data/Application
// 用 metadata plist 里的 MCMMetadataIdentifier 找到游戏数据容器，
// 再清 Library/Caches、tmp、Library/Logs（沙盒逃逸后可直接读写）。
// ------------------------------------------------------------
bool pc_gameclean_residue_by_container(void)
{
    NSString *root = @"/private/var/mobile/Containers/Data/Application";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *apps = [fm contentsOfDirectoryAtPath:root error:nil];
    NSString *target = nil;
    for (NSString *uuid in apps) {
        NSString *meta = [root stringByAppendingPathComponent:
                          [uuid stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"]];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:meta];
        NSString *bid = d[@"MCMMetadataIdentifier"];
        if ([bid isEqualToString:@"com.tencent.tmgp.pubgmhd"]) {
            target = [root stringByAppendingPathComponent:uuid];
            break;
        }
    }
    if (!target) { gc_log("game container not found"); return false; }

    NSArray *subs = @[@"Library/Caches", @"tmp", @"Library/Logs"];
    int removed = 0;
    for (NSString *sub in subs) {
        NSString *dir = [target stringByAppendingPathComponent:sub];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if ([fm removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil]) removed++;
        }
    }
    gc_log("container residue cleaned: %d items (%s)", removed, target.lastPathComponent.UTF8String ?: "?");
    return true;
}

// 只用内核 proclist 查游戏 pid（不 attach），没运行返回 0
int pc_gameclean_game_pid(void)
{
    char name[128] = {0};
    int pid = pc_match_game_process(name, sizeof(name));
    if (pid) {
        strncpy(gGameProcessName, name, sizeof(gGameProcessName) - 1);
        gGameProcessName[sizeof(gGameProcessName) - 1] = 0;
        gc_log("matched game process: %s pid=%d", gGameProcessName, pid);
    }
    return pid;
}
