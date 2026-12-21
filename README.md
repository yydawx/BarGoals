# BarGoals

macOS 菜单栏小应用：点击顶部常驻图标，弹出一个仿 Wi-Fi 风格的面板（不跳转窗口），管理「今天的待办」和「近期目标」。

## 功能

- 菜单栏常驻图标（`checklist`），旁边显示未完成待办数量
- 点击弹出面板：
  - **今天的待办**：输入框回车快速添加；点击圆圈完成/取消；未完成的会一直顺延显示（附带「昨天」或日期标记），更早完成的自动隐藏
  - **近期目标**：标题、截止倒计时（逾期标红）、拖动滑块调进度、悬停删除；点 `+` 添加（可选截止日期）
- 数据保存在本地 JSON，改完即存：`~/Library/Application Support/BarGoals/data.json`
- 面板底部 `⋯` 菜单：在访达中显示数据文件、退出

## 构建与运行

```sh
make test      # 单元测试
make app       # 组装 dist/BarGoals.app（ad-hoc 签名）
make run       # 构建并启动
make install   # 可选：装到 /Applications，之后可在 系统设置 → 通用 → 登录项 开启开机自启
```

要求：macOS 14+，Xcode Command Line Tools（Swift 5.9+，无需完整 Xcode）。

## 项目结构

```
Sources/BarGoalsKit/   模型、Store（JSON 持久化）、ContentView 等界面
Sources/BarGoals/      @main 菜单栏入口（MenuBarExtra）
Tests/BarGoalsKitTests/ Store 单元测试
Resources/Info.plist   LSUIElement=true（不占 Dock）
scripts/build-app.sh   打包 .app 并签名
```
