# AGENTS.md — `FPGA-AXI-learning` 项目协作与编码规范

本文件定义了本仓库的 **SystemVerilog 编码风格、命名规则、仿真流程与协作约定**，供所有后续对话与 Agent 严格遵循。

---

## 1. 命名规范

- **文件与模块名**：
  - 协议相关的主/从机模块统一采用 **`协议前缀_角色_模块名`**（如 `AXI4_slave_default`、`AXI4_slave_SRAM`、`AXI4_master_dma`、`APB_slave_regs`），其他协议辅助模块采用 **`协议前缀_模块名`**（如 `AXI4_common_pkg`、`AXI4_EAMonitor`、`AXI4_addrDecoder`），且 **`文件名 = 模块名`**；
  - `RTL/common/` 中与具体总线协议无关的通用积木（如 `skidBuffer`、`syncFifo_fwft`、`asyncFifo_fwft`、`SRAM_dp_mem`）不加 `AXI_` 前缀。
  - 禁止生僻/令人费解的缩写（例如使用 `defaultSlave` 而非 `defSlv`）。
  - 示例：`AXI4_common_pkg.sv`、`AXI4_EAMonitor.sv`、`skidBuffer.sv`、`syncFifo_fwft.sv`、`asyncFifo_fwft.sv`、`SRAM_dp_mem.sv`、`AXI4_slave_default.sv`、`AXI4_slave_SRAM.sv`、`AXI4_slave_default_tb.sv`。
- **端口与连线信号名**：协议模块采用三段式 **`总线_归属_驼峰线名`**，通用无协议积木采用两段式 **`模块简称_驼峰线名`**，**均不加 `_i` / `_o` 方向后缀**，不区分令人混淆的 `m_` / `s_`。
  - **单模块端口**：`总线_模块名_信号`，例：`AXI4_defaultSlave_AWID`、`AXI4_SRAM_AW`、`AXI4_SRAM_AWVALID`、`AXI4_EAMonitor_pass`。
  - **跨模块互联同名铁律**：相邻模块互联时，上游出口一旦定好信号后缀（如 `slaveId`、`AxID`、`grantId`），下游对应入口必须沿用**相同的后缀名**（只替换模块归属前缀），严禁私自改词或额外乱加 `req` / `back` 等冗余前缀。
  - **顶层模块间互联线网**：`总线_谁2谁_信号`，例：`AXI4_dma2xbar_AW`、`AXI4_xbar2sram_AW`、`AXI4_xbar2apb_AW`。
  - **AXI / APB / AXI-Stream 官方协议信号名一律全大写**（与 ARM AMBA 规范保持一致）。
  - 通用非协议积木内部线名合并成驼峰式：
    - 例：`skid_inValid`、`skid_outData`、`fifo_inReady`、`afifo_outValid`、`SRAM_wrEn`。
  - 全局时钟与低有效复位统一为：`clk` / `rst_n`（异步双钟域为 `wr_clk` / `wr_rst_n`、`rd_clk` / `rd_rst_n`）。
- **模块例化名**：单次例化采用 `u_<完整模块名>`（如 `u_AXI4_slave_default`）；同一模块按通道/角色多次例化时采用 `u_<通道前缀>_<完整模块名>`（如 `u_AR_AXI4_addrDecoder`、`u_AR_AXI4_idScoreboard`、`u_AR_AXI4_qosArbiter`、`u_R_AXI4_rrArbiter`）。

---

## 2. SystemVerilog 代码格式规范

- **缩进与对齐**：
  - `module ... endmodule` / `package ... endpackage` 内部的一级声明、注释分隔线、`assign`、`always_ff`、`always_comb` **全部顶格左对齐（0 空格缩进）**。
  - 端口列表、参数列表、`always` / `if` / `case` / `for` 代码块内部统一使用 **4 空格缩进**（严禁 2 空格缩进）。
  - `if / else` 采用换行风格：`end` 独占一行，下一行写 `else begin`。
  - 变量声明、连续赋值以及**同一文件内多个模块例化的端口括号 `(`** 尽量纵向列对齐到同一列，保持视觉清爽。
- **文件头注释**：每个 `.sv` 文件顶部包含统一格式注释块（`Module/Package`、`Author: FeelinGood`、`Date`、`Function`）。
- **可综合子集要求**：
  - RTL 统一使用 `logic`、`always_ff`、`always_comb`、`typedef enum logic [W-1:0]`、`typedef struct packed`、`package` 与 `function automatic`。
  - 条件判断优先使用 `&&` / `||` / `!`。
  - 数据寄存器在 `always_ff` 中默认保持原值（不每拍清零，兼顾时序与动态功耗）。

---

## 3. 仿真与验证规范

- **仿真工具**：ModelSim 10.5（`E:\FPGA\ModelSim\modeltech64_10.5\win64`）。
- **一键运行命令**：
  - 命令行回归：`.\sim\run_sim.ps1 -Test <Testbench名>`（自动开启 `vlog -sv -lint -error 2623`，要求 **0 Errors, 0 Warnings**）。
  - 波形调试：`.\sim\run_sim.ps1 -Test <Testbench名> -Gui`。
  - **Linter 同步**：若修改了 `RTL/pkg/AXI4_common_pkg.sv`，需重新预编译到 `sim/lint_work`（`vlog -sv -work sim/lint_work RTL/pkg/AXI4_common_pkg.sv`），确保 VS Code TerosHDL 实时检查同步。
- **编译清单**：每个测试在 `sim/filelists/<Testbench名>.f` 中按严格 SV 依赖顺序排列：`pkg → common → interface/RTL → checkers → tb`。
- **Testbench 要求**：统一采用 0 空格顶格 + 4 空格缩进风格，优先挂载可复用被动协议探针 `src/tb/checkers/AXI4_protocol_chk.sv`（五通道 SVA + 拍数/ID/EXOKAY 校验），末尾清晰打印 `RESULT: PASS / FAIL`。

---

## 4. 协作与文档沉淀约定

- **先讲“为什么”，再写代码**：每启动一个新模块前，必须先用通俗硬件语言讲清 **“不写它会出什么故障 → 本质是什么电路 → 为什么在这个阶段写”**，避免直接抛术语。
- **分工模式**：核心 RTL 模块优先由用户亲手编写；Agent 提供 **IO 接口定义 + 逐口设计理由**、执行芯片前端级 **Code Review**、编写 Testbench/SVA 并运行 ModelSim 回归。
- **文档同步**：
  - 外部技术文章链接：抓取知识点归档至 `docs/web/YYYYMMDD_标题.md` 并更新 `docs/web/README.md`。
  - 工程模块导读：维护在 `docs/interpret/`。
  - SystemVerilog 理论笔记：按统一 Obsidian 风格（YAML 头、Callouts、`_Accessories_`）写入 `E:\project\obsidian\Blue-sky thinking\B 知识记录\硬件\DICD\FPGA\SystemVerilog\`。
