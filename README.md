# OrbitClean（星轨清理）

面向 macOS 14+ 的原生 SwiftUI 免费开源应用：卸载应用、清理大文件、扫描孤立残留。全部功能永久免费，无内购、订阅或功能限制。
所有扫描、匹配、签名校验与删除事务都在本机完成，文件路径与内容不会离开这台 Mac。

- 开源协议：[MIT](LICENSE)
- 源码仓库：<https://github.com/ai-vectorlane/OrbitClean>

---

## 安装

### 系统要求

| 项目 | 要求 |
| --- | --- |
| 操作系统 | macOS 14 Sonoma 或更高版本 |
| 处理器 | Apple Silicon 或 Intel（支持通用构建时自动产出 Universal Binary） |
| 构建工具 | Swift 6.0 工具链：Xcode 16+，或 Command Line Tools（`xcode-select --install`） |
| 磁盘空间 | 首次构建约需 1 GB 临时空间 |

> 当前版本**未提供预编译安装包**（无 Apple Developer ID 签名与公证），需要从源码构建安装。整个过程只需在终端执行三条命令，首次构建约 1–3 分钟。

### 从源码安装（推荐）

```bash
# 1) 安装命令行工具（已安装 Xcode 16+ 可跳过，在弹出窗口中点「安装」）
xcode-select --install

# 2) 克隆仓库并进入项目目录
git clone https://github.com/ai-vectorlane/OrbitClean.git
cd OrbitClean

# 3) 构建、签名并安装到 /Applications
./scripts/package_app.sh release

# 4) 启动应用
open /Applications/OrbitClean.app
```

脚本会自动完成以下步骤：

1. 以 Release 配置构建；优先尝试 `arm64 + x86_64` 通用二进制，本机缺少完整 Xcode（`xcbuild`）时自动回退到当前主机架构；
2. 使用本地自签名证书 `OrbitClean Local Signing` 签名（首次运行会在项目 `.signing/` 下自动生成），使重新打包后「完全磁盘访问」授权依然有效；无法创建证书时回退 ad-hoc 签名；
3. 将应用安装到 `/Applications/OrbitClean.app`，并把 `dist/OrbitClean.app` 设为指向它的符号链接。**请始终从 `/Applications/OrbitClean.app` 启动**（系统权限绑定该路径）；
4. 若 `/Applications` 不可写，构建产物会保留在 `dist/OrbitClean.app`，可手动拖入「应用程序」文件夹。

可选参数：

```bash
UNIVERSAL=0 ./scripts/package_app.sh release   # 跳过通用构建，仅编译当前架构（更快）
./scripts/package_app.sh debug                 # 使用 Debug 配置构建
```

### 首次启动与权限授权

1. 启动后，在应用内打开「设置 → 完全磁盘访问」点击引导按钮，或手动进入「系统设置 → 隐私与安全性 → 完全磁盘访问权限」，添加并勾选 `/Applications/OrbitClean.app`；
2. 授权后**重启 OrbitClean** 生效。未授权时，邮件、信息、浏览器等受保护目录会被跳过，大文件页会给出提示；
3. 清理系统级条目（`/Library/LaunchDaemons`、属主为 root 的应用包等）时，会弹出 macOS 管理员密码框，输入开机密码即可继续；取消只会跳过对应条目，不影响其余清理。

> **首次打开被系统拦截怎么办？**
> 如果 `.app` 经过网络传输（如压缩包分享）带有隔离属性，Gatekeeper 可能提示「无法打开」或「未验证的开发者」。在 Finder 中右键 `OrbitClean.app` →「打开」→ 再次确认「打开」；或在终端执行：
>
> ```bash
> xattr -dr com.apple.quarantine /Applications/OrbitClean.app
> ```
>
> 直接在本机从源码构建安装的产物不带隔离属性，一般可直接打开。

### 更新

```bash
cd OrbitClean
git pull
./scripts/package_app.sh release
```

重新打包安装后，已有的「完全磁盘访问」授权保持有效，无需重新添加。若从早期 ad-hoc 签名版本首次升级到本地证书签名版本，需在 FDA 列表中移除旧条目后重新添加一次。

### 卸载 OrbitClean

1. 退出 OrbitClean；
2. 将 `/Applications/OrbitClean.app` 移到废纸篓（`dist/OrbitClean.app` 为软链接，可一并删除）；
3. 可选：清理应用自身数据（清理历史、设置、暂存目录）：

   ```bash
   rm -rf ~/Library/Application\ Support/OrbitClean
   rm -f  ~/Library/Preferences/cn.orbitclean.app.plist
   ```

---

## 使用说明

### 功能概览

| 页面 | 作用 | 说明 |
| --- | --- | --- |
| **仪表盘** | 磁盘占用总览、可释放空间、最近清理统计 | 启动后自动分析，分析中可随时「取消」 |
| **卸载应用** | 卸载应用并列出、清理其关联残留 | 左侧选择应用 → 右侧核对清单 →「彻底删除」 |
| **大文件** | 按阈值、位置、类型查找占用空间的大文件 | 支持列表 / 树图两种视图 |
| **孤立残留** | 清理已卸载应用遗留、无任何应用认领的残留 | 支持「仅看高置信度」与「全选」 |
| **清理历史** | 查看每次清理的明细、被拦截项与原因，导出审计日志 | 存在未完成事务时不可清空历史 |
| **设置** | 外观、语言、扫描范围、权限引导、白名单等 | `⌘,` 打开 |

### 卸载应用

1. 进入「卸载应用」，左侧为应用列表（含系统自带应用，系统应用带锁不可卸载），支持搜索与排序（按体积 / 名称 / 最后使用 / 安装时间）；
2. 选中应用后，右侧列出计划清理的全部条目：
   - 高置信度条目默认勾选；
   - 低置信度「建议人工确认」区默认不勾选，可点该区右上角「全选」批量勾选（自动排除安全护栏拦截项、共享项与应用本体）；
   - 受保护或共享的条目不可勾选；
3. 点击底部「彻底删除」，在红色警示面板中确认。**彻底删除不进废纸篓、不可恢复**，但底层使用暂存事务，失败会自动回滚；
4. 若应用正在运行，会先尝试正常退出，5 秒未退出时询问「强制退出 / 中止，不删除」；
5. 完成后结果页显示释放空间；若残留自检发现遗漏项，可点击「继续清理」跳转到「孤立残留」页并自动选中这些残留。

### 清理孤立残留

1. 进入「孤立残留」，列表展示所有无主残留，默认不勾选；
2. 可打开「仅看高置信度」缩小范围，或点击「全选」选中全部非护栏拦截项；
3. 点击删除并确认。删除前会自动退出关联的后台残留进程（不会退出 OrbitClean 自身及其他无关应用）。

### 清理大文件

1. 进入「大文件」，用阈值滑块或「自定义…」设置最小体积；可在范围标签中添加 / 移除扫描目录；
2. 使用类型筛选与排序（大小 / 修改时间 / 名称 / 类型）定位目标，可切换列表 / 树图视图；
3. 「仅云端」占位文件与应用包条目不可勾选，避免误删；勾选后点击删除并确认。

### 安全机制

- 所有删除先移入 `~/Library/Application Support/OrbitClean/Staging` 暂存（事务），校验通过后才提交为永久删除，提交前可回滚且绝不覆盖原路径冲突数据；
- 执行中连续 3 项失败、触发安全护栏、关键系统进程异常或验证仍有残留时，整批**熔断并回滚**，并在历史中记录原因；
- 硬保护路径（`/System`、`/usr`、`/Library/Apple`、`~/Library/Keychains` 等）、符号链接、Apple 官方组件、正在被进程占用的文件不会被删除；
- 系统级条目（LaunchDaemons、root 所有的应用包等）通过系统管理员密码框按次授权处理，无常驻特权进程。

### 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `⌘1` – `⌘5` | 切换到对应的主页面（仪表盘 / 卸载应用 / 大文件 / 孤立残留 / 清理历史） |
| `⌘,` | 打开设置 |
| `⌘K` / `⌘F` | 聚焦搜索框 |
| `⌘R` | 重新分析 |
| `⌘E` | 导出审计日志 |

---

## 构建与开发

环境要求：macOS 14 及以上，Swift 6 工具链（Command Line Tools 即可，无需完整 Xcode）。

```bash
cd OrbitClean

# 1. 运行自测（27 组用例：匹配信号、护栏、暂存→回滚→提交、树图布局、端到端批量事务、历史保留与系统配置快照、权限不足跳过不熔断、授权后继续清理、应用包管理员权限不足不误触 FDA 提示、同 bundle ID 多副本列表标识唯一与共享残留保护、管理员授权后暂存并移除 root 应用包、卸载校验仅覆盖本次勾选目标（未勾选残留不误熔断）、同 bundle ID 副本彻底卸载、管理员授权清理系统级残留、root 所有暂存项提交时管理员兜底删除与失败保留重试、中断恢复后关闭 inProgress 历史、自身数据永不作为孤立残留且彻底删除不会退出自身等）
swift run --disable-sandbox OrbitSelfTest

# 2. 调试构建并直接启动
swift build --disable-sandbox
.build/debug/OrbitClean

# 3. 打包并安装 .app（Release、本地自签名证书签名，含 AppIcon.icns 与 PrivacyInfo.xcprivacy；无签名环境回退 ad-hoc）
./scripts/package_app.sh release
open /Applications/OrbitClean.app   # dist/OrbitClean.app 是指向它的符号链接
```

> 若运行 `swift build` 时出现 `sandbox-exec: sandbox_apply: Operation not permitted`，请像上面一样追加 `--disable-sandbox`。

## 模块结构

| 目标 | 路径 | 职责 |
| --- | --- | --- |
| `OrbitKit` | `Sources/OrbitKit` | 纯值类型领域模型：`AppRecord`、`ResidueItem`、`RemovalPlan`、`UninstallReport`、`HistoryRecord`、`ByteFormat` 等，无 UI 依赖 |
| `OrbitCore` | `Sources/OrbitCore` | 引擎与安全内核（不依赖 SwiftUI） |
| `OrbitUI` | `Sources/OrbitUI` | 设计系统、`@Observable AppModel`、六个页面与弹层 |
| `OrbitCleanApp` | `Sources/OrbitCleanApp` | 应用入口、窗口与菜单快捷键 |
| `OrbitSelfTest` | `Tests/OrbitCoreTests` | 独立自测程序（CLT 环境没有 XCTest，因此自带极简断言运行器） |

`OrbitCore` 关键目录：

- `Inventory/AppInventory`：扫描 `/Applications`、`/System/Applications`、`~/Applications` 等（≤3 层 `.app`，含符号链接与 Wrapper 形态应用），读取 Info.plist、大小、收据来源、最近使用时间、Team ID。
- `DeepObjects/DeepObjectCatalog`：深度对象索引——插件宿主、当前屏保、LaunchAgents/Daemons、登录项（`sfltool dumpbtm` 只读解析）、系统扩展（`systemextensionsctl list`）、pkgutil 收据清单（只读）。
- `Residue/ResidueMatcher`：18 类信号加权打分（权重见 `Resources/Rules/weights.json`），高分 ≥0.90、中 0.70–0.89、低 <0.70；低置信项永不预选。
- `Orphans/OrphanScanner`：未被任何已安装应用或系统组件认领的孤立残留，默认不勾选；OrbitClean 自身数据永不列为孤立残留。
- `LargeFiles/LargeFileScanner`：按阈值、白名单与硬保护路径过滤，inode 去重，打智能标签（1 年未访问 / 可重建缓存 / 安装包 / 仅云端 / 硬链接共享 / 应用包）。
- `Safety/SafetyGuard`：
  - `SafetyPolicy`：硬保护路径（`/System`、`/usr`、`/Library/Apple`、`~/Library/Keychains`、`~/Library/Mobile Documents` 等）、白名单根目录校验、符号链接拒绝、**词法路径与真实解析路径都必须落在允许根目录内**（防止符号链接父目录逃逸）、禁止触碰其他应用包内部。
  - `CrashGuard`：Apple 组件 / `com.apple.*` 标识、kext 仅提示、系统扩展仅解绑、共享归属、Apple 签名（`SecStaticCode` `anchor apple`）、进程占用检测（`proc_pidinfo`）。
- `Removal/StagingKeeper`：同卷 POSIX `rename` 进入 `~/Library/Application Support/OrbitClean/Staging/<txnID>`（0700）或外接卷 `.OrbitCleanStaging`；`TransactionLock`（flock）单事务互斥；提交前可回滚（原路径冲突保留 `name (restored).ext`，绝不覆盖）；`commitStarted` 落盘后永久删除暂存内容，不进废纸篓。暂存不可用即跳过，绝不降级为直接 unlink。
- `Removal/DeletionExecutor`：`gate → preflight → quitApp → unbind → stage → postActions → verify → commit`；执行期复核护栏与占用，连续 3 项失败、护栏拦截、健康哨兵异常或验证残留时整批熔断回滚并写入历史；每 4 项做一次健康检查。
- `Removal/StagingKeeper.HealthSentinel`：关键进程（WindowServer / loginwindow / Finder / Dock）与用户卷可写性检查。
- `Store/LocalStore`：SQLite（WAL）表 `uninstall_history`、`staging_entry`、`runtime_action_log`、`removal_journal`、`scan_cache`、`whitelist`、`audit_log`；审计日志 `audit.jsonl` 保留 30 天并可在设置页导出。历史保留最近 500 条或 180 天（超出自动裁剪，进行中的事务记录永不裁剪）；存在未提交事务或「进行中」记录时拒绝清空历史。
- `Utilities/SystemConfigInspector`：为被跳过的系统级对象记录原始配置（Label、ProgramArguments、bundleID、TeamID），写入历史明细，仅供展示与人工重建，不会自动重放。
- `Utilities/FileUtil.allocatedSize`：基于 `lstat/readdir` 的快速分配大小统计（不跟随符号链接、跳过隐藏项；应用体积统计会递归进入 `.framework` 等包内部）；深度索引扫描按条目并发、应用清点按应用并发。

### 性能（Release，本机 ~/Library 容器数据约 31 万项）

| 阶段 | 优化前 | 当前 |
| --- | --- | --- |
| 应用清点（30 个应用） | 约 5.9 s | 约 1.35 s |
| 残留大小估算 | 约 3.0 s | 约 0.65 s |
| 库目录 + 深度对象索引 | 约 12.4 s | 约 5.4 s（`~/Library/Containers` 37 GB、`Application Support` 15 GB 占主要耗时） |
| 大文件扫描（9 个默认根，11.2 万项） | 约 2.5–3.6 s | 约 2.9 s |
| 首次自动分析总耗时 | 约 20.5 s | 约 10.7 s |

## 功能页面

1. **仪表盘**：磁盘总览轨道环、四张统计卡（卸载应用 / 大文件 / 孤立残留 / 最近清理）、可释放空间、自动分析进度与「取消」按钮；分析顺序为 应用清点与深度索引 → 孤立残留 → 大文件。
2. **卸载应用**：应用列表（含系统应用与第三方应用，显示总数）+ 检索 + 排序菜单（按体积 / 名称 / 最后使用 / 安装时间），右侧详情（深度对象、安全护栏条、按类别分组、低置信度「建议人工确认」区及全选按钮）、底部吸附操作条；确认面板固定红色「彻底删除 · 不进废纸篓 · 不可恢复」警示与「彻底删除」按钮；若应用运行中且 5 秒内未退出，会弹出「强制退出 / 中止，不删除」询问。
3. **大文件**：范围标签（支持添加/移除目录，简短名称 + 悬停显示完整路径）、阈值滑块 + 「自定义…」输入框、类型筛选、排序菜单（大小 / 修改时间 / 名称 / 类型）、树图/列表切换、树图 hover 提示、列表行显示最后访问时间与 Finder 定位、批量选择条、仅云端/应用包不可选。
4. **孤立残留**：说明卡、仅看高置信度开关、全选按钮（自动排除护栏拦截项）、列表与批量操作条；卸载成功后会做残留自检，命中的高置信残留可一键「继续清理」。
5. **清理历史**：只读时间线、展开明细（运行项结果、被拦截项与原因、系统级对象原始配置）、导出审计日志、清空历史（存在未完成事务时拒绝）。
6. **设置**：外观（深空暗色/浅色/跟随系统）、语言（简体中文 / English 即时切换）、菜单栏小组件开关、减弱动态效果、大文件默认阈值与默认扫描范围管理、删除方式只读说明、完全磁盘访问引导、深度清理、白名单管理、免费开源说明、审计日志导出、匿名统计开关、开源许可与隐私（弹层）、版本检查。
7. **结果页**：成功态显示释放空间、双指标与「查看历史」；卸载后自检发现残留时提供「继续清理」（跳转到孤立残留页并选中这些项）；回滚/中止态显示已生效的解绑项、未执行项与熔断原因。
其他：执行中全屏进度（步骤条 + 当前条目）、结果页双指标（文件残留 0 / 运行注册残留 0）与熔断回滚态、中断事务恢复弹层、Toast 提示。全局支持减弱动态效果；关键控件补充了无障碍标签。

## 已知限制

- **无 Developer ID 签名与公证 / 暂无通用二进制**：当前环境没有 Xcode 与 Apple 开发者证书，`.app` 首次打包会在 `.signing/` 生成本地自签名代码签名证书（`OrbitClean Local Signing`）并持续使用，仅主机架构（Apple Silicon 为 arm64）；打包脚本已支持尝试通用构建，安装完整 Xcode 后可自动产出 Universal Binary。首次打开若被 Gatekeeper 拦截，可右键「打开」，或 `xattr -dr com.apple.quarantine /Applications/OrbitClean.app`。
- **系统级组件通过管理员授权清理（无常驻 Helper）**：`/Library/LaunchDaemons`、`/Library/LaunchAgents`、`/Library/PrivilegedHelperTools`、`/Library/Audio/Plug-Ins/HAL` 等系统级残留不再整体跳过：卸载或清理孤立残留时，会弹出一次 macOS 管理员密码框，授权后停止并卸载系统 launchd 任务、以管理员权限将这些条目移入事务暂存区（保留 root 属主，回滚时管理员移回，提交时管理员删除），实现彻底删除；取消密码框则仅跳过对应项并保留原文件。暂无常驻 XPC helper（`SMAppService` + 一次性令牌 + 路径白名单），系统扩展仍仅提示在系统设置中手动停用；收据中的共享父目录（如 HAL 宿主目录）会被折叠为实际安装的插件包，不会误删共享目录。
- **深度索引性能**：优化后 release 首次分析约 10.7 s（其中深度索引约 5.4 s、应用清点约 1.35 s、估算 0.65 s、大文件约 2.9 s），尚未达到需求中「深度索引 ≤ 4 s」的目标（本机 `~/Library/Containers` 与 `Application Support` 约 31 万项，已并行化到接近磁盘元数据上限）；百万文件 ≤ 15 s 未验证。
- **大文件 P1 项**：Quick Look 预览、iCloud 占位文件单独说明与占用中文件的实时检测（占用检测在删除确认与执行前复核阶段生效）、APFS 克隆差异说明未在列表中单独展示；「+ 添加位置」仍会写入默认扫描范围（需求中一次性自定义扫描不写入默认范围的行为未单独提供）。
- **深度清理默认开关**：可在设置中关闭；关闭后仅处理用户级条目，不展示系统扩展。
- **完全磁盘访问**：未授权时 Mail / Messages / 浏览器等受保护目录会被跳过并在大文件页给出提示；开启后需重启应用生效。打包脚本会把 `.app` 安装到 `/Applications/OrbitClean.app`，并让 `dist/OrbitClean.app` 成为指向它的符号链接——**请始终从 `/Applications/OrbitClean.app` 启动**。应用使用本地自签名证书签名，指定要求为 `identifier + 证书叶哈希`（不含 CDHash），因此重新打包后 TCC 授权不会失效（从仅支持 ad-hoc 的旧版本升级到本地证书签名的那一次，需在列表中移除旧条目后重新添加 `/Applications/OrbitClean.app` 一次）。授权提示显示期间应用会轮询权限状态，一旦手动授权生效会自动继续清理，无需再点按钮；若重试仍无权限，提示会说明移除旧条目/重新添加并重开应用。
- **管理员权限（root 所有的应用包与系统级组件）**：部分应用（如 `/Applications/WPS Office.app` 属主为 `root:wheel`）以及 `/Library` 下的系统级残留无法以当前用户直接移入暂存区；应用会弹出系统管理员密码框（同一事务复用一次授权），授权后以管理员权限移入暂存区并完成删除；提交阶段若某暂存项是 root 所有、当前用户删除失败（例如组可写 `/Applications` 中允许 rename 但内容属 root 的应用包），会再次使用管理员授权兜底删除。取消密码框时该项保持暂存并记录为未完成、下次启动可重试（历史状态为「部分完成」），不会假装已删干净。其用户级残留（Containers、偏好设置等）在获得完全磁盘访问后可正常清理。
- **同一 bundle ID 的多个副本**：例如 `WeChat.app` 与 `WeChat 2.app` 共用 `com.tencent.xinWeChat`。列表用「bundleID@路径」区分两行；这些残留按该 bundle ID 归属正常勾选并彻底删除，确保卸载删干净（注意：同一 bundle ID 的另一个副本也会用到这些容器/偏好设置，删除后其数据一并清除）；仅当其他同 bundle ID 副本仍存在时跳过按 bundle ID 生效的 `tccutil reset`，避免连带清掉另一个副本的隐私授权。真正跨应用共享的宿主目录（如厂商公共目录、多应用共用的收据文件）仍保持「共享」不可删除。
- **菜单栏小组件**：设置中的开关仅持久化偏好，当前版本未实现 `MenuBarExtra` 面板。
- **「检查更新」**：离线演示，返回「已是最新版本」提示，不访问网络。
- **自测**：CLT 环境不含 XCTest，使用 `swift run --disable-sandbox OrbitSelfTest` 运行（当前 27 组用例全部通过）；完整 Xcode 环境同样可直接运行该自测目标。真机验收项（20 款应用残留 0 回归、10 类深度对象实机、重启回归、FR-SAFE-13 等）未在本环境验证。
