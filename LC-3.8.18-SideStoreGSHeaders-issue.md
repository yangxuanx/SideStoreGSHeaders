# LiveContainer 3.8.18 下 SideStoreGSHeaders 不生效 / 无日志：全局 Tweaks 目录已改为 `Tweaks/global`

## 结论（TL;DR）

- **LiveContainer 3.8.18 起，全局 tweak 目录从 `Documents/Tweaks` 改成了 `Documents/Tweaks/global`。**
- 把 `SideStoreGSHeaders.dylib` 放在 `Documents/Tweaks` 根目录时，TweakLoader **不会扫描它**，表现为：
  - 导入后没有签名提示；
  - 控制台没有 `[SideStoreGSHeaders]` 日志；
  - 不会弹 `Failed to load tweaks`；
  - LC 容器里没有 `Documents/SideStoreGSHeaders/status.json`。
- 把同一个 dylib 放进 `Documents/Tweaks/global/` 后，链路立即通了：
  - 宿主加载 → `status.json` 出现 `preload-queued`；
  - 内置 SideStore 进程加载 → `status.json` 变为 `headers-added`；
  - 登录成功。
- **签名按钮“点了没反应”通常是正常的**：LC 没有成功提示，只有失败才弹窗；3.8.18 导入 tweak 时还会自动签名。

## 环境

- LiveContainer + SideStore 二合一包，**LiveContainer 3.8.18**（设置底部显示 `Version 3.8.18-...`）。
- 内置 SideStore 0.7.0。
- iOS 27.x。
- 远程 Anisette：`#1 SideStore`（按 SideStoreGSHeaders README 配置）。
- 场景：内置 SideStore 登录报 `-20970`，使用 SideStoreGSHeaders 补 GrandSlam 请求头。

## 症状

1. 在 LC 的“模块 / Tweaks”页把 `SideStoreGSHeaders.dylib` 导入到根目录，dylib 被识别为 tweak，开关也是打开的。
2. 导入时没有任何签名提示。
3. Tweaks 页右上角有签名图标，点它没有任何可见反应（没有成功提示，也没有错误弹窗）。
4. 彻底重启 LC、从 LC 主界面进入内置 SideStore 后，控制台搜不到任何 `SideStoreGSHeaders` 或 `TweakLoader` 日志。
5. LC 容器里没有 `Documents/SideStoreGSHeaders/status.json`。
6. 没有弹过 `Failed to load tweaks`。

## 根因

### 1. 3.8.18 改掉了全局 Tweaks 目录

3.8.18 的 `LCBootstrap.m` 在宿主加载 tweak 时：

```objc
BOOL loadTweakToItself = [lcUserDefaults boolForKey:@"LCLoadTweaksToSelfv2"];
...
NSString *tweakFolder = [docPath stringByAppendingPathComponent:@"Tweaks"];
...
setenv("LC_TWEAKS_FOLDER_ROOT", tweakFolder.UTF8String, 1);
dlopen("@executable_path/Frameworks/TweakLoader.dylib", RTLD_LAZY);
```

而 3.8.18 的 `TweakLoader.m` 只从下面两个位置加载：

```objc
NSString *globalTweakFolder = [tweakFolderRoot stringByAppendingPathComponent:@"global"];
NSString *tweakFolderName = NSUserDefaults.guestAppInfo[@"LCTweakFolder"];
```

即：

```text
Documents/Tweaks/global/        ← 全局 tweak（3.8.18）
Documents/Tweaks/<应用文件夹>/   ← 单个 App 的 tweak
```

放在 `Documents/Tweaks` 根目录的文件不会被扫描。

### 2. 扫不到时会静默返回

3.8.18 的 `TweakLoader.m`：

```objc
if([globalTweaks count] == 0 && tweakFolderName.length == 0) {
    // nothing to load
    return;
}
```

`global/` 不存在或为空时，TweakLoader 直接返回：不加载、不报错、不打日志。

### 3. Tweaks 页根目录的文案会误导

3.8.18 的 Tweaks 页根目录底部仍然写着：

> 这是全局文件夹，这里的全部模块会被加载到所有 App 中。

但实际全局加载目录已经是 `Tweaks/global` 子目录。**不要以这条文案判断路径。**

### 4. 签名其实没有问题

- 3.8.18 导入 tweak 时会自动调用 `signTweaks`，所以不会弹签名提示。
- 手动点签名图标也不会有成功提示；只有失败才弹 `Error`。
- 3.8.16 则相反：导入不会自动签名，需要手动点签名按钮。

本次排查中，dylib 的 CodeDirectory 为正常签名（team 与 LC 当前签名一致，非 ad-hoc），所以问题从头到尾都不是签名。

### 5. `TweakLoader.dylib` 只是符号链接

Tweaks 根目录里的 `TweakLoader.dylib` 是 LC 在启动 guest 时创建的符号链接，指向 App Bundle 里的 `Frameworks/TweakLoader.dylib`。用 AFC/文件工具拉取这个链接时可能报 `OBJECT_NOT_FOUND`，这通常是工具无法跟随 App Bundle 路径，不代表加载器坏了。

## 解决步骤（LiveContainer 3.8.18）

1. **确认版本**
   LC 设置页底部确认是 `Version 3.8.18-...`。如果版本不同，先对照文末的版本差异表。

2. **在 `Tweaks/global` 里放 dylib**
   - 打开 LC 的“模块 / Tweaks”页，停在根目录；
   - 点右上角 `+` → **New Folder**，新建一个名字正好是 `global` 的文件夹（小写）；
   - 进入 `global`；
   - 点 `+` → **Import Tweak**，导入 `SideStoreGSHeaders.dylib`；
   - 3.8.18 导入会自动签名。如果想手动重签，停在 `global` 文件夹里，点右上角签名图标。

3. **打开宿主注入**
   设置 → 滚到底 → 连续点击版本号 5 次 → **Developer Settings** → 打开 **Load Tweaks to LiveContainer Itself**。
   （3.8.18 对应偏好键是 `LCLoadTweaksToSelfv2`，UI 标签不变。）

4. **彻底重启 LC**
   从多任务里把 LC **划掉**，不是按 Home 返回桌面；然后重新打开 **LC 主界面（App 列表）**。
   不要从桌面快捷方式、分享面板或 URL 直接进入内置 SideStore，否则会绕过宿主 tweak 加载。

5. **从 LC 主界面进入内置 SideStore**
   第一次进入时，宿主钩子会写入下一次启动的 `preloadLibraries.txt`；LC 重启为 guest 进程后，`main.c` 会 `dlopen` 这个 dylib。

6. **尝试登录**
   登录请求命中 GrandSlam 后，`status.json` 会变为 `headers-added`。

## 验证

### `status.json`

路径（LC 数据容器内）：

```text
Documents/SideStoreGSHeaders/status.json
```

事件含义：

| event | 进程 | 含义 |
| --- | --- | --- |
| `host-hook-ready` | LC 宿主 | 宿主启动钩子安装成功 |
| `preload-queued` | LC 宿主 | 已为下次内置 SideStore 启动排队预加载 |
| `headers-added` | 内置 SideStore | 已给 GrandSlam 请求补上身份头 |

`sideStoreContext` 为 `false` 表示宿主进程，为 `true` 表示内置 SideStore 进程。

本次实测：

```json
{
  "event" : "preload-queued",
  "time" : "...",
  "sideStoreContext" : false
}
```

随后登录时变为：

```json
{
  "event" : "headers-added",
  "time" : "...",
  "sideStoreContext" : true
}
```

注意：`status.json` 只保留最后一次事件；`headers-added` 表示补头代码路径执行了，不是最终抓包证明。

### Windows 上拉取 `status.json`（pymobiledevice3）

```bash
# 1. 找到 LiveContainer 的 bundle id（形如 com.kdt.livecontainer.<team-suffix>）
python -m pymobiledevice3 apps list --type User

# 2. 拉取状态文件
python -m pymobiledevice3 apps pull <bundle-id> Documents/SideStoreGSHeaders/status.json status.json
```

### 日志

加 `global` 后，重启 LC 主界面应能看到：

```text
Loading tweaks from the global folder
Loaded tweak SideStoreGSHeaders.dylib
[SideStoreGSHeaders] Module entered
[SideStoreGSHeaders] Loaded: request=hooked session=hooked
[SideStoreGSHeaders] Host launch hook ready
```

从 LC 主界面点 SideStore 后：

```text
[SideStoreGSHeaders] Built-in SideStore preload queued=1
```

SideStore 进程内登录时：

```text
[SideStoreGSHeaders] Module entered
[SideStoreGSHeaders] Added GrandSlam app identity headers
```

**注意：Windows 上用 `pymobiledevice3 syslog live` 或 `idevicesyslog` 搜不到这些日志，不代表模块没加载。** 这类工具对 `NSLog`/`os_log` 的覆盖不完整。优先看 `status.json`；有 Mac 就用“控制台（Console）”选设备查看。`pymobiledevice3 developer dvt oslog` 需要开发者模式和 DDI，且更不稳定。

## 版本差异

| LiveContainer 版本 | 全局 Tweaks 目录 | 宿主注入开关键 | 导入时签名 | 空目录行为 |
| --- | --- | --- | --- | --- |
| ≤ 3.8.16（2026-12-18 nightly） | `Documents/Tweaks` | `LCLoadTweaksToSelf` | 不自动签名，需点 Sign | 全局条目 ≤ 1 且无 App 文件夹时静默返回 |
| ≥ 3.8.18（2026-12-27 nightly） | `Documents/Tweaks/global` | `LCLoadTweaksToSelfv2` | 自动签名 | 全局条目为 0 且无 App 文件夹时静默返回 |

> 版本号来自对应 nightly 的 `Info.plist`。如果你用的构建介于两者之间，以实际 `TweakLoader` 扫描的路径为准；最稳妥的做法是同时保留根目录和 `global/` 两份并分别签名，但通常只需要 `global/`。

## 3.8.16 及更早版本的做法

- 全局目录是 `Documents/Tweaks` 根目录，**不要**建 `global` 子目录。
- 宿主开关键是 `LCLoadTweaksToSelf`；UI 标签同样是 “Load Tweaks to LiveContainer Itself”。
- 导入 **不会**自动签名，必须手动点 Tweaks 页右上角签名图标；没有签名图标说明 LC 没有证书。
- 3.8.16 还有一个坑：全局目录条目 `≤ 1` 且没有 App 专用文件夹时，TweakLoader 直接返回。启动过一次内置 SideStore 后会生成 `TweakLoader.dylib` 符号链接，条目数就够；也可以放一个空的 `placeholder.txt` 占位。

## 常见误判

1. **“导入没有提示签名”**
   3.8.18 导入自动签名，3.8.16 需要手动点按钮；两个版本都没有成功提示。不要用“有没有提示”判断签名结果。

2. **“签名按钮点了没反应”**
   正常。签名在当前文件夹后台进行，成功不弹窗；失败才弹 `Error`。想确认签名链路，可去 设置 → JIT-Less Diagnose → Test JIT-Less。

3. **“控制台没有 SideStoreGSHeaders 日志”**
   先搜 `TweakLoader`。如果连 `Loading tweaks from the global folder` 都没有，说明宿主加载器没跑或没扫到目录，先查版本、`global/` 路径、开关、是否彻底重启、是否从 LC 主界面进入。

4. **“没有 status.json”**
   说明模块没有在宿主进程执行（或看错了容器）。3.8.18 下最常见原因就是 dylib 放在 `Tweaks` 根目录而不是 `Tweaks/global`。

5. **“从桌面快捷方式直接进 SideStore”**
   会绕过 LC 主界面的宿主 tweak 加载，`preloadLibraries.txt` 不会写入，模块也不会进 SideStore。首次验证必须从 LC 主界面进入。

6. **“TweakLoader.dylib 拉取报 OBJECT_NOT_FOUND”**
   它是符号链接，指向 App Bundle；AFC 跟随失败是正常的，不代表加载器缺失。

## 参考

- SideStoreGSHeaders 项目：<https://github.com/tianhuangtadie/SideStoreGSHeaders>
- LiveContainer 3.8.18 源码：
  - `LiveContainer/LCBootstrap.m`（`LCLoadTweaksToSelfv2`、`LC_TWEAKS_FOLDER_ROOT`）
  - `TweakLoader/TweakLoader.m`（`global` 子目录、空目录返回）
  - `LiveContainerSwiftUI/Views/LCTweaksView.swift`（导入自动签名、Sign 按钮）
- SideStoreGSHeaders README 中的 Anisette / Serial Number 配置步骤仍然适用；本问题只影响“模块是否被加载”，与 Anisette 配置无关。
