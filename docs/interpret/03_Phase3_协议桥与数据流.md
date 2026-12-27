# Phase 3 文件导读：协议转换桥（AXI→APB）与流式链路（AXI4-Stream）

> **本阶段目标**：花 1～2 小时补齐 APB3/4 和 AXI4-Stream 极短的协议增量笔记，然后把现实 SoC 中最常见的两种非 AXI4-Full 链路（低速控制外设旁路 + 无地址高速数据流）全部亲手实现。

---

## 1. `RTL/bridge/APB_slave_regs.sv` — APB 寄存器外设从机

- **不写它会出什么问题**：
  - 就像 `docs/web/20261214_三类流量共用AXI时的争用.md` 里讲的：UART、GPIO、Timer、状态寄存器这类低速控制外设，每次只读写 32-bit 单拍，如果每个外设都配一套完整的 AXI4 五通道接口，硬件面积极度浪费。
  - 同时，写完 AXI-to-APB Bridge 后，需要一个真实的 APB 外设（带可配置 `PREADY` 等待周期和非法地址 `PSLVERR` 注入）来验证桥接器。
- **它本质是什么**：
  - 一个极简的 APB3/APB4 寄存器组（如 `0x00 CTRL`、`0x04 STATUS`、`0x08 DATA`、`0x0C COUNTER`），按 APB 的 `SETUP → ACCESS` 两拍时序完成读写，支持按 `PSTRB` 字节写，并在测试模式下随机拉低 `PREADY` 模拟慢速外设、访问越界地址时拉高 `PSLVERR`。

---

## 2. `RTL/bridge/AXI4_toApb_bridge.sv` — AXI4 转 APB 协议转换桥

- **不写它会出什么问题**：
  - CPU 或 DMA 在高速 AXI4 总线上，外设在低速 APB 总线上，两套协议完全不同：
    - AXI4 有 5 个独立通道、支持突发（Burst）、读写可并行、`AW` 和 `W` 可能不同拍到达；
    - APB 只有一套共享的地址/控制线、**不支持突发**、同一时刻只能做读或写中的一件事。
- **它本质是什么**：
  - 一个标准的**“协议翻译官 + 突发拆包机”**状态机（`IDLE → W_SETUP → W_ACCESS → B_RESP` / `R_SETUP → R_ACCESS`）：
    - 接收 AXI4 的一笔写/读突发（比如 `INCR` 4 拍），在桥内部逐拍递增地址，**拆成 4 笔连续的 APB 单拍传输**；
    - 等待 APB 的 `PREADY` 拉高才推进下一拍；
    - 把 APB 返回的 `PSLVERR` 映射成 AXI4 的 `SLVERR`（若多拍突发中任意一拍出错，记录错误并在 `B`/`R` 通道准确回传）。

---

## 3. `RTL/stream/AXIS_data_fifo.sv` — AXI4-Stream 数据流缓冲

- **不写它会出什么问题**：
  - 像你之前做过的摄像头 ISP（OV5640 → 算法处理 → HDMI 显示）或网络/ADC 数据流，数据是**源源不断按顺序流过去的，根本不需要每拍都带地址和写响应**——强行用 AXI4 反而徒增 4 个无用通道。
  - 当上下游处理速度不均匀（比如上游突发吐数据、下游偶尔拉低 `TREADY` 反压）时，没有流式 FIFO 解耦就会直接丢帧或拖死上游。
- **它本质是什么**：
  - 在 Phase 1 同步 FIFO 基础上，把 **`TDATA`、`TKEEP`、`TSTRB`、`TLAST`、`TUSER`** 一起打包做缓冲的流式 FIFO，支持在极端随机反压下保证数据包边界（`TLAST`）丝毫不乱、零丢包。

---

## 4. `RTL/stream/AXIS_width_gearbox.sv` — 流式数据位宽转换器（Gearbox）

- **不写它会出什么问题**：
  - 现实 FPGA 工程里极常见位宽不匹配：比如传感器/千兆网口进来是 8-bit 或 32-bit 流，而后面 DDR/DMA 引擎是 64-bit 或 128-bit 宽总线。
- **它本质是什么**：
  - 一个**“攒宽 / 拆窄”变速箱**：
    - 窄转宽（如 32-bit → 64-bit）：攒够 2 拍拼成 1 拍发出去；如果第 1 拍就遇到 `TLAST = 1`（奇数包尾），立刻通过 **`TKEEP`** 标记高 4 字节无效并提前把这一拍发出去，绝不卡死等下一拍！
    - 这能帮你把 AXI4-Stream 最容易混的 `TKEEP`（有效字节）和 `TLAST`（包尾）彻底吃透。
