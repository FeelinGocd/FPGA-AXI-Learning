# Phase 2 文件导读：完整版（非一致）AXI4 $M \times S$ Crossbar

> **本阶段目标**：彻底拆解官方黑盒 `Axi_Mux` / `AXI Interconnect`，把 AXI4 规范第 1～7 章里最硬核的互连机制亲手拆成 5 个清晰积木并单层平铺拼装成全参数化 $M \times S$（默认 $2 \times 2$）交换矩阵，最后接 2 颗真实 `AXI4_slave_SRAM` + 4 颗 `AXI4_protocol_chk` 探针实测并发、保序与混流尾延迟。

---

## 0. `RTL/pkg/AXI4_crossbar_pkg.sv` — 片上互联全局配置包

- **职责**：全工程唯一拓扑与地址地图维护处（`import AXI4_common_pkg::*;`），集中定义 `AXI4_NUM_MASTERS`、`AXI4_NUM_SLAVES`、`AXI4_DEFAULT_SLAVE_ID`、`AXI4_TOTAL_SLAVES`、`AXI4_LOCAL_ID_W`、`AXI4_QOS_AGE_MAX`、`AXI4_MAX_OUTSTANDING` 与全局地址映射表 `AXI4_ADDR_MAP`。
- **多主 ID 位域约定**：主/从统一使用 `AXI4_ID_W` 位宽（默认 4-bit）；高 `AXI4_MASTER_ID_W` 位由 Crossbar 去程覆盖写入来源主机号、回程按高位分流并抹 0 还原，单主机仅允许使用低 `AXI4_LOCAL_ID_W` 位（默认 3-bit，ID `0~7`；超界由顶层仿真防呆断言捕获）。以后主机扩容导致位宽不足时，只需调大 `AXI4_common_pkg::AXI4_ID_W` 一处即可全仓自动同步。

---

## 1. `RTL/crossbar/AXI4_addrDecoder.sv` — 地址译码与 Region 生成器

- **不写它会出什么问题**：Master 只发 32-bit 物理地址，不知道该去 SRAM 0、SRAM 1 还是 APB 桥；未命中任何外设的非法地址必须自动导向内置 `AXI4_slave_default` 返回 `DECERR`，防止系统挂死。
- **核心电路**：纯组合逻辑比对 `AXI4_ADDR_MAP` 闭区间 `[start_addr, end_addr]`，索引越小优先级越高（Rule 0 > Rule 1 > ...），输出二进制编号 `slaveId`、独热使能 `slaveSelect`、`AxREGION`（4-bit）与 `decodeError`。

---

## 2. `RTL/crossbar/AXI4_qosArbiter.sv` — 带 QoS 与老化防饿死仲裁器

- **核心电路**：用于各从机入口的 `AR` / `AW` 多主争抢仲裁：
  - 有效优先级为 5-bit `{urgent, qos}`：等满 `AXI4_QOS_AGE_MAX`（16）拍自动置位 `urgent` 强制提权防饿死；
  - 并行比较矩阵选出最高有效优先级集合，同级内按顺时针 Round-Robin（从 `lastGrantId` 向上绕回）公平轮询；
  - 下游 `ready == 0` 反压期间 `holdFlag_r` 严格锁死当前获胜主机，杜绝中途换人违背 AXI4 稳定铁律。

---

## 3. `RTL/crossbar/AXI4_rrArbiter.sv` — 响应通道纯轮询仲裁器

- **核心电路**：专用于各主机门口的 `R` / `B` 多从机回包合路（涵盖 `AXI4_TOTAL_SLAVES = AXI4_NUM_SLAVES + 1` 路，含 Default Slave）。去掉 QoS 与老化逻辑，仅保留顺时针 Round-Robin 与下游 `RREADY / BREADY == 0` 反压锁定。由于 `idScoreboard` 已保证同 ID 不会跨从机并发，不同从机回来的 `R` 拍必属不同 `RID`，按拍轮询交错 100% 符合 AXI4 规范，且避免长读突发阻塞另一从机的短读响应。

---

## 4. `RTL/crossbar/AXI4_idScoreboard.sv` — 跨 Slave 同 ID 保序记分牌

- **不写它会出什么问题**：AXI4 规定同一 Master 相同 ID 的事务必须按发起顺序返回响应。若同 ID 先发往慢从机、紧接着发往快从机，快从机超车回包就会违背保序规则。
- **核心电路**：每主机读/写各挂 1 个，内部为 16 个 ID 槽位记录“锁定从机编号 `Scoreboard_slaveID_r`”与“在途事务数 `Scoreboard_pendingTask_r`”。槽空或命中同一从机且未达 `AXI4_MAX_OUTSTANDING`（15）时放行（`allow = 1`），跨从机时拉低 `allow` 拦截直至旧从机全部回完销账。

---

## 5. `RTL/crossbar/AXI4_crossbar_top.sv` — 全参数化单层平铺 $M \times S$ 顶层

- **架构特点**：单层平铺、**0 个 `always_comb` / 0 个 `always_ff`**（纯 `assign` 线网 + 按主机/从机/Default Slave 分类的模块例化）：
  - **统一内部从机总线 `intSlave_* [AXI4_TOTAL_SLAVES-1:0]`**：前 `AXI4_NUM_SLAVES` 槽直连外部从机口，末尾槽 `AXI4_DEFAULT_SLAVE_ID` 内置例化 `AXI4_slave_default`（对外隐藏，增减外设零改动）；
  - **双 FIFO 写数据通道防死锁**：每主机挂 1 个 `u_masterW_syncFifo_fwft`（`AW` 成交记目标从机 `s`），每从机挂 1 个 `u_slaveW_syncFifo_fwft`（`AW` 成交记赢家主机 `m`），仅当双向队头匹配时导通 `W` 通道，`WLAST` 成交双边同时出队；
  - **仿真防呆**：编译/运行时自动校验 `AXI4_LOCAL_ID_W >= 1` 与主机发单 ID 高位为 0。

---

## 6. Phase 2 验证闭环与实战踩坑记录

系统级验证平台 [AXI4_crossbar_top_tb.sv](file:///e:/project/FPGA_Project/Self/FPGA-AXI-learning/src/tb/AXI4_crossbar_top_tb.sv) 接入 2 颗真实 `AXI4_slave_SRAM` 并挂载 4 颗 `AXI4_protocol_chk`（M0 / M1 / S0 / S1），**7 大用例全部 PASS（`TB_ERR=0, CHK_ERR=0`, `vlog -lint` 0 Errors / 0 Warnings）**：

| 验证场景 | 实测结果 |
| :--- | :--- |
| Case 1 无冲突并发 + Region 0/1 | M0→S0 与 M1→S1 全速并发，Region 0 写 / Region 1 读回完全一致 |
| Case 2 同从机 QoS 抢占与防饿死 | M0(QoS=1) 与 M1(QoS=14) 并发猛砸 S0，无饿死、回读零错 |
| Case 3 同 ID 跨从机保序 | M0 `ID=2` 先发 S0 16-beat 再发 S1 1-beat，Scoreboard 精准拦住 S1 `AR` 至 16 拍回完 |
| Case 4 跨主独占访问隔离 | M0 / M1 同用本地 `ID=1` 对 S0 同地址 `LDREX/STREX`，高位 ID 隔离使 M0 得 `EXOKAY`、M1 原子失败得 `OKAY` |
| Case 5 越界并发 `DECERR` | M0 / M1 并发读写未映射地址，内置 Default Slave 正常返回 `DECERR` 且零死锁 |
| Case 6 十字交叉多在途写压测 | M0(S0→S1) 与 M1(S1→S0) 背靠背发 `AW` 交错写，双 FIFO 零死锁、4 组回读全对 |
| Case 7 混流尾延迟实测 | **DMA 16-beat (`QoS=1`) + CPU 流水 4×1-beat CSR 读**：<br>- `CPU QoS=1`：min=14, **avg=17.8**, **p99=19**, max=19 拍<br>- `CPU QoS=15`：min=2, **avg=5.0**, **p99=15**, max=15 拍（平均延迟降为 28%） |

### 实战复盘要点
1. **非流水 CPU 与仲裁器 `holdFlag` 的“气泡抢占”现象**：若 CPU 每次等前一笔 `R` 回来后才发下一笔 `AR`（中间有气泡），持续发请求的低 QoS DMA 会在 `S0.ARREADY=0` 的那一拍立刻被仲裁器 `holdFlag_r` 锁进下一次授权，导致高 QoS CPU 依然每笔被 DMA 挡住；开启 `AR` 背靠背流水（Outstanding ≥ 2）后，高 `AxQOS` 才能连续抢占 DMA，将平均延迟从 17.8 拍压到 5.0 拍。
2. **非 2 次幂数组下标的 X 防护**：`AXI4_TOTAL_SLAVES = 3`（2-bit 索引可取到 `3` 或 FIFO 初始 `xx`），在 W 通道双 FIFO 匹配前先用 `fifo_outValid ? fifo_outData : '0` 门控下标，彻底消除仿真运行期的 `vsim-8233` 越界告警。
