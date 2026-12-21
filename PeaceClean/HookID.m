//
//  HookID.m
//  PeaceClean
//
//  设备标识符（IDFV/IDFA）替换钩子（从「清理设备2代源码」移植）
//

#import "HookID.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <AdSupport/AdSupport.h>

static NSString *gFakeIDFV = nil;
static NSString *gFakeIDFA = nil;
static dispatch_once_t onceToken;
static BOOL gHooksInstalled = NO;

@interface UIDevice (FakeID)
- (NSUUID *)pc_fake_identifierForVendor;
@end

@interface ASIdentifierManager (FakeIDFA)
- (NSUUID *)pc_fake_advertisingIdentifier;
@end

@implementation UIDevice (FakeID)
- (NSUUID *)pc_fake_identifierForVendor {
    NSString *s = [HookID fakeIDFV];
    return s ? [[NSUUID alloc] initWithUUIDString:s] : [NSUUID UUID];
}
@end

@implementation ASIdentifierManager (FakeIDFA)
- (NSUUID *)pc_fake_advertisingIdentifier {
    NSString *s = [HookID fakeIDFA];
    return s ? [[NSUUID alloc] initWithUUIDString:s] : [NSUUID UUID];
}
@end

@implementation HookID

+ (void)resetFakeIdentifiers {
    gFakeIDFV = [[NSUUID UUID] UUIDString];
    gFakeIDFA = [[NSUUID UUID] UUIDString];
}

+ (NSString *)fakeIDFV {
    dispatch_once(&onceToken, ^{ if (!gFakeIDFV) [self resetFakeIdentifiers]; });
    return gFakeIDFV;
}

+ (NSString *)fakeIDFA {
    dispatch_once(&onceToken, ^{ if (!gFakeIDFA) [self resetFakeIdentifiers]; });
    return gFakeIDFA;
}

+ (NSString *)fakeBootUUID {
    return [[NSUUID UUID] UUIDString];
}

+ (void)forceChange {
    @synchronized (self) {
        gFakeIDFV = [[NSUUID UUID] UUIDString];
        gFakeIDFA = [[NSUUID UUID] UUIDString];
    }
}

+ (void)installHooks {
    @synchronized (self) {
        if (gHooksInstalled) return;
        gHooksInstalled = YES;
        [self fakeIDFV];

        Class uidCls = NSClassFromString(@"UIDevice");
        if (uidCls) {
            Method m1 = class_getInstanceMethod(uidCls, @selector(identifierForVendor));
            Method m2 = class_getInstanceMethod(uidCls, @selector(pc_fake_identifierForVendor));
            if (m1 && m2) method_exchangeImplementations(m1, m2);
        }

        Class adCls = NSClassFromString(@"ASIdentifierManager");
        if (adCls) {
            Method m3 = class_getInstanceMethod(adCls, @selector(advertisingIdentifier));
            Method m4 = class_getInstanceMethod(adCls, @selector(pc_fake_advertisingIdentifier));
            if (m3 && m4) method_exchangeImplementations(m3, m4);
        }
    }
}

@end
