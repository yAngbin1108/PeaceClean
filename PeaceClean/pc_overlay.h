//
//  pc_overlay.h
//  PeaceClean
//
//  SpringBoard 进程内的游戏画面弹窗（基于 remote_objc 远程消息调用）
//

#ifndef pc_overlay_h
#define pc_overlay_h

#include <stdbool.h>

#define PC_OVERLAY_MAX_ROWS 8

bool pc_overlay_is_ready(void);
bool pc_overlay_init(void);
void pc_overlay_shutdown(void);

// title/subtitle/rows 为 UTF-8，最多 8 行；传 NULL 的行跳过
void pc_overlay_show(const char *title, const char *subtitle,
                     const char *const *rows, int rowCount);
void pc_overlay_hide(void);

#endif /* pc_overlay_h */
