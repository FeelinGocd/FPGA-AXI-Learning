# Phase 4 文件导读：自定义 Master IP 与 Mini SoC 系统集成

> **本阶段目标**：彻底告别 Vivado 自动生成的 `M_AXI` 黑盒模板，亲手写出工业级 AXI4 Master（DMA + 精简 CPU）和带低功耗握手的外设 Wrapper，最后把前面 3 个阶段的所有模块拼成一颗可端到端仿真的 Mini SoC。

---

## 1. `RTL/master/AXI4_master_dma.sv` — 自定义 AXI4 DMA 引擎

- **不写它会出什么问题**：
  - 以前接加速器时直接用 Vivado 自动生成的 AXI Master 模板，往往只支持固定对齐、固定长度、单笔 Outstanding，而且一跨 **4 KB 边界**就会违反 AXI4 铁律导致总线挂死或数据写飞。
  - 在真实系统里，软件可能下发任意搬运指令（例如：从非对齐地址 `0x0000_0FF3` 开始，搬运 `1000` 字节到 `0x0000_2005`）。
- **它本质是什么**：
  - 一个**真正能直接拿去给你的卷积/2D GPU 加速器复用的 DMA 核心**：
    - **自动 4 KB 边界切分器**：在发起每一笔突发前，自动计算“距离下一个 4 KB 边界还剩多少字节”与“最大突发长度”，取较小值切分，保证永远不跨 4 KB；
    - **非对齐首尾拍 `WSTRB` 计算**：根据起始地址低位和末尾剩余字节，自动生成首拍和尾拍的字节写掩码；
    - **多笔 Outstanding 流水**：读通道不等上一笔数据全回来就可以连续发多笔 `AR`，把总线带宽真正吃满。

---

## 2. `RTL/master/AXI4_master_cpuBasic.sv` — 无 Cache 精简 CPU 访存单元

- **不写它会出什么问题**：
  - Mini SoC 里除了搬大数据的 DMA，还需要一个发控制指令（配置寄存器、清中断）和原子同步的“大脑”来和 DMA 并发抢总线。
- **它本质是什么**：
  - 一个不带 Cache 的精简 CPU 访存接口模型（带指令队列激励口），负责：
    - 发起单拍 Load/Store 读写（高 `AxQOS`、控制面流量）；
    - 发起 **`AxLOCK = 1` 独占读 → 独占写（`LDREX`/`STREX`）** 序列，直接对接 Phase 1 的 `AXI4_EAMonitor` 验证多主原子锁竞争。
  - *(说明：带 Cache 的高性能 CPU 接口涉及 `AxCACHE` 分配策略、`WRAP` 关键字优先和 Write-Back 状态机，明确留到学完 Cache 架构后再扩展。)*

---

## 3. `RTL/slave/AXI4_slave_periphWrap.sv` — 带低功耗握手的 AXI4 外设包装器

- **不写它会出什么问题**：
  - 落地 AXI4 第 7 章的两个真实工程痛点：
    1. 很多外设既有“控制寄存器区”又有“内部数据 FIFO 区”，如果只靠地址低位硬译码很乱，用 Crossbar 送来的 **`AxREGION`** 就能直接一拍分流；
    2. 系统想给空闲外设关时钟省电（Clock Gating）时，如果直接暴力切掉 `ACLK`，外设正在回一半的 `R` 或 `B` 响应就会卡死整个总线！
- **它本质是什么**：
  - 复用 Phase 1 通用从机前端 `AXI4_slave_interface`（`ENABLE_EAMONITOR = 0`）搭出的标准 AXI4 外设外壳：
    - 按 `AxREGION` 把事务分流到控制区/数据区；
    - 实现第 7 章的 **`CACTIVE` / `CSYSREQ` / `CSYSACK` 低功耗握手状态机**：当系统请求休眠（`CSYSREQ = 0`）时，如果外设还有未完成事务，先拒绝或等当前事务全部收尾清零，再拉低 `CSYSACK = 0` 允许安全关时钟。

---

## 4. `RTL/soc/SoC_mini_top.sv` — Mini SoC 系统顶层

- **不写它会出什么问题**：
  - 单个模块自己跑通，不代表拼成一个真实 SoC 就能正常工作——多主并发竞争、跨路径顺序、非法地址兜底、控制面与数据面分流，只有在系统级联调里才能真正暴露并验证。
- **它本质是什么**：
  - 把全项目所有手写模块组装成一颗小型 SoC：
    - **双主机**：CPU Master + DMA Master；
    - **互连核心**：AXI4 $2\times 2$ Crossbar；
    - **三类从机**：高速片上 `AXI4 SRAM`（数据面）、`AXI4-to-APB Bridge → APB Slaves`（控制面旁路）、`Default Slave`（非法地址兜底）。
- **端到端系统级验证剧本**：
  1. CPU 通过 APB 旁路配置 DMA 源地址、目的地址和搬运长度并启动 DMA；
  2. DMA 从 SRAM 连续大突发搬运数据，同时 CPU 并发读写 SRAM 和 APB 寄存器、并故意发一笔非法地址验证 `DECERR`；
  3. 全程挂载 `AXI4_protocol_chk`（SVA），验证零死锁、零协议违例、数据 100% 一致。
