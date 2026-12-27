# Chiplet 已有 D2D，为什么还需要跨 Die NoC？

- **来源链接**：https://mp.weixin.qq.com/s/QrotScXy6Nvf6TL5bcqSNw
- **作者**：立哥谈芯
- **收录日期**：2026-12-14
- **关联主题**：Chiplet、UCIe / D2D、跨 Die NoC、虚拟通道与 Credit 流控、分层 NUMA 地址映射

---

## 核心结论

D2D（如 UCIe）解决的是“如何把多颗 Chiplet 在物理上连起来”，而跨 Die NoC 架构决定的是“这些 Chiplet 如何协同工作以及系统能扩展到什么规模”。在单 Die SoC 中集中在片内 NoC 完成的**协议转换、流量隔离与流控、地址映射、拓扑路由**，进入 Chiplet 时代后必须重新分配到 NoC、D2D 控制器与各颗 Chiplet 上。

---

## 一、跨 Die 传输：AXI 事务边界 vs 原生 NoC 协议延伸

常见的非一致性跨 Die 互连有两种架构路线：

1. **标准 AXI 事务边界**：`Die 1 NoC → AXI → D2D Controller → PHY → 远端 Die → AXI → Die 2 NoC`
   - 优点：模块边界清晰，NoC 与第三方 D2D 控制器可独立开发和替换，利于跨厂商 Chiplet 复用。
   - 代价：片内 NoC 内部携带的虚拟通道（VC）、拥塞反馈、内部 QoS 等精细属性，在 Die 边界恢复为标准 AXI 时可能丢失或需要额外映射。
2. **原生 NoC 协议延伸**（如 Arteris FlexGen Multi-Die）：`NoC Fabric → 专用 D2D Controller（直接封装为可配置 FLIT）→ PHY Adapter → PHY → 远端 Die`
   - 优点：不在 Die 边界恢复 AXI 事务，直接把 NoC 内部协议和流控/QoS 属性延伸到远端 Die，利于同系统多颗 Chiplet 的深度协同。

| 设计维度 | AXI 事务边界 | 原生 NoC 协议延伸 |
| :--- | :--- | :--- |
| IP 集成 | 标准接口，模块相对独立 | 需要兼容的内部传输协议 |
| 协议处理 | 存在事务转换与封装 | 直接封装 NoC 内部协议为 FLIT |
| 流量管理 | 需要处理属性映射 | 保留内部 VC、QoS、拥塞反馈等属性 |
| Chiplet 复用 | 强调独立集成与跨平台复用 | 强调同系统级协同优化 |

---

## 二、D2D 带宽足够，为何仍需重新设计流控？

当 Compute Die 内的 **CPU（延迟敏感）**、**NPU（持续大带宽）**、**ISP（实时性）** 共用同一条 D2D 链路访问 Memory Die 时：

- **队头阻塞（HOL Blocking）**：若不同流量共享同一个 FIFO，NPU 事务因远端接收资源不足阻塞时，会卡住后面原本可发送的 CPU 事务。
- **虚拟通道（VC）+ Credit 流控**：例如 FlexGen D2D Controller 支持最多 8 个独立收发 VC，通过 Credit 机制流控，并延伸 Urgency / Pressure / Hurry 等 QoS 机制，使不同流量逻辑上独立排队而无需铺多条物理链路。
- **Credit 窗口决定持续有效带宽**：在基于 Credit 的链路上，持续传输能力不仅取决于 PHY 带宽，还受 Credit 往返延迟限制：
  $$W \ge B \times T_{\text{credit}}$$
  - $W$：可用 Credit 对应的在途数据窗口
  - $B$：目标传输带宽
  - $T_{\text{credit}}$：Credit 返回的往返延迟
  - **算例**：维持 $32\,\text{GB/s}$ 有效带宽、$T_{\text{credit}} = 100\,\text{ns}$ 时，在途窗口至少需要 $3.2\,\text{KB}$，否则链路会因等待 Credit 返回而产生空闲气泡。

---

## 三、多 Chiplet 共享地址空间：分层 NUMA 地址映射

在多 Die 一致性系统（如 Arteris Ncore Multi-Die，通过 GIU + AMBA CXS.B 连接 D2D）中，如果每颗 Die 都保存全系统所有远端 Die 内部的细粒度地址映射，随着 Chiplet 组合变化会产生强耦合。

- **分层解码机制**：每颗 Chiplet 只维护本地地址映射表，事务每跨越一次 Chiplet 边界就重新解码一次。
  - **第一级（发起端）**：只判断目标地址归属哪颗 Chiplet（如 `0x0000–0x3FFF` → Chiplet 0，`0x4000–0x7FFF` → Chiplet 1，`0x8000–0xBFFF` → Chiplet 2），将事务发往对应 GIU。
  - **第二级（接收端）**：事务进入 Chiplet 1 后，再由 Chiplet 1 的本地 NoC 解码到具体内存接口（如 `0x4000–0x5FFF` → DMI0，`0x6000–0x7FFF` → DMI1）。
- **价值与注意**：降低 Chiplet 间架构耦合（远端内部内存划分变动不影响其他 Die）；但统一地址空间不等于统一访存延迟，仍需考虑跨 Die 访问的 NUMA 延迟特征。

---

## 四、同一颗 Chiplet 复用构建不同规模产品

物理版图复用不等于架构直接复用，需要三个层次协同：

1. **物理层**：Die 摆放、封装旋转与引脚适配（如 UCIe 的 **Pin Swapping**）。
2. **互连层**：物理旋转后逻辑端口关系改变，需引入 **Port Renaming** 重映射 GIU 逻辑端口；同时支持直连路由、经过中间 Die 转发路由、多链路交织等不同拓扑（双 Die 直连 / 四 Die Mesh / 全连接）。
3. **系统层（Sub-Assembly）**：架构设计阶段预先定义合法的 Die 子组合（例如同构 4 Die / 2 Die / 1 Die；异构系统则必须保留关键 Memory/IO Die），才能保证复用同一颗 Die 拼出不同规格产品。

---

## 对 AXI 学习的启发

- 单 Die 的 `AxREGION` / 地址译码思想在多 Die 中自然演进为**分层地址解码**。
- 在设计 AXI Crossbar 或跨桥通信时，除了关注峰值带宽，也要关注 **FIFO 深度 / 在途事务窗口（Outstanding × 往返延迟）** 是否足以填满流水线，以及不同流量共享 FIFO 引发的队头阻塞问题。
