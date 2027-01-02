<div align="center">

<img src="assets/logo/cropen.svg" width="120" alt="">

# Cropen

**截得准，遮得住，分享更放心。**

[下载](#安装) · [快捷键](#快捷键) · [赞助](https://github.com/sponsors/dbarobin) · [捐赠](https://ko-fi.com/robinwen) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/screenshots/editor-zh-dark.png">
  <img src="assets/screenshots/editor-zh-light.png" width="820" alt="Cropen 编辑器：邮箱、手机号和密钥已自动涂黑，并添加了箭头、方框和渐变背景">
</picture>

</div>

Cropen 是一款 Mac 截图与录屏工具：截下画面，自动找出并遮住隐私内容，再标出你想强调的地方；也能录制屏幕，导出视频或 GIF。免费、开源、纯原生，所有内容只留在你的 Mac 上。

## 功能一览

| | |
|---|---|
| **截图** | 区域、窗口、全屏、滚动长图、定时、重复上次选区。选取时画面冻结，配有放大镜，可逐像素微调。 |
| **录屏** | 录制任意区域、窗口所在区域或全屏，存为 MP4 或 GIF。可录系统声音、麦克风和摄像头，显示点按与按键，支持暂停，录完即可裁剪。 |
| **打码** | 马赛克、模糊、涂黑。按 <kbd>R</kbd> 自动找出邮箱、手机号、API 密钥、IP 地址和银行卡号，一次全部遮住。 |
| **标注** | 箭头、直线、形状、文字、步骤序号、高亮笔、画笔、聚光灯、标尺和取色器，随时可以再改。 |
| **美化** | 渐变、纯色或壁纸背景，可调边距、圆角和阴影，并存为预设。 |
| **悬浮缩略图** | 截图或录屏后停在屏幕一角，可以复制、保存，或直接拖进其他应用。 |
| **贴图** | 把图片固定在所有窗口上方。滚轮缩放，按住 <kbd>⌥</kbd> 滚动可调透明度。 |
| **识别** | 复制屏幕上的中英文文字，打开二维码链接。 |
| **历史** | 找回之前的截图和录屏继续编辑，保留多久由你决定。 |

## 安装

需要 macOS 14 或更高版本，支持 Apple 芯片和 Intel。从[最新版本](https://github.com/dbarobin/cropen/releases/latest)下载 `Cropen-x.y.z.dmg`，或使用 Homebrew：

```sh
brew tap dbarobin/cropen https://github.com/dbarobin/cropen
brew install --cask dbarobin/cropen/cropen
```

**首次打开**：Cropen 还没有使用付费的开发者证书签名，系统可能会拦截一次。打开「系统设置 → 隐私与安全性」，点击**仍要打开**。

**菜单栏里找不到图标？** 可能被 macOS 或菜单栏整理工具隐藏了。再次打开 Cropen 即可进入设置，快捷键不受影响。

## 权限

| 权限 | 用途 |
|---|---|
| 屏幕录制 | 截图和录屏都需要，首次使用时系统会询问。 |
| 辅助功能 | 用于自动滚动，以及在录屏中显示按键。不授权也可以手动滚动截长图。 |
| 麦克风、摄像头 | 仅在录屏中打开它们时需要。 |

在 Cropen 拥有开发者证书之前，macOS 会把每次更新都视为新应用，更新后可能会出现系统设置里已打开、Cropen 却显示**未授权**的情况。在 Cropen 的偏好设置中点**去授权…**，它会清除失效的旧记录，并重新向 macOS 申请。

## 快捷键

以下快捷键都可以在「偏好设置 → 快捷键」中更改。

| 全局 | |
|---|---|
| <kbd>⌃⇧1</kbd> | 全能截图 |
| <kbd>⌃⇧2</kbd> | 识别文字与二维码 |
| <kbd>⌃⇧3</kbd> | 全屏截图 |
| <kbd>⌃⇧4</kbd> | 区域截图 |
| <kbd>⌃⇧5</kbd> | 窗口截图 |
| <kbd>⌃⇧6</kbd> | 滚动截图 |
| <kbd>⌃⇧7</kbd> | 开始或停止录屏 |
| <kbd>⌃⇧V</kbd> | 编辑剪贴板中的图片 |
| <kbd>⌃⇧H</kbd> | 历史记录 |

| 选取时 | |
|---|---|
| <kbd>空格</kbd> | 切换区域和窗口；拖动时按住可移动选区 |
| <kbd>⇧</kbd> | 锁定比例 |
| 方向键 | 移动 1 像素，加按 <kbd>⇧</kbd> 移动 10 像素 |
| <kbd>Z</kbd> | 放大镜 |
| <kbd>⌥</kbd> 点按 | 截取窗口时去掉阴影 |

| 编辑器中 | |
|---|---|
| <kbd>M</kbd> <kbd>B</kbd> <kbd>K</kbd> | 马赛克、模糊、涂黑 |
| <kbd>R</kbd> | 智能打码 |
| <kbd>V</kbd> <kbd>C</kbd> | 选择、裁剪 |
| <kbd>A</kbd> <kbd>L</kbd> <kbd>U</kbd> <kbd>O</kbd> | 箭头、直线、矩形、椭圆 |
| <kbd>T</kbd> <kbd>N</kbd> <kbd>H</kbd> <kbd>P</kbd> <kbd>S</kbd> | 文字、步骤、高亮笔、画笔、聚光灯 |
| <kbd>G</kbd> <kbd>I</kbd> | 标尺、取色器 |

| 视频编辑器中 | |
|---|---|
| <kbd>空格</kbd> | 播放、暂停 |
| <kbd>I</kbd> <kbd>O</kbd> | 设为起点、终点 |
| <kbd>←</kbd> <kbd>→</kbd> | 移动一帧，加按 <kbd>⇧</kbd> 移动一秒 |

更习惯 <kbd>⌘⇧3</kbd> 和 <kbd>⌘⇧4</kbd>？先在 macOS 的键盘设置中关闭它们，再到 Cropen 里录制即可。

## 隐私

文字识别在本机完成。Cropen 没有账号，没有追踪，唯一的网络请求是你点击**检查更新**时发出的。

- **遮住的内容不会随图片流出**：复制、保存和拖出的都是合成后的图片，下面没有隐藏的原图。
- **密钥请用涂黑**：模糊或马赛克后的文字有时能被猜出来，所以智能打码默认涂黑。
- **分享前请检查一遍**：智能打码可能会有遗漏。
- **历史记录保留原图**，方便继续编辑。如果不希望保留，可以打开「仅保留打码后的图片」。

## 使用须知

- 智能打码只处理图片，不会遮住录屏里的内容。裁掉的片段不会留在导出的文件里。
- 录制窗口时，录的是窗口当时所在的区域：不会跟随窗口移动，挡在前面的内容也会被录进去。
- Cropen 自己的控制条、压暗层和缩略图不会被录进画面。
- 很小的文字可能认错个别字符，使用识别出的密钥或编号前请核对。
- **测试范围**：在 Apple 芯片的 macOS 27.3 上测试过。更早的系统和 Intel Mac 至多只有自动化测试，欢迎[反馈问题](https://github.com/dbarobin/cropen/issues)。

## 参与贡献

遇到问题或有建议？欢迎[提交 issue](https://github.com/dbarobin/cropen/issues)。想自己构建，请看 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 支持

Cropen 完全免费开源。如果它帮到了你，欢迎[在 GitHub 上赞助我](https://github.com/sponsors/dbarobin)，或[在 Ko-fi 请我喝杯咖啡](https://ko-fi.com/robinwen)。

## 许可协议

[MIT](LICENSE)。Cropen 受 [Shottr](https://shottr.cc) 和 [CleanShot X](https://cleanshot.com) 启发，与它们没有关联。
