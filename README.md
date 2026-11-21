# MAGE Controller (macOS)

FiiO / SNOWSKY MAGE HiFi 游戏声卡的 macOS 第三方控制软件。

作者：[kankankankankan](https://github.com/kankankankankan)

![主界面](docs/images/main-window.png)

## 功能

- **按键信号自定义**：将收到的信号映射为快捷键、命令或屏蔽。同码实体键共享映射，
  物理方向与拦截效果需逐键实测。监听启动状态不代表实机验证通过
- **模式切换**：HiFi ↔ 游戏模式、7.1 虚拟环绕开关、麦克风开关、指示灯开关
- **采样率切换**：输出采样率 44.1k–384k 全档位（>48k 时设备音乐灯变黄，与线稿联动）
- **设备可视化**：严格按实机 55×30mm 比例的液态玻璃界面，4 盏指示灯颜色跟随真实状态
  （浅蓝/黄按采样率、7.1 灯闪烁）
- **菜单栏面板**：点击菜单栏图标快速查看状态/切换设置。请求立即显示等待，失败回退，
  指示灯与滑块平滑过渡，支持系统“减少动态效果”
- **免拦截架构 (v2)**：无需 root helper，普通用户态事件抑制

## 使用

1. 构建：`cd MageController && bash scripts/build-app.sh`
2. 运行 `MageController/dist/MAGE Controller.app`，按提示授予输入监控与辅助功能权限
3. 想自定义按键：开启「按键拦截」，录入快捷键，实按确认映射与系统媒体行为

## 编译

**环境要求**：macOS 15+，安装 Xcode 命令行工具（`xcode-select --install`）。

**主应用**（唯一需要构建的产品）：

```bash
cd MageController
bash scripts/setup-signing.sh   # 只需一次：生成本机开发签名证书
bash scripts/build-app.sh       # 产出 dist/MAGE Controller.app
```

产物 `dist/MAGE Controller.app` 是免安装的绿色应用，拷到任意位置即可运行。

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

**v2-poc/ 是什么**：免拦截按键架构（共享模式 HID 监听 + CGEventTap 抑制，
不独占设备）的概念验证，其结论已合并进主应用，**日常使用不需要编译它**。
想单独研究可 `cd v2-poc && swift run`，首次需在辅助功能里授权终端。

## 文档

| 文件 | 内容 |
|------|------|
| [docs/usage.md](docs/usage.md) | 使用说明（安装、权限、按键映射、常见问题） |
| [docs/protocol.md](docs/protocol.md) | 协议速查（命令表、按键码、灯色表、固件行为） |
| [docs/checklist.md](docs/checklist.md) | 回归测试清单（自动探针 + 人工验证） |
| [docs/reference/MAGE_manual.pdf](docs/reference/MAGE_manual.pdf) | 官方说明书（指示灯颜色表的来源） |
| `design/` | 设计资产（应用图标、界面稿、产品图） |

## 协议要点

设备筛选使用 VID `0x2972` 与 PID `0x4022/0x4023/0x4026`，避免选中同厂商其他产品。
当前连接回归实机覆盖 `0x4022`；其他 PID 保留兼容，仍需对应模式实测。
`0x0144` 在现场枚举为 FiiO Warmer，不能作为 MAGE 控制通道。
厂商协议为 64 字节报告帧，命令速查见 [docs/protocol.md](docs/protocol.md)。
