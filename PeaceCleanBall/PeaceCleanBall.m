//
//  PeaceCleanBall.m
//  PeaceCleanBall
//
//  注入到游戏进程 (com.tencent.tmgp.pubgmhd / ShadowTrackerExtra) 的 dylib。
//
//  照 Core 的结构 (QXA109/QXA133/QXA134/QXA135/QXA136/QXA137) 实现：
//    - 悬浮球窗口 UIWindow (高 windowLevel) + 圆形 UIButton
//    - UIPanGestureRecognizer 拖动球 (对应 Core QXA136 pan:)
//    - UITapGestureRecognizer 点球开/关面板 (对应 Core QXA137 tap:)
//    - 面板 UIView：标题 + 清理项按钮 (调用 CleanerCore)
//
//  卸载：PeaceClean 退出时通过 RemoteCall 在游戏进程里调用 pcball_shutdown()，
//        会把窗口从 windowScene 移除并把窗口隐藏。
//

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <string.h>
#import <Security/Security.h>
#include <signal.h>
#include <sys/stat.h>
#include <time.h>

#import "pcball_shutdown.h"

static UIWindow *gBallWindow = nil;
static UIButton *gBallButton = nil;
static UIView   *gPanel = nil;
static BOOL      gPanelVisible = NO;
static BOOL      gShutdown = NO;

@interface PeaceCleanBallHandler : NSObject
+ (instancetype)shared;
- (void)onPan:(UIPanGestureRecognizer *)g;
- (void)onTap:(UITapGestureRecognizer *)g;
- (void)pcball_onRow:(UIButton *)b;
@end


// ------------------------------------------------------------
// 清理动作（在游戏进程里调用）—— 对应「清理设备2代」的 6 项
// ------------------------------------------------------------
static void pcball_toast(NSString *msg)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gBallWindow) return;
        UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 260, 42)];
        t.text = msg;
        t.textColor = [UIColor whiteColor];
        t.font = [UIFont boldSystemFontOfSize:14];
        t.textAlignment = NSTextAlignmentCenter;
        t.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
        t.layer.cornerRadius = 10;
        t.layer.borderWidth = 1.0;
        t.layer.borderColor = [UIColor colorWithRed:0.2 green:0.65 blue:1.0 alpha:0.8].CGColor;
        t.layer.masksToBounds = YES;
        t.center = CGPointMake(gBallWindow.bounds.size.width / 2, gBallWindow.bounds.size.height - 120);
        [gBallWindow addSubview:t];
        [UIView animateWithDuration:0.25 delay:1.6 options:0 animations:^{
            t.alpha = 0;
        } completion:^(BOOL finished) {
            [t removeFromSuperview];
        }];
    });
}

// 清游戏 Keychain
static void pcball_clean_keychain(void)
{
    NSArray *classes = @[
        (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecClassInternetPassword,
        (__bridge id)kSecClassCertificate,
        (__bridge id)kSecClassKey,
        (__bridge id)kSecClassIdentity,
    ];
    for (id c in classes) {
        NSDictionary *q = @{(__bridge id)kSecClass: c};
        SecItemDelete((__bridge CFDictionaryRef)q);
    }
    pcball_toast(@"游戏 Keychain 已清理");
}

// 清游戏沙盒残留
static void pcball_clean_residue(void)
{
    NSString *home = NSHomeDirectory();
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *subs = @[@"Library/Caches", @"tmp", @"Library/Logs"];
    for (NSString *sub in subs) {
        NSString *dir = [home stringByAppendingPathComponent:sub];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            [fm removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil];
        }
    }
    [UIPasteboard generalPasteboard].string = @"";
    pcball_toast(@"游戏残留已清理");
}

// 清游戏偏好设置（NSUserDefaults）
static void pcball_clean_prefs(void)
{
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    for (NSString *k in [[ud dictionaryRepresentation] allKeys]) {
        [ud removeObjectForKey:k];
    }
    [ud synchronize];
    pcball_toast(@"游戏偏好已清理");
}

// 深度清理 Keychain
static void pcball_deep_clean_keychain(void)
{
    NSArray *classes = @[
        (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecClassInternetPassword,
        (__bridge id)kSecClassCertificate,
        (__bridge id)kSecClassKey,
        (__bridge id)kSecClassIdentity,
    ];
    for (id cls in classes) {
        @autoreleasepool {
            NSMutableDictionary *q = [NSMutableDictionary dictionary];
            q[(__bridge id)kSecClass] = cls;
            q[(__bridge id)kSecReturnAttributes] = @YES;
            q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
            CFTypeRef result = NULL;
            OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &result);
            if (st == errSecSuccess && result) {
                NSArray *items = (__bridge_transfer NSArray *)result;
                for (NSDictionary *item in items) {
                    NSMutableDictionary *del = [NSMutableDictionary dictionary];
                    del[(__bridge id)kSecClass] = cls;
                    if (item[(__bridge id)kSecAttrService]) del[(__bridge id)kSecAttrService] = item[(__bridge id)kSecAttrService];
                    if (item[(__bridge id)kSecAttrAccount]) del[(__bridge id)kSecAttrAccount] = item[(__bridge id)kSecAttrAccount];
                    if (item[(__bridge id)kSecAttrAccessGroup]) del[(__bridge id)kSecAttrAccessGroup] = item[(__bridge id)kSecAttrAccessGroup];
                    SecItemDelete((__bridge CFDictionaryRef)del);
                }
            }
        }
    }
    pcball_toast(@"游戏 Keychain 深度清理完成");
}

// ------------------------------------------------------------
// 面板
// ------------------------------------------------------------
static NSArray<NSString *> *pcball_titles(void)
{
    return @[
        @"清理游戏 Keychain",
        @"清理游戏残留",
        @"清理游戏偏好",
        @"深度清理 Keychain",
        @"一键新机（清理并重启）",
        @"清理完成并移除悬浮球",
    ];
}

static void pcball_build_panel(void)
{
    if (gPanel) return;
    CGFloat w = 270, rowH = 46;
    NSArray *titles = pcball_titles();
    CGFloat h = 56 + rowH * titles.count + 12;
    gPanel = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h)];
    gPanel.center = CGPointMake(gBallWindow.bounds.size.width / 2, gBallWindow.bounds.size.height / 2);
    gPanel.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    gPanel.layer.cornerRadius = 16;
    gPanel.layer.masksToBounds = YES;
    gPanel.layer.borderWidth = 1.0;
    gPanel.layer.borderColor = [UIColor colorWithRed:0.2 green:0.65 blue:1.0 alpha:0.8].CGColor;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(12, 12, w - 24, 26)];
    title.text = @"PeaceClean 设备清理";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textAlignment = NSTextAlignmentCenter;
    [gPanel addSubview:title];

    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(14, 48 + rowH * i, w - 28, rowH - 8);
        b.layer.cornerRadius = 10;
        b.layer.masksToBounds = YES;
        b.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
        [b setTitle:titles[i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        b.tag = 100 + (NSInteger)i;
        [b addTarget:[PeaceCleanBallHandler shared] action:@selector(pcball_onRow:) forControlEvents:UIControlEventTouchUpInside];
        [gPanel addSubview:b];
    }
    gPanel.hidden = YES;
    [gBallWindow addSubview:gPanel];
}

static void pcball_toggle_panel(void)
{
    if (!gBallWindow) return;
    if (!gPanel) pcball_build_panel();
    gPanelVisible = !gPanelVisible;
    gPanel.hidden = !gPanelVisible;
    if (gPanelVisible) {
        [gBallWindow bringSubviewToFront:gPanel];
    }
}

#define PCBALL_UNLOAD_MARKER "/tmp/.peaceclean_ball_unload"

static void pcball_write_unload_marker(void)
{
    FILE *f = fopen(PCBALL_UNLOAD_MARKER, "w");
    if (f) { fputs("1", f); fclose(f); }
    NSString *home = NSHomeDirectory();
    if (home) {
        NSString *p = [home stringByAppendingPathComponent:@"Documents/.peaceclean_ball_unload"];
        FILE *f2 = fopen(p.UTF8String ?: "", "w");
        if (f2) { fputs("1", f2); fclose(f2); }
    }
}

static void pcball_handle_row(NSInteger idx)
{
    switch (idx) {
        case 0: pcball_clean_keychain(); break;
        case 1: pcball_clean_residue(); break;
        case 2: pcball_clean_prefs(); break;
        case 3: pcball_deep_clean_keychain(); break;
        case 4:
            pcball_clean_keychain();
            pcball_clean_residue();
            pcball_clean_prefs();
            pcball_toast(@"一键新机完成，请重新打开游戏");
            break;
        case 5:
            pcball_clean_keychain();
            pcball_clean_residue();
            pcball_clean_prefs();
            pcball_deep_clean_keychain();
            pcball_toast(@"清理完成，正在移除悬浮球");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                pcball_shutdown();
                pcball_write_unload_marker();
            });
            break;
        default: break;
    }
}

// ------------------------------------------------------------
// 手势处理（照 Core QXA136 pan: / QXA137 tap: 的思路）
// ------------------------------------------------------------
@implementation PeaceCleanBallHandler
+ (instancetype)shared
{
    static PeaceCleanBallHandler *s;
    static dispatch_once_t t;
    dispatch_once(&t, ^{ s = [PeaceCleanBallHandler new]; });
    return s;
}

- (void)onPan:(UIPanGestureRecognizer *)g
{
    if (!gBallWindow || !gBallButton) return;
    CGPoint p = [g translationInView:gBallWindow];
    CGPoint c = gBallButton.center;
    c.x += p.x;
    c.y += p.y;
    CGFloat s = 29;
    c.x = MAX(s, MIN(c.x, gBallWindow.bounds.size.width - s));
    c.y = MAX(s, MIN(c.y, gBallWindow.bounds.size.height - s));
    gBallButton.center = c;
    [g setTranslation:CGPointZero inView:gBallWindow];
}

- (void)onTap:(UITapGestureRecognizer *)g
{
    if (g.state == UIGestureRecognizerStateEnded) {
        pcball_toggle_panel();
    }
}

- (void)pcball_onRow:(UIButton *)b
{
    pcball_handle_row((NSInteger)(b.tag - 100));
}
@end

// ------------------------------------------------------------
// 对外控制（PeaceClean 通过 RemoteCall 在游戏进程里调用）
// ------------------------------------------------------------
void pcball_shutdown(void)
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gBallWindow) return;
        if (gPanel) { [gPanel removeFromSuperview]; gPanel = nil; }
        if (gBallButton) { [gBallButton removeFromSuperview]; gBallButton = nil; }
        gBallWindow.hidden = YES;
        gBallWindow.windowScene = nil;
        [gBallWindow removeFromSuperview];
        gBallWindow = nil;
        gPanelVisible = NO;
        gShutdown = YES;
    });
}

int pcball_is_visible(void)
{
    return (gBallWindow && !gBallWindow.hidden) ? 1 : 0;
}

// ------------------------------------------------------------
// 启动：dylib 被 dlopen 后 constructor 立即执行
// ------------------------------------------------------------

// ------------------------------------------------------------
// 看门狗：PeaceClean 进程是否还活着；退出后自动移除悬浮球
// ------------------------------------------------------------
#define PCBALL_PID_FILE "/tmp/.peaceclean_host_pid"

static time_t pcball_file_mtime(const char *path)
{
    struct stat st;
    if (stat(path, &st) != 0) return 0;
    return st.st_mtime;
}

static void pcball_watchdog(void)
{
    // 心跳文件：PeaceClean 存活时每秒写一次（/tmp 与游戏 Documents 各一份）。
    // 两个文件都超过 4 秒没更新（或不存在）→ 认为 PeaceClean 已退出 → 移除悬浮球。
    for (;;) {
        sleep(1);
        if (gShutdown || !gBallWindow) continue;
        time_t now = time(NULL);
        time_t newest = pcball_file_mtime(PCBALL_PID_FILE);
        char p2[768];
        snprintf(p2, sizeof(p2), "%s/.peaceclean_host_pid", NSHomeDirectory().UTF8String ?: "");
        time_t m2 = pcball_file_mtime(p2);
        if (m2 > newest) newest = m2;
        if (newest != 0 && (now - newest) > 4) {
            pcball_shutdown();
            break;
        }
    }
}

__attribute__((constructor))
static void pcball_init(void)
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        pcball_watchdog();
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        if (gShutdown) return;
        UIWindowScene *scene = nil;
        for (UIWindowScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (s.activationState == UISceneActivationStateForegroundActive) { scene = s; break; }
        }
        if (!scene) {
            for (UIWindowScene *s in UIApplication.sharedApplication.connectedScenes) { scene = s; break; }
        }
        if (!scene) return;

        gBallWindow = [[UIWindow alloc] initWithWindowScene:scene];
        gBallWindow.windowLevel = UIWindowLevelAlert + 1000;
        gBallWindow.backgroundColor = [UIColor clearColor];
        gBallWindow.rootViewController = [UIViewController new];
        gBallWindow.rootViewController.view.backgroundColor = [UIColor clearColor];

        // 悬浮球
        gBallButton = [UIButton buttonWithType:UIButtonTypeCustom];
        gBallButton.frame = CGRectMake(20, 120, 58, 58);
        gBallButton.layer.cornerRadius = 29;
        gBallButton.layer.masksToBounds = YES;
        gBallButton.layer.borderWidth = 1.5;
        gBallButton.layer.borderColor = [UIColor colorWithRed:0.25 green:0.7 blue:1.0 alpha:0.95].CGColor;
        gBallButton.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.88];
        [gBallButton setTitle:@"清" forState:UIControlStateNormal];
        gBallButton.titleLabel.font = [UIFont boldSystemFontOfSize:16];
        [gBallButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        gBallButton.userInteractionEnabled = YES;
        [gBallWindow.rootViewController.view addSubview:gBallButton];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[PeaceCleanBallHandler shared] action:@selector(onPan:)];
        pan.maximumNumberOfTouches = 1;
        pan.cancelsTouchesInView = YES;
        [gBallButton addGestureRecognizer:pan];

        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:[PeaceCleanBallHandler shared] action:@selector(onTap:)];
        tap.numberOfTapsRequired = 1;
        tap.cancelsTouchesInView = YES;
        [gBallButton addGestureRecognizer:tap];

        gBallWindow.hidden = NO;
        [gBallWindow makeKeyAndVisible];
    });
}
