# 工程文件设计导读（`docs/interpret/`）

> **本目录的作用**：在写任何一行 RTL 代码之前，先把**“这份文件是干嘛的、不写它会出什么硬件问题、它本质是什么电路、为什么要放在这个阶段写”**用大白话讲透，绝不凭空抛概念。

---

## 一、全工程目录与文件职责总览

整个仓库按**从底层零件到顶层系统（单向依赖）**组织：

```text
RTL/pkg/        ──► 公共类型与编码仓库（最底层，不含硬件电路，最先编译）
RTL/common/     ──► 与协议无关的通用硬件积木（刹车缓冲、同步/异步 FIFO、纯双口 SRAM 存储体）
RTL/slave/      ──► 从机 IP（interface/ 通用前端 + 片上 SRAM、默认从机、外设包装器）
RTL/crossbar/   ──► 多主多从交换矩阵（地址译码、仲裁、同 ID 保序记分牌）
RTL/bridge/     ──► 协议转换桥与低速 APB 外设（控制面旁路）
RTL/stream/     ──► 无地址高速数据流模块（AXI4-Stream FIFO / 位宽转换）
RTL/master/     ──► 主动发起事务的主机 IP（自定义 DMA、精简 CPU 访存单元）
RTL/soc/        ──► 把上面所有模块拼起来的 Mini SoC 顶层
src/tb/         ──► 各模块 Testbench + 可复用的 SVA 协议检查器
sim/            ──► ModelSim 一键脚本与编译顺序清单（filelists/*.f）
```

---

## 二、分阶段详细导读

| 导读文档 | 覆盖阶段 | 核心解答 |
| :--- | :--- | :--- |
| [01_Phase1_基础积木与SRAM.md](./01_Phase1_基础积木与SRAM.md) | **Phase 1（✅ 已完成）** | 为什么先写 `AXI4_common_pkg`、`skidBuffer`、`syncFifo_fwft`/`asyncFifo_fwft`、`SRAM_dp_mem`、`AXI4_slave_default`、`AXI4_slave_interface`（`Bus` + `EAMonitor`）、`AXI4_slave_SRAM` 与 `AXI4_protocol_chk`，以及 Phase 1 全程实战踩坑复盘 |
| [02_Phase2_AXI4交换矩阵Crossbar.md](./02_Phase2_AXI4交换矩阵Crossbar.md) | **Phase 2** | 为什么不能直接用普通多路选择器拼 Crossbar？译码、仲裁、同 ID 记分牌、写锁定各自防什么坑？ |
| [03_Phase3_协议桥与数据流.md](./03_Phase3_协议桥与数据流.md) | **Phase 3** | 为什么低速外设要走 APB 旁路？AXI4-Stream 为什么不要地址，FIFO 和位宽转换解决什么痛点？ |
| [04_Phase4_自定义Master与MiniSoC.md](./04_Phase4_自定义Master与MiniSoC.md) | **Phase 4** | 为什么要手写 DMA 摆脱 Vivado 模板？低功耗握手防什么事故？Mini SoC 怎么把全套串起来？ |

---

## 三、配套工具文件说明

### 1. `sim/run_sim.ps1`（ModelSim 一键编译仿真脚本）
- **为什么需要它**：SystemVerilog 要求严格按“先 `package` → 再 RTL → 最后 Testbench”的顺序编译，手动敲命令很容易漏顺序或忘加 `-sv`。
- **它做什么**：自动读取 `sim/filelists/<测试名>.f`，先用 `vlog -sv -lint` 检查语法和潜在硬件陷阱（位宽截断、悬空端口、意外 Latch），再用 `vsim -c` 跑命令行回归；加 `-Gui` 可直接拉起 ModelSim 波形窗口。

### 2. `sim/filelists/<测试名>.f`（编译文件清单）
- **为什么需要它**：把每个仿真需要的文件按正确编译顺序固定下来，跟芯片公司 VCS / Xcelium 的 `-f filelist.f` 工程规范完全一致，以后团队协作或自动化回归不会乱。
