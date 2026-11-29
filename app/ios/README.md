# DSH Remote (iOS / iPhone Duo 原生壳)

专为 iOS 27 / iPhone Duo 设计的轻量原生 SwiftUI + `WKWebView` 容器，将 DeepSeek Harness 的核心会话操作接入原生 `NavigationStack` + `.toolbar`：

- **iPhone Duo 外屏竖屏与内屏横屏**：iOS 27 自动把侧边栏、视图切换（对话 / 轨迹 / 费用）、右侧边栏、分屏与更多菜单渲染进右侧 `84pt` 系统栏正下方，采用原生 Liquid Glass 胶囊与原生触控，主区域 100% 归还对话与输入卡。
- **iPhone Duo 内屏竖屏**：自动回归顶部水平栏，与右上角系统时钟/电量同行并列，不压底栏、无顶部空旷白带。
- **即扫即连**：内置原生 `AVFoundation` 二维码扫描，直接扫电脑「远程」面板二维码连接，登录态 Cookie 自动持久化在本地。
- **双向联动**：网页侧检测到 `data-dsh-ios-native-shell="1"` 后自动隐藏冗余的网页会话顶栏与抽屉按钮，且支持在「远程 → 连接」里点击「重新配置连接」直接唤起原生连接页。

## 构建与真机安装

需要 **Xcode 27.1+**（含 iOS 27.1+ SDK）：

1. 打开 `DSHMobileHarness.xcodeproj`。
2. 在 **Signing & Capabilities** 中选择你的 Apple 账号（Team），如有 Bundle ID 冲突可把 `com.dsh.remote.ios` 改成任意个人前缀。
3. 连上 iPhone Duo（或选择 `iPhone Duo` 模拟器），按 `⌘R` 运行即可。
4. 首次打开会弹出「连接配置」，扫码或输入电脑端「远程」面板地址即可。
