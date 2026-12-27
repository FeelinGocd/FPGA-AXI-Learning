# SoC 片上互连技术：APB、AHB、AXI 总线协议与 Ring、Crossbar 架构

- **来源链接**：https://mp.weixin.qq.com/s/xrbcVf9L1PL_oallkvnJzQ
- **作者**：半导体行业报告
- **收录日期**：2026-12-14
- **关联主题**：片上互连演进、拓扑对比、APB / AHB / AXI 协议对比、分层总线架构

---

## 核心结论

随着工艺微缩，全局金属连线延迟不降反升，通信功耗最高可达芯片总功耗的 50%，SoC 设计已从“计算中心”转向**以通信为中心（Communication-centric Design）**。片上互连的本质是在**带宽、延迟、并行能力、功耗与布线成本**之间做系统级权衡。

---

## 一、为什么片上互连成为核心瓶颈？

工艺从 130nm 演进至 50nm 时，逻辑运算显著变快，但长距离全局互连延迟反而大幅增加（通信与运算延迟比从约 2:1 扩大到 9:1）：

| 技术指标 | 130nm | 50nm | 变化趋势 |
| :--- | :--- | :--- | :--- |
| 32-bit ALU 运算延迟 | 650 ps | 250 ps | 大幅下降 |
| 32-bit 寄存器读取延迟 | 325 ps | 125 ps | 大幅下降 |
| 8 KB RAM 读取延迟 | 780 ps | 300 ps | 大幅下降 |
| 10 mm 片上数据传输延迟 | 1400 ps | 2300 ps | 明显上升 |
| 20 mm 片上数据传输延迟 | 2800 ps | 4600 ps | 明显上升 |

---

## 二、常见片上互连拓扑与仲裁机制

从点对点连接（扩展性差）演进到统一地址映射（Memory Mapping）的系统总线后，常见四大基础拓扑如下：

| 互连拓扑 | 核心优势 | 主要局限 |
| :--- | :--- | :--- |
| **Shared Bus（共享总线）** | 结构简单、布线资源少 | 同一时刻只能处理一项事务 |
| **Ring（环形互连）** | 连接成本较低、支持并发事务 | 远距离通信跳数多、延迟较大 |
| **Crossbar（交叉开关）** | 高吞吐量、支持多路径并行通信 | 布线资源及硬件面积成本较高 |
| **Hierarchical Bus（分层总线）** | 支持分层通信、减少高速/低速资源竞争 | 需要总线桥接及协议转换 |

- **常见仲裁机制**：固定优先级（Fixed Priority）、轮询（Round-Robin）、时分复用（TDMA）、随机仲裁等。

---

## 三、AMBA 三大总线协议演进与对比

### 1. APB（Advanced Peripheral Bus）
- **定位**：UART、GPIO、Timer 等低速控制外设，硬件复杂度极低。
- **时序**：非流水线两阶段传输——**Setup Phase（建立阶段）** + **Access Phase（访问阶段）**，至少 2 个时钟周期；通过 `PREADY` 插入等待周期，`PSLVERR` 反馈传输错误。
- **核心信号**：`PCLK`、`PADDR`、`PSEL`、`PENABLE`、`PWRITE`、`PWDATA`、`PRDATA`、`PREADY`、`PSLVERR`。

### 2. AHB（Advanced High-Performance Bus）
- **定位**：高速处理器与存储器互连。
- **核心提速手段**：
  - **流水线传输（Pipelining）**：当前事务的数据阶段与下一事务的地址阶段重叠，无等待时可达每周期 1 笔传输。
  - **突发传输（Burst）**：单次地址指定连续多拍数据。
  - **更宽数据总线**：100 MHz 下理论单向带宽：32-bit → 400 MB/s，64-bit → 800 MB/s，128-bit → 1.6 GB/s，256-bit → 3.2 GB/s。

### 3. AXI（Advanced eXtensible Interface）
- **定位**：多核 CPU、加速器、高性能 SoC。
- **核心特性**：五大独立通道（AW/W/B/AR/R）、地址与数据解耦、独立读写并行、Multiple Outstanding、Out-of-Order 乱序完成、`VALID`/`READY` 独立握手流控。
- **重要概念**：AXI 本质上是 **IP 模块接口协议**，并不限定底层物理互连拓扑（底层可以是 Crossbar、Ring、Tree 或 Mesh）。

### 4. 三大总线横向对比

| 技术特征 | APB | AHB | AXI |
| :--- | :--- | :--- | :--- |
| 性能定位 | 低速 | 高速 | 高性能 |
| 流水线传输 | 不支持 | 支持 | 支持 |
| Burst 突发传输 | 不支持 | 支持 | 支持 |
| 独立读写通道 | 不支持 | 不支持 | 支持 |
| Multiple Outstanding | 不支持 | 不具备 AXI 式机制 | 支持 |
| Out-of-Order 乱序完成 | 不支持 | 不支持 | 支持 |
| 硬件复杂度 | 低 | 中等 | 较高 |
| 典型应用 | UART、GPIO、Timer | 处理器、存储器 | 多核 CPU、加速器、高性能 SoC |

---

## 对 AXI 学习的启发

- 完整验证了分层互连思路：**高速主干用 AXI Crossbar，低速外设通过 AXI-to-APB Bridge 挂在 APB 下**，既避免低速外设拖慢高速总线，又控制了硬件复杂度。
- 文中的 APB 信号表和 Setup/Access 两阶段概念正好对应我们即将补齐的 **APB 协议增量与 AXI-to-APB Bridge** 模块。
