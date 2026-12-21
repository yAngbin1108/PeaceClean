# PeaceClean

设备清理工具（iOS），UI 基于 SwiftUI 的「和平绘制」风格界面改造，运行在 SpringBoard 注入层。

- 已完成：
  - 删除原有绘制 / ESP 外挂功能（移除 `peace_esp.*`、`espRunning`、ESP 区块）
  - 删除卡密（授权门）验证
  - 合并「清理设备2代源码」的清理核心：`CleanerCore`（Keychain 清理、黑设备清理、系统残留、变更标识符、深度清理、一键新机）与 `HookID`（IDFV/IDFA 替换）
  - 游戏内弹窗：`pc_overlay` 通过远程消息调用在 SpringBoard 进程创建浮层窗口，显示清理弹窗
  - SwiftUI 界面：设备清理按钮 + 游戏内弹窗开关
- 目录
  - `PeaceClean/` — App 源码（Swift + ObjC）
  - `PeaceClean.xcodeproj/` — Xcode 工程
  - `.github/workflows/build-ipa.yml` — GitHub Actions 构建未签名 IPA

构建产物：`PeaceClean-unsigned.ipa`
