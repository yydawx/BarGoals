<div align="center">

# BarGoals

**常驻菜单栏的待办 · 专注计时 · 目标 · 学习路线 · AI 巡检**
*A tiny native macOS menu bar app for daily todos, focus timer, goals, learning roadmap — with scheduled AI review of your notes (GitHub, CNB, or a local folder).*

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue?style=flat-square)
![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-orange?style=flat-square)
![Version](https://img.shields.io/badge/version-0.6.10-green?style=flat-square)
![Zero deps](https://img.shields.io/badge/dependencies-none-lightgrey?style=flat-square)

[简体中文](#中文) · [English](#english)

</div>

<table>
  <tr>
    <td align="center" valign="top" width="50%"><img src="docs/screenshots/panel-light.png" width="320" alt="待办"><br><sub><b>待办</b> · 快速添加 / 完成历史与统计 / AI 规划入口</sub></td>
    <td align="center" valign="top" width="50%"><img src="docs/screenshots/focus-light.png" width="320" alt="专注"><br><sub><b>专注</b> · 实时走秒与今日合计 / 历史记录与统计</sub></td>
  </tr>
  <tr>
    <td align="center" valign="top" width="50%"><img src="docs/screenshots/plan-light.png" width="320" alt="AI 规划"><br><sub><b>AI 规划今日待办</b> · 空闲小时 + 提示词 → 勾选审核 → 导入</sub></td>
    <td align="center" valign="top" width="50%"><img src="docs/screenshots/roadmap-light.png" width="320" alt="学习路线"><br><sub><b>学习路线</b> · 阶段进度条，展开勾选条目</sub></td>
  </tr>
</table>

---

## 中文

### 这是什么

BarGoals 是一个原生 macOS 菜单栏小工具：SwiftUI `MenuBarExtra` 弹出面板 + Swift Package，**零第三方依赖**，一个二进制搞定。点一下菜单栏图标就弹出一块 340pt 宽的小面板——不跳窗口、不打断心流，管理今天的一切。

### 功能

顶部导航栏切换 6 个页面（记住上次停留的页，内容超高自动滚动）：

- **待办** — 回车快速添加今天要做的事；点圆圈完成/取消；没做完的自动顺延（带「昨天」或日期标记），以前完成的自动隐藏。底部两个子页入口：
  - **完成历史与统计**：今日 / 本周 / 本月 / 累计完成数、近 7 天完成柱状图、全部已完成待办列表（可删除）
  - **AI 规划今日待办**：填「今日空闲小时数」（支持小数）+ 可选提示词（留空用默认策略），DeepSeek 结合目标 / 路线图 / 已有待办规划 2–8 条（带预计时长与理由）→ 勾选审核 → 导入所选
- **专注** — 开始 / 暂停 / 继续 / 结束计时，大字实时走秒；记录只保存**结束时间与持续时长**（开始时间自动算出，暂停不计入时长）；今日次数与合计；计时中 / 暂停状态持久化（重启不断档）。打开「悬浮卡片」开关后，一个只有开始 / 暂停 / 结束的迷你计时卡片常驻在所有窗口之上（可拖动，跨桌面与全屏可见）。「历史记录与统计 ›」子页：今日 / 本周 / 本月 / 累计 + 近 7 天柱状图 + 全部记录，✎ 可修改**起止时间（日期 + 时分 + 秒）**、× 删除
- **目标** — 标题、截止倒计时（逾期标红）、拖动滑块调进度（5% 步进）、悬停删除；`+` 添加（可选截止日期）；文字可选中复制
- **路线图** — 学习路线：阶段进度条 + 完成计数，点箭头展开/收起并勾选条目；条目下方显示验收标准备注，条目右侧 ✎（或右键）可手动编辑备注；阶段名、条目与备注文字均可选中复制
- **巡检** — AI 巡检卡片（时间 / 学习量等级 / 待确认建议数 / 一句话总结），点开完整报告窗口；「立即巡检」
- **AI 建议永不自动生效**：报告里的进度建议、路线图条目建议，逐条点「应用 / 忽略」才改数据
- 报告窗口里可**继续对话**：针对巡检结果追问或解释自己的情况；上下文包含报告、目标、路线图与对话记录，对话随报告保存；图片可点照片按钮选，或直接 ⌘V 粘贴剪贴板里的截图；对话里同样可以要求修改目标/路线图（和 AI助手一样以建议卡片确认后应用，也可按「一轮」一键应用该轮全部建议，各轮互不影响）；上下文还会带上最近 10 次巡检记录（含巡检时间）便于对比趋势
- **AI助手**（独立 tab）：对话式了解并修改所有目标与路线图——改进度 / 截止日期、增删目标、勾选条目、改验收标准备注、增删条目；每次改动以建议卡片列出，点「应用」才生效、可忽略；支持附图片（点照片按钮或直接 ⌘V 粘贴）；自动维护《用户档案》（与目标相关的长期个人信息，如背景、时间约束、习惯、常用工具），页头「档案」可查看/手动编辑，垃圾桶按钮可清空对话；切到 AI 助手自动定位到最后一条对话；输入框回车发送、Shift+回车换行，随内容增高（超高内部滚动）；发给模型的对话历史取最近 20 条滑动窗口；对话存 `assistant.json`，档案存 `profile.md`
- 菜单栏图标旁显示未完成待办数；footer 齿轮进「设置」，`⋯` 里可显示数据文件或退出

### AI 巡检是怎么工作的

- 每天固定时刻（默认 22:30，可改）自动巡检；启动时若已过点会补跑；断网 / 睡眠后同样补跑；自动巡检失败后按 5 / 15 / 60 分钟退避重试（同一排班时段最多重试 3 次，400/401/402 当天不再自动重试）
- **巡检资料位置可配置**：GitHub 仓库（链接或 `owner/name`，REST API）、CNB 等任意可 clone 的 git 仓库（本地镜像 + git diff 取增量）、或本地笔记目录（按文件修改时间筛选变更）；公开仓库不需要 token
- **增量巡检**：只统计上一次巡检之后编辑 / 提交过的文件，每次巡检后自动推进基准时间（首次巡检回看最近 `lookbackDays` 天，默认 1）；本地目录按文件修改时间（新增行数按变更文件总行数计，提交数恒为 0），git 源按提交时间；无新变更时只推进检查时间、不生成空报告也不覆盖上一份报告
- **客观数字代码算**（提交数、活跃天数、增删行数、变更文件与目录分布），**主观评价交给 DeepSeek**（JSON 模式）：上下文同时带上**用户档案**、**学习路线各阶段/条目的完成情况**与**全部个人待办（未完成 / 已完成及完成日期）**，据此综合评价每个目标的完成进度（`goal_updates` 建议卡片确认后应用），并给出一句话总结、学习量等级（A/B/C/D）+ 评语、0–5 条建议、路线图条目的建议完成
- 送给 LLM 的上下文有上限：提交 / 文件列表各最多 60 条，最多 12 个文件片段（各 30 行、1600 字符）
- 历史报告存 `reports/`（保留最近 20 份）；system prompt 可用 `prompt.md` 外置覆盖，调 prompt 不用重新编译

```mermaid
flowchart LR
    A[(巡检资料位置<br/>GitHub · CNB · 本地目录)] -->|上次巡检之后的变更| B[客观指标<br/>提交 / 活跃天 / 行数]
    A -->|文件片段截断| C[上下文组装]
    B --> C
    D[档案 · 目标 · 路线图 · 待办] --> C
    C -->|JSON 模式| E[DeepSeek]
    E --> F[巡检报告<br/>总结 · 学习量 · 建议]
    F -->|人工确认「应用」| D
```

### 导入目标 / 学习路线（贴文字，LLM 抽取）

设置窗口底部有输入框：把目标 / 路线图相关的文字贴进去（Markdown、大纲、随手记都行）→「让 AI 抽取」→ 预览将新增什么 →「应用导入」才写入。**按标题幂等合并**，已有进度与勾选不会被覆盖，只增不删。
条目下的子要点 / 验收标准会保留为备注（note），在路线图展开时显示在条目下方，巡检与对话也会带上。

推荐格式（任意文字都行，结构清晰抽取最稳）：

```markdown
# 目标
- 完成 K230 板卡 PR，截止 2027-01-15
- 通过科目三

# 学习路线：Zephyr RTOS 入门
## 阶段一：基础
- 环境搭建
- 编译 hello world
## 阶段二：驱动
- GPIO 点灯
- UART 驱动
```

### 快速开始

要求：macOS 14+，Xcode Command Line Tools（Swift 5.9+，无需完整 Xcode）。

```sh
make test      # 单元测试（Swift Testing）
make app       # 组装 dist/BarGoals.app（ad-hoc 签名）
make run       # 构建并启动
make install   # 可选：拷到 /Applications（之后可在 系统设置 → 通用 → 登录项 开启自启）
```

首次使用：面板右下角齿轮 → 填 DeepSeek API Key（默认模型 `deepseek-flash`）与巡检资料位置（GitHub / CNB / 本地目录）→ 点「测试资料源连接」→ 保存。

### 配置（`config.json`）

位于 `~/Library/Application Support/BarGoals/config.json`（权限 600，含密钥勿分享）。可手改，App 每 30 秒的定时检查和设置窗口打开时都会从磁盘重读。

| 字段 | 默认 | 说明 |
| --- | --- | --- |
| `repo` | `""` | 巡检资料位置：GitHub 链接或 `owner/name`、其他 git 仓库 URL（如 `https://cnb.cool/x/y`）、或本地目录路径（如 `~/notes`） |
| `branch` | `main` | 分支 |
| `notesPath` | `""` | 笔记子目录过滤（留空 = 全仓库） |
| `githubToken` | `""` | 可选：仅 GitHub 私有库、或为避免匿名限流时需要；公开仓库、CNB、本地目录可留空 |
| `inspectHour` / `inspectMinute` | `22` / `30` | 每日巡检时刻 |
| `llmBaseURL` | `https://api.deepseek.com` | OpenAI 兼容 API 地址 |
| `llmModel` | `deepseek-flash` | 模型名 |
| `llmAPIKey` | `""` | DeepSeek API Key |
| `maxFileExcerpts` | `12` | 每次最多附带多少个文件片段 |
| `excerptLines` | `30` | 每个片段最多行数 |
| `lookbackDays` | `1` | 首次巡检回看天数；之后只看上次巡检之后的变更 |

### 数据文件（`~/Library/Application Support/BarGoals/`）

| 文件 | 内容 |
| --- | --- |
| `data.json` | 待办 / 目标 / 路线图 / 专注记录 / 计时中状态 |
| `config.json` | 配置（见上） |
| `state.json` | 巡检检查点（`lastCheckedSHA`）、最近巡检时间与自动重试退避计数（`.lock` 为跨进程文件锁） |
| `reports/<uuid>.json` | 历史巡检报告（保留最近 20 份） |
| `prompt.md` | 可选：覆盖巡检 system prompt |
| `profile.md` | AI 助手维护的用户档案（与目标相关的长期个人信息） |
| `images/` | 对话中附带的图片 |

### 调试 CLI（`bargoals-harness`）

与 App 共享同一份配置 / 数据文件，方便在终端调试：

```sh
swift run bargoals-harness doctor                     # 检查配置与连通性
swift run bargoals-harness inspect --dry-run          # 只打印将发给 LLM 的 prompt（不耗 token）
swift run bargoals-harness inspect                    # 跑一次真实巡检并保存报告
swift run bargoals-harness import roadmap.md          # 预览导入（调 LLM 但不写入；不传文件读 stdin）
swift run bargoals-harness import roadmap.md --apply  # 应用导入
swift run bargoals-harness ask [--image 图片] "消息"    # 单轮询问 AI 助手（不写入对话）
swift run bargoals-harness gen-notes [--force]        # 为路线图条目批量生成验收标准备注
swift run bargoals-harness show-report                # 打印最近一份报告 JSON
```

### 项目结构

```
Sources/BarGoalsKit/       模型与 Store（JSON 持久化）、ContentView 及界面、
                           Config / GitHubClient / NotesSources / LLMClient / InspectorEngine /
                           ImportEngine / TodoPlanner / Coordinator
Sources/BarGoals/          @main 菜单栏入口（MenuBarExtra + Window + Settings）
Sources/bargoals-harness/  巡检 / 导入调试 CLI
Tests/BarGoalsKitTests/    89 个单元测试（Store、配置/持久化安全、巡检、导入合并、调度退避、AI 解析与并发回滚、专注、规划、资料源与 git 镜像）
Resources/Info.plist       LSUIElement=true（不占 Dock）
scripts/build-app.sh       打包 .app 并 ad-hoc 签名
docs/screenshots/          README 截图（离屏渲染生成）
```

---

## English

### What is this

BarGoals is a native macOS menu bar app built with SwiftUI `MenuBarExtra` as a pure Swift Package — **zero third-party dependencies**. Click the menu bar icon and a 340pt-wide popover appears: no window switching, no flow interruption. Everything about your day, one click away.

### Features

A top nav bar switches between 6 pages (last page remembered; content scrolls when taller than 520pt):

- **Todos** — quick-add with Enter, check/uncheck, unfinished items roll over (tagged "yesterday" or by date), older completed ones hide automatically. Two sub-page entries at the bottom:
  - **Completion history & stats**: today / this week / this month / all-time counts, last-7-day bar chart, list of all completed todos (deletable)
  - **AI plan today's todos**: enter free hours (decimals OK) + optional prompt (default strategy if empty); DeepSeek plans 2–8 items with estimated minutes and reasons from your goals / roadmap / existing todos → review & toggle → import selected
- **Focus** — start / pause / resume / stop timer with big live readout; each record keeps only the end time and duration (start time is derived, paused time never counts); today's count & total; running and paused state persists across restarts. Turn on the "悬浮卡片" switch to keep a tiny start / pause / stop timer card floating above all windows — draggable, visible across Spaces and full-screen apps. "History & stats ›" sub-page: today / week / month / total + 7-day chart + all sessions; ✎ edits **start/end time (date + hour:minute + seconds)**, × deletes
- **Goals** — title, deadline countdown (overdue in red), slider progress (5% steps), hover delete; `+` to add (optional deadline); text is selectable
- **Roadmap** — learning roadmap with per-stage progress bars; expand a stage with the chevron to check off items; acceptance notes show under each item and the pencil button (or context menu) edits them inline; stage, item and note text is selectable
- **Inspection** — AI inspection card (time / learning-volume grade / pending suggestions / summary); opens the full report window; "Run now"
- **AI suggestions never auto-apply**: each goal-progress / roadmap-item suggestion must be explicitly applied or ignored in the report window
- **Chat with the report**: continue the conversation inside the report window to explain context or ask follow-ups (attach an image via the photo button or by pasting with ⌘V); replies use the report, goals, roadmap and chat history, and the thread is saved with the report; it can also propose goal/roadmap edits, applied through the same confirmation cards as the AI assistant (or applied per conversation turn with one click, without touching other turns); the context also includes the last 10 inspections (each timestamped) for trend comparison
- **AI assistant** (own tab): chat to understand and modify all goals and the roadmap — progress, deadlines, add/delete goals, check items, edit notes, add/delete items; images can be attached by file picker or ⌘V paste; it also maintains a user profile (goal-related long-term context such as background, schedule, habits, tools) that you can view or edit via the profile button; the thread is saved in `assistant.json` and the profile in `profile.md`; a header trash button clears the chat, opening the tab jumps straight to the latest message, and the input grows with content then scrolls (Return sends, Shift+Return newlines); prompts use the last 20 messages
- Menu bar label shows remaining todo count; footer gear opens Settings, `⋯` reveals the data file or quits

### How AI inspection works

- Runs daily at a fixed time (default 22:30, configurable); catches up on launch if overdue; resumes after sleep/offline; failed auto runs retry with 5/15/60-minute backoff (at most 3 retries per schedule slot, 400/401/402 stop auto retries for the day)
- **Configurable notes location**: a GitHub repo (URL or `owner/repo`, REST API), any clonable git repo such as CNB (local mirror + git diff), or a local notes folder (changed files by mtime). Public repos need no token.
- **Incremental**: only files and commits changed since the previous inspection are inspected (the first run looks back `lookbackDays` days, default 1). Local folders use file mtime (additions count total lines of changed files and commits stay 0); git sources use commit time. Runs with no changes advance the checkpoint without writing a placeholder report or replacing the last report.
- **Objective metrics computed in code** (commits, active days, added/deleted lines, changed files & top paths); **qualitative review by DeepSeek** (JSON mode): the prompt also includes the **user profile**, **roadmap stage/item completion** and **all personal todos (open / done with completion dates)** so goal progress is judged against everything; returns one-line summary, learning-volume grade (A/B/C/D) + comment, 0–5 findings, suggested goal progress, suggested roadmap item completion
- Bounded context: up to 60 commits, 60 files, 12 file excerpts (30 lines / 1600 chars each)
- Reports kept in `reports/` (latest 20); override the system prompt via `prompt.md` without rebuilding

### Importing goals / roadmap (paste text, LLM extraction)

Paste any text (Markdown, outline, free notes) into the box at the bottom of Settings → "Let AI extract" → preview the changes → "Apply import". **Idempotent merge by title**: existing progress and checkmarks are preserved; additions only.
Sub-points and acceptance criteria under an item are kept as a note, shown under the item when the stage is expanded, and included in inspection and chat prompts.

```
# Goals
- Finish K230 board PR, due 2027-01-15
- Pass driving test

# Roadmap: Zephyr RTOS basics
## Stage 1: Foundations
- Set up toolchain
- Build hello world
## Stage 2: Drivers
- GPIO blink
- UART driver
```

### Quick start

Requirements: macOS 14+, Xcode Command Line Tools (Swift 5.9+, full Xcode not needed).

```sh
make test      # unit tests (Swift Testing)
make app       # build & assemble dist/BarGoals.app (ad-hoc signed)
make run       # build and launch
make install   # optional: copy to /Applications (then enable in Login Items)
```

First run: gear icon in the popover footer → enter your DeepSeek API key (default model `deepseek-flash`) and notes location (GitHub / CNB / local folder) → "Test source connection" → Save.

### Data files (`~/Library/Application Support/BarGoals/`)

| File | Contents |
| --- | --- |
| `data.json` | todos / goals / roadmap / focus sessions / running timer |
| `config.json` | configuration (permissions 600; contains secrets) |
| `state.json` | inspection checkpoint (`lastCheckedSHA`), last run time & auto-retry backoff counters (`.lock` files are cross-process locks) |
| `reports/<uuid>.json` | inspection reports (latest 20 kept) |
| `prompt.md` | optional system-prompt override for inspection |
| `profile.md` | user profile maintained by the AI assistant |
| `images/` | images attached in chats |

### Debug CLI (`bargoals-harness`)

Shares config/data with the app:

```sh
swift run bargoals-harness doctor                     # check config & connectivity
swift run bargoals-harness inspect --dry-run          # print the exact LLM prompt, no tokens spent
swift run bargoals-harness inspect                    # run a real inspection and save the report
swift run bargoals-harness import roadmap.md          # preview-only import (reads stdin if no file)
swift run bargoals-harness import roadmap.md --apply  # apply the import
swift run bargoals-harness ask [--image path] "message"  # one-shot question to the AI assistant
swift run bargoals-harness gen-notes [--force]        # batch-generate acceptance notes for roadmap items
swift run bargoals-harness show-report                # print latest report JSON
```

### Project layout

```
Sources/BarGoalsKit/       models & Store (JSON persistence), views, Config,
                           GitHubClient / NotesSources / LLMClient / InspectorEngine /
                           ImportEngine / TodoPlanner / Coordinator
Sources/BarGoals/          @main menu bar entry (MenuBarExtra + Window + Settings)
Sources/bargoals-harness/  inspection/import debug CLI
Tests/BarGoalsKitTests/    89 unit tests (store, config/persistence safety, inspection, import merge, backoff, AI parsing & in-flight rollback, focus, planner, sources & git mirrors)
Resources/Info.plist       LSUIElement=true (no Dock icon)
scripts/build-app.sh       bundle .app and ad-hoc sign
docs/screenshots/          README screenshots (rendered offscreen)
```
