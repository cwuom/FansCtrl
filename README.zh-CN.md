<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="MacSteward 图标">
</p>

<h1 align="center">MacSteward</h1>

<p align="center">按场景调节 Mac 风扇，顺带照看内存、进程、端口和本地服务，并提供访达右键菜单。</p>

<p align="center"><a href="README.md">English</a> | 简体中文</p>

MacSteward 用来控制 Apple Silicon 和 Intel Mac 的风扇：图书馆里保持安静，高负载时提前散热。对常年不关机的 Mac，它也会留意慢慢堆起来的东西，比如内存、退出后残留的进程和忘了关的开发服务器。另外还在访达右键菜单里加了一组文件工具。有主窗口（概览、资源、端口与服务、右键助手、档位、设置）和菜单栏面板两个入口。界面用的是原生 SwiftUI，macOS 26 及以上用 Liquid Glass，macOS 15 上换成普通的 Material 材质。

界面有英文和简体中文，默认跟随系统语言。想单独给 MacSteward 换语言，在 App 的“设置 → 通用 → 界面语言”里选，然后点“立即重新打开”。这和“系统设置 → 通用 → 语言与地区 → 应用程序”是同一个设置，改哪边都行。

- 需要 macOS 15 或更高版本。
- 在 MacBook Pro M5（Mac17,2）上实际跑过：可以手动接管风扇，全速档测到 6574 RPM。
- Intel 机型是照着 SMC 规范适配的，有单测，但还没在真机上跑过。

## 档位

转速统一按“最小到最大转速之间的比例”来配，所以同一套档位在不同 Mac 上都能用。

| 档位 | 做法 | 适合 |
| --- | --- | --- |
| 系统默认 | 不干预 | 想要 Apple 原厂行为 |
| 图书馆 | 封顶 0.12（14 寸 M5 上约 2830 RPM）。平时交给系统，系统想转得比这更快时才接管，压在封顶值 | 图书馆、自习室、开会 |
| 安静 | 封顶 0.30 | 宿舍、办公室 |
| 均衡 | 60°C 以上按曲线调速，比系统早一点开始散热 | 日常 |
| 性能 | 50°C 起就提速，减少降频 | 渲染、编译、游戏 |
| 全速 | 满速 | 临时快速降温 |
| 智能 | 看平滑后的 CPU 负载、供电和系统热压力，在图书馆、安静、均衡、性能之间切换。升档等 8 秒，降档等 45 秒 | 懒得手动切 |

智能档有个“静音优先”开关，打开后只在图书馆和安静两档之间切，适合需要长时间保持安静的时候。

为什么用封顶，不自己写一条低速曲线？在 M5 MacBook Pro 上测过，CPU 到 90°C 时系统也只跑 2500 RPM 左右，自己调的“静音曲线”很难比这更安静。封顶的好处是图书馆和安静档不会比系统默认更吵。

代价是持续重负载时芯片会更热，可能比系统默认早一点开始轻微降频。热压力到 `serious`（马上要明显降频）或温度超过安全阀时，封顶会放开，所以不会一直处在严重降频状态。

### 强力压制

风扇突然变吵的时候用，比如在图书馆里开始编译。开启后风扇马上降到本机最低转速（不会停转），60 秒后自动交还，这段时间用来关掉占 CPU 的程序。

- 开启前会提示：噪音会降低 60 秒，请马上关闭高负载软件。
- 压制期间温度持续在 103°C（Intel 95°C）以上会提前结束，交还系统。紧急满速保护的优先级更高。
- 结束后有冷却期，时长是实际压制时间的 2 倍，最多 120 秒，避免连着压制让芯片一直处在高温。
- 睡眠前会自动结束。

```bash
steward suppress       # 开启
steward suppress off   # 提前结束
```

## 资源与端口

给长时间不关机的 Mac 用。

- “资源”页检查内存压力、交换、磁盘剩余和连续运行天数，找出后台一直占 CPU、内存持续增长、没有窗口却占着内存、主程序退出后还残留的进程。辅助进程归到所属 App 下面。
- 每组进程都有大类（开发、服务、日常、工具、系统、其他）和具体用途，比如集成开发环境、开发服务器、数据库、浏览器。从终端或 IDE 里启动的都算开发。列表上方的条形图显示各类占了多少内存，点某一类就只看这一类。
- “端口与服务”页列出所有在监听的 TCP 和 UDP 端口，显示进程、PID、用途、运行时长，以及谁能访问：仅本机、指定网卡，还是同一网络下的所有设备。
- 本机 Web 服务的识别方式是向每个本地 TCP 端口发一次 `GET /`，读取状态码、页面标题和服务器类型。能认出常见的开发服务器（Vite、Next.js、Django、Flask、Jupyter、Ollama 等），并显示它所在的项目目录。Redis、PostgreSQL 这类不走 HTTP 的端口不会发送。探测不走系统代理、不跟随跳转、不带 Cookie，也可以关掉。
- 端口查询：输入端口号，看是谁在占用；被占用时给出附近的空闲端口。
- 运行超过一天的开发服务会标出来，这类服务经常是忘了关。

当前用户的进程还能看到命令行和工作目录，可以直接结束；结束前会核对 PID 是否还是原来那个进程。root 和其他用户的进程来自 `netstat`，只显示名称和 PID。

## 右键助手

MacSteward 带一个访达扩展（Finder Sync），在访达和桌面的右键菜单里加入一组功能。在 App 的“右键助手”页面打开开关即可：它用 `pluginkit` 注册并启用扩展，等访达确实加载了扩展才显示“已启用”；访达没有加载时会提示重新启动访达。也可以在“系统设置 → 通用 → 登录项与扩展”里打开。菜单图标用和系统菜单一致的单色 SF Symbol，“打开方式”显示 App 自己的图标。

包含这些功能：

- 新建文件：文本、Markdown、Word、Excel、PowerPoint、WPS、Pages、Numbers、Keynote、HTML、JSON、Python、Shell 脚本、PSD、AI 等。Office 文档是真正的空白文档，不是改了后缀的空文件。Pages、Numbers、Keynote 文档由对应的 App 生成，所以只在装了这些 App 时出现。任何文件都可以添加为模板。
- 在终端、iTerm2、Ghostty、Warp、VS Code、Cursor、Zed、Xcode、Sublime Text 和 JetBrains 系列 IDE 中打开。只显示已安装的 App，也可以添加任意 App。终端和 iTerm2 可以选新窗口或新标签页。
- 拷贝到 / 移动到指定文件夹、常用目录、剪切后“移到这里”。重名时自动改成“名称 2”，不会覆盖。
- 工具：文件信息（含 MD5/SHA-1/SHA-256）、拷贝路径或名称、用文件名新建文件夹、解散文件夹、在桌面创建替身、隔空投送、打印、设为桌面墙纸、贴图到屏幕、截图到当前文件夹、隐藏或取消隐藏、显示或隐藏扩展名和隐藏文件、锁定和解锁、授予写入权限、修复乱码文件名、立即删除（默认先确认）。
- 图片：转为 JPEG、PNG、HEIC、WebP、ICNS，或生成 Mac `.iconset` 和 iOS `AppIcon.appiconset`。结果放在原图旁边。
- 压缩：压缩为 ZIP 或 7z，解压 zip、7z、rar、tar、gz、bz2、xz。生成的 zip 带 UTF-8 文件名标记，中文文件名在 Windows 上不会乱码；解压 Windows 打的 zip 时会自动修复乱码文件名。
- 文件夹图标：给系统文件夹着色并压印符号，或者用自己的图片。
- 磁盘占用：统计文件夹里每一项的大小，可以逐层点进去。

默认菜单很短：空白处只有“新建文件”“在 App 中打开”“更多操作”，选中文件时是“在 App 中打开”“更多操作”“移动到”。只对特定文件出现的项目会直接放在第一层，比如选中图片时的图片转换、选中压缩包时的解压、选中文件夹时的解散文件夹。所有项目都可以开关、改名和排序，设置页有菜单的实时预览。

访达不会在 iCloud 云盘、OneDrive 等文件提供程序目录里显示扩展菜单。在这些地方可以打开“鼠标中键点击”或“按住修饰键再右键”，两者都作用于访达当前选中的项目。修饰键右键需要辅助功能权限，用来拦下访达自己的菜单。

实现方式：扩展运行在 App 沙盒里，只负责生成菜单。点击菜单项后，它通过 Mach 消息端口把动作和选中路径发给 MacSteward 主程序，由主程序执行。扩展的 entitlements 只允许它查找这一个端口名，其他沙盒 App 做不到，所以无法冒充扩展发送动作。主程序没在运行时扩展会先把它启动再重试。设置通过分布式通知发给扩展，保存在 `~/Library/Application Support/MacSteward/FinderMenu.json`。更新版本后主程序会让访达重新加载一次扩展，避免继续运行旧版本。

关于 WebP：ImageIO 能读 WebP 但不能写。装了 `cwebp` 或 ImageMagick 时用它们生成有损 WebP；否则用内置编码器生成无损 WebP，6016×6016 的照片大约 3 秒，体积比 PNG 小。

## 安全机制

- 只有守护进程会写 SMC。本地 socket 只接受 `status`、`setProfile`、`setQuietFirst` 三个命令，不提供任意 SMC 读写。每个连接都用 `getpeereid` 校验，只放行 root 和当前坐在屏幕前登录的用户。
- 转速始终限制在 [最小, 最大] 之间，类型或长度对不上的写入直接拒绝。
- 切到手动模式后会回读确认，固件没接受就报错。如果系统连续 3 次把风扇抢回自动，就认为这台机器不支持，不再接管。
- 紧急满速：温度到 108°C（Intel 99°C）或热压力 `critical` 时满速，降到 100°C（Intel 90°C）才恢复。
- 静音档安全阀：温度到 103°C（Intel 95°C）或热压力 `serious` 时放开封顶，交还系统，回差 6°C。
- 读不到可信的温度时，马上交还系统。
- 睡眠前、守护进程退出（SIGTERM/SIGINT/SIGHUP）和卸载时都会恢复系统自动控制。守护进程崩溃后由 launchd 拉起，启动后做的第一件事也是恢复自动。
- 无风扇机型（MacBook Air）会被识别为不支持，不做任何写入。

## 资源占用

- 守护进程 RSS 约 8 MB，CPU 几乎不占：实测跑几十秒累计 0.02–0.04 秒 CPU 时间。
- 系统默认档不跑定时器，状态用到时才读。其他档每 2 秒采样一次，温度 key 的元信息有缓存，每次采样只有一次 IOKit 调用。
- App 只在主窗口或菜单栏面板可见时轮询，都收起来以后就不再唤醒。

## 安装

在 Releases 下载 `MacSteward-x.y.z.dmg`，把 MacSteward 拖进“应用程序”再打开。第一次打开会提示安装后台服务，点了之后系统会要管理员密码。

App 是 ad-hoc 签名，没有经过 Apple 公证。第一次打开如果被 Gatekeeper 拦下，去“系统设置 → 隐私与安全性”里点“仍要打开”。

也可以手动装后台服务：

```bash
sudo build/MacSteward.app/Contents/Resources/install.sh
```

会装这几个文件：`/Library/PrivilegedHelperTools/com.macsteward.daemon`、`/Library/LaunchDaemons/com.macsteward.daemon.plist`、`/usr/local/bin/steward`。卸载：

```bash
sudo build/MacSteward.app/Contents/Resources/uninstall.sh
```

关掉主窗口后 MacSteward 会留在菜单栏，Dock 图标也一起隐藏。风扇由后台服务控制，跟 App 开没开着没关系。

### 从 FansCtrl 升级

MacSteward 在 1.4.0 及以前叫 FansCtrl。改名后 App 的 bundle ID 变了，后台服务的 label、socket 和配置路径也都换了，新旧两边互相连不上。

1. 装好 MacSteward 后打开，它会发现旧服务并提示替换。替换时会停掉 `com.fansctrl.daemon`（退出前会把风扇交还系统），把档位设置搬过来，再删掉旧的 helper、`/usr/local/bin/fanctl` 和旧日志。
2. 界面语言等 App 设置会在第一次打开时搬过来。语言要重新打开 App 后才生效。
3. 把“应用程序”里的 `FansCtrl.app` 删掉。之前开了“登录时打开”的话，在 MacSteward 里再开一次。

## 命令行

```bash
steward status           # 当前状态
steward set library      # system | library | quiet | balanced | performance | max | smart
steward quiet-first on   # 智能档静音优先
steward watch            # 每 2 秒刷新
steward probe            # 只读检测本机风扇和传感器，不需要守护进程
```

想确认本机固件接不接受手动转速，先 `steward set system` 或者卸载服务，免得两边同时写 SMC，然后：

```bash
sudo steward selftest
```

## 从源码构建

需要 Xcode 26 或更高版本（Liquid Glass 的 API 在 macOS 26 SDK 里）。

```bash
swift test
```

```bash
./scripts/build-app.sh
```

```bash
./scripts/build-dmg.sh
```

产物在 `build/`。图标是 `scripts/make-icon.swift` 用 CoreGraphics 画的，没用 SF Symbols，因为它的许可不允许用在 App 图标上。生成好的图标已经提交在 `Support/AppIcon.icns`，改了脚本以后这样重新生成：

```bash
swift scripts/make-icon.swift build/icon && iconutil -c icns build/icon/AppIcon.iconset -o Support/AppIcon.icns
```

DMG 窗口的背景（安装提示、箭头、首次打开被拦截时的处理办法）由 `scripts/make-dmg-background.swift` 绘制，带 1x 和 2x 两种分辨率，提交在 `Support/dmg-background.tiff`。`build-dmg.sh` 通过访达排布窗口，第一次运行需要允许它控制访达。如果系统设置里“打开文稿时首选标签页”选的是“始终”，访达会把 DMG 作为标签页打开，不会用 DMG 里设定的窗口大小。重新生成背景：

```bash
swift scripts/make-dmg-background.swift Support/dmg-background.tiff
```

签名：默认是 ad-hoc 签名。对 ad-hoc 签名的 App，macOS 按代码哈希记录辅助功能、完全磁盘访问和自动化授权，而每次构建哈希都会变，所以每次升级都会被当成新 App，需要重新授权（系统设置里旧的那条仍显示为打开，但已经不生效；App 里的“授权…”按钮会先把它清掉）。想让授权在升级后保留，先创建一次自签名证书，`build-app.sh` 会自动使用；也可以用 `MACSTEWARD_SIGN_IDENTITY` 指定别的签名身份。发布的版本必须一直用同一张证书签名，记得备份。它不会去掉 Gatekeeper 的首次打开提示，那需要付费的 Developer ID。

```bash
./scripts/make-signing-identity.sh
```

不写 SMC、不用 root 的调试方式（socket 路径要短于 104 字节）：

```bash
.build/debug/stewardd --dry-run --socket .build/dev.sock --config .build/dev-config.json
```

```bash
MACSTEWARD_SOCKET=.build/dev.sock .build/debug/steward status
```

dry-run 输出里，“下发”列是守护进程打算写入的转速，“SMC目标”是系统当前实际用的目标转速。

### 目录结构

```
Sources/CSMC           AppleSMC 用户态客户端（C，保证 80 字节结构布局）
Sources/FanCore        SMC 编解码、机型探测、档位策略、控制器、智能选档、IPC 协议，
                       进程分析与分类、端口扫描、Web 服务探测
Sources/stewardd       root 守护进程：控制循环、socket 服务、睡眠和信号处理
Sources/steward        命令行工具
Sources/FinderKit      右键助手的设置、菜单生成和 IPC 消息，App 和访达扩展共用
Sources/FinderTools    在 App 里执行的文件工具：模板、图片转换、WebP 编码器、zip 写入、
                       压缩解压、乱码修复、磁盘扫描
Sources/MacStewardFinder  访达扩展，由 build-app.sh 打包成 MacStewardFinder.appex
Sources/MacStewardApp  主窗口和菜单栏面板（SwiftUI、Swift Charts、Liquid Glass）
Support/               Info.plist、扩展的 plist 和 entitlements、App 图标、安装/卸载脚本
scripts/               构建 App 和 DMG、生成图标
```

### 机型适配

- Apple Silicon：模式 key 是 `F0md`（或 `F0Md`）。温度取 `Tp*`/`Te*`（CPU）和 `Tg*`（GPU）里有效读数的最大值。如果有 `Ftst` 解锁 key，接管前先写 1，恢复时清零。
- Intel：新机型用 `F0Md`，老机型用 `FS! ` 位掩码。温度来自 `TC0P`/`TC0D`/`TCxC`、`TG0P` 等 key，转速是 `fpe2` 定点数。

## 免责声明

MacSteward 直接通过 SMC 控制风扇。虽然做了几层保护（转速限幅、过热放开封顶、紧急满速、出错时交还系统），改动散热行为还是有风险，请自己权衡后再用。

## 许可证

[MIT](LICENSE)
