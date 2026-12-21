# BarGoals

macOS 菜单栏小应用：点击顶部常驻图标，弹出一个仿 Wi-Fi 风格的面板（不跳转窗口），管理「今天的待办」「近期目标」「学习路线」，并用 DeepSeek 对 GitHub 笔记仓库做定时 AI 巡检。

## 功能

- 菜单栏常驻图标（`checklist`），旁边显示未完成待办数量
- 点击弹出面板，顶部导航栏切换 5 个独立页面（记住上次所在页）：
  - **待办**：输入框回车快速添加今天待办；点击圆圈完成/取消；未完成的顺延显示（带「昨天」或日期标记），更早完成的自动隐藏。底部两个入口：
    - **完成历史与统计 ›**：今日/本周/本月/累计完成数、近 7 天完成柱状图、全部已完成待办列表（可删除）
    - **✦ AI 规划今日待办 ›**：填「今日空闲小时数」（支持小数，如 1.5）+ 可选提示词（留空用默认策略：优先临近截止目标与路线图未完成条目），DeepSeek 结合目标/路线图/已有待办规划 2-8 条（带预计时长与理由）→ 勾选审核 → 「导入所选 N 项」加入今天的待办
  - **专注**：开始/停止计时；大字显示「专注中」实时走秒或今日合计；今日次数/合计；底部「历史记录与统计 ›」进入子页（今日/本周/本月/累计统计 + 近 7 天柱状图 + 全部记录，可 ✎ 修改起止时间（日期+时分选择器+秒）/ × 删除）；计时中状态持久化，重启 App 不断档
  - **目标**：标题、截止倒计时（逾期标红）、滑块调进度、悬停删除；点 `+` 添加（可选截止日期）
  - **路线图**：阶段进度条，点阶段展开/收起条目并勾选
  - **巡检**：AI 巡检卡片（时间 / 学习量等级 / 待确认建议数 / 一句话总结），点击打开报告窗口；「立即巡检」
- 面板 footer：设置（齿轮）与 `⋯` 菜单（显示数据文件、退出）
- 两个附加窗口：**AI 巡检报告**（全文 + 逐条「应用/忽略」建议 + 立即巡检）与**设置**

### AI 巡检（DeepSeek + GitHub 笔记仓库）

- 每天固定时刻（默认 22:30，可在设置里改）自动巡检；启动时若已过点会补跑；断网/睡眠后同样补跑
- 只统计**增量**：本地记录上次巡检到的 commit SHA，下次用 GitHub compare 取差异；首次巡检回看 7 天
- 客观数字由程序计算（提交数、活跃天数、增删行数、变更文件与目录分布），主观评价交给 DeepSeek（JSON 模式）：
  - 一句话总结、学习量等级（A/B/C/D）+ 评语、0-5 条观察/建议
  - 对每个现有目标给出建议进度（匹配失败或没进展则不给）
  - 对学习路线条目给出「建议已完成/未完成」
- **所有 AI 建议都不会自动改数据**：在报告窗口里逐条点「应用」才生效
- 送 LLM 的内容有上限：提交/文件列表各最多 60 条、最多 12 个文件片段（每个 30 行、1600 字符）
- Prompt 模板可外置覆盖：把自定义 system prompt 写到 `~/Library/Application Support/BarGoals/prompt.md` 即生效，无需重新编译

### 导入目标 / 学习路线（贴文字，LLM 自由格式抽取）

- 设置窗口底部有输入框：把目标/路线图相关的文字（Markdown、大纲、随手记都行）贴进去 → 「让 AI 抽取」→ DeepSeek 抽成结构化 goals + roadmap（阶段 → 条目）→ **先显示预览** → 「应用导入」才写入（不依赖 GitHub 仓库）
- 按标题幂等合并：已存在的目标/阶段/条目不会重复创建；已有进度、完成勾选不会被覆盖；已有阶段可以追加新条目

## 配置文件与数据

都在 `~/Library/Application Support/BarGoals/`：

| 文件 | 说明 |
| --- | --- |
| `data.json` | 待办 / 目标 / 学习路线 |
| `config.json` | 仓库、分支、巡检时间、DeepSeek base_url/model/key、GitHub token（权限 600，含密钥注意勿分享） |
| `state.json` | 巡检检查点（lastCheckedSHA）与最近巡检/导入时间 |
| `reports/<uuid>.json` | 历史巡检报告（保留最近 20 份） |
| `prompt.md` | 可选：覆盖巡检 system prompt |

## 构建与运行

```sh
make test      # 单元测试
make app       # 组装 dist/BarGoals.app（ad-hoc 签名）
make run       # 构建并启动
make install   # 可选：装到 /Applications，之后可在 系统设置 → 通用 → 登录项 开启开机自启
```

要求：macOS 14+，Xcode Command Line Tools（Swift 5.9+，无需完整 Xcode）。

## 调试 CLI（bargoals-harness）

与 App 共享同一份配置/数据文件，可在终端调试巡检与导入：

```sh
swift run bargoals-harness doctor                 # 检查配置与连通性
swift run bargoals-harness inspect --dry-run      # 只打印将发给 LLM 的 prompt（不消耗 token）
swift run bargoals-harness inspect                # 跑一次真实巡检并保存报告
swift run bargoals-harness import roadmap.md          # 预览导入（调 LLM 但不写入）
swift run bargoals-harness import roadmap.md --apply  # 应用导入（也可用 stdin 传入文字）
swift run bargoals-harness show-report            # 打印最近一份报告 JSON
```

## 项目结构

```
Sources/BarGoalsKit/       模型、Store（JSON 持久化）、ContentView 等界面、
                           Config/GitHubClient/LLMClient/InspectorEngine/ImportEngine/Coordinator
Sources/BarGoals/          @main 菜单栏入口（MenuBarExtra + Window + Settings）
Sources/bargoals-harness/  巡检/导入调试 CLI
Tests/BarGoalsKitTests/    Store 与巡检/导入/调度单元测试
Resources/Info.plist       LSUIElement=true（不占 Dock）
scripts/build-app.sh       打包 .app 并签名
```
