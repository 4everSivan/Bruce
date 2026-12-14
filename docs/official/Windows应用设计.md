# Windows 应用设计

Windows 应用由 Tauri 托盘壳承载看板和独立设置窗口。宿主在进程内调用共享 Rust Collector，再将采集结果映射为前端展示模型。调度、快照、凭证存储和系统交互由 Windows 端自行实现，行为对齐以 macOS 的 Swift 视图模型为基准。

Windows 原生 WebView2、Toast、系统热键、SID ACL 与真实 Agent 路径的验收范围，见文末的证据边界。

## 目录

- [1. 目标与职责](#chapter-1)
- [2. 对外契约](#chapter-2)
  - [2.1 职责与接口](#windows-contract)
- [3. 内部结构](#chapter-3)
  - [3.1 配置与采集授权](#windows-config)
  - [3.2 共享包的依赖方向](#windows-dependencies)
- [4. 详细设计](#chapter-4)
  - [4.1 凭证存储与恢复](#windows-credentials)
  - [4.2 视图模型、告警与维护](#windows-mapping)
  - [4.3 Nothing 呈现与 380pt 几何](#windows-theme)
  - [4.4 请求日志、出口校验与维护页](#windows-extra-pages)
  - [4.5 Agent 用量工作台](#windows-workbench)
- [5. 流程与状态](#chapter-5)
  - [5.1 启动、刷新与展示](#windows-startup)
- [6. 异常与恢复](#chapter-6)
  - [6.1 对齐范围与证据边界](#windows-limits)

<a id="chapter-1"></a>
## 1. 目标与职责

**功能需求**：Windows 壳要把共享 Collector 协议接入 Tauri，并承担本平台的窗口、IPC、凭证和调度。

**边界与非目标**：共享逻辑的验证范围与 Windows 系统交互验收分别判断，不能合并成一个验收结论。

<a id="chapter-2"></a>
## 2. 对外契约

<a id="windows-contract"></a>
### 2.1 职责与接口

**功能需求**：前端看板与设置页通过一组固定 IPC 向壳请求看板、设置、账号、凭据补丁、导出与窗口操作；壳读取内存快照返回面板，发布前按当前凭证裁剪服务，不在界面查询时另起采集。

**方案机制**：`main()` 仅调用 `bruce_win_lib::run()`。启用 `desktop` feature 后，`desktop::run()` 注册 Tauri 插件、加载持久快照、创建共享调度状态、注册热键与托盘菜单，最后启动采集线程。采集由启动后的调度循环显式发起，模块初始化本身不扫描会话。

| 组件 | 负责的行为 | 依赖与输出 |
|---|---|---|
| Tauri 壳 | 托盘、窗口、IPC、热键、系统通知 | 维护 `SchedulerControl`，向前端发布事件 |
| `collector.rs` | 根据设置筛选能力与凭证，构造采集请求 | 进程内调用 `collector_bridge::run_bytes_panic_safe`，返回 `BridgeResponse` |
| `runtime_core.rs` | 快照验证、合并、持久化、面板组装与窗口策略 | 接收 artifact，调用纯 Rust 视图模型 |
| `credentials.rs` 与 `credentials/lifecycle.rs` | 应用自有凭证存储、轮换回写、Codex 恢复 | 以元数据向前端展示账号；凭证供采集与恢复使用 |
| `viewmodel` | 用量、逐小时、订阅与诊断的纯数据映射 | `PanelViewModelMapper::make` 产生 `PanelViewModel` |
| `app.js` 与 `settings.js` | 看板绘制、局部展开状态、表单与命令调用 | 消费 IPC 返回值及 `dashboard-updated`、`settings-updated` 事件 |

下列 IPC 是前端与后端的主要边界。表中的字段名保留前端调用形式；Rust 参数经过 Tauri 序列化。

| 命令 | 输入 | 返回或效果 |
|---|---|---|
| `get_dashboard` | 无 | `Result<Value, String>`；读取内存快照并组装面板，发布前按当前凭证裁剪服务，不执行采集 |
| `refresh_now` | 无 | 向容量为 `1` 的调度通道提交手动刷新请求 |
| `get_runtime_info` | 无 | 版本、数据与缓存目录、快照位置、运行状态、诊断、用量及模型汇总 |
| `get_settings` / `save_settings_command` | 保存时传入 `settings: AppSettings` | 加载设置；或校验、替换热键、持久化并发布设置变更 |
| `get_credential_accounts` | 无 | `field`、`accountId`、`displayName`、`authorizationState` 元数据 |
| `save_credential_account` / `remove_credential_account` | `field`、`accountId`，保存另传 `payload` | 修改单个账号，成功后请求刷新 |
| `save_credentials_command` | `payloads` 字段补丁 | 有值覆盖，`null` 删除，未提及的字段保留 |
| `import_codex_auth` | `auth` JSON | 从 `tokens.account_id` 及令牌字段导入应用自有存储 |
| `clear_snapshot_cache` | 无 | 删除磁盘快照并请求刷新；内存中的有效 artifact 不在此命令内清空 |
| `export_billing` / `export_diagnostics` | 可选 `path` | 返回导出文件的完整路径，失败返回错误 |
| `open_settings` / `hide_dashboard` / `quit_app` | 无 | 呈现设置、隐藏看板并记录位置、或 `app.exit(0)` |

**边界与非目标**：`get_dashboard` 不执行采集；`clear_snapshot_cache` 只删除磁盘快照并请求刷新，内存中的有效 artifact 不在此命令内清空。

<a id="chapter-3"></a>
## 3. 内部结构

<a id="windows-config"></a>
### 3.1 配置与采集授权

**功能需求**：Windows 端要在本机确定独立的数据根、设置、凭证与快照位置，并把用户的授权与开关翻译成采集请求的能力与凭证注入；配置缺失或损坏时回落到默认值，不让坏配置阻断启动。

**方案机制**：Windows 数据根优先取去除首尾空白后的 `%APPDATA%\Bruce`，缺失或空白时使用用户目录下的 `AppData\Roaming\Bruce`。非 Windows 开发运行使用 `Library/Application Support/Bruce-Windows-Dev`，与 macOS 原生应用的数据目录隔离。设置位于数据根的 `config/settings.json`，凭证位于 `credentials.json`，快照位于 `snapshot.json`。Collector 缓存根由共享 `collector_local::default_cache_root` 解析。

| 设置 JSON 字段 | 默认值 | 校验或生效方式 |
|---|---|---|
| `consentVersion` | `0` | 允许 `0`、`1`；仅 `1` 可向共享采集请求注入订阅凭证 |
| `usageEnabled` | `true` | 为假时移除 `localSessions` 能力，并隐藏面板的 `usage`、`hourly` |
| `enabledProviders` | `PROVIDERS` 的全部 `11` 项 | 保存时拒绝未知或重复项；控制凭证筛选与订阅展示 |
| `providerOrder` | 空数组 | 调整订阅段顺序；映射后再次排序 |
| `pricingOverrides` | 空对象 | 最多 `512` 个模型；支持价格、币种、备注字段，价格须为非负有限数值 |
| `refreshIntervalSecs` | `1800` | 保存范围为 `60` 至 `86400` 秒；加载时先钳制到此范围 |
| `theme` | `nothing` | 仅允许 `nothing`；旧 `fluent` 等值在加载侧迁移为 Nothing |
| `cardOrder` | `usage`、`subscription`、`hourly` | 拒绝未知或重复卡片；前端补齐未列出的卡片 |
| `hotkey` | 空字符串 | 空值关闭热键；非空值由插件解析与注册 |

设置缺失或 JSON 损坏时回落默认值；缺少字段由 `serde(default)` 补齐，未知字段忽略。界面提供 `5`、`15`、`30`、`60` 分钟选项，历史非预设值会追加显示。确认授权立即写入 `consentVersion = 1` 和 `usageEnabled = true`，撤销立即写入 `0` 与 `false`，两种动作均调用保存命令并触发刷新。

采集侧分开判断这两个开关：`consentVersion == 1` 决定是否注入订阅凭证，`usageEnabled` 决定是否扫描本机会话。请求默认回看 `182` 天；本地扫描、外部请求与模块预算分别为 `120`、`30`、`150` 秒。价格覆盖通过请求上下文传入共享 Collector。

**边界与非目标**：默认 `consentVersion = 0` 并不关闭默认启用的本机会话扫描，不能把界面上的一次授权说明理解为采集侧对两类能力使用同一条件。设置页与 `PROVIDERS` 含 Cline，但当前凭证校验器没有 `clineQuotaAccounts` 的账号字段分支，`build_configured_request` 也没有 `cline` 的凭证映射。视图模型可以展示已有 Cline service，不代表 Windows 设置页的新增、保存与出站查询链路已完整接通。Jev 由订阅展示策略隐藏。

<a id="windows-dependencies"></a>
### 3.2 共享包的依赖方向

**功能需求**：视图模型要在不依赖 Tauri 的前提下把领域工件转成纯展示值，让壳、视图模型与 Bridge 的编译方向保持清晰。

![Windows 壳依赖视图模型和 Bridge，两者共享领域类型](../assets/km/windows-build-dependencies.svg)

图：四个第一方包之间的 Cargo 编译依赖，箭头从消费者指向提供方。图只展示这四个包的直接关系，不包含 Bridge 的应用层或第三方依赖，也不表示运行调用顺序。

**方案机制**：`bruce-win-viewmodel` 不依赖 Tauri，接收领域工件后生成纯展示值；Tauri 壳消费视图模型和 Bridge，并直接使用领域类型。

**边界与非目标**：共享输入类型不意味着两端前端会使用同一套分析算法。

<a id="chapter-4"></a>
## 4. 详细设计

<a id="windows-credentials"></a>
### 4.1 凭证存储与恢复

**功能需求**：应用要在本机安全保存自有账号凭证，回写时不覆盖已被人工改动的账号；首轮响应携带的凭证更新与 Codex 挑战在 Windows 自身凭据边界内恢复，失败结果留在响应诊断中。

**方案机制**：账号清单 IPC 只返回显式列出的元数据，已保存的密钥不会回传前端。单账号更新与完整字段补丁共用存储互斥锁，先在锁内读取最新文件，再修改与写回。账号映射须为对象；读取时拒绝链接或重解析点、超过 `4 MiB` 的文件及无效字段。

Windows 写入器取得进程令牌的当前 SID，为父目录和仍为空的临时文件设置受保护 DACL，再写入内容、同步文件并以 `MoveFileExW` 替换目标。非 Windows 开发分支采用目录 `0700`、文件 `0600`。

Windows 的恢复在自身凭据边界内完成，关系如下。

![首轮响应经账号比较和有限Codex重试，替换匹配服务](../assets/km/windows-credential-recovery.svg)

图：Windows 凭据恢复。账号删除或手动替换会阻止旧请求回写；失败诊断留在响应中。

调度器用 `collect_with_recovery` 消费共享响应中的凭证更新与挑战。当前回写支持 StepFun 令牌轮换；写回以请求前的账号值作比较。Codex 挑战按账号去重，每个账号至多尝试一次令牌刷新，成功账号合并为一次仅查询 Codex 的重试；该重试不重复本地会话和其他 Provider。`InvalidGrant` 把账号标为 `reauthRequired`。重试结果只替换首次 artifact 中匹配的 Codex 服务。

Codex 的 `refresh_token`、`id_token`、`expiry` 等恢复字段留在应用存储侧，注入共享 Bridge 时仅保留 `access_token`、`display_name`，并排除 `reauthRequired` 账号。设置页通过文件选择器读取用户指定的 JSON，再调用导入命令。

**边界与非目标**：收权失败会中止写入，并保留既有凭证文件。账号已删除或被人工替换时不覆盖新值；账号删除或手动替换会阻止旧请求回写，失败诊断留在响应中。重试结果保留本地用量与其他服务。后端导入函数不自行打开外部 CLI 文件。

<a id="windows-mapping"></a>
### 4.2 视图模型、告警与维护

**功能需求**：看板要把可选 artifact 映射成用量、订阅、逐小时与诊断四部分，并在输入缺失时给出空态；配额预警只在真正超阈值时投递一次；维护页导出账单 CSV 与限定字段的诊断 JSON，不泄露凭证。

**方案机制**：`PanelViewModelMapper::make` 接受可选 `AgentUsageArtifact` 和调用方注入的时间，输出用量、订阅、逐小时与诊断四部分。输出字段使用 camelCase；输入缺失时三张业务卡为 `None`，并产生 `MissingArtifact`。用量映射聚合今日 Token，取日期并集最后 `14` 天制作日柱，并形成月度、热力图与模型统计。订阅映射按 Provider 分组，保留窗口、余额、账号状态和过期数据的上次成功时间。

看板前端区分单账号、多账号和纯余额三种形态。多账号默认折叠，展开时显示账号子卡；纯余额型显示余额与状态双槽。当前展示使用余额字段。

配额预警仅识别 `5` 小时窗口，要求已用比例严格大于 `80%`，并跳过 `freshness = stale` 的服务。去重键为 `serviceID|windowLabel`，只在进入超阈值集合时投递；持续超标不重复。手动刷新及其退避重试更新跨越状态但不投递通知，关闭通知也仍更新去重状态。

维护页可导出 UTF-8 BOM 的账单 CSV 和限定字段的诊断 JSON。诊断文件仅取版本、平台、模块阶段、最近成功、错误码与诊断码，不加入凭证、账号、完整本机路径或用量明细。设置页诊断预览另保留目录末段名。

**边界与非目标**：DeepSeek 月度消费账本已按 C020 移除；凭证存储中仍有写入 `deepseek-tracking-id` 的残留逻辑，不应据此推断月度账本仍在运行。前端优先打开系统保存对话框，取消时不导出；对话框不可用时回落数据根下的 `exports/`。

<a id="windows-theme"></a>
### 4.3 Nothing 呈现与 380pt 几何

**功能需求**：看板与设置页统一使用 Nothing 单色平面；旧主题值不得恢复 Fluent 渲染或阻止启动；看板宽度与卡片几何与 macOS 对齐。

**方案机制**：`theme` 只接受 `nothing`，加载时把旧的 `fluent`、`classic`、`liquidGlass` 值迁移为 Nothing。看板的 `applySettings` 应用 body 类后重绘已有面板，设置页通过 `applyTheme` 切换同名类。Tauri 的 dashboard 配置启用透明通道；Nothing 面板使用纯黑底座、关闭背景模糊与阴影，卡片以深灰底和细描边区分。字体通过本地 `@font-face` 注册 Doto、Space Grotesk 与 Space Mono。

看板宽度由 `runtime_core::geometry` 的 `380` 逻辑像素统一决定，卡片外边距 8、内边距 14/11；Token 卡 Hero 44px、费用 15px、四格细分 9.5/12.5px；订阅卡量条 20 段，窗口行 54/38/42px；Agent 卡 14 日点阵 5px 方格、1.5px 间距。顶栏只保留状态灯、`Bruce` 与三枚无外框图标，页标题退役；选中图标变色，`Ctrl+1/2/3` 映射三张卡。

**边界与非目标**：透明配置与圆角阴影是配置及 CSS 声明，不是 WebView2 合成效果的实机结论。图例本身不新增阈值判定；样式不改变采集、凭据、告警或计费口径。

<a id="windows-extra-pages"></a>
### 4.4 请求日志、出口校验与维护页

**功能需求**：设置页需要查询本机请求明细、配置网络出口保护、检查更新与同步模型价格表，且这些操作不改变看板的后台采集节奏。

**方案机制**：

- **请求日志**：`get_request_log` 命令以 `module=request-log` 查询本机请求库，页面提供今日 / 近 7 天 / 近 30 天、Agent 多选、模型筛选、分页与行详情；默认只勾选今日有用量的受支持 Agent，用户改选后不再自动覆盖。查询只读，不触发采集。
- **网络出口校验**：设置页“订阅额度”面板提供国家组、本机回环代理端口、Provider 归属、测试线路与解散；测试结果按匹配、国家不匹配、探测异常显示绿、红、黄三色，并持久化脱敏地址。看板对阻断服务显示单行问题卡并保留快照。
- **软件更新**：维护页“软件更新”卡包含自动检查、当前版本与检查更新；状态机与文案和 macOS 共享 fixture。Windows 使用 `tauri-plugin-updater` 检查、下载、验签并由 NSIS 静默安装。
- **模型价格表同步**：维护页“模型价格表”卡从 GitHub Raw 拉取价卡，严格校验后原子落盘，并触发热重算；自动同步默认开启，失败静默。
- **首次启动向导**：全新安装时启动设置窗口并激活三步欢迎覆盖层；存量用户按 `consent_version` 或完成版本免打扰。完成后隐藏向导、展开看板并保留设置页重开入口。

**边界与非目标**：这些页面消费各自命令与事件，不直接读写 Collector SQLite；请求日志、出口探测与价卡/更新规则的最终计算仍在共享代码或 Rust 命令内。

<a id="windows-workbench"></a>
### 4.5 Agent 用量工作台

**功能需求**：设置页要在不另取完整工件的前提下，从缓存 PanelViewModel 派生 KPI、曲线、模型及 Agent 矩阵，默认今日。

**方案机制**：设置页从缓存 PanelViewModel 生成 KPI、曲线、模型及 Agent 矩阵，默认今日。时间按钮不重新读取完整工件；面板 days 只有最后 14 个日期，30d 和 all 也受此限制。模型、矩阵及构成沿用已有行，不统一跟随历史范围重算。

**边界与非目标**：当前维度按钮只更新选中样式，费用和命中率含固定规则或默认值；MA7、十字悬停和项目下钻没有执行路径。完整的正常、空数据和跨端差异在 4.5 节展开。

<a id="chapter-5"></a>
## 5. 流程与状态

<a id="windows-startup"></a>
### 5.1 启动、刷新与展示

**功能需求**：应用启动时预建看板与设置窗口，启动完成后直接呈现看板（用户双击启动本身就是一次显式唤出）；托盘与热键随时唤出看板并请求一次手动刷新；再次启动时唤出既有实例的看板而不是新起进程。前端只经 IPC 读缓存、经事件接收后台更新，不直接调用 Collector。

**方案机制**：Tauri 在启动时预建 `dashboard`、`settings` 与 `preview` 三个隐藏窗口。看板无装饰、启用透明通道、跳过任务栏并置顶；设置窗口为 `1040 × 680`，最小 `980 × 620`。`setup` 末尾经统一入口 `reveal_dashboard`（先 `record_shown` 再 `show`）呈现看板；`open_settings` 优先呈现已有窗口，窗口缺失时通过 `run_on_main_thread` 兜底创建。单实例由 `tauri-plugin-single-instance` 保证，第二次启动只唤出既有面板后退出。

托盘左键和全局热键切换看板。打开时根据显示器工作区、DPI 与托盘矩形重新计算位置和尺寸，然后请求一次手动刷新。看板失焦或关闭时隐藏并保存坐标，设置窗口失焦保持可见，关闭时隐藏。托盘点击对刚发生的看板失焦隐藏设置 `300 ms` 防抖，前端 `Escape` 调用 `hide_dashboard`。

后台线程不受看板可见性控制。它依次执行采集、凭证恢复、快照更新、通知判定与事件发布，再选择一次可被手动请求中断的等待。采集使用租约与 105 秒看门狗：卡死线程不再锁死后续刷新，超时后租约释放，下一轮可继续；全量刷新遇到定向或局部采集在途时排队等待。写快照前把当前文件轮换为 `snapshot.previous.json`，主文件损坏时自动回退。采集超时预算对齐 macOS 的 10 秒外部请求与 90 秒模块预算。`get_dashboard` 和前端刷新按钮均不直接调用 Collector。Windows 快照与刷新状态 说明这条链路的失败、重试和旧数据保留规则。

前端缓存读取与后台采集通过不同通道协作，关系如下。

![Windows前端通过IPC读取缓存并通过事件接收后台更新](../assets/km/windows-ipc-flow.svg)

图：Windows IPC 与后台通道。读取面板不采集；手动意图经唯一后台循环执行，前端隐藏时保留待绘结果。

看板前端启动时先订阅事件，再取设置与缓存面板；设置页有独立的加载顺序。`dashboard-updated` 到达后重建卡片栈；页面隐藏时只保存待展示面板，恢复可见时补绘一次。退出菜单与 `quit_app` 调用 `app.exit(0)`。

**边界与非目标**：保存的 `panelX`、`panelY` 不作为下次唤出的定位依据。账号与 Agent 的展开状态存于前端集合，跨数据刷新保留，不落盘。采集线程的循环没有独立的退出消息分支。

<a id="chapter-6"></a>
## 6. 异常与恢复

<a id="windows-limits"></a>
### 6.1 对齐范围与证据边界

**边界与非目标**：设计基线选择共享采集引擎、独立 Windows UI 与 Rust 视图模型。Daimon Widget 不迁移；Windows 只提供 Nothing 呈现。C012 记录的是当时九家 Provider 色板对齐的历史验证，当前 `PROVIDERS` 已包含 Cline 与 Grok Bot，应以当前品牌注册表判断实际数值。

`mac_parity_golden_matches` 使用 `valid`、`partial`、`empty` 三个 artifact，按 f64 归一数值后比较 Rust 输出与 macOS golden。`runtime_coverage.rs`、`collector_configuration.rs` 及生产 HTML/JS 的控制 DOM/IPC 用例分别约束状态策略、请求门控与前端事件行为。这些测试代码规定固定输入下的预期，不等于当前执行结果，也不涵盖 Windows 系统集成验收。

C009 仍为 `in_progress`，其原验收记录将 WebView2、原生焦点与窗口重开、系统热键冲突、Toast、实际 SID ACL、真实 Agent 与凭证路径列为未完成项。设计 05 也保留真机路径与任务栏实测清单。维护者判断是否可发布时，应分别检查自动化结果与这些目标环境证据。Windows 真机上的请求日志、出口校验、软件更新与首次启动向导同样仍需对应环境验收。

最后更新：2026-12-14
