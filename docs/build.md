# 构建、测试与打包

[项目首页](../README.md) · [使用指南](guide.md) · [已打包的 Mac 版](../downloads/Pinboard-Mac.zip?raw=true)

## 开发环境

在 macOS 14 或更高版本上使用包含 macOS SDK 的 Xcode 和 Swift 5.9 或更新的工具链。项目使用 Swift Package Manager。用 Xcode 打开根目录的 `Package.swift` 可浏览和修改源码。使用脚本运行可把图标、Info.plist 和签名一起装配进应用包。

```sh
git clone https://github.com/ruancanghui-hub/Pinboard.git
cd Pinboard
xcrun --show-sdk-path --sdk macosx
swift --version
./script/test.sh
./script/build_and_run.sh
```

如果解压源码后脚本没有执行权限，先在项目目录执行 `chmod +x script/test.sh script/build_and_run.sh`。运行后从屏幕顶部的便签图标打开菜单。首次使用截图和备忘录同步时分别授权，重签名后系统可能需要重新确认。

## 构建脚本

在项目根目录执行 `./script/build_and_run.sh` 并附加以下任意一个参数。

| 参数 | 作用 |
| --- | --- |
| `--build` | 只构建本机调试版，输出到 `dist/贴屏.app`。 |
| `--verify` | 构建并启动，检查进程是否存在。 |
| `--smoke` | 在独立临时卡片目录自检。用合成样本检查图文切换、中文和英文长图、条码、历史、四边停靠和锁定，不读取真实桌面或备忘录。 |
| `--release` | 构建并运行当前架构的优化版本。 |
| `--package` | 分别编译 arm64 和 x86_64，合并为通用二进制文件，签名和校验后生成 ZIP。 |

`swift script/Brand.swift` 可重新生成图标。默认使用本地临时签名。如已配置签名身份，可通过环境变量 `PINBOARD_IDENTITY` 指定。脚本不会代为提交 Apple 公证。

## 检查下载包

从仓库根目录执行以下命令，确认下载包与提交的校验值一致，解压后能通过签名完整性检查，且包含两种架构。

```sh
(cd downloads && shasum -a 256 -c SHA256SUMS)
check_dir="$(mktemp -d)"
ditto -x -k downloads/Pinboard-Mac.zip "$check_dir"
codesign --verify --deep --strict --verbose=2 "$check_dir/贴屏.app"
lipo -archs "$check_dir/贴屏.app/Contents/MacOS/Pinboard"
```

若只下载了 ZIP，在其所在目录执行 `shasum -a 256 Pinboard-Mac.zip`，把结果与 [SHA256SUMS](../downloads/SHA256SUMS) 对照。校验值用于检查文件是否一致，无法替代开发者身份验证或 Apple 公证。

## 发布新构建

先提交并测试源代码。以下命令会更新本地下载目录中的 ZIP 和校验清单。核对版本与 README 后再一起提交。

```sh
./script/test.sh
./script/build_and_run.sh --smoke
./script/build_and_run.sh --package
cp dist/Pinboard-Mac.zip downloads/Pinboard-Mac.zip
(cd downloads && shasum -a 256 Pinboard-Mac.zip > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
```

## 1.0 验证范围

在 Apple Silicon Mac 的 macOS 26 环境完成桌面自检和多项手动交互。命令行 43 项测试中 41 项通过，2 项 Vision 硬件测试因命令行进程无法创建 IOSurface 跳过。打包应用中另行用真实 Vision 引擎验证了相同的跨分块中英文长图及二维码启用、关闭场景。滚动拼接和双屏坐标用合成像素测试验证。同步用模拟备忘录数据测试。

没有代用户开启录屏或自动化权限。真实桌面截图、真实 Apple 备忘录读写、触控板硬件手势和向第三方应用拖放仍需在授权环境实测。Intel 只做了构建与二进制验证。界面基于可见演示重建，未做原版逐像素比对。
