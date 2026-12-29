# FPGA-AXI-Learning

> **项目定位**：基于已掌握的 **AXI4 完整协议（第 1～7 章）**，摆脱官方黑盒模板，采用 **SystemVerilog（工业级可综合 RTL 子集 + SVA 协议断言）** 与 **ModelSim 10.5** 从零手写全套片上互连与典型 IP，最终完成 Mini SoC 系统级集成与验证闭环。

---

## 1. 当前能力边界与知识盘点

| 模块分类 | 当前状态 | 已有协议支撑 | 剩余前置知识 |
| :--- | :--- | :--- | :--- |
| **AXI4 完整 Crossbar** | **零缺口，可直接开发** | Skid Buffer、4 KB 边界、同 ID 记分牌保序、写通道顺序、`AxQOS` 仲裁、`AxREGION` 译码、Default Slave（`DECERR`） | 无（不含延后的 ACE 一致性） |
| **AXI4 片上 SRAM（Memory Slave）** | **✅ Phase 1 已完成** | `INCR`/`WRAP`/`FIXED` 地址计算、`WSTRB` 字节掩码、`SLVERR` 防呆、按 ID 索引独占监视器（`AXI4_EAMonitor`）与三层解耦前端 | 无 |
| **AXI4 外设 Wrapper（Peripheral Slave）** | **零缺口，可直接开发** | 信号裁剪与防死锁、`AxREGION` 多窗口分流、`CACTIVE`/`CSYSREQ`/`CSYSACK` 低功耗握手 | 若挂在 APB 下，需补 APB 增量 |
| **AXI4 DMA / 无 Cache 精简 CPU Master** | **零缺口，可直接开发** | 4 KB 边界自动切分、非对齐首尾拍 `WSTRB`、`AxPROT`/`AxQOS`、多笔 Outstanding、`AxLOCK` 独占序列 | 流式口需补 AXI4-Stream |
| **AXI4-to-APB Bridge** | **差极小增量（1～2 小时）** | AXI4 Slave 接收突发、`WSTRB` 映射、`BRESP`/`RRESP` 回传 | APB3/APB4 两拍时序（`PSEL`/`PENABLE`/`PREADY`/`PSLVERR`/`PSTRB`） |
| **AXI4-Stream 点对点链路** | **差极小增量（半天内）** | `VALID`/`READY` 握手、`xLAST`、`WSTRB`/`xUSER` 概念复用 | `TKEEP` vs `TSTRB`、`TID`/`TDEST` 路由 |
| **带 Cache 的高性能 CPU 接口** | **明确延后** | 基础 Load/Store 与 `AxLOCK` | 待学完 Cache 架构后与 ACE 一并补齐（`AxCACHE`、`WRAP` 关键字优先、Write-Back） |

---

## 2. 技术栈与编码规范

- **命名规范**：协议主/从模块统一采用 `协议前缀_角色_模块名`（`文件名 = 模块名`），非协议通用积木不加 `AXI_` 前缀，例如 `AXI4_common_pkg.sv`、`skidBuffer.sv`、`AXI4_slave_SRAM.sv`、`skidBuffer_tb.sv`。
- **RTL 语言**：SystemVerilog（IEEE 1800 可综合子集）
  - 统一使用 `logic`、`always_ff`、`always_comb`、`package`、`typedef enum logic`、`typedef struct packed`。
  - 通过 `AXI4_common_pkg` 五通道打包结构体（`axi4_aw_t ~ axi4_r_t`）统一简化模块互联端口，兼顾工业 SV 开发效率与 Vivado / 国产 EDA 综合兼容性。
- **验证与仿真**：ModelSim 10.5（`vlog -sv` / `vsim -c`）+ PowerShell 一键回归脚本
  - 集成 **SVA 协议监视器**：自动检查 `VALID` 拉高后载荷稳定、突发不跨 4 KB、`WLAST` 拍数与 `AWLEN` 匹配。
  - 除功能正确性外，重点验证**异常反压**、**多 ID 并发**及**混流尾延迟（p99）**。

---

## 3. 仓库目录规划

```text
FPGA-AXI-learning/
├── RTL/
│   ├── pkg/                # AXI4_common_pkg.sv, AXI4_crossbar_pkg.sv 等全局协议与互联配置包
│   ├── common/             # skidBuffer.sv, syncFifo_fwft.sv, asyncFifo_fwft.sv, SRAM_dp_mem.sv
│   ├── slave/              # interface/(AXI4_slave_Bus, AXI4_EAMonitor, AXI4_slave_interface), AXI4_slave_SRAM, AXI4_slave_default, AXI4_slave_periphWrap
│   ├── crossbar/           # AXI4_addrDecoder.sv, AXI4_qosArbiter.sv, AXI4_rrArbiter.sv, AXI4_idScoreboard.sv, AXI4_crossbar_top.sv
│   ├── bridge/             # AXI4_toApb_bridge.sv, APB_slave_regs.sv
│   ├── stream/             # AXIS_data_fifo.sv, AXIS_width_gearbox.sv
│   ├── master/             # AXI4_master_dma.sv, AXI4_master_cpuBasic.sv
│   └── soc/                # SoC_mini_top.sv
├── src/
│   ├── tb/                 # 各模块定向 *_tb.sv、checkers/AXI4_protocol_chk.sv、系统级 TB
│   ├── pic/                # 架构图与波形截图
│   └── vivado/             # 综合/实现工程（可选）
├── sim/                    # ModelSim PowerShell 一键脚本与 filelists/*.f
└── docs/
    ├── pdf/                # AMBA AXI4 / AXI4-Stream / APB 官方及中文规范
    ├── interpret/          # 每份文件的设计导读与实战踩坑复盘
    └── web/                # 外部精选技术文章知识点沉淀（按 YYYYMMDD_标题 归档）
```

---

## 4. 四阶段工程推进计划

### Phase 1：SV 基础积木 + 完整 AXI4 Memory Slave（零缺口）

**目标**：平滑上手 SystemVerilog RTL & SVA，跑通第一个协议完备的 AXI4 从机与自动化回归。

- [x] **1.1 工程基建与公共包**：搭建 `sim/` ModelSim `-sv` 脚本；编写 `AXI4_common_pkg.sv`（突发类型、响应码枚举、通道结构体）。
- [x] **1.2 单通道握手机制**：手写 `skidBuffer.sv`（切断 `VALID`/`READY` 组合路径，无气泡全速流水）与 `syncFifo_fwft.sv` / `asyncFifo_fwft.sv`。
- [x] **1.3 SVA 协议监视器**：编写轻量级 `AXI4_protocol_chk.sv`，覆盖握手载荷稳定、4 KB 边界与 `WLAST` 拍数检查。
- [x] **1.4 完整 AXI4 SRAM 与 Default Slave**：手写 `AXI4_slave_SRAM.sv`（内部解耦为 `AXI4_slave_interface` [`AXI4_slave_Bus` + 可选 `AXI4_EAMonitor`] + `SRAM_dp_mem`，支持 `INCR`/`WRAP`/`FIXED`、非对齐与 `WSTRB`、`SLVERR` 防呆、独占访问）和 `AXI4_slave_default.sv`（返回 `DECERR`）。
- [x] **1.5 定向验证闭环**：在 ModelSim 中跑通单拍/INCR/WRAP/FIXED、非对齐 `WSTRB`、随机反压、`SLVERR` 防呆、独占读-改-写用例。

---

### Phase 2：完整版（非一致）AXI4 $2 \times 2$ Crossbar（零缺口）

**目标**：彻底摆脱官方黑盒 `Axi_Mux`，手写具备真实 SoC 特征的多主多从交换矩阵。

- [x] **2.1 地址译码与 Region**：手写 `AXI4_crossbar_pkg.sv` 与 `AXI4_addrDecoder.sv`，支持多 Slave 地址映射、输出 `AxREGION`，未命中自动路由至 Default Slave。
- [x] **2.2 仲裁器**：手写 `AXI4_qosArbiter.sv`，实现 `AxQOS` 优先级 + Round-Robin 轮询 + 老化（Aging）防饿死与反压锁定机制。
- [x] **2.3 跨 Slave 同 ID 记分牌**：手写 `AXI4_idScoreboard.sv`，保障同一 Master 相同 ID 事务跨不同 Slave 时不违背 AXI 保序规则。
- [x] **2.4 Crossbar 顶层集成**：手写 `AXI4_rrArbiter.sv` 与单层平铺全参数化 `AXI4_crossbar_top.sv`（内置 Default Slave + ID 高位主机标记 + 双 `syncFifo_fwft` 写突发保序 + 读写五通道独立并行）。
- [x] **2.5 并发与混流尾延迟验证**：接 2 颗真实 `AXI4_slave_SRAM` + 4 颗 `AXI4_protocol_chk` 探针，跑通并发、QoS 抢占、跨从机同 ID 保序、跨主独占访问、越界 `DECERR`、双 FIFO 写压测，并实测“DMA 16-beat 长突发 + CPU 流水单拍读”混流尾延迟（`QoS=1` avg 17.8 / p99 19 拍 → `QoS=15` avg 5.0 / p99 15 拍）。

---

### Phase 3：补齐协议增量 → AXI4-to-APB Bridge & AXI4-Stream 链路

**目标**：先用 1～2 小时补齐短协议增量笔记，解锁并实现剩余两个非 Cache 核心模块。

- [ ] **3.1 APB3/APB4 协议增量**：整理 `IDLE → SETUP → ACCESS`、`PREADY`、`PSLVERR`、`PSTRB` 笔记。
- [ ] **3.2 AXI4-to-APB 桥与外设**：手写 `APB_slave_regs.sv` 与 `AXI4_toApb_bridge.sv`（支持 AXI4 突发拆分为多笔单拍 APB 传输、`PREADY` 等待与 `PSLVERR → SLVERR` 映射）。
- [ ] **3.3 AXI4-Stream 协议增量**：整理 `TKEEP`/`TSTRB`、`TID`/`TDEST` 笔记。
- [ ] **3.4 Stream 数据流链路**：手写 `AXIS_data_fifo.sv`、`AXIS_width_gearbox.sv`（位宽转换）及 Source/Sink 随机高反压全通路验证，确保 `TLAST` 边界准确、无丢包。

---

### Phase 4：自定义 Master / 外设 IP 与 Mini SoC 集成

**目标**：摆脱 Vivado 模板手写 Master，完成“数据面高速 AXI + 控制面 APB 旁路”的 Mini SoC 联调。

- [ ] **4.1 自定义 AXI4 DMA Master**：手写 `AXI4_master_dma.sv`（支持任意长度搬运的 4 KB 边界自动切分、非对齐首尾拍 `WSTRB` 计算、多笔 Outstanding 流水）。
- [ ] **4.2 无 Cache 精简 CPU Master**：手写 `AXI4_master_cpuBasic.sv`（单拍 Load/Store + `AxLOCK` 独占序列）。
- [ ] **4.3 AXI4 外设寄存器 Wrapper**：手写 `AXI4_slave_periphWrap.sv`（`AxREGION` 控制/数据区分流 + `CACTIVE`/`CSYSREQ`/`CSYSACK` 低功耗握手状态机）。
- [ ] **4.4 Mini SoC 顶层与系统级验证**：搭建 `SoC_mini_top.sv`：
  $$\text{[CPU / DMA Master]} \longrightarrow \text{[AXI4 2×2 Crossbar]} \begin{cases} \longrightarrow \text{[AXI4 SRAM]} \\ \longrightarrow \text{[AXI4-to-APB Bridge]} \longrightarrow \text{[APB Slaves]} \\ \longrightarrow \text{[Default Slave (DECERR)]} \end{cases}$$
  验证 CPU 通过 APB 配置 DMA，DMA 在并发冲突下从 SRAM 搬运数据至目标外设。

> **后续扩展（学完 Cache 架构后）**：补齐带 Cache 的高性能 CPU Master（`AxCACHE` 分配策略、`WRAP` 关键字优先、Write-Back）及 ACE/I/O 一致性实验。

---

## 5. SystemVerilog 与 AXI 参考资料

- **SV RTL 建模中文权威书籍**：《使用SystemVerilog进行RTL建模：基于SystemVerilog的ASIC与FPGA设计》（Stuart Sutherland 著，慕意豪 译，科学出版社，2025）
- **SV 验证与断言中文参考**：《SystemVerilog 验证——测试平台编写指南》（绿皮书）；B 站“路科验证”SV 公开课
- **SV 在线速查**：[ChipVerify SystemVerilog](https://www.chipverify.com/systemverilog/systemverilog-tutorial) / [Verification Guide SVA](https://verificationguide.com/systemverilog/systemverilog-assertions/) / [Sunburst Design Papers](https://www.sunburst-design.com/papers/)
- **工业级开源 AXI4 SV 标杆**：[PULP Platform `axi`](https://github.com/pulp-platform/axi)
- **本仓库文章沉淀**：[docs/web/README.md](./docs/web/README.md)

---

## 6. 交付物验收 Checklist

- [x] **Phase 1**：`skidBuffer.sv` + `AXI4_slave_SRAM.sv`（含 `AXI4_slave_interface` + 可选 `AXI4_EAMonitor.sv`）+ SVA 协议探针 `AXI4_protocol_chk.sv` 全绿
- [x] **Phase 2**：`AXI4_crossbar_top.sv` + 并发/竞争/混流 p99 延迟仿真回归（无死锁、保序正确、4 路 SVA 探针 0 违例）
- [ ] **Phase 3**：`AXI4_toApb_bridge.sv` + `AXIS_data_fifo.sv` / `AXIS_width_gearbox.sv` 全通路高反压无丢包
- [ ] **Phase 4**：`AXI4_master_dma.sv` + `SoC_mini_top.sv` 端到端系统级仿真通过
