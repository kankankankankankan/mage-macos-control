# 协议速查（MAGE 厂商通道）

设备：SNOWSKY MAGE。当前实机厂商通道 VID/PID 为 **0x2972:0x4022**。
7.1 开启后的连接读回已确认 PID `0x4026`；PID `0x4023` 保留兼容。`0x0144` 为现场另一台 FiiO Warmer。
官方网页的 macOS 对照中，`0x4025` 曾短暂出现后断开，未确认其音频或厂商通道可用。该 PID 不作为已验证的工作模式。
帧格式：64 字节输出报告，命令 ID + payload，详见 `MageController/Sources/MageKit/MageProtocol.swift`。

## 命令表

| cmd | 名称 | 读写 | 说明 |
|-----|------|------|------|
| 6 | ledLight | RW | 指示灯总开关（0/1） |
| 18 | micSwitch | RW | 麦克风开/关（0/1）。mic 键由固件经此通道推送 |
| 21 | peqParams | W | PEQ 参数（10 段，面板 -24..+12dB） |
| 22 | peqPre | RW | EQ 预设：240=BYPASS(HiFi)，257-260=游戏(FPS/ACT/MOBA/MUG)；≥256 即判定游戏模式 |
| 26 | peqSwitch | W | EQ 开关 |
| 33 | resetFactory | W | 恢复出厂（四灯齐红闪 1 秒→重启，破坏性） |
| 34 | micVol | RW | 麦克风音量（实测 89） |
| 51 | ledCtrl | ? | 无响应（灯不可控，灯态=固件管） |
| 52 | micNrLevel | ? | 无响应 |
| 53 | gain3d | RW | 3D 增益（实测 10，面板 0-10） |
| 54 | reverbLevel | RW | 混响（实测 0，当前 MAGE 面板 0–10） |
| 55 | channel71Config | R | 7.1 声道角度，16 字节；旧记录称小端，当前官方源码使用大端，尚待原始实机帧复核，禁止写入 |
| 56 | channel71Switch | RW | 7.1 虚拟环绕开关 |
| 58 | channel71Gain | ? | 7.1 增益 |
| 11 | firmwareVersion | ? | 无响应 |
| 122 | rebootDevice | 禁止发送 | 历史推测编号。官方代码中的该重启编号属于另一种 FF/03 协议，MAGE 的 AA/0A 重启命令未验证 |
| 1/2/4/7/8 | 音量/滤波/平衡 | — | 未整理 |

## 按键（consumer usage page 0x0C）

| usage | 信号 | 系统 NX 码 |
|-------|----|-----------|
| 0xE9 | 音量+ | 0 SOUND_UP |
| 0xEA | 音量- | 1 SOUND_DOWN |
| 0xCD | 播放/暂停 | 16 PLAY |

物理方向不能由 usage 名称推定。同一信号只能共享映射，独立方向需逐键采样确认。
厂商 cmd18 推送表示麦克风状态变化，不能据此证明独立按下/松开或可拦截事件。

## 指示灯（官方说明书 docs/reference/MAGE_manual.pdf 第 3 页）

- 音乐/游戏灯：PCM≤48k **浅蓝**、>48k **黄**、DSD **绿**；关=灭
- 7.1 灯：**浅蓝**，8 声道=闪烁、2 声道=常亮；关=灭
- mic 灯：开=**浅蓝**、关=灭；红色仅恢复出厂序列出现
- 灯完全由固件控制，主机写入无法改变（官方面板同样如此）

## 固件行为备忘

- 7.1 切换会触发 USB 重新枚举，恢复耗时没有固定保证。只有 HID 状态与 USB 音频均恢复才判成功。
- 官方网页对开启、关闭 7.1 均提示需要重新连接设备。此文案不证明物理插拔是否为强制要求。
- AI 降噪：3.5mm 麦克风输入在**非 7.1 模式**下支持（无主机开关，面板"麦克风滑块"=micVol 音量）
- M 键：短按=播放/暂停，双击=7.1，长按 2 秒=模式切换；M+mic 同按 1 秒=恢复出厂


### MAGE 音效参数补充（2026-12-03）

核对当前官方 `https://fiiocontrol.fiio.com/static/js/index-Cctleu_f.js`，SHA-256 `47573314a76f68d66e0136be842609175cf568106c96d2d2507cff0f267e5d74`。
MAGE 专用预设表：音乐 0–6、USER 160–162、BYPASS 240；游戏 257–260、GAME USER 416–418。不得把其他产品预设表当成 MAGE 能力。

cmd21 PEQ payload 为 `[index, gainHi, gainLo, freqHi, freqLo, qHi, qLo, filter]`。gain 为大端有符号十倍 dB，频率为大端 Hz，Q 为大端百分之一。MAGE 滤波类型为 0/1/3/4/5/6。cmd23 全局增益采用同样的有符号十倍 dB。cmd34/53/54 使用一个无符号字节。

本轮只进行了源码、现有抓包和纯测试验证，未发送真实设备 SET。新增参数 SET 采用官方直接发送方式，另行 GET 确认；GET 只接受 BB 帧，防止迟到 AA 回显被当作成功读回。持久保存、重命名和角度写入未验证，不对外声称支持。


### 官方 MAGE 音乐与游戏页功能核对（2026-12-03）

[音乐页](https://fiiocontrol.fiio.com/next/hifi)与[游戏页](https://fiiocontrol.fiio.com/next/game)共用 MAGE 适配器。对应脚本为 `index-l-wBlDfJ.js`、`index-BijyJ4d8.js`、`eq-action-bar-config-DRQeblGR.js` 与 `index-Cctleu_f.js`。

| 功能 | 官方 MAGE 在线面板 |
| --- | --- |
| 音乐与游戏预设 | 7 个音乐预设、3 个音乐 USER、关闭 EQ、4 个游戏预设、3 个游戏 USER。USER 可改名、编辑 10 段 PEQ 与全局增益。 |
| 预设操作 | 两页提供刷新，USER 提供重置。MAGE 两页的 `save` 均为 `false`。 |
| 设备音效与麦克风 | 7.1 开关、声道角度、3D 增益、混响、麦克风开关和音量、LED 开关。3D 与混响是 0–10，7.1 关闭时禁用。 |
| 其他设备的选项 | 声道增益、麦克风监听与降噪不在 MAGE 专用控件中。 |

MAGE 在线面板调节后直接发送对应的 SET。共用适配器虽定义 cmd25 `PEQ_SAVE`，MAGE 页面当前不调用它。共用的 cmd25 编码仅容纳一个字节，无法按原值表达 416–418 游戏 USER 编号。设备掉电保留能力需要比较同槽断电前后的 GET。候选版提供本机备份和差异恢复，备份与比对均用 GET。恢复使用已有参数写入路径，不增加独立保存命令。

本轮实机只读快照为 PID 0x4022，EQ 旁路（240），7.1 关闭，全局增益 0.0、3D 10、混响 0、麦克风 89。此快照不包含自定义频段，无法证明断电持久性。
