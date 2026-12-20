<p align="center"><img src="docs/icon.png" alt="贴屏应用图标" width="96" height="96"></p>
<h1 align="center">贴屏 · Pinboard</h1>
<p align="center">把截图和文字贴在其他窗口上方，随手对照、改字、做清单。</p>
<p align="center"><strong>macOS 14+ · Apple 芯片和 Intel · 中文界面 · v1.0</strong></p>

**[下载 Mac 版（ZIP，约 2.2 MB）](https://github.com/ruancanghui-hub/Pinboard/raw/refs/heads/main/downloads/Pinboard-Mac.zip)**　·　[中文使用指南](docs/guide.md)　·　[快捷键速查](docs/guide.md#全局快捷键速查)　·　[开发与打包](docs/build.md)

## 第一次使用

1. 下载并解压 `Pinboard-Mac.zip`，把「贴屏.app」拖进「应用程序」，双击打开。以后从屏幕顶部菜单栏的便签图标进入。
2. 先试一张文字卡。点「新建空白卡片」，输入 `80+10%` 再按等号，就能看到结果 `88`。把卡片拖到屏幕边缘，再点露出的小边条取回。
3. 想提取图片里的文字，按 **⇧⌥Tab** 框选一段内容。首次截图按系统提示允许屏幕录制并按提示重启应用。也可以从菜单栏选「从文件新建…」导入图片，点 **T** 识别文字，无需录屏权限。

> 安装包采用本地临时签名，未经 Apple 公证。若 macOS 拦截，先核对来源和[文件校验值](downloads/SHA256SUMS)，也可[从源码编译](docs/build.md)。无需关闭系统安全保护。

## 常用操作

| 想做什么 | 操作 |
| --- | --- |
| 截一块区域或整个窗口 | 按 **⌥Tab** 拖动框选。要选整个窗口，先按空格，再点目标窗口。 |
| 边看图边抄文字 | 在图片卡上点 **T** 切到可编辑文字，再点图片按钮查看原图。 |
| 截一张长网页 | 按 **⌃⌥S** 选中正文，缓慢向下滚动，回车完成，⌘S 导出 PNG。 |
| 把卡片带到其他应用 | 按住 ⌥ 拖动图片或卡片顶部到访达，或直接拖出选中的文字。 |
| 找回刚才收起的卡片 | 按 **⌃⌥R** 打开最近项目，⌘F 搜索。重要卡片按 ⌘P 固定保留。 |
| 临时清空桌面 | 按 **⌃⌥H** 隐藏卡片，再按一次恢复。锁定穿透后按 **⌃⌥U** 全部解锁。 |

⌃ 为 Control，⌥ 为 Option，⇧ 为 Shift，⌘ 为 Command。快捷键被占用时会尝试备用组合，以「设置 → 快捷键」为准。

[完整教程](docs/guide.md)还介绍了清单与富文本、滚动拼接纠错、卡片透明度、定时提醒、备忘录同步、备份和误删恢复。

## 数据保存在何处

卡片默认保存在 `~/Pictures/Pinboard/`。文字和条码识别通过本机 Apple Vision 完成。闲置卡片默认 7 天后移入废纸篓，可在「设置 → 通用」更改保留时间。退出贴屏后复制整个文件夹即可备份。

只有主动为某张卡片开启 Apple 备忘录同步才需要自动化权限。默认备忘录账户可能使用 iCloud。应用没有自建云端或账号系统。

## 从源码运行

安装带 macOS SDK 的 Xcode，打开终端执行以下命令。工程使用 Swift Package Manager，无第三方包依赖。

```sh
git clone https://github.com/ruancanghui-hub/Pinboard.git
cd Pinboard
./script/test.sh
./script/build_and_run.sh
```

[构建指南](docs/build.md)列出了版本要求、双架构打包命令、签名校验方法和实测范围。

---

贴屏根据 [Obry 公开演示](https://obry.app/) 独立开发，使用自己的名称、图标与本地存储目录。项目与 Obry 官方无关联，未接入其授权和更新服务。
