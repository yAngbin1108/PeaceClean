#import <Foundation/Foundation.h>

@interface HookID : NSObject
+ (void)installHooks;
+ (void)resetFakeIdentifiers;
+ (NSString *)fakeIDFV;
+ (NSString *)fakeIDFA;
+ (NSString *)fakeBootUUID;
+ (void)forceChange;
@end