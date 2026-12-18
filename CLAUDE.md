# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

> **语言约定：** 所有回复统一使用中文。

## 每次更新必查：版本号与本地更新日志

每次更新 iOS 应用时，提交或交付前逐项检查：

1. 对照本次改动和上一版日志，检查 `project.yml` 中的 `CFBundleShortVersionString` 与 `CFBundleVersion`。发布新版本时同步递增版本号和构建号。
2. 在 `App/changelog.json` 顶部记录当前版本的 `versionName`、`versionCode`、日期和用户可见的变化。按 `add`、`improve`、`fix` 分类。同一版本继续修改时补充已有条目，保留历史记录。
3. 修改版本后运行 `bash Scripts/generate-xcodeproj.sh`，核对生成的 `App/Info.plist` 与工程配置、日志首条的版本号和构建号一致。
4. 每次运行 `CONFIGURATION=Release python3 Scripts/validate-changelog.py`，修复校验错误后再交付。Debug 构建只会对日志错误发出警告。
5. 版本提交沿用 `[版本号][构建号]中文更新摘要` 格式，例如 `[2.0.23][20023]统一个人页面与弹框样式，优化输入体验`。提交前核对两个编号与本地更新日志一致。

## 构建与运行

### 生成 Xcode 工程

`ios-chat-pro.xcodeproj` 由 XcodeGen 从 `project.yml` 生成，不要手工编辑 `.xcodeproj`：

```bash
bash Scripts/generate-xcodeproj.sh
```

首次运行会自动下载 xcodegen 二进制到 `.tools/`。

### 编译 App

```bash
xcodebuild -project ios-chat-pro.xcodeproj -scheme App -destination 'platform=iOS Simulator,name=iPhone 15' build
```

本机只装了 iOS 17.2 runtime（最高到 iPhone 15）。写一个不存在的机型（如 `iPhone 16`）
不会报错，`xcodebuild` 会静默回退去构建真机 SDK（产物落在 `Debug-iphoneos`），
看着「编译通过」但根本没验证模拟器切片。改机型前先 `xcrun simctl list devices available` 确认。

### 运行 SPM 单元测试

```bash
# 全部测试
swift test

# 单个模块
swift test --filter IMStorageTests
swift test --filter IMClientTests

# 单个测试用例
swift test --filter IMStorageTests/MessageStoreTests/testXxx
```

### 重新生成 Protobuf 代码

`.proto` 文件改动后：

```bash
bash Scripts/generate-proto.sh
```

输出写入 `Sources/IMProto/Generated/`，结果需要提交。  
**不要** 使用系统 `protoc`（版本钉死在 2.5.0 供兄弟项目使用，与本插件不兼容）。

### 真机部署（命令行兜底，不依赖 Xcode UI）

测试机：iPhone 14 Pro，UDID `00008120-001945391147401E`，bundleID `cn.comsince.fschat`。本机 2017 Intel MacBook Pro（macOS 13.7 到顶）+ Xcode 15.2。

#### 当前做法：pymobiledevice3 装 ipa（测试机 iOS 27 起）

2026-10 测试机升到 iOS 27.0.1 后，`devicectl device install` 报 `Failed to acquire assertion (com.apple.dt.CoreDeviceError error 3.)`。
根因是 Xcode 15.2 的开发者磁盘镜像（DDI）挂不上 iOS 27：`devicectl device info ddiServices` 报
`kAMDMobileImageMounterImageMountFailed: Could not support development`，设备 `ddiServicesAvailable: false`。
macOS 13.7 升不了新 Xcode，所以 **devicectl / Xcode 运行 / 断点调试都不可用**。
只装 App 不需要 DDI，改用 pymobiledevice3 走 installation_proxy（原理同 Apple Configurator）：

```bash
# 1. 工具（装在 .tools/，已 gitignore；weekly-reinstall.sh 缺失时会自动装）
python3 -m venv .tools/pymobiledevice3
env -u all_proxy .tools/pymobiledevice3/bin/pip install --prefer-binary --only-binary=cryptography pymobiledevice3

# 2. 编译（同下方第 2 步），再把 App.app 打成 ipa
mkdir -p /tmp/ipa/Payload && cp -R <DerivedData>/Build/Products/Debug-iphoneos/App.app /tmp/ipa/Payload/
(cd /tmp/ipa && zip -qry App.ipa Payload)

# 3. 安装并确认版本（--native 借 macOS 的 CoreDevice 隧道，有线/无线都行，无需 root；插线时也可去掉走 usbmuxd）
.tools/pymobiledevice3/bin/pymobiledevice3 apps install --native --udid 00008120-001945391147401E /tmp/ipa/App.ipa
.tools/pymobiledevice3/bin/pymobiledevice3 apps query cn.comsince.fschat
```

踩过的坑：

| 现象 | 根因 | 修法 |
|---|---|---|
| pip 报 `Using SOCKS proxy, but the 'socksio' package is not installed` | 环境里有 `all_proxy=socks5://…` | 命令前加 `env -u all_proxy` |
| pip 卡住不动、CPU 0% | `cryptography` 在 Intel Mac 上没有最新 wheel，回退源码编译，经代理下载 Rust 时连接被断 | `--only-binary=cryptography` |
| `brew install ideviceinstaller` 报 `undefined method 'cellar'` | 本机 Homebrew 太旧 | 不用 brew，用上面的 pymobiledevice3 |
| `Device is not connected`，`pymobiledevice3 usbmux list` 为 `[]`，但 `system_profiler SPUSBDataType` 能看到 iPhone | 系统 usbmuxd 状态卡死 | `osascript -e 'do shell script "kill <usbmuxd 的 pid>" with administrator privileges'` 弹框杀掉，launchd 自动拉起（`launchctl kickstart` 被 SIP 拒） |
| 无线 `--mobdev2` 能发现、能过配对，但开任何服务都报 `Connection was terminated abruptly`；无线时 `usbmux list` 为 `[]` | iOS 17+ 无线下旧 lockdown 服务被禁用，只能走 RemoteXPC 隧道（Bonjour 广播里带 `supportsRP`） | 用 `--native`，借 macOS 已建好的 CoreDevice 隧道（前提 `devicectl list devices` 能看到手机） |

每周日 launchd 跑的 `Scripts/weekly-reinstall.sh` 已改用这套流程（优先 `--native`，失败再走 usbmuxd），编译的是 **Release** 版（`-configuration Release`，产物在 `Release-iphoneos`）。Release 下更新日志校验失败会让周编译直接失败。

#### 旧做法：devicectl（测试机 iOS 26 及以前可用）

```bash
# 1. 检查设备状态
xcrun devicectl list devices

# 2. 编译
xcodebuild -project ios-chat-pro.xcodeproj -scheme App -destination 'generic/platform=iOS' -allowProvisioningUpdates build

# 3. 安装（DerivedData 路径每次可能变化，用通配符或从上一步输出确认）
xcrun devicectl device install app --device 00008120-001945391147401E ~/Library/Developer/Xcode/DerivedData/ios-chat-pro-*/Build/Products/Debug-iphoneos/App.app
```

若第 1 步设备状态不是 `available (paired)`，按对应根因处理：

| 现象 | 根因 | 修法 |
|---|---|---|
| Xcode 工具栏显示 "iOS 17.2 Not Installed"，真机从目标列表消失，但 `simctl runtime list` 正常 | Xcode GUI 平台注册状态损坏 | `xcodebuild -runFirstLaunch` → 彻底退出重开 Xcode → 重插线/解锁手机 |
| 同样报 "Not Installed"，但 `runFirstLaunch`/重启 Xcode 无效；`simctl list runtimes` 返回空 | `simdiskimaged` 挂载态卡死（挂载点是空目录） | `osascript -e 'do shell script "pkill -f simdiskimaged" with administrator privileges'` 弹密码框杀掉重启（sudo 在会话内拿不到 TTY，`!` 前缀也不行；`pkill -f` 自伤报 exit 144 可忽略） |
| `devicectl list devices` 直接显示 `unavailable`，USB 层能看到设备已 paired | CoreDevice 连接隧道未建立 | ①手机解锁+确认"信任此电脑"弹窗 ②`ps aux \| grep CoreDeviceService` 找到用户态 `CoreDeviceService.xpc` 进程 `kill <pid>`（无需 sudo，自动重启）③物理拔插一次 USB 数据线重新触发枚举——三步缺一不可，单独重启进程不够 |

老设备 iPhone 6（iOS 12.5.6）偶尔连接，走 Xcode 内置/第三方 DeviceSupport（已补到 16.4）。

### 真机调试日志（Xcode 15.2 devicectl 无 --console）

Xcode 15.2 的 `devicectl device process launch` **不支持 `--console`**（后续 Xcode 才加入），真机上无法从 CLI 挂控制台看 print/os_log。替代手法（2026-07 排查昵称开关不生效时验证可行）：

1. 临时在代码里把埋点写入沙盒文件（如 `Documents/xxx-debug.log`，用 `FileHandle` 追加）；IMKit 层也能用（无 UIKit 依赖）。
2. 装机后复现问题，然后拉文件：

```bash
xcrun devicectl device copy from --device 00008120-001945391147401E \
  --user mobile \
  --source Documents/xxx-debug.log --destination <本地路径> \
  --domain-type appDataContainer --domain-identifier cn.comsince.fschat
```

注意：`--user mobile` 必填（targeting data container 时报 "must specify a username"）；`--device` 参数要放在其他 flag 之前，否则解析报错。

3. 排查完删除埋点与临时日志工具类；设备上残留的 log 文件覆盖安装不会清，删 App 才会。

拉起 App：`xcrun devicectl device process launch --device <UDID> --terminate-existing cn.comsince.fschat`。

> ⚠️ 以上 devicectl 命令是 iOS 26 时期验证的。测试机升到 iOS 27 后 DDI 挂不上，`process launch` 依赖 DDI，必然失败，只能在手机上手动打开 App；`copy from` 在 iOS 27 上还没验证过。

---

## 模块架构

整个代码库是一个 Swift Package（`Package.swift`，包名 `IMCore`），外加一个 iOS App target（通过 `project.yml` 管理）。层次从底到顶：

```
IMProto         Protobuf 生成代码（WFCMessage.pb.swift）
IMTransport     TCP 帧传输（NWConnection）：Frame / FrameDecoder / FrameEncoder
IMClient        连接生命周期：登录握手(AES)、心跳、断线重连（最多4次+退避）
IMStorage       SQLite（GRDB）存储门面：MessageStore / ConversationStore /
                UserStore / GroupStore / FriendRequestStore / SyncStateStore
IMMessaging     消息收发：MessagingService + 各 Handler（send/receive/recall/notify）
IMContacts      好友 & 好友申请同步
IMGroups        群组管理：创建/同步/成员变更
IMMedia         媒体上传：MinIO 预签名 URL 方案
IMCall          WebRTC 音视频通话（stasel/WebRTC@149.0.0 pinned exact）
IMKit           UIKit-agnostic ViewModels（Combine），供 App target 绑定
AppCore         依赖容器 AppEnvironment + AppConfig（服务器地址/ICE 配置）
App             UIKit ViewControllers，入口为 SceneDelegate
```

**依赖方向严格单向**，较低层不得反向引用较高层。

### 关键设计约定

- **线程模型：无内部锁，全部从主队列调用。** `IMClient`、`MessagingService`、`AppEnvironment` 等均无锁，调用方必须在主队列上操作。
- **AppEnvironment** 是唯一的依赖容器。`SceneDelegate` 持有它；所有 ViewController 通过闭包或初始化参数接收所需服务，不使用单例。
- **IMStorage** 是存储门面，生产代码只能通过六个 store 访问，不暴露裸 `DatabaseQueue`（测试有 `dbQueueForTesting` 逃生口）。
- **IMKit ViewModels** 通过 GRDB 的 `ValueObservation`/`Publisher` 驱动，直接监听数据库变更，无需额外通知机制。
- **ConnectAck** 触发增量消息拉取（`pullMessagesSinceLastSync`）+ 联系人 & 群组同步，入口在 `AppEnvironment.connectIfPossible()`。

### 生产服务器

- HTTP API：`https://backend-http.fsharechat.cn`
- IM TCP：`sh-backend-tcp.fsharechat.cn:6789`（主）/ `backend-tcp.fsharechat.cn:6789` / `backend-tcp-s2.fsharechat.cn:6789`（备）。`imHosts` 是 `:` 分隔的列表，`RoundRobinHostSelector` 从第一个开始轮询，所以列表首位就是首选
- 配置统一在 `AppCore/AppConfig.swift` 的 `AppConfig.production`。

### proto 与代码生成

- proto 源文件：`Proto/WFCMessage.proto`
- 生成输出：`Sources/IMProto/Generated/WFCMessage.pb.swift`
- 工具链：`.tools/protoc-35.1/bin/protoc` + SPM checkout 内的 `protoc-gen-swift`

---

## 常见改动模式

| 改动类型 | 影响范围 |
|---|---|
| 新增消息类型 | `IMProto`（proto） → `IMStorage`（枚举/表字段） → `IMMessaging`（Handler） → `IMKit`（ViewModel/Row） → `App`（Cell/VC） |
| 新增群组能力 | `IMGroups` → `IMKit` → `GroupInfoViewController` |
| 修改存储 schema | `IMStorage` 中对应 store 的 `createTable` 迁移块，同步更新 `Stored*` 模型 |
| 修改服务器地址 | 仅改 `AppCore/AppConfig.swift` |
| 修改 Xcode 工程配置 | 只改 `project.yml`，然后运行 `generate-xcodeproj.sh` |
