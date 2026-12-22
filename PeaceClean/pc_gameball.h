//
//  pc_gameball.h
//  PeaceClean
//
//  PeaceClean → 游戏进程（ShadowTrackerExtra）注入/卸载 PeaceCleanBall.dylib
//  （悬浮球 + 清理面板）。
//

#ifndef pc_gameball_h
#define pc_gameball_h

#include <stdbool.h>

// 注入 PeaceCleanBall.dylib 到游戏进程并显示悬浮球。
// 会把 dylib 从本 App bundle 拷贝到游戏可读的路径后再远程 dlopen。
bool pc_ball_inject(void);

// 让游戏进程里的悬浮球卸载（远程调用 pcball_shutdown），并关闭窗口。
bool pc_ball_shutdown_remote(void);

// 写心跳文件：PeaceClean 存活时由 App 每秒调用；dylib 看门狗靠它判断 App 是否已退出
void pc_ball_heartbeat(void);

// 游戏内面板点了「清理完成并移除悬浮球」后：检测标记文件 -> 远程关闭窗口并 dlclose 卸载 dylib
bool pc_ball_unload_if_requested(void);

// 悬浮球当前是否已注入
bool pc_ball_is_injected(void);

const char *pc_ball_last_message(void);

#endif /* pc_gameball_h */
