# FocusLock（焦点锁）

原生 macOS 零切焦焦点锁定工具（Swift + AppKit + SwiftUI，Universal 2）。

选择一个正在运行的应用并强制锁定为 macOS 唯一前台焦点，同时通过底层 `CGEventTap` 事件拦截、后台 PID 定向转发、无切焦窗口抬升与内置离线中文拼音/双拼桥，让你在继续使用其他软件的过程中**全程不触发任何系统切焦动作**，目标应用始终保持激活与前端显示状态。

## 核心能力

- **严格零切焦锁死**：锁定期间目标应用始终保持系统 `frontmostApplication` 与 `keyWindow`，绝不切到后台软件，也绝不切到 FocusLock 自身。
- **后台无激活鼠标与键盘穿透**：点击、双击、右键、拖拽后台窗口时，系统级事件被拦截吞掉并通过 `CGEvent.postToPid` 直接转发给对应后台进程；虚拟点击焦点自动跟随最后点击的窗口，鼠标滚轮始终跟随指针位置。
- **自动接管系统中文输入法（支持全拼 + 6 种双拼）**：
  - 自动检测当前 macOS 系统输入法与双拼布局（支持全拼以及小鹤、自然码、微软、搜狗、智能 ABC、紫光 6 种双拼，也可手动指定）。
  - 内置 21,500+ 条离线单字与高频词组词库（支持动态规划音节切分、简拼、词频学习与中文标点），在后台输入位置附近弹出不抢焦悬浮候选条，彻底解决 macOS 非前台窗口下系统输入法空格/数字无法选词上屏的系统限制。
  - 支持「智能直投（AX 回读校验 → 连打防冲突无痕剪贴板 `Cmd+V`）」「Unicode 事件直投」「无痕剪贴板粘贴」「辅助功能直写」四种投递策略，并在悬浮胶囊一键切换。
- **无切焦多后台窗口切换**：目标应用始终保持在最前层；通过不抢焦悬浮胶囊的「后台(N)」抽屉或 `⌃⌥Tab` 快捷键，可将任意后台窗口通过 `AXRaise` 抬升至其余后台窗口前方，同时保持在锁定应用之下且全程零切焦。
- **全方位防误切与四重逃生**：主动拦截 `Cmd+Tab`、`Cmd+Space`、Dock 点击、桌面空白点击、顶部菜单栏与系统浮层点击、调度中心/桌面空间切换以及锁定应用上的 `Cmd+H` / `Cmd+M` / `Cmd+Q`；提供 `⌃⌥⌘L`、连按三次右 `Option`、悬浮胶囊一键解锁与目标应用退出自动解锁四重保障。

## 快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌃⌥⌘L` | 全局紧急解锁（最高优先级） |
| 连按 3 次右 `Option` | 硬件级备用紧急解锁 |
| `⌃⌥Space` / 单击 `Shift` / `CapsLock` | 切换后台中文拼音桥与英文直传 |
| `⌃⌥Tab` | 无切焦轮换抬升下一个后台窗口 |

## 安装与首次授权

1. 从 [GitHub Releases](https://github.com/zbytju/FocusLock/releases) 下载 `FocusLock-v1.0.0-macOS-universal.dmg`（或 `.zip`），拖入 `/Applications`。
2. 首次打开未公证开源应用若提示无法验证开发者，可在终端执行：
   ```bash
   xattr -cr /Applications/FocusLock.app && open /Applications/FocusLock.app
   ```
3. 在「系统设置 → 隐私与安全性」中为 **FocusLock** 开启「辅助功能」与「输入监控」，然后点击控制台顶部的 **「重启生效」** 即可开始使用。

## 从源码构建

需要 macOS 13.0+ 与 Apple Command Line Tools（无需完整 Xcode）：

```bash
chmod +x scripts/build-app.sh
# 本地测试、构建并安装
./scripts/build-app.sh --test --install --launch

# 构建 Universal 2 (arm64 + x86_64) 发布包 (.dmg / .zip / SHA256SUMS.txt)
./scripts/build-app.sh --test --universal --package
```

## 开源协议

MIT License
