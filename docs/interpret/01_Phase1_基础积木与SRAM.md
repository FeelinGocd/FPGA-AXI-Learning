# Phase 1 文件导读：基础积木、通用从机接口与完整 AXI4 SRAM

> **本阶段目标（✅ 已全部完成并全绿通过）**：造出后面做 Crossbar 和 SoC 必用的通用底层积木（刹车缓冲、同步/异步 FIFO、纯双口存储体），搭建可复用的三层解耦 AXI4 从机框架（`AXI4_slave_Bus` + `AXI4_EAMonitor` → `AXI4_slave_interface` → `AXI4_slave_SRAM`），并建立被动式 SVA 协议探针与 ModelSim 一键回归闭环。

---

## 1. `RTL/pkg/AXI4_common_pkg.sv` — 公共协议编码、结构体与纯函数库

- **不写它会出什么问题**：
  - AXI4 规范里写死的编码（如 `INCR = 2'b01`、`DECERR = 2'b11`、`EXOKAY = 2'b01`）若分散手写，既易抄错又难阅读；
  - SystemVerilog 的 `enum` 和 `struct` 是**强类型**：模块间通过端口互传通道结构体或枚举时，必须 `import` 自**同一个 `package`**。
- **它本质是什么**：
  - 独立于 `module` 的纯定义仓库（不产生硬件电路），包含：
    1. 全局默认位宽：`AXI4_ID_W = 4`、`AXI4_ADDR_W = 32`、`AXI4_DATA_W = 32`、`AXI4_STRB_W = 4`；
    2. 协议枚举：`axi4_burst_e`（`FIXED`/`INCR`/`WRAP`）、`axi4_resp_e`（`OKAY`/`EXOKAY`/`SLVERR`/`DECERR`）、`axi4_lock_e`（`NORMAL`/`EXCL`）；
    3. 五通道打包结构体：`axi4_aw_t`、`axi4_w_t`、`axi4_b_t`、`axi4_ar_t`、`axi4_r_t`（不含 `VALID/READY`，大幅简化端口并可直接塞进缓冲/FIFO）；
    4. 可综合纯函数：`axi4_next_addr`（统一处理 `FIXED`/`INCR`/`WRAP` 与非对齐首拍）与 `axi4_crosses_4kb`（判断 `INCR` 是否跨 4 KB 边界）。
- **为什么第 1 个写它**：SV 编译顺序要求 `package` 必须在所有模块之前编译，先把公共词汇表定好，后续所有模块直接复用。

---

## 2. `RTL/common/skidBuffer.sv` — 刹车缓冲（寄存器切片）

- **不写它会出什么问题**：
  - **时序爆炸**：Master → 译码 → 仲裁 → Crossbar → Slave 若纯组合直连 `VALID`/`DATA`/`READY`，关键路径过长；
  - **普通打拍会丢包**：下游第 T 拍拉低 `skid_outReady` 刹车，上游要到第 T+1 拍才看到 `skid_inReady = 0`，惯性滑行进来的那 1 笔数据若无备用寄存器接住就会直接丢失；
  - **组合死锁环**：多级模块级联时 `VALID`/`READY` 组合穿透易形成非法组合环。
- **它本质是什么**：
  - 英文 **Skid = 刹车打滑**。由 **1 个主输出寄存器 + 1 个备用兜底寄存器**组成的三态机（`EMPTY` / `BUSY` / `FULL`），全寄存输出（`skid_inReady / skid_outValid / skid_outData` 全由 FF 驱动），满速零气泡每拍过 1 笔，任意反压不丢包。
- **为什么不加 `AXI_` 前缀**：它是与具体总线协议无关的通用 Valid/Ready 积木，AXI4、AXI4-Stream、自定义流口都能直接复用。

---

## 3. `RTL/common/syncFifo_fwft.sv` & `RTL/common/asyncFifo_fwft.sv` — 首字直通同步/异步 FIFO

- **不写它会出什么问题**：
  - Crossbar 的写通道锁定队列、响应路由表、同 ID 记分牌需要“只要非空就能立刻看到队头元素”，普通 1 拍读延迟 FIFO 会让握手状态机非常别扭；
  - 后续若涉及跨时钟域（如外设慢时钟与高速总线时钟交互），则需要格雷码异步 FIFO 防亚稳态。
- **它本质是什么**：
  - **`syncFifo_fwft.sv`**：同钟域二进制圈计数指针 + FWFT（First-Word Fall-Through，首字直通）出口，`fifo_outValid = !rd_empty`，满时不直通（`fifo_inReady = !wr_full`），天然标准 Valid/Ready 握手；
  - **`asyncFifo_fwft.sv`**：格雷码读写指针 + 两级触发器 CDC 同步 + FWFT 出口，支持任意不同频率读写时钟域（已验证 100 MHz 写 / 71.4 MHz 读随机压测零丢包）。

---

## 4. `RTL/slave/AXI4_slave_default.sv` — 默认从机（非法地址兜底黑洞）

- **不写它会出什么问题**：
  - Master 一旦访问未命中任何从机的非法地址，若总线不拉 `READY` 也不回响应，CPU/DMA 会**永远死等挂死整颗芯片**。
- **它本质是什么**：
  - 读写完全独立的“礼貌拒收器”：写通道收完 `AW` 和整笔 `W`（直到 `WLAST`）后在 `B` 通道原样回 `ID + DECERR`；读通道按 `ARLEN + 1` 拍吐出全 `0 + DECERR` 并在末拍拉高 `RLAST`。

---

## 5. 分层解耦的通用 AXI4 从机框架与片上 SRAM

为了让后续所有新外设**无需复制粘贴总线代码、直接复用协议层**，本阶段将 AXI4 从机彻底拆成 3 层零耦合架构：

```text
                        AXI4_slave_SRAM（具体从机顶层）
          ┌───────────────────────────────────────────────────────┐
          │         AXI4_slave_interface（完整从机前端）           │
          │      ┌────────────────────────────────────────┐       │
 AXI4 ────┼──────┼─► AXI4_slave_Bus ──(local_wr/rd)───────┼──────► SRAM_dp_mem
 五通道    │      │    │ trig_AR / trig_AW / pass          │       │（纯存储内核）
          │      │    ▼                                   │       │
          │      │   AXI4_EAMonitor（ENABLE_EAMONITOR=1）  │       │
          │      └────────────────────────────────────────┘       │
          └───────────────────────────────────────────────────────┘
```

1. **`RTL/common/SRAM_dp_mem.sv`** — 纯伪双口同步存储体（1 拍读延迟），采用二维打包数组 `logic [STRB_W-1:0][7:0] mem` 实现按字节掩码写，完全不含任何 AXI 概念，上板可直接替换为 FPGA BRAM IP。
2. **`RTL/slave/interface/AXI4_slave_Bus.sv`** — 纯 AXI4 协议解析状态机：
   - 独立处理读（`IDLE_RD`/`DATA_RD`）与写（`IDLE_WR`/`DATA_WR`/`RESP_WR`）五通道握手与 `FIXED/INCR/WRAP` 地址递推；
   - 在握手当拍执行 **4 项 `SLVERR` 防呆检查**（保留 `burst==2'b11`、超宽 `size`、INCR 跨 4 KB、非法 WRAP 长度），出错时照常走完拍数不卡总线、屏蔽 `local_wrEn`/`local_rdEn` 并回 `SLVERR`；
   - 对外只输出 7 根通用本地读写线（`local_wr*` / `local_rd*`，携带完整 32-bit 字节地址），并留出 3 根纯控制线与 `AXI4_EAMonitor` 对接。
3. **`RTL/slave/interface/AXI4_EAMonitor.sv`** — 纯总线侧独占访问监视器（ARM AXI4 A7.2）：
   - 仅用于从机侧，按 `ID`（`0 ~ 15`）维护 16 行字节地址闭区间 `[startAddr, endAddr]` 记录表；
   - 独占读（`ARLOCK=1`）记账；普通写或放行独占写（`write_commit`）扫描 16 槽将地址区间重叠者作废；独占写（`AWLOCK=1`）查表输出 `AXI4_EAMonitor_pass`（普通写=1、独占命中=1、独占失败=0，无 `Bus -> EAM -> Bus` 组合环路）。
4. **`RTL/slave/interface/AXI4_slave_interface.sv`** — 通用从机协议前端：
   - 例化 `AXI4_slave_Bus` 并通过 `parameter bit ENABLE_EAMONITOR` 条件 `generate` 例化 `AXI4_EAMonitor`（设 `0` 时零面积裁剪并自动退化为普通从机）。
5. **`RTL/slave/AXI4_slave_SRAM.sv`** — 完整片上 SRAM 从机顶层：
   - 纯结构化例化 `AXI4_slave_interface + SRAM_dp_mem`，仅在连接口截字地址 `local_*Addr[ADDR_LSB +: MEM_ADDR_W]`，对外仅暴露标准 AXI4 五通道，可直接接入 Phase 2 Crossbar。

---

## 6. `src/tb/checkers/AXI4_protocol_chk.sv` — 可复用被动式 SVA 协议探针

- **不写它会出什么问题**：仅比对读写数据正确，抓不出“反压期间载荷抖动”、“`WLAST/RLAST` 拍数错位”、“普通事务误回 `EXOKAY`”等隐蔽协议违例；Phase 2 Crossbar 有 4 套接口，手写重复断言极易遗漏。
- **它本质是什么**：类似片上逻辑分析仪（ILA）的**纯仿真被动探针**（全端口 `input`，不综合、不驱动总线），一行例化即可在任意接口自动盯死：
  1. 复位期间五通道 `VALID` 全为 `0`；
  2. 五通道反压期间 `VALID` 保持且载荷 `$stable`；
  3. `WLAST` 拍数严格等于 `AWLEN + 1`（支持 `W` 提前于 `AW`）；
  4. `RLAST` 拍数严格等于 `ARLEN + 1`（按 ID 队列追踪，天然支持 Phase 2 多 ID 交错）；
  5. 普通事务（`AxLOCK=0`）禁回 `EXOKAY` 且每笔 `B/R` 必有在途 `AW/AR` ID；
  6. 可选 `CHECK_4KB` 跨界检查与 `NAME` 探针标签。

---

## 7. Phase 1 实战踩坑与工程复盘（Issues & Lessons Learned）

把 Phase 1 从手写到回归全绿过程中**真实踩过并彻底解决的坑**沉淀在这里，后面 Phase 2～4 直接避雷：

| 类别 | 踩过的坑 / 故障现象 | 根因分析 | 最终修复与铁律 |
| :--- | :--- | :--- | :--- |
| **`skidBuffer` 状态机** | 反压期间数据被清零；`FULL -> BUSY` 后卡死或漏收背靠背拍 | `always_ff` 头部默认清零了 `outData`；`BUSY` 漏掉 `is_burst` 路径、`!inValid && !outReady` 保持路径，以及 `FULL -> BUSY` 忘同步拉高 `inReady` | 数据寄存器在 `always_ff` 中**绝不默认清零**（保持原值兼顾反压稳定与低功耗）；背靠背/保持/满态退出 4 条分支完整覆盖 |
| **`AXI4_slave_default` 计数器** | `RREADY=0` 反压期间 `RCNT_r` 仍在倒计数；单拍时 `BID`/`RVALID` 晚 1 拍 | 用 `!read_done` 当递减条件（德摩根律陷阱：把 `RREADY=0` 也算进去了）；组合/时序出口拍数未对齐 | 拆出明确的 `read_streaming = (RCNT_r > 0) && RREADY` 和 `read_done = (RCNT_r == 0) && RREADY` |
| **1 拍同步读对齐** | 读出数据与 `RVALID` 错位 1 拍；突发读 `WRAP` 回绕错乱 | 把 `SRAM_rdEn` 放在 `always_ff` 里导致再慢 1 拍；就地递减 `AR_r.len` 破坏了 `axi4_next_addr` 的 `WRAP` 掩码计算 | `local_rdEn`/`local_rdAddr` 用 `always_comb` 在 `IDLE_RD`（首拍）与 `DATA_RD && read_streaming`（后续拍）提前 1 拍发出；`AR_r` 纯寄存原值，单独拆出 `cnt_r` 和 `next_addr_r` |
| **`SLVERR` 判定与时序** | 拿 `AR_r` 算 `read_error` 会慢 1 拍（若 `addr` 递推还会在突发中途误报跨 4 KB）；把 `R.id/resp/last` 放进 `else if (read_done)` 会晚 1 拍且漏前拍 | `IDLE_RD` 当拍 `AR_r` 里还是旧事务；`read_done` 当拍末拍已被主机采走，且 `RRESP` 必须每拍有效 | 组合逻辑直采总线输入 `AXI4_slaveBus_AR/AW` 算 `*_error`，在 `IDLE` 握手拍锁存 1-bit `*_error_r`；`R.id / R.resp / R.last` 直接由寄存信号组合输出，与 `RVALID` 同拍对齐 |
| **写使能门控与防污染** | `WVALID` 比 `AWVALID` 提前拉高、或非法写/失败独占写可能误改内存 | 早期 `wrEn` 未门控 `WREADY`、错误标志与独占放行标志 | `local_wrEn = WVALID && WREADY && !write_error_r && write_pass_r`，同时在 `IDLE_WR` 锁存 `write_pass_r`（不直连组合 `pass`） |
| **架构解耦与无组合环** | 早期把总线逻辑、SRAM 参数和 EAM 混在一个文件，语义耦合且易引入 `Bus -> EAM -> Bus` 组合路径 | EAM 曾依赖 `SRAM_wrEn` 和 `trig_AW` | 拆成 `AXI4_slave_Bus` + `AXI4_EAMonitor` → `AXI4_slave_interface` → `SRAM_dp_mem`；EAM 纯按字节区间判重，`AXI4_EAMonitor_pass = !write_isExclusive || write_exclusiveHit` 不依赖 `trig_AW`，彻底无组合环 |
| **验证激励合规性** | 挂载 `AXI4_protocol_chk` 后发现 `early_wvalid` 测试用例提前拉高 `WVALID` 却在握手前篡改 `W.data` | TB 自身违反了 AXI4 `WVALID && !WREADY` 载荷稳定铁律 | 提前拉高 `WVALID` 时直接送出首拍合法数据并保持稳定直至握手；探针立刻体现价值 |
| **ModelSim & TerosHDL 工具链** | `vlog -lint` 枚举比较报 `vlog-2577`；成员拼写错漏检；VS Code 多根工作区下 TerosHDL 找不到 `AXI4_common_pkg` | 2-bit `logic` 与 `enum` 直接比较触发 Lint 警告；TerosHDL 每次建空临时目录跑 `vlog` | 比较时显式强转 `axi4_burst_e'(...)`；脚本开启 `vlog -sv -lint -error 2623`；预编译 `sim/lint_work` 并在 TerosHDL ModelSim Arguments 中配置 `-L .../sim/lint_work` |

---

## 8. Phase 1 回归验证总览（5 套 TB 全绿）

| 测试平台 | 覆盖模块 | 回归结果 |
| :--- | :--- | :--- |
| `.\sim\run_sim.ps1 -Test skidBuffer_tb` | `skidBuffer` | **0 Err, 0 Warn, PASS**（TX=121, RX=121） |
| `.\sim\run_sim.ps1 -Test syncFifo_fwft_tb` | `syncFifo_fwft` | **0 Err, 0 Warn, PASS**（TX=182, RX=182） |
| `.\sim\run_sim.ps1 -Test asyncFifo_fwft_tb` | `asyncFifo_fwft` | **0 Err, 0 Warn, PASS**（TX=200, RX=200） |
| `.\sim\run_sim.ps1 -Test AXI4_slave_default_tb` | `AXI4_slave_default` | **0 Err, 0 Warn, PASS**（WR=22, RD=22） |
| `.\sim\run_sim.ps1 -Test AXI4_slave_SRAM_tb` | `AXI4_slave_SRAM` (`interface` + `Bus` + `EAMonitor` + `SRAM_dp_mem`) + `AXI4_protocol_chk` | **0 Err, 0 Warn, PASS**（9 组场景，WR=36, RD=59, `TB_ERR=0, CHK_ERR=0`） |
