# SideStoreGSHeaders 

**如果LiveContainer版本是3.8.18 看 LC-3.8.18-SideStoreGSHeaders-issue.md

给 LiveContainer 3.8.16 内置 SideStore 使用的实验性 GrandSlam 请求头模块，用于排查 SideStore / SideSign 登录时的 `-20970`。

**当前实测状态：**模块已在手机上加载，控制台出现 `Added GrandSlam app identity headers`；登录错误从 `-20970` 变为 `-29004`。随后在 SideStore 的 Serial Number 填入 `C02000000000` 并保存，已在手机上成功登录。

本模块的两个字段与 [SideSign PR #15](https://github.com/SideStore/SideSign/pull/15) 一致。上游合入且 SideStore 更新 SideSign 依赖后，应优先使用官方实现。

## 具体做了什么

仅在内置 SideStore 发送 `POST https://gsa.apple.com/grandslam/GsService2` 且字段缺失时，补上：

| 请求头 | 值 |
| --- | --- |
| `X-Apple-I-Client-Bundle-Id` | `com.SideStore.SideStore` |
| `X-Apple-Client-App-Name` | `SideStore` |

已有的同名字段不会被覆盖。模块不修改请求正文、账号密码、Anisette 数据或其他 URL 的请求，也**不会设置** `X-Apple-I-SRL-NO`。后者是 SideStore 的 Anisette Client Configuration 中单独配置的序列号字段。

### 加载原理

LiveContainer 3.8.16 的内置 SideStore 不走普通 Guest Tweak 加载流程，但 LC 启动早期会读取一次 `Library/preloadLibraries.txt`，并 `dlopen` 其中的 dylib。[LiveContainer 入口源码](https://github.com/LiveContainer/LiveContainer/blob/8db91242de6e8aba139bbb97dcd897dc7ea6294b/LiveContainer/main.c)

本模块先由 LC 主界面的 **Load Tweaks to LiveContainer Itself** 加载。用户从 LC 主界面启动内置 SideStore 时，模块确认当前选择是 `builtinSideStore`，把自己的已签名 dylib 路径加入预加载列表，同时保留其他模块的路径。SideStore 启动后模块安装请求钩子。此方式参考了 [SideStoreTranslator 的说明](https://github.com/dompling/LC-SS-widget-export/blob/feat/sidestore-translator/SideStoreTranslator/README.md)。不需要修改或重装 IPA。

[`SideStoreGSHeaders.m`](SideStoreGSHeaders.m) 的主要逻辑：

1. 钩住具体 `NSMutableURLRequest` 类的 `setValue:forHTTPHeaderField:`，在构造目标请求时补缺失字段。
2. 钩住 `NSURLSession` 的两个 `dataTaskWithRequest:` 入口；创建任务前如仍缺字段，就复制请求并补齐。
3. 只在 `NSUserDefaults.isSideStore` 为真、方法为 POST、协议为 HTTPS、主机与路径完全匹配时处理请求。
4. 钩住 LC 主界面的 `+[LCSharedUtils launchToGuestAppWithClassicMode:]`，在选择内置 SideStore 时为下次启动排队一次性预加载。
5. 用 `NSLog` 输出固定诊断消息，并向 LC 主容器 `Documents/SideStoreGSHeaders/status.json` 写入最后一次事件名、时间和 SideStore 环境标记。

模块自己的日志和状态文件不包含账号、密码、验证码、请求正文、Anisette OTP 或设备标识，也不会上传遥测。

## 构建

需要 Mac、Xcode 和 iPhoneOS SDK。在**本目录**运行：

```sh
sh build.sh
```

脚本使用 Apple Clang 构建 iOS arm64 dylib，最低目标 iOS 15。产物是 `SideStoreGSHeaders.dylib`。可以用 VS Code 编辑源码；本地编译仍需 macOS 的 iPhoneOS SDK。

也可以把**本目录的文件放在 GitHub 仓库根目录**，在 **Actions → Build SideStore GrandSlam header module → Run workflow** 手动构建。工作流位于 [`.github/workflows/build.yml`](.github/workflows/build.yml)，产物在 `SideStoreGSHeaders-arm64` artifact 中。

## 安装与登录教程

1. 在 LC 主界面将 `SideStoreGSHeaders.dylib` 导入**全局 Tweaks 根目录**，按 LC 提示签名。更新模块时，换成新产物并重新签名。
2. 在 LC 设置页连续点击版本号五次，打开开发者设置中的 **Load Tweaks to LiveContainer Itself**。如果翻译插件已通过此方式生效，该开关可能已打开。
3. 完全退出 LC，重新进入 **LC 主界面**，从界面上的 SideStore 入口打开内置 SideStore，让预加载队列生效。
4. 在内置 SideStore 的设置中关闭 **On-Device Anisette**，选择远程服务器 **#1 SideStore**，关闭 **Auto Rotation**。进入 **User Customizations → Anisette Client Configuration → Remote Server Sync**，点 **Fetch → Save as Overrides**，同步 Client Info 和 User Agent。[SideStore 官方排障步骤](https://github.com/SideStore/SideStore-Docs/blob/main/docs/troubleshooting/common-issues.mdx)还建议在需要时执行 **Reset adi.pb（Keep headers）**；已经做过且服务器未变化时，无需反复重置。
5. 仍在 **Anisette Client Configuration** 页面，顶部选 **Interactive**，下滑到 **DEVICE & IDENTITY**。找到右侧标着 `X-Apple-I-SRL-NO` 的 **Serial Number**，它在 Local User ID 下方、Routing Info 上方。输入 `C02000000000`，点本页面的 **Save Overrides**。[对应版本界面源码](https://github.com/SideStore/SideStore/blob/6c257acf/SideStore/Views/Settings/Advanced/Anisette/AnisetteDataView.swift)
6. 返回再进入配置页面，确认 Serial Number 仍为 `C02000000000`，然后重试登录。保存序列号后不要再点 **Remote Server Sync → Save as Overrides**，以免服务器返回的同名字段覆盖手动设置。登录后按下文查看日志；首次验证不要只通过桌面快捷方式或多任务切换进入 SideStore。

配置页面截图：

![SideStore 客户端配置页面，Serial Number 填写 C02000000000](docs/IMG_3001.PNG)

若 Interactive 页确实没有 Serial Number 输入框，可切换顶部 **Raw JSON**，在**现有 JSON** 中添加 `"customSerialNumber": "C02000000000"`，保留已有字段并确保逗号合法，然后点击 **Save Raw JSON**。在 SideStore 页面调整 Anisette 配置无需重新编译这个 dylib。

本机实测在 Serial Number 填入 `C02000000000` 并保存后成功登录。[SideStore #1862](https://github.com/SideStore/SideStore/issues/1862) 中也有 LiveContainer 3.8.16 + SideStore 0.7.0 用户报告相同结果。[iLoader 2.4.7 更新说明](https://github.com/nab138/iloader/releases/tag/v2.4.7)将 `X-Apple-I-SRL-NO` 列为 `-29004` 的相关修复；其依赖的 [isideload 修改](https://github.com/nab138/isideload/commit/629759e29850991b7af3874f7d3ea26a006b0b4f)还更新了客户端身份信息。

## 日志与验证

Mac 上连接手机，打开 **控制台（Console）**，选中手机，搜索 `SideStoreGSHeaders`：

| 日志 | 含义 |
| --- | --- |
| `Module entered` | dylib 构造函数开始执行 |
| `Host launch hook ready` | LC 主界面的启动钩子已安装 |
| `Built-in SideStore preload queued=1` | 已为内置 SideStore 排队预加载 |
| `Loaded: request=hooked session=hooked` | 请求和 URLSession 钩子已安装；实际输出以设备为准 |
| `Added GrandSlam app identity headers` | 构造目标请求时补了缺失字段 |
| `Added headers before URLSession task creation` | 创建 URLSession 任务前的兜底路径补了字段 |

这些日志来自不同启动阶段，不要求每次都按表格顺序出现。手机上可查看 LC 主容器内的 `Documents/SideStoreGSHeaders/status.json`；若系统“文件”应用没有暴露该容器，使用 Mac 控制台即可。状态文件只保留**最后一次事件**；`event: "headers-added"` 说明补丁命中了目标请求，不是最终报文的抓包证明。

## 登录错误排查

| 现象 | 目前能确认的事 | 建议核对 |
| --- | --- | --- |
| 仍报 `-20970`，没有模块日志 | 模块可能没进入内置 SideStore | LC 自身 Tweak 开关、全局 Tweaks 根目录、签名和启动入口 |
| 出现 `Added GrandSlam app identity headers`，随后报 `-29004` | 补字段的代码路径执行了；登录还没完成 | Anisette 配置、序列号字段及新的完整错误码 |
| SideStore 真正进入账号状态 | 才算登录成功 | 记录版本、服务器和配置，便于复现 |

## 本项目的实测记录

- 环境：LiveContainer 3.8.16 的内置 SideStore；远程 Anisette 为 `#1 SideStore`。
- 最初登录报 `-20970`。
- 安装并加载模块后，控制台出现 `Added GrandSlam app identity headers`，登录报错变为 `-29004`。
- Client Info 为 `<MacBookPro13,3> <Mac OS X;10.12.6;16G29> <com.apple.AuthKit/1 (com.apple.akd/1.0)>`，User Agent 已通过 Remote Server Sync 更新并保存。
- 同步远程字段并重置 `adi.pb` 后，`-29004` 仍出现。随后将 Serial Number 设为 `C02000000000` 并保存，手机上成功登录 SideStore。

公开反馈时只提供错误码和 `SideStoreGSHeaders` 前缀日志。不要公开 Apple 账号、密码、验证码、Anisette OTP、设备 ID 或完整登录日志。

## 上传到 GitHub

将 `SideStoreGSHeaders.m`、`build.sh`、`README.md`、`.gitignore` 和 `.github/workflows/build.yml` 放在仓库根目录。父目录里可能有与本项目无关的可执行文件；上传时只选择 `sidestore-gs-headers` 内的项目文件。编译产物 `.dylib` 已在 `.gitignore` 排除；需要分发时可使用 Actions artifact 或单独发布 Release。
