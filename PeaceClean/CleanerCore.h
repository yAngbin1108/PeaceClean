#import <Foundation/Foundation.h>

@interface CleanerCore : NSObject
+ (void)cleanKeychain;
+ (void)cleanDeviceBlack;
+ (void)cleanSystemResidue;
+ (void)changeIdentifiers;
+ (void)deepCleanKeychain;
+ (void)oneKeyNewDevice;
@end