@import UIKit;
#import "ARCCompat.h"
#import "darksword.h"
#import "offsets.h"
#import "utils.h"
#import "vnode.h"
#import "apfs.h"
#import "vfs.h"
#import "sbx.h"
#import "rc.h"
#import "RemoteCall.h"
#import "persistence.h"
#import "remote_objc.h"
#import "pc_overlay.h"
#import "pc_gameclean.h"
#import "pc_gameball.h"
#import "pc_keepalive.h"
#import "CleanerCore.h"
#import "HookID.h"

long findcachedataoff(const char *mgkey);

@interface UIDevice(Private)
+ (BOOL)_hasHomeButton;
@end
