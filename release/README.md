# Time Den · 时光独享

当前最新包为 **0.4.12（build 23）**，已修复三语文案和小屏显示问题。

- [下载未签名 IPA](TimeDen-0.4.12-unsigned.ipa)
- [交付与验证说明](RELEASE_0.4.12.md)
- [产物校验报告](VERIFY_0.4.12.json)
- [三语截图对照页（本机）](localization-0.4.12/index.html)
- [上一版交付记录](RELEASE_0.4.11.md)

以下保留原 0.3.1 历史交付记录。

## FocusVault 0.3.1 历史交付说明

本版移除了应用内加密备份与从备份恢复功能，保留最近删除恢复、单个与批量媒体导出。首次设置页和商店文案已同步说明卸载、设备损坏及丢失口令的数据风险。旧版 `.focusvault` 备份文件不能在本版 App 中恢复；覆盖升级前不要卸载旧 App。

- 版本：`0.3.1`（build `5`），Bundle ID：`com.sim360.focusvault`，最低 iOS 16，仅 iPhone。
- 源码提交：[`960f9e6`](https://github.com/adminwlw/focus-vault-ios/commit/960f9e6095441ccfa39f5431c1f4668ff7ef944c)。
- 构建：[GitHub Actions 46374746472](https://github.com/adminwlw/focus-vault-ios/actions/runs/46374746472)，Xcode 16.4 / macOS 15。
- IPA：[FocusVault-0.3.1-unsigned.ipa](FocusVault-0.3.1-unsigned.ipa)，926,897 字节。
- SHA-256：`7e7666593860fe08ad3035505cd1a4d86d0b6f76de2092688719852d5b500748`；[校验文件](FocusVault-0.3.1-unsigned.ipa.sha256)。

## 验证

CI 单元测试 21 项通过，Release 设备构建、IPA 打包和上传步骤通过。[单元测试日志](ci-v031/tests.log)已保存。本地重新计算 IPA 的 SHA-256，与 CI 校验文件一致；检查了包内的版本号、Bundle ID、图标资源、隐私清单及权限说明。包内没有旧备份文件类型声明，也没有签名目录或描述文件。[产物核验记录](ci-v031/artifact-verification.json)包含运行号与校验值。

本次运行在 IPA 上传后按用户要求停止，不以它声称模拟器 UI 全流程通过。此前运行在系统照片选择器和系统分享页的固定测试标识上出现时序问题，测试代码已调整；本版应用二进制没有因该测试调整而改变功能。

## 安装与数据边界

这是**未签名 IPA**，不能直接安装到普通 iPhone，也不是 TestFlight 或 App Store 包。真机安装仍需要 Apple Developer 签名和匹配的描述文件。应用内没有备份或跨设备恢复；私人媒体从系统设备备份中排除，卸载 App 会删除本机私人媒体。需要保留的项目可在仍能解锁时主动导出，导出的副本不再受 App 加密保护。

0.3.0 的历史包和验证记录见 [上一版说明](RELEASE_0.3.0.md)。
