# LocToggle — 长按图标开关定位权限

iOS 15.x 半越狱（Dopamine / TrollStore）插件。在桌面**长按任意 App 图标**，菜单里多出三项：

- **开启定位**
- **关闭定位**
- **重置定位（下次再问）**

不用再进 TrollStore 把 App 切成「用户」注册，也不用进设置。系统注册的巨魔 App 直接长按就能改。

> 参考项目：`0xkuj/3DAppVersionSpoofer`（同样的 SpringBoard 长按菜单注入点，已验证能注入）。
> 上一版（Windows 上 zig 编的 arm64）不生效的根因：A15 的 SpringBoard 是 **arm64e**，arm64 的 dylib 会被 ElleKit 静默拒载。本工程用 **GitHub Actions 的免费 macOS 编 arm64e**，彻底解决。

---

## 一、你要做的只有一步：把代码推上 GitHub 让 Actions 自动编译

你没有 Mac 也没关系，GitHub 免费提供 macOS 编译机。步骤如下：

### 1. 注册 / 登录 GitHub
打开 https://github.com 注册一个账号（用邮箱即可，免费）。

### 2. 新建仓库
右上角 **+** → **New repository**：
- Repository name 填 `LocToggle`（随意）
- 选 **Public**（公开，否则 Actions 免费额度受限）
- 不要勾任何初始化选项（README / .gitignore 都不要）
- 点 **Create repository**

### 3. 上传本文件夹里的文件
建好仓库后会显示「…or push an existing repository from the command line」。
**最省事的方式（网页拖拽）**：
1. 点仓库页面的 **uploading an existing file**（或用「Add file → Upload files」）
2. 把本文件夹 `LocToggle-GH` 里的**所有文件和子文件夹**（`.github`、`layout`、`locd`、`Makefile`、`Tweak.x`、`control`、`ent.plist`）拖进去
3. 底部点 **Commit changes**（提交信息随便写）

> 注意 `.github` 是隐藏文件夹，Windows 资源管理器里先开「显示隐藏的项目」再拖，或直接把整个 `LocToggle-GH` 目录内容全选拖入。

### 4. 让 Actions 自动编译
1. 仓库顶部点 **Actions** 标签
2. 左侧找 **Build LocToggle deb** 工作流
3. 点 **Run workflow** → **Run workflow**（手动触发）
   （如果是拖拽上传触发的 push，它会自动先跑一次，等它跑完即可）

### 5. 下载 deb
1. 等绿色的勾出现（约 3–5 分钟，第一次要下载 SDK 会稍慢）
2. 点进这次运行 → 页面底部 **Artifacts** 区 → 下载 **LocToggle-rootless-deb**
3. 解压 zip，得到 `com.shenghao.loctoggle_3.0.0_iphoneos-arm64.deb`

---

## 二、装到手机

1. 把 deb 传到手机（微信文件传输助手 / Filza 网页 / AirDrop）
2. 用 **Sileo / Zebra / Filza** 安装这个 deb
3. **Respring**（注销）一次
4. 长按任意 App 图标，应该能看到「开启定位 / 关闭定位 / 重置定位」三项

---

## 三、怎么验证成功

改完定位后，**把目标 App 彻底退出（上滑杀掉）再重新打开**才生效。

- 改完再进 App，看它是否还弹「请求定位权限」/ 是否能读到定位。
- 或进「设置 → 隐私 → 定位服务」看该 App 的状态有没有变。

### 如果长按还是没出现三项，按顺序查：
1. **插件有没有注入**：看 `/var/mobile/Library/LocToggle/debug.log` 是否存在、里面有没有 `injected`。
   - 有 `injected` = 注入成功，问题在菜单；没有 = dylib 没加载（先确认 ElleKit 里 LocToggle 是否启用）。
2. **ElleKit 里是否启用**：设置/ElleKit 的 Tweak 列表里把 LocToggle 打开，然后 Respring。
3. **deb 里是不是 arm64e**：装完后用 Filza 看 `/var/jb/Library/MobileSubstrate/DynamicLibraries/LocToggle.dylib`，确认它是 fat 二进制（含 arm64e 切片）。

### 点击后提示「失败/无返回」，看 daemon 日志：
`/var/mobile/Library/LocToggle/daemon.log`，里面有私有 API 调用的成败和 clients.plist 兜底结果。

---

## 四、技术说明（为什么这一版能成）

| 之前失败原因 | 这一版怎么解决 |
| --- | --- |
| Windows 上 zig 只能编 arm64，SpringBoard 是 arm64e → ElleKit 静默拒载 | GitHub Actions 的 macOS + Xcode clang 编 **arm64e** |
| TCC.db 被 seckeyencrypt 加密，改不动 | 放弃 TCC.db，改走 **locationd 私有 API** `+[CLLocationManager setAuthorizationStatusByType:forBundleIdentifier:]` + `com.apple.locationd.authorizeapplications` entitlement；失败再兜底改 `clients.plist` 重启 locationd |

- 架构：`arm64 arm64e` 双切片，arm64e 设备加载 arm64e 切片。
- 注入点：`SBIconView -setApplicationShortcutItems:`（长按菜单），与 3DAppVersionSpoofer 同一对钩子。
- 分工：`LocToggle.dylib`（长按菜单，SpringBoard 内）写请求文件 → `locd`（root daemon，launchd 常驻）读请求、调私有 API 改授权、写回结果。
