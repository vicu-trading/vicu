# Vicu iOS 设计规范与 Apple HIG 工程指南（iOS 26+）

> **定位**：Vicu iOS 客户端（美股 / 期权券商应用）的统一界面与交互设计规则。  
> **适用范围**：所有新增页面、功能模块、抽屉弹窗、组件封装与既有界面重构。  
> **基准规范**：[Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines)（iOS 18+ 部署目标，原生支持 iOS 26 Liquid Glass）。

---

## 0. 核心设计哲学（总则）

1. **苹果原生优先，但绝不刻舟求剑**
   - 导航栏、标签栏、列表、表单、分段控件、开关、系统弹窗、日期选择、搜索栏一律优先使用 SwiftUI 原生组件，天然获得 iOS 26 Liquid Glass、系统转场、动态字号与无障碍能力。
   - **允许且保留的务实例外**：在高频交易场景下已被验证优于系统控件的交互（如零重绘隔离的定制数字键盘 `TradeNumberPad`、方向仲裁 K 线/收益图手势、用于离屏 PNG 导出的固定像素海报卡片）必须保留，但仍需补全触感反馈、无障碍与动态减弱（Reduce Motion）适配。
2. **克制、冷静、去“AI 味”**
   - 金融产品追求**确定性、可信感与低视觉噪音**。拒绝五颜六色的彩虹标签、无意义装饰图标、重复信息堆叠、多余边框线和花哨弹跳动效。
   - **一屏只保留一个核心语义色焦点**：用明暗表面层次（背景 vs 卡片）和排版层级（字号、字重、等宽数字）组织信息，而不是靠颜色和边框硬隔。
3. **数据诚实与金融专业度**
   - 所有金额、价格、股数、购买力、盈亏计算严格使用 `Decimal`。
   - 宁可隐藏或明确说明缺失，也绝不编造错误盈亏、不误导交易方向、不混用业余口语。

---

## 1. 信息架构与导航体系（Navigation & Chrome）

### 1.1 原生导航栏铁律
| 规则 | 正确做法（Do） | 禁止做法（Don't） |
|---|---|---|
| 页面导航栏 | 使用原生 `NavigationStack` + `.navigationTitle` + `.navigationBarTitleDisplayMode` + `.toolbar` | 隐藏系统导航栏再手绘返回键与标题 |
| 右滑返回手势 | 依赖原生 `NavigationStack` 自动提供 | 因隐藏导航栏导致侧滑返回失效，或被迫写 UIKit Delegate Hack |
| 顶部上下文展示 | 将当前核心上下文放在 `.toolbar { ToolbarItem(placement: .principal) }`（如 `买入 GOOGL` + 实时报价、期权合约 + 到期日） | 导航栏留空，却在内容区第一张卡片里重复堆叠标的和买卖方向 |
| 双模式页面（Push + Sheet） | 同时支持 Push 推入与 `.sheet` 弹出的页面（如 `TradeView`、`OptionTradeView`）暴露 `showsCloseButton: Bool = false`，仅模态呈现时在 `.topBarLeading` 显示 `AppSheetCloseButton` | 模态弹出无关闭按钮，或 Push 推入时强行替换掉原生返回键 |

### 1.2 Tab 栏与路由栈规范
- 顶层 `TabView` 保持克制的 4 个主 Tab 加独立搜索 Tab，每个 Tab 拥有独立 `NavigationStack`。
- 二级高频详情页（如订单详情、下单页）统一使用 `.toolbar(.hidden, for: .tabBar)` 聚焦操作；同级列表/设置页保持一致的显隐策略。
- 切换交易环境（实盘 / 模拟盘）时，避免将用户留在旧环境的详情页。

---

## 2. 材质与 Liquid Glass 层次纪律（iOS 26 Materials）

> Apple iOS 26 HIG 核心原则：**Liquid Glass 是悬浮在内容之上的功能控制层（Control Layer），不是内容装饰材质。**

### 2.1 严格分层白名单 / 黑名单
| 场景 | 是否允许 `.glassEffect` | 标准实现 |
|---|---|---|
| 原生导航栏返回按钮、工具栏菜单、原生 TabBar | ✅ 系统自动提供 | 直接使用原生 `NavigationStack` / `.toolbar` / `TabView` |
| 悬浮底部交易操作栏（如标的详情底部买卖栏） | ✅ 允许（单层） | 多个并列悬浮控件放进同一个 `GlassEffectContainer`，绝不嵌套 |
| 键盘上方悬浮辅助条 | ✅ 允许 | 使用原生 `ToolbarItemGroup(placement: .keyboard)` |
| 滚动内容卡片、列表行、行内 `...` 操作钮 | ❌ 禁止 | 使用 `AppTheme.ColorToken.groupedSurface` 或 `Color(.tertiarySystemFill)` |
| 列表中的股票字母标 `SymbolLogoView` | ❌ 禁止（默认 `usesGlass = false`） | 浅灰填充底 + 极轻分隔线，保证 120fps 列表滚动性能 |
| 滚动页面中的头像装饰圈、标签、筛选胶囊 | ❌ 禁止 | 使用反色纯色胶囊或 `groupedSurface` 胶囊 |
| 玻璃套玻璃（Glass-on-Glass） | ❌ 严禁 | 绝不可在外层 `.glassEffect` 容器内再给子按钮套 `.glassEffect` |

---

## 3. 色彩、对比度、排版与空间令牌（Color, Typography & Surface）

### 3.1 表面层次与去描边原则
- **页面底色**：统一使用 `AppTheme.ColorToken.pageBackground`（`Color(.systemGroupedBackground)`）。
- **内容卡片**：统一使用 `AppTheme.ColorToken.groupedSurface`（`Color(.secondarySystemGroupedBackground)`），圆角统一遵循 `AppTheme.CornerRadius`（`18–20pt`，continuous）。
- **无必要不加描边**：在 `pageBackground` 上的纯白/深灰 `groupedSurface` 卡片靠明度差已形成清晰边界，**静默态不加外圈 `strokeBorder`**；仅在**当前聚焦的输入框卡片**上显示 `1.5pt` 语义色焦点环。
- **列表分割线**：卡片内多行列表使用 `AppSheetDivider()` 或左对齐文本起点的 `Divider().padding(.leading, ...)`；禁止卡片内多条股票/订单行无分割线粘连。

### 3.2 品牌图标、色彩语义与 WCAG 对比度红线

#### 品牌图标（iOS 26 原生分层 V 标）
- **App Icon（`Resources/AppIcon.icon`）**：采用 iOS 26 Icon Composer 双层纯矢量 Liquid Glass 胶囊几何 **V**，融合美股「红跌绿涨 · 抄底 V 型反转」语义——后层左柱为珊瑚红向下（`#FF453A → #E11D48`，`VLeftDip.svg`），前层右柱为翡翠绿向上（`#34D399 → #059669`，`VRightRally.svg`），两柱底部严格同心交叠；浅色模式配微灰白渐变底（`#F7F8FB`），深色模式配深石墨黑渐变底（`#16181D`），并完整适配系统 Tinted 着色模式。
- **App 内与小尺寸徽标**：彩色头像与品牌入口统一复用 `AppAccountAvatar` / `VicuBrandMark`（`DesignSystem/Components/AppAccountAvatar.swift`）；锁屏与灵动岛等单色镂空场景使用 `AlpacaTabIcon`（极简 V 镂空矢量标）。禁止再使用 Alpaca 官方羊驼剪影或亮黄 `#FCD72B` 配色。

#### 色彩令牌与语义边界（黑白极简 + 红绿涨跌）
| 令牌 / 颜色 | 允许用途 | 严禁用途 |
|---|---|---|
| `Color.primary`（`AccentColor` 与其一致：浅色为黑、深色为白） | 所有强调文字、链接、图标、选中态勾选与焦点环的默认颜色 | 未经用户明确指定用途，不得使用翡翠绿或其他彩色作为强调色；翡翠绿仅保留在 App Icon 与 `VicuBrandMark` / `AppAccountAvatar` 品牌标识中 |
| `actionPrimary` / `actionPrimaryForeground` | `Color.primary` 底 + `Color(.systemBackground)` 字；用于筛选胶囊选中态、快捷仓位选中态等克制黑白反色交互 | — |
| `positive`（绿）/ `negative`（红） | 严格限定于交易方向（买入 / 卖出）、涨跌幅与盈亏数值、**首页投资组合全模式（总资产 & 收益率）走势图**、破坏性操作 | 禁止用于无金融语义的彩色装饰胶囊 |
| `error`（报错红，浅色模式比 `negative` 更深） | 下单页的校验报错：错误文字与图标、超限的输入数字和预估值 | 禁止用于涨跌、盈亏与买卖方向 |
| `warning`（橙） | 严格限定于真实风险提示（融资/融券开关与横幅、进行中状态圆点、权限关闭警告） | 禁止用于普通信息图标 |
| 系统开关 `.tint` | 常规功能开关使用 `.tint(.green)`；高风险杠杆开关使用 `.tint(AppTheme.ColorToken.warning)` | 禁止使用低对比亮色 |

### 3.3 排版与数字呈现规范
- **语义字号优先**：正文、行标题、元信息统一使用 `AppTypography`（基于 SwiftUI 语义文本样式，天然支持 Dynamic Type）；离屏海报导出卡除外，实时界面避免硬编码小于 `11pt` 的字号。
- **数字必须等宽**：所有价格、股数、金额、百分比、时间、账户编号必须附加 `.monospacedDigit()`，防止实时刷新时横向抖动。
- **大号 Hero 数字**：允许使用 `.system(size: ..., weight: .bold, design: .rounded).monospacedDigit()`，但必须配 `.lineLimit(1)` 与合理的 `.minimumScaleFactor(...)`，防止大数值换行折断。

---

## 4. 标准控件与交互选型矩阵（Components & Forms）

### 4.1 控件选型标准
| 交互需求 | 强制选型 | 避免做法 |
|---|---|---|
| 2–4 项互斥切换（订单状态、DAY/GTC 等） | 原生 `Picker(...).pickerStyle(.segmented)` | 手绘矩形描边切换框 |
| 布尔开关（盘前盘后、融资买入、通知开关） | 原生 `Toggle`（卡片内清晰标注行标题 + 可选副标题说明） | 状态模糊的灰底/描边小胶囊按钮 |
| 横向可滚动分组/分类（行情分类、自选分组） | 无描边胶囊，选中态用高对比反色（`Color.primary` 填充 + `Color(.systemBackground)` 文字） | 仅靠 `0.08` vs `0.18` 边框透明度区分选中态 |
| 快捷仓位比例（`25% / 50% / 75% / 最大`） | 无描边浅填充，选中态反色高亮 | 四周硬边框按钮 |
| 筛选弹窗内的多选标的列表 | Sheet 内用 `NavigationLink` 推入二级原生 `List(.insetGrouped)` + `.searchable` | 在竖向 `ScrollView` 内再嵌套竖向 `ScrollView` 下拉框 |
| 确认/操作抽屉弹窗 | 统一复用 `DesignSystem/Components/AppConfirmationSheet.swift` 家族组件（`AppActionSheetContainer`、`AppSheetCloseButton`、`AppSheetInfoCard`、`AppSheetActionButton`、`AppSheetDivider`） | 各页面重复手绘 Sheet 标题栏、自定义 `×` 按钮和底部按钮 |
| 下拉刷新 | `ScrollView`、`List`、`Form` 统一使用 `.vicuRefreshable` | 系统 `.refreshable`、自建刷新控件 |
| 整块内容等待加载 | `VicuLoadingView`，仅在没有可展示数据时出现 | 遮挡已有数据，或整页使用 `ProgressView()` |
| 不可逆破坏性操作（撤单、平仓、删自选、删 API 凭证） | 必须有显式二次确认（确认抽屉或原生 `.alert` / `.confirmationDialog`）+ `role: .destructive` | 点击即直接执行不可逆删除 |

### 4.2 表单、键盘与 CTA 文案细节
- **键盘交互**：
  - 所有含输入或聊天的滚动页必须附加 `.scrollDismissesKeyboard(.interactively)`；
  - 含 `.decimalPad` / `.numberPad` 的弹窗必须提供 `ToolbarItemGroup(placement: .keyboard)`「完成」按钮；
  - 小数输入必须同时接受英文 `"."` 与地区逗号 `","`（统一标准化为 `"."`）。
- **Sheet 高度安全**：包含输入框、键盘或动态风险警告的 `AppActionSheetContainer` 必须设置 `allowsLargeDetent: true`，防止小屏或大字号裁切。
- **主按钮（CTA）文案**：简短、明确动作方向、不重复导航栏已有标的，例如 **`买入` / `卖出`**（`Review Buy` / `Review Sell`），而非冗长的 `买入 GOOGL` 或含糊的 `下一步`。点击后进入标题为 `确认订单` 的确认抽屉。
- **详情页操作闭环**：凡列表行菜单支持的操作（如挂单的改价、撤单），进入该对象详情页后也必须直接提供入口，不强迫用户退回列表操作。

---

## 5. 动效、加载态与手势规范（Motion, Loading & Gestures）

### 5.1 动效克制法则（零延迟输入原则）
| 数值更新类型 | 动效规范 | 原因 |
|---|---|---|
| **用户主动按键/输入**（市价股数/金额、限价价格/数量、估算联动） | **零动画瞬时直出**（严禁挂 `.contentTransition(.numericText())` 或弹跳弹簧） | 参照 iOS 计算器与 Apple Cash，打字必须 0ms 跟手，叠加滚动动画会显得花哨迟滞 |
| **被动实时数据刷新**（导航栏实时报价、购买力变化、行情卡片价格跳动） | 允许温和的 `.contentTransition(.numericText())` + 轻量 `~0.16s` 过渡 | 传达行情实时跳动感而不干扰用户操作 |
| **模式切换**（股数 ↔ 金额、市价 ↔ 限价） | 简洁克制的透明度切换（`easeOut(duration: 0.15)`） | 禁止上下反向飞入飞出 + 图标 180° 旋转等过度演出 |
| **Reduce Motion** | 持续动画（光标闪烁、跑马灯、加载动效）应尊重 `@Environment(\.accessibilityReduceMotion)` | 遵循系统无障碍设置 |

### 5.2 渐进加载与零布局跳动（Zero Layout Shift）
1. **首帧直出已有数据**：从列表点进详情页时，本地已有的订单/标的/持仓信息必须在第 0 帧直接渲染，**严禁整页盖全屏菊花或全页骨架屏**。
2. **局部 1:1 等高原生占位**：仅对真正需要异步请求的区块（如订单详情的 FIFO 盈亏卡）做占位——**直接复用真实视图组件 + `.redacted(reason: .placeholder)`**，占位态强制使用**中性灰度**（绝不透出假红/绿涨跌色），确保与真实卡片像素级等高、切换零跳动。
3. **Deep Link 冷启动整页占位**：仅有 ID 尚无对象数据时，才用真实页面结构套 `.redacted(reason: .placeholder)` 替代孤立的居中 `ProgressView()`。
4. **同步内存缓存 + 固定行高预留**：副标题类异步字段（如公司名称）优先命中内存同步缓存（0ms 直出）；冷未命中时独立并发拉取（不被主请求串行阻塞），并预留固定单行高度以 `opacity(0 -> 1)` 淡入，彻底消除页面纵向闪烁。

### 5.3 手势仲裁
- 所有位于 `ScrollView` 内的交互式图表（K 线图、期权到期收益图）**禁止直接使用 `DragGesture(minimumDistance: 0)`**。
- 必须通过方向仲裁（参考 `FinancialChartGestureOverlay` / `OptionPayoffGestureOverlay`）：仅水平拖拽（`|vx| > |vy|`）或短按激活查价十字线，纵向手势完整交还 `ScrollView`，左侧 `24pt` 边缘手势完整留给系统右滑返回。

---

## 6. 反馈、异常恢复与无障碍（Feedback & Accessibility）

1. **声音与触感**。开发交互前请先查阅[声音与触感交互指南](ios-feedback-guidelines.md)。
   - 全局使用 `AppFeedback.play` 或 `.appFeedback`，一次操作只有一个反馈来源。
   - 交易结果依据回执和实时状态，严格区分提交、成交、拒绝与结果未知。
   - 图表刻度与交易键盘复用公共引擎的预热和限频逻辑。
2. **错误与空态严格区分**：
   - 正常无数据 → 清晰的空态说明；
   - 网络/接口加载失败 → 必须展示 `ContentUnavailableView` + **重试（Retry）** 按钮，严禁静默落回“暂无数据”死胡同。
   - Toast 必须正确传递语义色调（警告传 `tone: .warning`，错误走 `showError`），严禁把警告图标渲染成成功绿色。
3. **系统权限拒绝闭环**：通知、相册等系统权限被拒时，除了文字提示，必须直接提供一键跳转 `UIApplication.openSettingsURLString` 的「打开设置」按钮。
4. **无障碍基本盘**：
   - 所有可点击控件热区 ≥ `44×44pt`（视觉小图标可通过外层 `.frame(minWidth: 44, minHeight: 44)` + `.contentShape(Rectangle())` 扩热区）；
   - 列表行使用 `.accessibilityElement(children: .combine)`，纯装饰图标/Logo 加 `.accessibilityHidden(true)`；
   - 所有仅图标按钮（右上角菜单、返回、分享、收藏）必须有本地化 `.accessibilityLabel`，选中态附加 `.accessibilityAddTraits(isSelected ? .isSelected : [])`。

---

## 7. 金融领域交互与专业术语规范（Financial Domain Rigor）

### 7.1 交易安全默认值
- **现金优先防误借**：股票买入默认关闭融资（使用现金购买力），卖出默认仅可卖可用持仓（不自动做空）；仅在账户与标的均支持时提供显式「融资买入 / 融券做空」开关，开启后以警示色明确标识。
- **市价单交互直觉**：美股默认采用**股数模式**，**盘前盘后默认关闭**，由用户显式开启；开启后底层以 Alpaca 合规的 `DAY` ±3% 保护限价单提交，并在页面轻提示 `±3% 限价保护`，保证预期透明。切换订单类型时保留用户的选择。
- **订单列表口径统一**：列表主数值统一按**股数 / 张数**展示（紧凑小数格式化，避免 8 位长小数溢出行宽），不混杂美元金额与股数。

### 7.2 订单盈亏核算（FIFO 税务批次标准）
- **已实现盈亏（Realized P&L）**：严格按美股先进先出（FIFO）匹配同标的历史真实买入/卖出成交记录（含期权 `100×` 合约乘数），适用于：
  - 平仓单（卖出平多 / 买入平空）；
  - 后续已被平仓的开仓单（按实际买入均价 vs 实际卖出均价核算，**严禁拿已平仓订单去和当前最新价比较**）。
- **未实现盈亏（Unrealized P&L）**：仅适用于尚未平仓且账户仍持有对应仓位的开仓批次（最新价 vs 开仓均价）。
- **部分平仓**：同卡清晰区分「已实现盈亏（已平仓 X 股）」与「未实现盈亏（持仓中 Y 股）」。
- **历史截断保护**：超出历史拉取窗口无法匹配成本的卖出单、或当前已清仓的旧买单，严格不伪造假盈亏（优雅隐藏盈亏卡）。

### 7.3 券商专业术语表（中 / 英统一）
| 概念 | 标准中文 | 标准英文 | 避免的业余表达 |
|---|---|---|---|
| 已平仓盈亏 | 已实现盈亏 | Realized P&L | 较现价盈亏、订单盈亏 |
| 持仓浮动盈亏 | 未实现盈亏 | Unrealized P&L | 订单盈亏 |
| 市场现价 | 最新价 | Last Price | 当前现价 |
| 挂单价差 | 偏离市价 | vs. Market | 较现价 |
| 开/平仓成本 | 买入均价 / 卖出均价（空头：开仓均价 / 平仓均价） | Avg. Buy Price / Avg. Sell Price（Avg. Entry / Avg. Exit） | 平均成交价（对照场景） |
| 持仓估值 | 持仓市值 | Market Value | — |
| 委托与成交量 | 委托数量 / 成交数量 | Order Qty / Filled Qty | 数量 / 已成交数量 |
| 委托与触发价 | 委托限价 / 止损触发价 | Limit Price / Stop Price | 限价 / 止损价 |
| 金额 | 委托金额 / 成交金额 | Order Value / Filled Value | 名义金额、订单金额 |
| 时效与时段 | 有效期限 / 交易时段（盘前 / 盘后 / 夜盘 / 常规时段） | Time in Force / Trading Session | 有效期类型、时段 |
| 撤单与方向 | 撤单时间 / 开平仓方向（买入开仓 / 卖出平仓等） | Canceled At / Position Intent | 取消时间、持仓意图、原始 `BUY TO OPEN` |

---

## 8. 新页面 / 重构提交前自检清单（Pre-Ship Checklist）

在任何 UI 改动构建装机前，逐项核对：
- [ ] **导航**：是否使用了原生 `NavigationStack` + `.toolbar`？右滑返回是否丝滑可用？模态打开是否有 `AppSheetCloseButton`？
- [ ] **材质**：是否零玻璃叠玻璃？滚动内容区（卡片/列表行/头像/Logo）是否完全不含 `.glassEffect`？
- [ ] **色彩与品牌**：是否遵循「黑白极简 + 红绿涨跌」且满足 WCAG 对比度？是否没有把绿色用作强调色？是否已彻底去除旧亮黄与 Alpaca 羊驼元素？
- [ ] **控件**：开关是否用原生 `Toggle`？分段是否用原生 `.segmented`？弹窗内是否无同轴嵌套滚动？破坏性操作是否均有二次确认？
- [ ] **输入与动效**：主动打字是否 0ms 瞬时直出（无 `.numericText` 滚动）？数字键盘弹窗是否有完成栏并兼容 `,`？
- [ ] **加载与防跳动**：本地已有数据是否首帧直出？异步区是否用 1:1 `.redacted` 中性占位或固定行高预留，无布局闪烁？
- [ ] **手势与无障碍**：滚动内图表是否横向仲裁？小按钮热区是否 ≥ `44×44pt`？失败态是否有重试按钮？声音与触感是否符合共用规范、已去重并尊重偏好？
- [ ] **金融与真机**：计算是否全 `Decimal`、术语是否专业统一、有对应测试的改动是否已只运行相关测试？是否已构建并安装到真机？
