//
//  pcball_shutdown.h
//  PeaceCleanBall
//
//  PeaceClean → 游戏进程（PeaceCleanBall.dylib）的控制入口。
//

#ifndef pcball_shutdown_h
#define pcball_shutdown_h

#ifdef __cplusplus
extern "C" {
#endif

// 由 PeaceClean 通过 RemoteCall 在游戏进程里调用：关闭悬浮球窗口并清理。
void pcball_shutdown(void);

// 悬浮球是否正在显示
int pcball_is_visible(void);

#ifdef __cplusplus
}
#endif

#endif /* pcball_shutdown_h */
