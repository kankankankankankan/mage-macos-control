# MAGE Controller (macOS)

FiiO / SNOWSKY MAGE HiFi 游戏声卡的 macOS 第三方控制软件。

仓库：[kankankankankankan/mage-macos-control](https://github.com/kankankankankankan/mage-macos-control)

作者：[kankankankankankan](https://github.com/kankankankankankan)

![主界面](docs/images/main-window.png)

## 功能

- **按键信号自定义**：将收到的信号映射为快捷键、命令或屏蔽。同码实体键共享映射，
  物理方向与拦截效果需逐键实测。监听启动状态不代表实机验证通过
- **按键位置联动**：悬停某一按键映射行时，整行与设备示意图中的对应位置同步高亮，
  使用适配深浅主题的暖灰金色；移开后恢复
- **模式切换**：HiFi ↔ 游戏模式、7.1 虚拟环绕开关、麦克风开关、指示灯开关
- **10 段参数均衡器**：音乐/游戏预设、USER 频点固定并上下调增益、总频响曲线、本机备份及差异恢复
- **采样率切换**：输出采样率 44.1k–384k 全档位（>48k 时设备音乐灯变黄，与线稿联动）
- **设备可视化**：严格按实机 55×30mm 比例的液态玻璃界面，4 盏指示灯颜色跟随真实状态
  （浅蓝/黄按采样率、7.1 灯闪烁）
- **菜单栏面板**：点击菜单栏图标快速查看状态/切换设置。请求立即显示等待，失败回退，
  图标与开关轨道轻量过渡，支持系统“减少动态效果”；确认期间不整页发灰
- **免拦截架构 (v2)**：无需 root helper，普通用户态事件抑制

## 云端手动编译

在本仓库 **Actions → Build macOS App → Run workflow** 中选择 `main`，
填写新版本号（默认 `0.1.28`）。已发布的版本不能重复使用。
流程会运行 Release 测试、构建 App、严格验签、解压复验与 SHA-256 校验，
然后创建对应版本的 **GitHub Release**，上传安装 ZIP、校验文件与 `build-info.json`。
成功后直接从仓库 **Releases** 下载 `MAGE-Controller-版本-arm64.zip`。
Actions 的 Artifacts 同时保留一份副本。工作流仅手动触发，不连接真实设备。

App 的 Info.plist 与 `build-info.json` 记录版本、构建号和源码提交，便于核对新旧安装包。

主窗口右下角提供在线更新、Release 更新日志和下载进度。
首次安装含更新组件的版本后，可在应用内安装后续正式 Release。
安装前验证 SHA-256、App 版本和签名，安装失败时恢复旧 App。
更新日志维护在 [CHANGELOG.md](CHANGELOG.md)，发布时写入 Release 正文。

云端使用临时签名（adhoc），无需上传个人证书或钥匙串密码，产物未经 Apple 公证。
首次打开和后续替换 App 时，按需要在系统设置中确认输入监控与辅助功能权限。
应用开关不会重复自动打开系统设置；权限缺失时只显示状态并等待用户重试。

## 项目目录与构建入口

```text
build.sh                         根目录统一构建入口
.github/workflows/build-macos.yml 手动云编译配置
MageController/Package.swift     Swift Package 定义
MageController/Sources/          应用、协议和 helper 源码
MageController/Tests/            自动测试
MageController/AppIcon.icns      打包必需图标
MageController/scripts/          打包与本机签名脚本
docs/                            公开使用说明和参考资料
```

Swift 工程位于 `MageController/`。从仓库根目录执行 `bash build.sh` 即可构建，
现有 `cd MageController && bash scripts/build-app.sh` 入口继续有效。

## 使用

1. 在仓库根目录构建：`bash build.sh`
2. 运行 `MageController/dist/MAGE Controller.app`，按提示授予输入监控与辅助功能权限
3. 想自定义按键：开启「按键拦截」，录入快捷键，实按确认映射与系统媒体行为

## 编译

**环境要求**：macOS 15+，安装 Xcode 命令行工具（`xcode-select --install`）。

**主应用**（唯一需要构建的产品）：

```bash
bash build.sh --test
MAGE_ADHOC_SIGN=1 bash build.sh
# 产物：MageController/dist/MAGE Controller.app
```

产物 `MageController/dist/MAGE Controller.app` 可拷贝到应用程序目录运行。
需要固定本机开发签名时，先执行 `bash MageController/scripts/setup-signing.sh`，
之后执行 `bash build.sh`。脚本不依赖调用者所在的目录。

**首次运行的权限**（各允许一次，之后保留）：
- 系统设置 → 隐私与安全性 → **输入监控**：勾选 MAGE Controller（按键拦截需要）
- 若系统提示辅助功能授权，同样允许一次

**签名证书说明**：脚本用名为 `MAGE Dev Signing` 的自签名证书（存放在独立的
`~/Library/Keychains/mage-dev.keychain-db` 钥匙串，不碰系统钥匙串）。
原因是 adhoc 签名每次构建哈希都变，macOS 会当成新应用反复弹权限框；
固定证书后「输入监控」等授权跨构建保留。没有 Apple 开发者账号也能用，
代价是首次打开需在隐私设置里手动允许（Gatekeeper 对未公证应用的标准流程）。
已有开发者证书的话，可按自己的签名与公证流程分发。

首次创建证书时，脚本会隐藏输入并确认专用钥匙串密码；自动化环境通过
`MAGE_SIGNING_KEYCHAIN_PASSWORD` 提供密码。构建脚本仅在该变量存在时解锁钥匙串，
否则使用已解锁的钥匙串。请勿把密码写进脚本、提交记录或日志。

**测试与诊断**（在 `MageController/` 中运行）：

```bash
swift test -c release
open -n "dist/MAGE Controller.app" --args --read-only --open-window
open -n "dist/MAGE Controller.app" --args --panel-preview --open-panel
```

`--read-only` 仅允许状态查询。`--panel-preview` 不连接设备或写入配置，
模拟约 700ms 的开关响应；增加 `--preview-failure` 可检查失败回退。
预览结果不能证明真实设备写入成功，实机测试默认跳过。
打包脚本会严格验证 App 与 helper 的签名。

## 文档

| 文件 | 内容 |
|------|------|
| [docs/usage.md](docs/usage.md) | 使用说明（安装、权限、按键映射、常见问题） |
| [docs/protocol.md](docs/protocol.md) | 协议速查（命令表、按键码、灯色表、固件行为） |
| [docs/checklist.md](docs/checklist.md) | 回归测试清单（自动探针 + 人工验证） |
| [docs/reference/MAGE_manual.pdf](docs/reference/MAGE_manual.pdf) | 官方说明书（指示灯颜色表的来源） |

## 协议要点

设备筛选使用 VID `0x2972` 与 PID `0x4022/0x4023/0x4026`，避免选中同厂商其他产品。
当前连接读回已覆盖 `0x4022` 和 7.1 开启后的 `0x4026`；`0x4023` 保留兼容。
7.1 完整双向切换仍需新包实机验收。
`0x0144` 在现场枚举为 FiiO Warmer，不能作为 MAGE 控制通道。
厂商协议为 64 字节报告帧，命令速查见 [docs/protocol.md](docs/protocol.md)。
