# 页间 · PageSpace

一款在 Mac 和 iPad 上编排写真集的本地应用。先用原片安排整本书的节奏，再把同名精修图放入指定文件夹。页间会更新引用，同一张照片在不同页上的取景各自保留。

![用生成的山景示例在页间编辑双页样书](Docs/Workspace.png)

**1.7.0** · macOS 14+ · iPadOS 17+ · Swift 6、SwiftUI、AppKit、UIKit、Core Graphics、ImageIO

## 排一本样书

1. 新建样书，连接原片目录。支持 HEIC、JPEG、PNG 和 TIFF。可按文件名搜索，筛选未使用、已用未精修或需要处理的照片。
2. 双击缩略图添加，或拖到纸面上。封面、封底各占一个单页，内页按跨页排列。用整书总览调整顺序。
3. 拖动圆形手柄缩放整个图框和照片。双击照片进入裁切，拖白色边缘改变取景范围。开本、出血线、安全区、中缝、网格和吸附都可调整。
4. 连接精修目录。例如将原片 `Forest.HEIC` 的成图导出为 `Forest.jpg`。如果比例变化，先逐框复查。遇到重名时，可在照片菜单指定版本。
5. 选中照片查看有效 DPI。拖动图框手柄或在框内放大时，检查器会实时更新读数，显示还能放大多少。点击顶部的 DPI 读数，或在 Mac 按 ⇧⌘I，查看全书中清晰度余量最小的照片。
6. 进入翻阅模式检查留白，最后导出样书 PDF。导出采用成品尺寸，封面和封底各一页，每个内跨页合成一页。**出血线和辅助线仅在编辑时显示，PDF 不含印刷出血。**

默认按 **300 DPI** 检查源图。目标值只影响提醒，样书 PDF 仍按最高约 300 DPI 输出。DPI 可以提示放大后像素是否够用，无法判断照片本身的对焦或噪点。

[操作指南](Docs/Guide.md) 介绍 DPI 计算示例、手势、快捷键、重新链接和工程分享。

## 构建 Mac 版

使用装有 macOS 26 SDK 或更新 SDK 的完整 Xcode。项目没有第三方 Swift 包依赖。

```sh
./build.sh
```

脚本会在本机缓存目录生成并校验 `页间.app`，最后一行输出应用路径。也可以运行 `./build.sh ./build`，或者在 Xcode 里打开 `Package.swift` 进行调试。脚本采用本机 ad hoc 签名，未做 Developer ID 公证。

## 构建 iPad 版

仓库已包含 `YejianPad.xcodeproj` 和共享方案。使用装有 iOS 26 SDK 或更新 SDK 的 Xcode 打开即可。仅检查设备版编译时，运行以下命令，无需开发团队或连接 iPad。

```sh
./iPad安装与续签.command --check
```

安装到自己的设备前，在仓库根目录创建被 Git 忽略的 `Local.xcconfig`，将示例值替换为自己的团队 ID 和唯一的应用标识符。开发证书和描述文件由 Xcode 管理。

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
PRODUCT_BUNDLE_IDENTIFIER = com.example.yourproject.pagespace
```

连接并解锁已配对的 iPad，在 Xcode 中运行，或使用以下脚本。签名构建允许 Xcode 更新开发描述文件并注册选定的开发设备。更新已有安装前请备份工程，并沿用原开发团队和应用标识符。

```sh
# 构建并检查开发签名，不安装
./iPad安装与续签.command --build-only

# 构建、签名并安装到所连接的设备
./iPad安装与续签.command
```

也可给脚本传入环境变量 `PAGESPACE_TEAM_ID` 和 `PAGESPACE_PAD_BUNDLE_ID`。Mac 版支持在本地配置或环境中指定 `PAGESPACE_MAC_BUNDLE_ID`。修改 iPad 源文件列表时，在 `project.yml` 中维护并用 `xcodegen generate` 重新生成工程。普通构建无需安装 XcodeGen。

## 测试和示例

```sh
# 只运行 SwiftPM 单元测试
swift test

# 在已登录桌面的 Mac 上运行单元测试、应用内回归检查并生成示例
./verify.sh
```

验证会在新的临时目录生成四张图、`Sample.photobook` 和样书 PDF。可以在 Mac 版中打开该工程体验排版。生成素材全部来自 [SampleBook.swift](Sources/PageSpace/SampleBook.swift)，无需个人图库。调试版 iPad 可用启动参数 `--verify-layout` 载入同一套临时样书。控制台会输出测试目录。横屏、竖屏和窄屏布局截图、缩放检查结果及 PDF 会写到该目录，遇到空白截图时会报告失败。

测试覆盖有效 DPI、样书取样上限、图框缩放和裁切、网格与吸附、画布缩放、缩略图缓存、换图和复查、撤销与重做、保存冲突、断链、工程移植、PDF 尺寸，以及深浅外观下的 PDF 渲染一致性。

## 数据与隐私

- 应用直接读取所连接的照片，源文件留在原位置。选择 iCloud 云盘时，系统可能下载尚未缓存的素材。
- 完整的 `.photobook` 是 JSON 工程，可包含本机绝对路径、目录中的其他文件名和文件属性。分享前请检查其中的信息。
- “导出无路径工程副本”会移除目录路径、未用素材记录、文件大小、时间戳和文件系统编号。**已用照片的文件名仍会保留**，用于重新链接。副本不包含照片像素。
- 两种工程都不能代替原片备份。公开提交前请检查暂存区，避免提交本地签名配置、样书、照片、设备清单和构建日志。

## 源码导航

| 位置 | 职责 |
| --- | --- |
| [Layout.swift](Sources/PageSpace/Layout.swift)、[Crop.swift](Sources/PageSpace/Crop.swift)、[Resize.swift](Sources/PageSpace/Resize.swift) | 毫米坐标、工程格式、图框和取景 |
| [Studio.swift](Sources/PageSpace/Studio.swift)、[Actions.swift](Sources/PageSpace/Actions.swift) | 目录更新、编辑历史、保存和导出流程 |
| [Photos.swift](Sources/PageSpace/Photos.swift)、[PhotoLook.swift](Sources/PageSpace/PhotoLook.swift) | 版本匹配、解码、缩略图与大图预览 |
| [Board.swift](Sources/PageSpace/Board.swift)、[Workbench.swift](Sources/PageSpace/Workbench.swift) | 画布、拖放和自适应工作区 |
| [PrintDPI.swift](Sources/PageSpace/PrintDPI.swift)、[DPIViews.swift](Sources/PageSpace/DPIViews.swift) | 纸面有效像素密度、逐框检查和缩放建议 |
| [Print.swift](Sources/PageSpace/Print.swift) | 导出前检查与样书 PDF 渲染 |
| [iPad](iPad) · [Tools](Tools) · [Tests](Tests) | 平板手势和文件管理、打包工具、单元测试 |
