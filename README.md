# NetSpeed

macOS 菜单栏实时网速监控。原生 Swift，零第三方依赖。

![菜单栏](screenshots/menubar.png)

状态栏双行显示实时上传 / 下载速率；点击展开面板，列出当前网速占用最高的应用。走代理的流量会自动归到真正发起请求的应用，而不是算在代理内核头上。

![面板](screenshots/panel.png)

## 功能

- 状态栏实时显示 `↑ 上传` / `↓ 下载` 速率，双行紧凑布局（约 50pt 宽）
- 点击弹出面板：总速率、累计流量、应用列表（图标 + 名称 + **进程 ID** + 上下行速率 + 占比条）
- 列表默认显示**全部**进程，行数决定面板高度，最多 6 行，超出后可滚动
- 两个 tab：
  - 全部：最近 10 分钟有过网络活动的所有进程，速率已归零的也保留，方便回看刚才谁在动网
  - 总量：按累计收发字节排行，看这一段时间谁用得最多
- **置顶进程**：鼠标悬停任意行，右侧出现图钉，点一下钉到列表最上面；再点取消。置顶与 tab 无关，三个 tab 都生效
  - 按进程名持久化，重启程序后依然置顶
  - 进程退出后保留占位行（数值为 0），位置不会跳；最多钉 8 个
- **代理内核自身不占榜**：纯转发时 `verge-mihomo` / `mihomo` 这类内核不会出现在列表里，也不受 10 分钟活动窗口影响——被判定为纯转发后立刻从活动表里清掉，不会以 `↓0 ↑0` 的形式复活
- **网络响应探测与变色**：每 5 秒发一个 HEAD 请求测往返耗时（毫秒）。探测目标和读数放在面板顶部中央同一块里：上面 `百度 | Google` 分段（点一下切换并立刻重测，选择会记住），下面 `响应 123 ms`
  - 正常：图标跟随系统深浅色，面板顶部中央显示 `响应 42 ms`
  - 偏慢：图标**变黄**，面板里响应数值同步变黄
  - 很慢 / 连续两次超时：图标**变红**，面板显示 `超时`
  - 阈值按目标区分（百度国内直连，Google 走代理通常更慢）：

    | 目标 | 正常 | 偏慢（黄） | 异常（红） |
    |---|---|---|---|
    | 百度 `baidu.com` | < 400ms | 400–1500ms | > 1500ms 或连续 2 次失败 |
    | Google `google.com/generate_204` | < 2500ms | 2500–4500ms | > 4500ms 或连续 2 次失败 |

  - 带滞回（如百度 黄→绿要 < 280ms），避免在阈值附近来回闪色
  - 切换目标时清空旧基线并立刻重测一次，过期的旧响应会被丢弃
- **代理流量拆分**：Clash / Mihomo 类代理内核转发的流量，还原到发起应用名下
- 面板打开时才采集 per-app 数据，关闭后自动停止，省 CPU
- **数值和排序都做了平滑**：
  - 读数用指数滑动平均（α=0.3），不会每秒乱跳
  - **排序不吃瞬时值**，吃一条约 8 秒半衰的慢速 EMA，并且按 2 的幂分档（`34K` 与 `32K` 同档）——同一档内沿用上一轮名次，只短暂抖动不会让行上下乱窜，持续的变化才换位

## 原理

| 数据 | 来源 | 说明 |
|---|---|---|
| 总速率 | `getifaddrs` 读网卡计数 | 只统计 `en*` / `pdp_ip*` / `bridge*`，排除 `lo0`、`utun*`、`awdl0` 等虚拟接口，显示网卡真实吞吐 |
| 直连流量 | `/usr/bin/nettop -P -L 1 -t external` | 系统自带，**不需要 root、不需要 Network Extension 权限**。`-t external` 排除 loopback |
| 代理流量 | Clash `/connections` 接口 | 每条连接自带 `process` / `processPath`，是唯一能回答「这条连接属于哪个应用」的数据源 |
| 进程 ID | `proc_listallpids` + `proc_name` | nettop 的进程表只含绑定真实网卡的进程，走代理的进程不在里面，所以 pid 单独用 libproc 反查 |

「总量」tab 的累计值：直连部分取 nettop 的进程计数（进程启动以来的收发字节），代理部分由 Clash 侧逐轮累加 delta（连接关闭已累计的不会丢）。两者相加即为该进程的总用量。

三者都是累计值，程序自己做差分得到每秒速率，并对计数器回退（进程重启、网卡重连）和异常超大值做了保护。

## 代理流量拆分

### 为什么需要

应用连代理时走的是 `127.0.0.1:7897` 这类本地端口，属于 loopback。`-t external` 排除了 loopback，所以这部分流量在网卡上只能看到「代理内核转发出去」的那一份，全部记在代理头上——面板会出现 `verge-mihomo` 独占榜首、其他应用全是零的情况。

拆不出来的原因是本质性的：代理连接多是一次性短连接，断开后系统计数就消失了。实测 loopback 视角下代理内核自身显示 38MB，所有客户端加起来只有几百 KB。

### 怎么做的

代理内核的 `/connections` 接口保留每条活跃连接的 `id`、`upload`、`download`、`metadata.process`。程序每秒拉一次，按连接 id 做差分，即使连接随后关闭，已经累加的字节也不会丢。

合并逻辑：

- 各应用真实速率 = nettop 直连速率 **+** Clash 代理速率
- 代理内核行 = 网卡速率 − 它替别人转发的量；残留的加密开销（几个百分点）会被过滤，纯转发时不占榜单
- 进程名匹配：nettop 的名字截断到 16 字符，Clash 给的是完整名，用前缀互相匹配（`Google Chrome H` ↔ `Google Chrome Helper (Aperitif)`）

### 开启方式

Clash Verge → 设置 → 端口设置 →「外部控制」开关，端口填 `9097`。

或在 Merge 配置里加：

```yaml
external-controller: 127.0.0.1:9097
secret: "netspeed-local"
```

程序会自己从 Verge 的 `config.yaml` 读地址和 secret，不需要在 NetSpeed 里填任何东西。

**没开也能用**：探测失败自动退回「代理内核独占榜首」的原始行为，不会报错；连续失败 3 次后进入 30 秒冷却，避免每秒卡在超时上。

## 构建

```bash
cd /Users/kangkang/WorkBuddy/2026-12-08-14-24-01/NetSpeed
./build.sh
```

产物 `NetSpeed.app`（ad-hoc 签名），双击即可运行。第一次运行如果被 Gatekeeper 拦，右键 → 打开。

## 安装为常驻工具

```bash
cp -R /Users/kangkang/WorkBuddy/2026-12-08-14-24-01/NetSpeed/NetSpeed.app /Applications/
open /Applications/NetSpeed.app
```

开机自启：系统设置 → 通用 → 登录项 → 添加 `NetSpeed.app`。

## 已知限制

- **菜单栏空间**：macOS 在菜单栏放不下时会自动把状态栏项收起，只留一个 `《` 溢出指示器。如果看不到 NetSpeed，按住 `⌘` 拖动图标把它排到靠右的可见位置，或先隐藏几个不常用的菜单栏图标。
- **多显示器**：状态栏项落在启动时的活跃屏幕上。程序启动时会先激活一次，尽量让图标回到主屏。
- **只支持 Clash 系内核**：Surge / sing-box 的接口格式不同，暂未适配；未开 API 时代理流量仍会算在内核头上。
- **极短连接会漏一点**：新出现的连接首轮只做基线，短于 1 秒的一次性请求可能统计不到。
- **个别行没有 PID**：代理侧只给进程名，libproc 也反查不到时不显示 pid，其余信息正常。
- **响应探测本身有流量**：每 5 秒 2 个 HEAD 请求，约几百字节；NetSpeed 自己的这条流量已从列表里过滤掉，不会出现在榜单里。
- **退出**：点面板右下角「退出」。程序没有 Dock 图标，不会出现在程序坞里。

## 开发辅助

`Tools/main.swift` 是离线渲染脚本，把面板渲染成 PNG 便于调版式，不参与 app 构建：

```bash
swiftc -O -disable-sandbox -swift-version 5 -o /tmp/preview_render \
  Sources/AppIcons.swift Sources/Format.swift Sources/InterfaceSampler.swift \
  Sources/PerAppSampler.swift Sources/ClashClient.swift Sources/SpeedMonitor.swift \
  Sources/ProcessIndex.swift Sources/PinStore.swift Sources/NetworkHealth.swift \
  Sources/PopoverView.swift Tools/main.swift
/tmp/preview_render
```

> `-disable-sandbox`：新版 Swift 的宏插件（`@State` 等）要通过 `sandbox-exec` 拉起 `swift-plugin-server`，在受限环境里 `sandbox_apply` 会被拒，导致 `produced malformed response`。加这个开关即可，`build.sh` 里也已加上。

输出 `/tmp/popover_light.png` 与 `/tmp/popover_dark.png`。
