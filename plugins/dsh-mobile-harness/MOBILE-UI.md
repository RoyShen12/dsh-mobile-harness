# Mobile Web UI

本文记录插件 `1.2.0` 的手机 / 折叠屏 Web UI 架构、宿主 DOM 契约、适配器维护方法，以及 OPPO Find N5 手工检查清单。目标是优化手机窄屏和展开态触控体验，同时保留宿主原生控件的状态与行为。

## 宿主版本分流（skin 2.2.0）

`window.__DSH_BOOT__.release.version` 为 `0.2.2-rc.1` 及后续版本时，插件保留官方原生 UI，跳过 `setupMobileSkin()` 与 `installNavFold()`，不注入旧 CSS、launcher、viewport meta、键盘 / Enter 拦截、drawer history / inert 或 settings 标记。诊断为 `active:false, layout:native, compatibility:native`，同时返回 `hostVersion`。显式 `compat` 档继续保留 `1280px` 画布并报告 `layout:compat`。

缺少有效 release 的自定义构建可在原生 drawer 挂载后，通过同一 frame 的 `data-sidebar-drawer`、`data-sidebar-mask`、`data-sidebar-opener` 识别原生布局；该结果在本次页面生命周期内保留，扩大窗口后继续使用原生 UI。自定义构建需提供与源码相符的 release，带有效旧版本标签的构建按旧版处理。网关通过宿主的 JSON boot assignment 识别同一版本，原生 phone / tablet 档保留宿主 viewport 内容，旧版继续使用 `interactive-widget=resizes-content`。

`lib/ui-compat.js` 与 Client chunk 各自使用相同的数字版本判据，由 `tools/test-ui-compat.mjs` 核对一致性。旧版结构适配的入口与下列约定继续用于 `0.2.1-rc.5`。

## 原生输入区窄屏适配（skin 2.2.6）

以输入区实际宽度为准。310–640 CSS px 内，模型和输入操作同排、用量栏保持单行；极窄栏位交回宿主处理。宽度 ≤400 CSS px 时空输入提示可用两行，有草稿时恢复宿主原有高度。完整模型名、推理档位和用量明细仍可点开查看。

### iPhone Duo

[Apple 的适配指南](https://developer.apple.com/design/human-interface-guidelines/designing-for-iphone-duo)与 [Tech Talk 111462](https://developer.apple.com/videos/play/tech-talks/111462/) 建议按可用空间与非对称安全区布局，并在宽矮屏将顶/底控件移至侧边以保留垂直内容高度；[WebKit 的 Duo 说明](https://webkit.org/blog/18486/webkit-features-for-safari-27-1/)列出外屏竖、外屏横、内屏竖、内屏横和并排单窗五种常见窗口。Mobile Harness 不按机型或物理像素硬编码布局，而按安全区几何与可用宽高实时切换（skin 2.3.2）：

- **边到边 PWA 与切回自愈**：iOS 主屏幕 PWA 原生模式移除 `#root` 整页安全区 padding，让宿主实时主题底色穿透圆角与非对称侧栏；前景区域独立消费 `--dsh-sa-top/right/bottom/left`，同时去重并同步单一 `<meta name="theme-color">` 与 `<html>` 背景色。`visibilitychange` / `pageshow` / `focus` / `orientationchange` 触发轻量视口自愈，恢复 WebKit 切回 PWA 后偶发的布局缩水与滚动残留。
- **控件置侧（Side Control Rail）**：在检测到侧边非对称安全区（`data-dsh-sa-side="right|left"`）或宽矮触控视口（如外屏竖屏 466×678、外屏横屏 678×466、内屏横屏 951×669）时，自动将对话顶栏、抽屉入口与视图切换重排为 48px 竖向悬浮胶囊并贴合安全区同侧，释放 76px 顶部高度；内屏竖屏（669×951）与窄窗（如 Safari 382×580、双窗 385×571）自动回归水平顶栏。用户可在「远程 → 界面 → 侧置控件栏」随时切换「自动 / 始终开启 / 关闭」。
- **全屏空间压缩与输入栏清理**：矮屏下空态输入卡收紧至 81px、底部用量 Dock 折叠为居中紧凑胶囊（点击可展开）、软键盘弹出时归零底部安全区垫高并隐藏辅助栏；空输入时隐藏不可点的提示词优化半透明圆钮，窄屏模型胶囊与录音/发送按钮不再重叠。半折态下通过 `horizontal-viewport-segments: 2` / `vertical-viewport-segments: 2` 渐进避开折痕。

验证：iPhone Duo 真机主屏幕 PWA 与原生壳（skin 2.5.0）已联合验证：
- **纯 Web / PWA**：已撤回网页侧置控制栏（iOS 27 `Web.app` 拦截安全区内触控，在安全区内侧叠加第二列网页侧栏会浪费横向宽度）；保留 iOS PWA 全屏防切回白边自愈、单 `theme-color` 同步、紧凑输入卡与可折叠状态胶囊、空输入隐藏半透明圆以及 WebKit 毛玻璃可读性修复。
- **原生 iOS 壳（`app/ios/`）**：通过原生 `NavigationStack` + `.toolbar`（`.toolbarVerticalBehavior(.automatic)`）把侧边栏、对话/轨迹/费用、右栏、分屏与更多操作直接交给 iOS 27 渲染进右侧 `84pt` 系统栏正下方（内屏竖屏自动回归顶行）；网页检测到 `data-dsh-ios-native-shell="1"` 自动隐藏冗余会话顶栏并把全部空间归还正文，已在 Xcode 27.2（arm64 真机与 iPhone Duo 模拟器）编译并通过实跑截屏验证。

## iPad mini / iPad Pro

按 Safari 窗口和面板的实际宽度适配，包括竖屏、横屏和分窗。[iPad Safari 可以发送与 Mac 相同的 User-Agent](https://developer.apple.com/videos/play/wwdc2019/203/)，因此自动档保留宿主响应式视口；显式保存的单设备档位始终生效，只有兼容档固定为 1280 CSS px。

「远程」面板按实际列宽调整边距和布局：侧栏或分窗压窄内容时改为单列，宽窗内保持舒适行长。触控设备的标签、操作按钮与输入框至少 44 CSS px 高，输入字体为 16 CSS px；短窗口里的设备审批弹窗可滚动。

iPadOS 27.2 的 mini、Pro 11 英寸及 13 英寸模拟器已核对 Safari 登录页；已登录的触屏浏览器模拟覆盖三种尺寸的横竖屏及 430 CSS px 窄窗，远程面板没有横向溢出，标签触控高度为 44 CSS px。iPad 真机、主屏幕安装态及系统键盘、触控板尚未实测。

## PWA 沉浸式显示

PWA manifest 优先 `fullscreen` 并显式回退 `standalone`；远程「界面 → 沉浸式显示」使用 `window.__dshPwa` 的本地视图 API。页面全屏只由点击触发，保留进入 / 退出、浏览器错误和 `fullscreenchange` / display-mode 订阅；退出或焦点恢复时不自动请求全屏，无新增 observer、rAF 循环或轮询。

网关保留宿主的 viewport 设置并追加 `viewport-fit=cover`。默认按浏览器报告的四边安全区摆放内容；背景延伸到可绘制边缘，旧 skin 仅在布局就绪后接管避让。Android 全屏只对已测量的折叠机内外屏竖向尺寸与像素密度启用局部挖孔布局，其他尺寸和横屏继续使用系统安全区。

面向 iPhone 15、16、17、18 Pro / Pro Max 的主屏幕网页 App 共用 WebKit 的 `safe-area-inset-*`，覆盖竖屏顶部、横屏两侧和底部手势区，无需识别具体机型。主屏幕模式兼容 `navigator.standalone` 与 `display-mode`；Safari 中的临时页面全屏单独处理。iOS 保留时间、电量等系统字形，`black-translucent` 在支持的系统上让页面延伸到状态栏下方。

更新需 Host 插件级重载（PWA assets 模块内存驻留）与页面刷新；安装显示模式还需浏览器刷新安装元数据并从主屏幕重开，必要时重新添加图标。官方出处、平台限制与安装更新条件见 [PWA 说明](README.md#沉浸式显示与状态栏)。

待真实平台检查：

- [x] Android 重装后通过已安装PWA launcher入口启动：`display-mode: fullscreen`、API fullscreenElement为空，系统状态栏收起；内外屏root/header顶部0，原33px全页安全区空行消除。直接手点桌面图标及折叠切换连续显示尚未单独测试；右栏关闭控件局部摄像头避让/层叠已通过内外屏可信触摸，按钮中心命中并可关闭。
- [x] Android 旧 standalone 安装的页面全屏：内外屏触控进入/退出、系统状态栏隐藏、退出保持退出和overlay操作通过；切屏退出API全屏。直接从旧图标启动仍为standalone，安装态更新与自动全屏另列待验收。拒绝请求提示已由定向测试覆盖。
- [ ] iPhone Safari 主屏幕：竖 / 横屏 black-translucent、安全区、刘海和 Home indicator；记录实际系统字形是否保留。Chromium 模拟已验证 393×852、440×956 与 956×440 的四边安全距离；iPhone 18 Pro 模拟器打开了 Safari 网关登录页，未完成主屏幕安装后的实页验收；各 iPhone 真机未测试。
- [ ] iPad 支持 Fullscreen API 的浏览器：手势进入 / 退出与旋转，确保顶部 / 底部安全区不重复。

## 旧宿主布局模式

Skin 在 `(max-width: 640px)` 或 `(any-pointer: coarse) and (max-width: 1366px)` 下启用。小于等于 `640px` 的宽度采用紧凑单栏；触控设备的宽屏 / 折叠屏展开态标记为 `expanded`，保留宿主的 `64px` 导航 rail，不再强制套用手机单栏。

网关还会在转发导航时把解析出的档位写成 `<html data-dru-ui="phone|tablet|compat">`（`auto` 由网关按 UA 解析后写入）。该属性优先于宽度判断：`phone` / `tablet` 强制启用 skin（横屏手机 844px 也能用手机档），`compat` 保持宿主的固定 1280 画布、skin 不启用，没有该属性时回落到上面的宽度判断。

| 状态 | 导航与聊天 | 侧栏 / 右栏 |
| --- | --- | --- |
| 紧凑手机（宽度 ≤ 640px） | 单栏聊天，使用导航 launcher 打开会话侧栏 | 侧栏浮层；右栏全屏浮层 |
| 触控展开态（宽度 > 640px 且 ≤ 1366px） | 保留原生 rail 和 header actions，聊天区使用剩余空间 | 可用宽度 ≥ 1040px 时侧栏停靠（目标宽度约 272px），更窄时以约 340px 浮层打开；右栏通常约占 52vw、最大 520px，原生全屏模式占满视口 |
| 桌面 | 保留宿主布局，不安装 mobile skin | 保留宿主布局 |

停靠阈值以 CSS 布局视口宽度计算。不同设备的系统栏、浏览器工具栏及方向变化会影响可用宽度；样式会使用 safe-area 和 VisualViewport 信息处理边缘与软键盘。

## 侧栏与键盘态

- 侧栏打开（浮层或停靠）时，面板入口以多列网格排列，logo 行、新会话按钮和设置行各自压缩；宿主写在侧栏根节点上的固定 `280px` 宽度改为跟随侧栏宽度。
- 视口高度不超过 `520px` 且软键盘打开时，隐藏会话标签、输入区上方的任务条和用量条，给消息区让出高度。
- 侧栏展开且宽度 ≥ `200px` 时，面板入口列表上方出现「功能入口」折叠条，收起状态记在 `localStorage.dru-nav-folded`；桌面宽屏与窄 rail（56px 图标态）不显示。

## 加载与生命周期

- `lib/client.js` 通过宿主的 `require.async('./client.mobile-skin.js')` 和 `require.async('./client.mobile-styles.js')` 并行加载两个同包 chunks，再调用 `installMobileSkin(MOBILE_CSS)`。
- 每个 chunk 通过 `__ModuleLoader__.load({ id: 'dsh-mobile-harness', chunk: 'client.<name>.js', factory })` 注册。资源由宿主依据插件 manifest 和当前 revision 解析；不要手拼资源 URL，也不要添加猜测的 CSS URL。
- `lib/client.mobile-skin.js` 管理匹配媒体查询、DOM 探测、面板状态、键盘与 VisualViewport、手势和清理；`lib/client.mobile-styles.js` 导出 `MOBILE_CSS`，由 skin 注入并在卸载时移除。
- effect 清理会处理加载竞态并调用 disposer。缺少 `require.async`、加载失败或关键 DOM 契约不满足时会发出短警告，不接管原生 UI。
- `package.json` 的 `files` 包含 `lib/**/*`，已覆盖两个 chunks；`MOBILE-UI.md` 随插件包分发。

## 宿主契约

我检查了本机安装包 `/Applications/DeepSeek Harness.app/Contents/Resources/app.asar` 中 `@deepseek-ai/dsh-desktop-runtime` `0.2.1-rc.5` 的模块加载器与 UI bundle。以下结论基于此宿主版本的源码；不代表所有后续版本都保持相同 DOM。

- 模块加载器为 plugin `require` 提供 `require.async('./client.<name>.js')`，要求文件名匹配 `client.*.js`，并检查 chunk 使用正确的 owner id 与 chunk 名注册。宿主基于 boot manifest 中的插件行、入口 bundle URL 与 revision 解析 sibling chunk。
- Shell frame 是三列 grid，带 inline `grid-template-columns`，以及 `[data-sidebar-collapsed]`、`[data-rightbar-collapsed]`、`[data-rightbar-fullscreen]` 等状态属性。右栏具有 `[data-rightbar-col]`；frame、sidebar、center 的 CSS Module 类名会随构建变化，当前类名只用于定位策略，不作为版本稳定 API。
- 右栏在宽度小于 `768px` 时自动进入 fullscreen presentation，宿主仍会渲染右栏，但 `track=false` 令 grid 最后一列保持 `0px`；此时 frame 同时带 `[data-rightbar-collapsed]` 与 `[data-rightbar-fullscreen]`。右栏状态不能只根据最后一列像素宽度判断，也需读取 fullscreen 属性。
- 当前宿主有真实收起按钮 `button[data-sidebar-right-toggle]`，中文 `aria-label` 为「收起右侧边栏」，英文为 `Collapse right sidebar`。它切换右栏 session store 的 `expanded`，随后 `RightbarSeat` 报告 `shown=false` 并调用 `ctx.layout.closeRightbar()`。`button[data-sidebar-right-mode]` 只切换 push / fullscreen presentation，不用作关闭动作。`ctx.layout.closeRightbar()` 是布局服务接口；适配器通过原生收起按钮操作，可同时更新右栏自己的持久化状态。
- 侧栏按钮使用动态 `aria-label` 表示「打开侧边栏 / 收起侧边栏」，新建会话按钮使用「新建会话」。会话是 `[role="treeitem"][data-row-key^="session:"]`，选中态由 `aria-selected` 表示，行内菜单是子按钮。
- 会话 header 含 `[data-conversation-header-leading]`、title row、`headerActions`、`headerUtilities`、tabs。Skin 保留并重排原生 `headerActions`，菜单仍由其原始按钮打开，保持 React 状态、ARIA 与 portal 定位。
- Chat scroll 使用 `[data-conversation-scroll]`；编辑器是 `[role="textbox"][aria-multiline="true"][contenteditable][data-composer-input]`，位于 `[data-composer-seat]`。宿主普通 Enter 会发送 / 排队，因此 mobile skin 在非 IME 组合时将普通 Enter 转成 Shift+Enter 换行；组合输入、Shift/Ctrl/Meta/Alt+Enter 保持宿主处理。
- 设置面板通过 `[role="dialog"]` 且直接子级包含 `<nav>` 识别；portal 菜单探测 `[role="menu"]`、`[role="listbox"]`、命名 tree 和带 `aria-label` 的列表。
- 主题由宿主的 `--dsw-alias-*`、`--dsw-specific-*` tokens 与 `data-ds-dark-theme` 状态驱动。不要用 `prefers-color-scheme` 推断当前 DSH 主题。

## DOM 适配器

适配器将宿主的真实结构映射到 `data-dru-part` token，样式优先使用这些语义标记。标记的选择器来自 `lib/client.mobile-skin.js`：

| 部分 | 选择器 / 语义钩子 | 用途 |
| --- | --- | --- |
| frame | `[class*="_frame"][style*="grid-template-columns"]`；`[data-rightbar-collapsed]`、`[data-rightbar-fullscreen]` | 三列 shell、inline 列宽和右栏 presentation 状态 |
| sidebar / center | `[class*="_sidebarCol"]` / `[class*="_centerCol"]` | 导航列与会话列 |
| rightbar | `[data-rightbar-col]` 或 `[class*="_rightbarCol"]` | 工具侧栏 |
| header | `header`；子节点使用 `[data-conversation-header-leading]` 与 `_headerActions`、`_headerUtilities`、`_titleRow`、`_tabs` 类片段 | 布局和原生操作入口 |
| composer / chat-scroll | `[data-composer-seat]` 或 `_composerSeat`；`[data-conversation-scroll]` | 输入区与消息滚动区 |
| session row | `[role="treeitem"][data-row-key^="session:"]` | 会话切换、关闭 drawer 与误触保护 |
| settings / menu | `[role="dialog"]` + 直接子 `<nav>`；菜单 ARIA role 与命名列表 | portal 内容布局 |

运行时以必需的 `frame`、`center`、`sidebar` 和可解析的 inline grid 列定义作为关键 probe。缺失时，诊断状态为 `partial`，不启用 launcher / panel overlay，并在延迟后输出简短警告。可选子节点缺失时，skin 仍可按可用结构工作。由插件新增的 `data-dru-part` token 会被跟踪并在 disposer 中移除，保留宿主及其他插件的属性。

MutationObserver 在 shell 尚未挂载时短暂观察 body 子树；识别到 frame 后，观察范围缩至 frame、其祖先结构、center 与 portal。变更通过 `requestAnimationFrame` 合并。frame 状态订阅需覆盖右栏属性变化：fullscreen 自动浮层可能不会改变 inline grid track。新宿主版本需核对真实结构、ARIA、inline grid 值及 portal 位置，再调整适配器；不要依赖菜单类名或 hash class。

## 行为与诊断

- VisualViewport `resize` / `scroll` 与窗口方向变化会更新 `--dru-vh`、`--dru-vtop`、`--dru-kb`，编辑器聚焦后滚入可见区域。CSS 使用 `env(safe-area-inset-*)` 适配边缘与 home indicator。
- 打开 drawer / rightbar 时会锁住底层对话交互、管理焦点并添加 history entry；Escape 或浏览器 / Android 返回关闭浮层。会话切换关闭侧栏浮层。
- 从屏幕左缘开始的触控水平滑动可以打开导航；导航内左滑可关闭。编辑器、代码、表格、dialog、menu 与缩放状态会排除在边缘手势之外。
- `window.__dshMobileSkin.getState()` 返回 skin 版本、layout、compatibility、missing、keyboardOpen、overlay、syncCount 和 viewport 尺寸。它不包含会话正文、凭据或设备身份信息。`refresh()` 可要求适配器重新同步。
- 维护时优先保留宿主原生按钮与 ARIA 交互；遇到 DOM 不匹配先检查 `getState().missing` 和浏览器控制台警告，不要用镜像按钮或固定 hash 菜单类绕过契约。

## Find N5 实机回归（skin 2.2.3）

在 PKH110 的 Chrome PWA 通过 ADB / CDP 检查：外屏竖屏 `350×772`、内屏竖屏 `691×730`、内屏横屏 `763×658`（CSS px）。使用 device-state 临时覆盖切换显示屏，旋转使用系统方向设置；完成后恢复原状态。

- 旧宿主内屏头部改为单行：团队、子智能体、后台任务使用紧凑图标入口，保留原按钮的 ARIA 名称、点击行为和完整原生面板；隐藏纯展示的 PTC 模式文字，视图标签与工具按钮同排。内屏竖屏 header 从约 `111px` 降到 `55px`，横屏约 `51px`，正文释放约 `56px`。空 `conversation.header.leading` slot 不占外屏标题位置；有实际内容的扩展点保留。
- 收紧任务条内边距、输入卡间隙、工具行与统计行：内屏底部由约 `222px` 降到 `178px`；主要输入和任务按钮保留 `44px` 触控高度。外屏统计条保持完整信息并可横向滚动。
- 折叠 / 旋转视口稳定后，头部、正文与输入区使用 `240ms` 淡入；键盘聚焦、浮层打开与 `prefers-reduced-motion` 时跳过，视口和网格几何即时更新。尺寸更新复用已探测的 DOM；结构变更与显式 `refresh()` 才重探测，头部尺寸由 ResizeObserver 更新。该过渡发生在浏览器完成尺寸切换后，系统和宿主自身的旋转渲染耗时仍会影响流畅度。
- 手机 header 的“下载 Session 日志 / 反馈”菜单改用不透明主题背景，避免聊天文字穿透；反馈表单保留宿主弹窗交互。
- 实测内屏键盘视口约 `691×419` / `763×372`。补充窗口高度差判断，旋转导致旧 baseline 被覆盖后仍可识别键盘；低高度键盘态收起 actions / tabs / 任务条 / 用量条，并解除宿主 header 最小高度。
- 外屏设置弹窗保持视口内，侧栏 drawer / 右栏沿用原生开关与状态。
- 本轮未覆盖真实大屏停靠、所有输入法、中文组合输入和全部手势；下方完整清单继续作为升级回归项。

### 开发更新与缓存

两个 mobile chunks 的 immutable URL 共用 Client 入口 revision。修改 chunks 时同步更新 `lib/client.js` 的 skin 版本注释，使宿主更新入口 revision。Plugin Manager 返回 `application: applied` 后刷新真机，确认 `getState().version` 与实际样式；旧 revision 的浏览器缓存可通过 `device.mjs reload` 单次绕过，无需清理站点存储或重新配对。

## OPPO Find N5 手工检查

以下是待执行检查清单，不代表已完成 OPPO Find N5 真机验证。建议先在浏览器开发者工具用代表性 viewport 检查布局，再在设备上完成整套操作。

- [ ] 折叠态竖屏：聊天保持单栏；导航 launcher、顶部标题、原生 action、tabs 与输入框不重叠；安全区留白正确。
- [ ] 折叠态横屏：skin 仍启用；侧栏与右栏可以打开、关闭，消息区和 composer 保留可用高度。
- [ ] 展开态竖屏与横屏：保留 `64px` rail；聊天列没有被侧栏或 rightbar 挤压；宽度达到阈值时侧栏停靠，低于阈值时以浮层打开。
- [ ] 展开态右栏：宽度与视口比例合理、内容独立滚动、关闭按钮可触达，不遮挡 composer 的关键操作。
- [ ] 软键盘：聚焦编辑器后输入区上移且光标可见；竖 / 横屏键盘打开、关闭多次后布局恢复；safe-area 底部和系统导航手势区域没有遮挡发送按钮。
- [ ] 输入：普通 Enter 换行；中文拼音等 IME 组合确认期间不误发送；Shift+Enter、快捷发送组合保持预期。
- [ ] 面板操作：点击菜单、切换会话、点击遮罩、Escape、Android 返回逐项检查；导航边缘手势不会拦截代码块、表格或文本选择。
- [ ] 调试控制台检查 `window.__dshMobileSkin.getState()`：目标布局、兼容状态、缺失 probe、键盘和 overlay 状态符合当前视口；页面没有重复 observer / console 警告。

升级宿主或调整 selector 后，重复此清单并记录宿主版本、设备方向与失败项。只有实际完成 Find N5 设备检查后，才能将结果标为真机验证。
