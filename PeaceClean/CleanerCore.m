//
//  CleanerCore.m
//  PeaceClean
//
//  设备清理核心（从「清理设备2代源码」移植，适配 ARC）
//

#import "CleanerCore.h"
#import "HookID.h"
#import <Security/Security.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

@implementation CleanerCore

+ (void)cleanKeychain {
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
    [self toast:@"Keychain 清理完成"];
}

+ (void)cleanDeviceBlack {
    [self removeDirContents:[self libPath:@"Caches"]];
    [self removeDirContents:[self libPath:@"Preferences"]];
    [self removeDirContents:[self libPath:@"Application Support"]];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *doc = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
    if (doc) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:doc error:nil]) {
            if ([f hasSuffix:@".log"] || [f hasSuffix:@".cache"] || [f hasSuffix:@".plist"]) {
                [fm removeItemAtPath:[doc stringByAppendingPathComponent:f] error:nil];
            }
        }
    }

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    for (NSString *k in [[ud dictionaryRepresentation] allKeys]) {
        [ud removeObjectForKey:k];
    }
    [ud synchronize];

    [self toast:@"黑设备特征已清理"];
}

+ (void)cleanSystemResidue {
    [UIPasteboard generalPasteboard].string = @"";
    NSString *tmp = NSTemporaryDirectory();
    [self removeDirContents:tmp];
    NSString *adlib = [self libPath:@"Caches/com.apple.AdLib"];
    [[NSFileManager defaultManager] removeItemAtPath:adlib error:nil];
    [self toast:@"系统残留已清理"];
}

+ (void)changeIdentifiers {
    [HookID installHooks];
    [HookID forceChange];
    [self toast:@"标识符已变更"];
}

+ (void)deepCleanKeychain {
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

    [self cleanKeychain];
    [self toast:@"Keychain 深度清理完成"];
}

+ (void)oneKeyNewDevice {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        [self deepCleanKeychain];
        [self cleanDeviceBlack];
        [self cleanSystemResidue];
        [self changeIdentifiers];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self toast:@"一键新机完成，即将退出"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                exit(0);
            });
        });
    });
}

+ (NSString *)libPath:(NSString *)sub {
    NSString *lib = [NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES) firstObject];
    return [lib stringByAppendingPathComponent:sub];
}

+ (void)removeDirContents:(NSString *)dir {
    if (!dir) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil];
    }
}

+ (void)toast:(NSString *)msg {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *win = [UIApplication sharedApplication].keyWindow;
        if (!win) {
            NSArray *wins = [[UIApplication sharedApplication].windows copy];
            for (UIWindow *w in wins) {
                if (w.windowLevel >= UIWindowLevelAlert) { win = w; break; }
            }
        }
        if (!win) return;

        UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 280, 46)];
        t.text = msg;
        t.textColor = [UIColor whiteColor];
        t.font = [UIFont boldSystemFontOfSize:14];
        t.textAlignment = NSTextAlignmentCenter;
        t.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.92];
        t.layer.cornerRadius = 10;
        t.layer.borderWidth = 1.0;
        t.layer.borderColor = [UIColor colorWithRed:0.2 green:0.65 blue:1.0 alpha:0.8].CGColor;
        t.layer.masksToBounds = YES;
        t.numberOfLines = 2;
        t.center = CGPointMake(win.bounds.size.width/2, win.bounds.size.height - 130);
        [win addSubview:t];

        [UIView animateWithDuration:0.25 delay:1.8 options:0 animations:^{
            t.alpha = 0;
        } completion:^(BOOL finished) {
            [t removeFromSuperview];
        }];
    });
}

@end
