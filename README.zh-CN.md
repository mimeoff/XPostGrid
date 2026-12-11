# XPostGrid

[English](README.md) | **简体中文**

一个 macOS 上的 X（Twitter）阅读器：把时间线排成多列瀑布流卡片，一屏能看到更多帖子。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/timeline-dark.jpg">
  <img src="docs/screenshots/timeline-light.jpg" alt="XPostGrid 把 X 时间线显示成四列液态玻璃卡片">
</picture>

<sub>截图中的名字、@账号、头像、链接和图片已做模糊处理。</sub>

XPostGrid 不使用 X 的 API，而是在应用里打开 X 网页、登录你自己的账号，再把时间线上的帖子读出来，重新绘制成卡片。点赞、转发、回复、菜单等操作仍然交给 X 网页本身完成。

> 本项目是个人开发的非官方客户端，与 X Corp. 没有任何关联。X 网页结构变化时，部分功能可能需要随之调整。
>
> 界面会根据系统语言显示中文或英文，帖子也翻译成系统语言。来自 X 本身的文字（专题、时间、数字等）跟随 X 账号的显示语言。

## 功能

**卡片时间线**
- 多列瀑布流，列数随窗口宽度自动调整：窄窗口单列，宽窗口最多 6 列，超宽时整体居中。
- 同一串的连续帖子合并在一张卡片里显示。
- 卡片里直接显示图片、视频、GIF、链接预览和引用帖。
- 往下滚动时自动加载更多帖子；图片只在卡片出现在屏幕上时才加载，并缓存在内存里。
- 首次打开时窗口中间显示一个小的加载提示，帖子到了以后卡片淡入。

**原生界面（macOS 26 Liquid Glass）**
- 卡片、工具栏、专题按钮都使用液态玻璃效果。
- 顶部专题栏对应 X 的“为你推荐 / 正在关注”及各专题，放不下时可以横向滚动。
- 往下滚动时隐藏工具栏，往上滚动时再显示。
- 亮色、暗色、跟随系统三种外观。

**视频**
- 卡片里点一下播放、再点暂停，底部是简洁的控制条。
- 右上角按钮可以全屏播放，退出全屏后接着在卡片里播放。

**翻译**
- 帖子会翻译成系统语言（系统设置 → 通用 → 语言与地区里排在第一位的语言）：优先使用 Apple 设备端翻译，不可用时改用 Google 翻译。本来就是系统语言的帖子不翻译。
- 区分简体和繁体中文：系统是繁体中文时，译文也是繁体。
- 点译文下方的标注，可以在译文和原文之间切换。

**随时切回 X 网页**
- 一键在卡片和 X 原网页之间切换；通知、私信、书签、列表等页面直接使用 X 网页。
- 卡片也可以改用网页绘制（网页卡片模式），和原生卡片二选一。

## 快捷键

| 快捷键 | 作用 |
|---|---|
| ⌘R | 刷新 |
| ⌘L | 在卡片和 X 原网页之间切换 |
| ⌘\ | 显示 / 隐藏侧边栏 |

## 构建与运行

需要 macOS 26 和 Xcode 命令行工具（提供 `swiftc`）。

```sh
./build.sh
open build/XPostGrid.app
```

`build.sh` 直接用 `swiftc` 编译 `Sources/XPostGrid/` 下所有子目录里的源码，生成 `build/XPostGrid.app` 并做本地临时签名，不需要 Xcode 工程。

首次启动后，点击工具栏里的“登录 X”登录自己的账号。

## 项目结构

```
Sources/XPostGrid/
  App/                    应用入口、菜单、快捷键与应用状态
    XPostGridApp.swift
    ReaderModel.swift     应用状态，以及和 X 网页之间的通信
    AppTypes.swift        侧边栏入口、外观、专题等类型
  Views/                  窗口、侧边栏、专题栏与帖子详情
  Feed/                   原生卡片：瀑布流布局、卡片内容、图片与视频
  Web/
    PageScripts.swift     注入 X 网页的脚本与相关工具
  Translation/            Apple 设备端翻译与 Google 翻译
  Debug/                  仅用于调试的网页检查（./build.sh --debug-probe）
Resources/
  Info.plist              应用包信息
  Page/
    timeline.js           注入 X 网页的脚本：读取帖子、组卡片、加载更多
    timeline.css          网页卡片样式
    embedded-content.css  嵌入页面的样式
build.sh                  构建脚本
```

## 工作原理

1. 应用在一个 WebView 里打开 `x.com` 并保持登录状态。
2. 注入的 `timeline.js` 读取 X 时间线上的帖子：作者、正文、图片、视频、链接、引用帖和互动数，把它们整理成卡片数据交给应用。
3. 应用用 SwiftUI 把这些数据画成卡片；滚动到接近底部时通知网页继续向下滚动，让 X 加载下一页。
4. 在卡片上点赞、回复、打开菜单等操作，会转发给隐藏的 X 网页上对应的按钮执行，所以行为和在 X 网页上一致。

## 许可证

[Apache License 2.0](LICENSE)
