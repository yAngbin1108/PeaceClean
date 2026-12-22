//
//  pc_keepalive.h
//  PeaceClean
//
//  PeaceClean 切到后台（游戏在前台时）仍要保持运行：
//  Info.plist 里有 UIBackgroundModes = audio，这里循环播放一段静音来真正激活后台音频。
//  否则 PeaceClean 进后台会被挂起，RemoteCall 到游戏进程的调用永远等不到游戏线程执行。
//

#ifndef pc_keepalive_h
#define pc_keepalive_h

#ifdef __cplusplus
extern "C" {
#endif

void pc_keepalive_start(void);
void pc_keepalive_stop(void);

#ifdef __cplusplus
}
#endif

#endif /* pc_keepalive_h */
