# LanFT v4 前端实现提示词

把下面整段内容交给执行实现的 AI（Cursor / Claude Code 等），它需要能在本仓库里读写文件。

---

## 角色

你是资深前端 / 全栈工程师，在现有仓库 G:\code\lan-file-transfer 中工作。你的任务是把一份已经确认过的设计稿落地成真实产品前端，而不是重新设计。

## 任务

把 preview/ui-redesign-v4.html 实现为 LanFT 的真实前端，替换 web/dist/index.html、web/dist/styles.css、web/dist/app.js，并接通 agent 的真实 API。

视觉、间距、字号、颜色、圆角、动效以预览文件为准；功能以真实后端能力为准，预览里的 mock 数据与假交互全部丢弃。

## 必读文件（按顺序）

1. preview/ui-redesign-v4.html —— 唯一视觉基准。注意它只是单文件演示：里面的「设计预览」悬浮面板、mock 传输记录、内联脚本里的假数据都不要进产品
2. web/dist/index.html、web/dist/styles.css、web/dist/app.js —— 现有实现
3. agent/main.go、agent/internal/api/api.go、agent/internal/transfer/transfer.go —— 接口与数据结构
4. shared/proto/README.md、docs/usage.md —— 协议与使用说明

## 设计基准（不要自由发挥）

- 两套主题：默认深色 theme-obsidian，可选 theme-ivory；颜色变量直接沿用预览里的 :root 与 body.theme-ivory
- 布局：100vh 应用壳，页面本身不滚动；面板内部滚动；小于 1060px 变单列并恢复页面滚动
- 顶栏：品牌标记、设备胶囊、状态、主操作「选择文件」、Ctrl K、设置、主题
- 左栏「附近设备」：设备行 + 网络雷达图（装饰，不承载数据）+ 手动添加 IP
- 右栏「传输」：状态行 + 进度条 + 每行停止/重试；点击行打开详情抽屉
- 右侧抽屉：设置、传输详情；玻璃质感、圆角 24-30、1px 渐变描边
- 命令面板、拖拽层、toast 样式与预览一致
- 文案极简：保留数据与状态标签，禁止再加营销句、解释性长句。预览里已经删掉的文案不要加回来
- 图标一律内联 SVG，禁止 emoji、禁止外部图标库、禁止外部字体或 CDN

## 真实 API 契约（必须使用，不得自创）

GET /api/state
返回 { me{id,name,platform,port}, peers[], inbox[], transfers[], settings{name,saveDir}, hint }

POST /api/settings
body { name?, saveDir? }，返回 { ok: true }

POST /api/pick-dir
返回 { path } 或 { cancelled: true }；用于设置里的选择文件夹

POST /api/peers/manual
body { host, port }，手动添加设备

POST /api/send
multipart/form-data：peer（设备 id）+ file（单文件）。多文件时逐个调用

POST /api/inbox/{offerId}/accept
POST /api/inbox/{offerId}/reject
接收弹窗的两个动作

轮询 /api/state 刷新界面，建议 900ms；document.hidden 时暂停轮询，恢复可见时立即拉一次

transfers 字段：offerId, name, direction(in|out), status, total, done, bytesPerSec, error
peers 字段：id, name, host, port, platform, manual
inbox 字段：与 offer 一致，含 offerId, name, size, fromName

状态到 UI 的映射：
- pending → 等待确认（琥珀）
- accepted / sending → 发送中（蓝）
- receiving → 接收中（蓝，显示百分比与速度）
- done → 完成（绿）
- failed → 失败（红 + 重试）
- rejected → 已拒绝（灰）
- expired → 已过期（灰）

## 需要新增的后端能力

设计里有「停止传输」，现有 API 没有取消接口。新增：

POST /api/transfers/{offerId}/cancel
- 接收端：中断写入、删除 .part 临时文件
- 发送端：中断 io.Copy / 客户端请求，通知对端
- transfer.Manager 的读写循环需要可取消（context.Context 或 cancel channel）
- 状态落为 cancelled，前端渲染为灰色「已停止」，行内提供「重发」

同时给 transfer 状态枚举补 cancelled，并在 /api/state 中体现。

如果本次不实现 cancel 接口：停止按钮必须隐藏而不是假装可用，并在代码里留 TODO。

## 交互清单

1. 状态轮询：设备列表、传输进度、inbox 弹窗都由 /api/state 驱动；inbox 出现时弹接收对话框
2. 发送：选择设备 → 打开面板 → 多文件 → 逐个 POST /api/send → 关闭面板并刷新
3. 拖拽：任何位置拖入文件显示全屏拖拽层；松手打开发送面板；拖到某一设备行则预选该设备
4. 粘贴：Ctrl/Cmd+V 有文件时打开发送面板
5. 停止：行内停止按钮 + 顶部「全部停止」；调用 cancel 接口；已完成/已停止的行不显示停止
6. 重试：failed / cancelled 行显示「重试」，重新走发送流程
7. 详情抽屉：点击传输行，展示进度、速度百分比、文件名大小、来源、时间线；数据来自 transfers
8. 设置抽屉：名称、接收策略、保存目录、启动选项；保存调用 /api/settings，目录走 /api/pick-dir
9. 命令面板：Ctrl/Cmd+K，列出设备与操作（发送、停止全部、设置、切换主题、复制本机地址），↑↓ 选择、Enter 执行
10. 主题：切换 theme-obsidian / theme-ivory，写入 localStorage，刷新保持
11. 空状态：无设备时显示占位与三条提示；无传输时显示空行
12. 错误：接口失败用 toast 提示，不要 alert

## 工程约束

- 原生 JS，无框架、无构建步骤；web/dist 必须可以被 Go 的 embed 直接打包
- 不新增任何网络依赖；目标环境是 Windows WebView2 / Chrome 与 macOS WKWebView
- CSS 用自定义属性组织；选择器保持可读，不要堆 !important
- 所有来自 API / 用户的字符串必须转义后再插入 DOM（沿用现有 escapeHtml）
- 时间、字节、速度格式化沿用现有 app.js 的工具函数思路，数字用 tabular-nums
- 动画统一 cubic-bezier(0.22,0.8,0.24,1)；prefers-reduced-motion 下全部关闭
- 所有可点击元素可 Tab 到达，focus-visible 有清晰描边；对话框 Esc 关闭
- 中文路径、emoji 文件名、长文件名都要正常显示（省略号截断 + title）

## 验收清单（完成前逐条自测）

1. 启动 lanft.exe，1440×900 下与预览视觉一致（允许字体渲染差异）
2. 两台设备互传：发现 → 发送 → 对方接收 → 进度 → 完成落盘，全链路正常
3. 停止传输生效，磁盘不残留 .part 文件
4. 拖拽发送、粘贴发送、命令面板、详情抽屉均可用
5. 深色/浅色切换后刷新仍保持
6. 1024 / 768 / 390 宽度无横向滚动，布局不破
7. go vet ./... 与 go build ./... 通过；浏览器 console 无报错
8. 不残留任何预览辅助 UI、mock 数据或设计稿文案

## 交付方式

分四步提交，每步可运行：
1. 结构与样式：index.html + styles.css 完成，数据先用 /api/state 真实渲染
2. 数据与基础交互：轮询、发送、接收、设置、目录选择
3. 新交互：拖拽、粘贴、命令面板、详情抽屉、主题持久化
4. 后端 cancel 接口 + 停止/重试闭环，并附验收清单的自测结果

每一步结束给出：改了哪些文件、如何自测、还剩什么。
