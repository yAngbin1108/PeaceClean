//
//  pc_gameclean.h
//  PeaceClean
//
//  通过 DarkSword 内核读写 + RemoteCall 在「游戏进程」(ShadowTrackerExtra) 内执行清理：
//    - 删除游戏进程自身的 Keychain 条目（kSecClass* 全类）
//    - 变更游戏进程的 IDFV/IDFA（在游戏进程内 swizzle）
//    - 清空游戏沙盒的 Caches / tmp / Preferences / 日志等残留
//

#ifndef pc_gameclean_h
#define pc_gameclean_h

#include <stdbool.h>

#define PC_GAME_PROCESS "ShadowTrackerExtra"

bool pc_gameclean_is_ready(void);
bool pc_gameclean_init(void);
void pc_gameclean_shutdown(void);

// 以下函数均在游戏进程内执行；返回 true 表示远程调用完成（不保证每一步都成功）
bool pc_gameclean_keychain(void);
bool pc_gameclean_identifiers(void);
bool pc_gameclean_residue(void);
bool pc_gameclean_all(void);

// 只用内核读进程列表拿游戏 pid（不做 RemoteCall attach），游戏没运行时返回 0
int pc_gameclean_game_pid(void);

// 免注入：直接按 bundle id 找到游戏数据容器，清 Caches/tmp/Logs 残留（不需要 RemoteCall）
bool pc_gameclean_residue_by_container(void);

// 最近一次日志
const char *pc_gameclean_last_message(void);

// 当前游戏进程 RemoteCall 会话（void* -> RemoteCall*），未初始化返回 NULL
void *pc_gameclean_remote_call(void);

#endif /* pc_gameclean_h */
