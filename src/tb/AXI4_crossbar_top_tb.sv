`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_crossbar_top_tb
// Author  : FeelinGood
// Date    : 2026-12-29
// Function: AXI4_crossbar_top 系统级自动化验证平台（2 Master × 2 SRAM + Default Slave）
//           - 挂载 4 颗被动协议探针 AXI4_protocol_chk（M0 / M1 / S0 / S1 全程 SVA 盯死）
//           - Case 1: M0->S0 与 M1->S1 无冲突并发读写 + Region 0/1 地址窗口校验
//           - Case 2: M0(低QoS) 与 M1(高QoS) 冲突抢占 S0（优先级抢占 + 老化防饿死）
//           - Case 3: 同 Master 同 ID 跨 Slave 保序验证（M0 ID=2 先长读 S0 再短读 S1）
//           - Case 4: 跨 Master 独占访问隔离（M0/M1 同本地 ID=1 竞争 LDREX/STREX）
//           - Case 5: 未映射越界地址并发访问内置 Default Slave（返回 DECERR 且不死锁）
//           - Case 6: 多在途跨从机写交错 + 双 FIFO 写通道压测（带随机反压）
//           - Case 7: 混流尾延迟实测（DMA 长突发 + CPU 单拍读，对比 QoS=1 vs QoS=15 p99）
//==============================================================================
module AXI4_crossbar_top_tb
    import AXI4_common_pkg::*,
           AXI4_crossbar_pkg::*;
;

localparam int CLK_PERIOD = 10;
localparam int MEM_ADDR_W = 10;
localparam int MEM_DEPTH  = 1 << MEM_ADDR_W;

logic                                   clk;
logic                                   rst_n;

// Master 侧总线（M0 / M1）
axi4_aw_t [AXI4_NUM_MASTERS-1:0]        M_AW;
logic     [AXI4_NUM_MASTERS-1:0]        M_AWVALID;
logic     [AXI4_NUM_MASTERS-1:0]        M_AWREADY;

axi4_w_t  [AXI4_NUM_MASTERS-1:0]        M_W;
logic     [AXI4_NUM_MASTERS-1:0]        M_WVALID;
logic     [AXI4_NUM_MASTERS-1:0]        M_WREADY;

axi4_b_t  [AXI4_NUM_MASTERS-1:0]        M_B;
logic     [AXI4_NUM_MASTERS-1:0]        M_BVALID;
logic     [AXI4_NUM_MASTERS-1:0]        M_BREADY;

axi4_ar_t [AXI4_NUM_MASTERS-1:0]        M_AR;
logic     [AXI4_NUM_MASTERS-1:0]        M_ARVALID;
logic     [AXI4_NUM_MASTERS-1:0]        M_ARREADY;

axi4_r_t  [AXI4_NUM_MASTERS-1:0]        M_R;
logic     [AXI4_NUM_MASTERS-1:0]        M_RVALID;
logic     [AXI4_NUM_MASTERS-1:0]        M_RREADY;

// Slave 侧总线（S0 / S1）
axi4_aw_t [AXI4_NUM_SLAVES-1:0]         S_AW;
logic     [AXI4_NUM_SLAVES-1:0]         S_AWVALID;
logic     [AXI4_NUM_SLAVES-1:0]         S_AWREADY;

axi4_w_t  [AXI4_NUM_SLAVES-1:0]         S_W;
logic     [AXI4_NUM_SLAVES-1:0]         S_WVALID;
logic     [AXI4_NUM_SLAVES-1:0]         S_WREADY;

axi4_b_t  [AXI4_NUM_SLAVES-1:0]         S_B;
logic     [AXI4_NUM_SLAVES-1:0]         S_BVALID;
logic     [AXI4_NUM_SLAVES-1:0]         S_BREADY;

axi4_ar_t [AXI4_NUM_SLAVES-1:0]         S_AR;
logic     [AXI4_NUM_SLAVES-1:0]         S_ARVALID;
logic     [AXI4_NUM_SLAVES-1:0]         S_ARREADY;

axi4_r_t  [AXI4_NUM_SLAVES-1:0]         S_R;
logic     [AXI4_NUM_SLAVES-1:0]         S_RVALID;
logic     [AXI4_NUM_SLAVES-1:0]         S_RREADY;

// 4 颗协议探针错误计数
int unsigned                            chk_m_err [0:AXI4_NUM_MASTERS-1];
int unsigned                            chk_s_err [0:AXI4_NUM_SLAVES-1];
int unsigned                            tb_err;
int unsigned                            cyc_cnt;

//------------------------------------------------------------------------------
// 时钟与全局周期计数器
//------------------------------------------------------------------------------
initial clk = 1'b0;
always #(CLK_PERIOD / 2) clk = ~clk;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        cyc_cnt <= 0;
    end
    else begin
        cyc_cnt <= cyc_cnt + 1;
    end
end

//------------------------------------------------------------------------------
// 例化 DUT：AXI4_crossbar_top
//------------------------------------------------------------------------------
AXI4_crossbar_top u_dut (
    .clk                                (clk),
    .rst_n                              (rst_n),

    .AXI4_xbarMaster_AW                 (M_AW),
    .AXI4_xbarMaster_AWVALID            (M_AWVALID),
    .AXI4_xbarMaster_AWREADY            (M_AWREADY),

    .AXI4_xbarMaster_W                  (M_W),
    .AXI4_xbarMaster_WVALID             (M_WVALID),
    .AXI4_xbarMaster_WREADY             (M_WREADY),

    .AXI4_xbarMaster_B                  (M_B),
    .AXI4_xbarMaster_BVALID             (M_BVALID),
    .AXI4_xbarMaster_BREADY             (M_BREADY),

    .AXI4_xbarMaster_AR                 (M_AR),
    .AXI4_xbarMaster_ARVALID            (M_ARVALID),
    .AXI4_xbarMaster_ARREADY            (M_ARREADY),

    .AXI4_xbarMaster_R                  (M_R),
    .AXI4_xbarMaster_RVALID             (M_RVALID),
    .AXI4_xbarMaster_RREADY             (M_RREADY),

    .AXI4_xbarSlave_AW                  (S_AW),
    .AXI4_xbarSlave_AWVALID             (S_AWVALID),
    .AXI4_xbarSlave_AWREADY             (S_AWREADY),

    .AXI4_xbarSlave_W                   (S_W),
    .AXI4_xbarSlave_WVALID              (S_WVALID),
    .AXI4_xbarSlave_WREADY              (S_WREADY),

    .AXI4_xbarSlave_B                   (S_B),
    .AXI4_xbarSlave_BVALID              (S_BVALID),
    .AXI4_xbarSlave_BREADY              (S_BREADY),

    .AXI4_xbarSlave_AR                  (S_AR),
    .AXI4_xbarSlave_ARVALID             (S_ARVALID),
    .AXI4_xbarSlave_ARREADY             (S_ARREADY),

    .AXI4_xbarSlave_R                   (S_R),
    .AXI4_xbarSlave_RVALID              (S_RVALID),
    .AXI4_xbarSlave_RREADY              (S_RREADY)
);

//------------------------------------------------------------------------------
// 例化 2 颗真实 AXI4_slave_SRAM（S0 与 S1，均开启 EAMonitor）
//------------------------------------------------------------------------------
AXI4_slave_SRAM #(
    .MEM_ADDR_W                         (MEM_ADDR_W),
    .ENABLE_EAMONITOR                   (1'b1)
) u_sram0 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_SRAM_AW                       (S_AW[0]),
    .AXI4_SRAM_AWVALID                  (S_AWVALID[0]),
    .AXI4_SRAM_AWREADY                  (S_AWREADY[0]),
    .AXI4_SRAM_W                        (S_W[0]),
    .AXI4_SRAM_WVALID                   (S_WVALID[0]),
    .AXI4_SRAM_WREADY                   (S_WREADY[0]),
    .AXI4_SRAM_B                        (S_B[0]),
    .AXI4_SRAM_BVALID                   (S_BVALID[0]),
    .AXI4_SRAM_BREADY                   (S_BREADY[0]),
    .AXI4_SRAM_AR                       (S_AR[0]),
    .AXI4_SRAM_ARVALID                  (S_ARVALID[0]),
    .AXI4_SRAM_ARREADY                  (S_ARREADY[0]),
    .AXI4_SRAM_R                        (S_R[0]),
    .AXI4_SRAM_RVALID                   (S_RVALID[0]),
    .AXI4_SRAM_RREADY                   (S_RREADY[0])
);

AXI4_slave_SRAM #(
    .MEM_ADDR_W                         (MEM_ADDR_W),
    .ENABLE_EAMONITOR                   (1'b1)
) u_sram1 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_SRAM_AW                       (S_AW[1]),
    .AXI4_SRAM_AWVALID                  (S_AWVALID[1]),
    .AXI4_SRAM_AWREADY                  (S_AWREADY[1]),
    .AXI4_SRAM_W                        (S_W[1]),
    .AXI4_SRAM_WVALID                   (S_WVALID[1]),
    .AXI4_SRAM_WREADY                   (S_WREADY[1]),
    .AXI4_SRAM_B                        (S_B[1]),
    .AXI4_SRAM_BVALID                   (S_BVALID[1]),
    .AXI4_SRAM_BREADY                   (S_BREADY[1]),
    .AXI4_SRAM_AR                       (S_AR[1]),
    .AXI4_SRAM_ARVALID                  (S_ARVALID[1]),
    .AXI4_SRAM_ARREADY                  (S_ARREADY[1]),
    .AXI4_SRAM_R                        (S_R[1]),
    .AXI4_SRAM_RVALID                   (S_RVALID[1]),
    .AXI4_SRAM_RREADY                   (S_RREADY[1])
);

//------------------------------------------------------------------------------
// 挂载 4 颗被动协议探针：M0 / M1 / S0 / S1
//------------------------------------------------------------------------------
AXI4_protocol_chk #(.NAME("CHK_M0"), .CHECK_4KB(1'b1)) u_chk_m0 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_protocolChk_AW                (M_AW[0]),
    .AXI4_protocolChk_AWVALID           (M_AWVALID[0]),
    .AXI4_protocolChk_AWREADY           (M_AWREADY[0]),
    .AXI4_protocolChk_W                 (M_W[0]),
    .AXI4_protocolChk_WVALID            (M_WVALID[0]),
    .AXI4_protocolChk_WREADY            (M_WREADY[0]),
    .AXI4_protocolChk_B                 (M_B[0]),
    .AXI4_protocolChk_BVALID            (M_BVALID[0]),
    .AXI4_protocolChk_BREADY            (M_BREADY[0]),
    .AXI4_protocolChk_AR                (M_AR[0]),
    .AXI4_protocolChk_ARVALID           (M_ARVALID[0]),
    .AXI4_protocolChk_ARREADY           (M_ARREADY[0]),
    .AXI4_protocolChk_R                 (M_R[0]),
    .AXI4_protocolChk_RVALID            (M_RVALID[0]),
    .AXI4_protocolChk_RREADY            (M_RREADY[0]),
    .AXI4_protocolChk_errCnt            (chk_m_err[0])
);

AXI4_protocol_chk #(.NAME("CHK_M1"), .CHECK_4KB(1'b1)) u_chk_m1 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_protocolChk_AW                (M_AW[1]),
    .AXI4_protocolChk_AWVALID           (M_AWVALID[1]),
    .AXI4_protocolChk_AWREADY           (M_AWREADY[1]),
    .AXI4_protocolChk_W                 (M_W[1]),
    .AXI4_protocolChk_WVALID            (M_WVALID[1]),
    .AXI4_protocolChk_WREADY            (M_WREADY[1]),
    .AXI4_protocolChk_B                 (M_B[1]),
    .AXI4_protocolChk_BVALID            (M_BVALID[1]),
    .AXI4_protocolChk_BREADY            (M_BREADY[1]),
    .AXI4_protocolChk_AR                (M_AR[1]),
    .AXI4_protocolChk_ARVALID           (M_ARVALID[1]),
    .AXI4_protocolChk_ARREADY           (M_ARREADY[1]),
    .AXI4_protocolChk_R                 (M_R[1]),
    .AXI4_protocolChk_RVALID            (M_RVALID[1]),
    .AXI4_protocolChk_RREADY            (M_RREADY[1]),
    .AXI4_protocolChk_errCnt            (chk_m_err[1])
);

AXI4_protocol_chk #(.NAME("CHK_S0"), .CHECK_4KB(1'b1)) u_chk_s0 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_protocolChk_AW                (S_AW[0]),
    .AXI4_protocolChk_AWVALID           (S_AWVALID[0]),
    .AXI4_protocolChk_AWREADY           (S_AWREADY[0]),
    .AXI4_protocolChk_W                 (S_W[0]),
    .AXI4_protocolChk_WVALID            (S_WVALID[0]),
    .AXI4_protocolChk_WREADY            (S_WREADY[0]),
    .AXI4_protocolChk_B                 (S_B[0]),
    .AXI4_protocolChk_BVALID            (S_BVALID[0]),
    .AXI4_protocolChk_BREADY            (S_BREADY[0]),
    .AXI4_protocolChk_AR                (S_AR[0]),
    .AXI4_protocolChk_ARVALID           (S_ARVALID[0]),
    .AXI4_protocolChk_ARREADY           (S_ARREADY[0]),
    .AXI4_protocolChk_R                 (S_R[0]),
    .AXI4_protocolChk_RVALID            (S_RVALID[0]),
    .AXI4_protocolChk_RREADY            (S_RREADY[0]),
    .AXI4_protocolChk_errCnt            (chk_s_err[0])
);

AXI4_protocol_chk #(.NAME("CHK_S1"), .CHECK_4KB(1'b1)) u_chk_s1 (
    .clk                                (clk),
    .rst_n                              (rst_n),
    .AXI4_protocolChk_AW                (S_AW[1]),
    .AXI4_protocolChk_AWVALID           (S_AWVALID[1]),
    .AXI4_protocolChk_AWREADY           (S_AWREADY[1]),
    .AXI4_protocolChk_W                 (S_W[1]),
    .AXI4_protocolChk_WVALID            (S_WVALID[1]),
    .AXI4_protocolChk_WREADY            (S_WREADY[1]),
    .AXI4_protocolChk_B                 (S_B[1]),
    .AXI4_protocolChk_BVALID            (S_BVALID[1]),
    .AXI4_protocolChk_BREADY            (S_BREADY[1]),
    .AXI4_protocolChk_AR                (S_AR[1]),
    .AXI4_protocolChk_ARVALID           (S_ARVALID[1]),
    .AXI4_protocolChk_ARREADY           (S_ARREADY[1]),
    .AXI4_protocolChk_R                 (S_R[1]),
    .AXI4_protocolChk_RVALID            (S_RVALID[1]),
    .AXI4_protocolChk_RREADY            (S_RREADY[1]),
    .AXI4_protocolChk_errCnt            (chk_s_err[1])
);

//------------------------------------------------------------------------------
// 通用 Master BFM 任务：完整单笔写事务（AW + W + B）
//------------------------------------------------------------------------------
task automatic axi_write(
    input  int                   m,
    input  logic [AXI4_ID_W-1:0] id,
    input  logic [31:0]          addr,
    input  logic [7:0]           len,
    input  logic [3:0]           qos,
    input  logic                 lock,
    input  logic [31:0]          base_data,
    input  bit                   rand_bp,
    output logic [1:0]           bresp_out
);
    int beat;
    logic [AXI4_ID_W-1:0] bid_got;

    // 1. 发 AW
    M_AW[m]      = '{id: id, addr: addr, len: len, size: 3'd2, burst: AXI4_BURST_INCR,
                     lock: lock, cache: 4'd0, prot: 3'd0, qos: qos, region: 4'd0};
    M_AWVALID[m] = 1'b1;
    do begin
        @(posedge clk);
    end while (!M_AWREADY[m]);
    #1;
    M_AWVALID[m] = 1'b0;

    // 2. 发 W（len+1 拍）
    for (beat = 0; beat <= int'(len); beat++) begin
        if (rand_bp && (($urandom % 3) == 0)) begin
            M_WVALID[m] = 1'b0;
            @(posedge clk);
            #1;
        end
        M_W[m]      = '{data: base_data + 32'(beat), strb: 4'hF, last: (beat == int'(len))};
        M_WVALID[m] = 1'b1;
        do begin
            @(posedge clk);
        end while (!M_WREADY[m]);
        #1;
    end
    M_WVALID[m] = 1'b0;

    // 3. 收 B
    M_BREADY[m] = 1'b1;
    do begin
        if (rand_bp) begin
            M_BREADY[m] = (($urandom % 2) == 0);
            #1;
        end
        @(posedge clk);
    end while (!(M_BVALID[m] && M_BREADY[m]));
    bresp_out   = M_B[m].resp;
    bid_got     = M_B[m].id;
    #1;
    M_BREADY[m] = 1'b0;

    if (bid_got !== id) begin
        $error("[TB FAIL] M%0d B.id mismatch! exp=%0d got=%0d", m, id, bid_got);
        tb_err++;
    end
endtask

//------------------------------------------------------------------------------
// 通用 Master BFM 任务：完整单笔读事务（AR + R），并测量端到端延迟拍数
//------------------------------------------------------------------------------
task automatic axi_read(
    input  int                   m,
    input  logic [AXI4_ID_W-1:0] id,
    input  logic [31:0]          addr,
    input  logic [7:0]           len,
    input  logic [3:0]           qos,
    input  logic                 lock,
    input  bit                   check_data,
    input  logic [31:0]          base_data,
    input  logic [1:0]           exp_resp,
    input  bit                   rand_bp,
    output int unsigned          latency_cyc
);
    int beat;
    int unsigned t_start;
    logic [31:0] got_data;
    logic [1:0]  got_resp;
    logic [AXI4_ID_W-1:0] got_id;

    t_start      = cyc_cnt;
    M_AR[m]      = '{id: id, addr: addr, len: len, size: 3'd2, burst: AXI4_BURST_INCR,
                     lock: lock, cache: 4'd0, prot: 3'd0, qos: qos, region: 4'd0};
    M_ARVALID[m] = 1'b1;
    do begin
        @(posedge clk);
    end while (!M_ARREADY[m]);
    #1;
    M_ARVALID[m] = 1'b0;

    M_RREADY[m] = 1'b1;
    for (beat = 0; beat <= int'(len); beat++) begin
        do begin
            if (rand_bp) begin
                M_RREADY[m] = (($urandom % 2) == 0);
                #1;
            end
            @(posedge clk);
        end while (!(M_RVALID[m] && M_RREADY[m]));
        got_data = M_R[m].data;
        got_resp = M_R[m].resp;
        got_id   = M_R[m].id;

        if (got_id !== id) begin
            $error("[TB FAIL] M%0d R.id mismatch! exp=%0d got=%0d", m, id, got_id);
            tb_err++;
        end
        if (got_resp !== exp_resp) begin
            $error("[TB FAIL] M%0d R.resp mismatch! exp=%0d got=%0d addr=0x%08h", m, exp_resp, got_resp, addr);
            tb_err++;
        end
        if (check_data && (got_data !== (base_data + 32'(beat)))) begin
            $error("[TB FAIL] M%0d R.data mismatch beat=%0d! exp=0x%08h got=0x%08h", m, beat, base_data + 32'(beat), got_data);
            tb_err++;
        end
        if (M_R[m].last !== (beat == int'(len))) begin
            $error("[TB FAIL] M%0d RLAST mismatch beat=%0d!", m, beat);
            tb_err++;
        end
        #1;
    end
    M_RREADY[m] = 1'b0;
    latency_cyc = cyc_cnt - t_start;
endtask

//------------------------------------------------------------------------------
// 辅助函数：排序并打印尾延迟统计（min / avg / p99 / max）
//------------------------------------------------------------------------------
task automatic report_latency(
    input  string       label,
    input  int unsigned samples [$],
    output int unsigned p99_val,
    output int unsigned max_val
);
    int unsigned sorted [$];
    int unsigned tmp;
    int unsigned sum;
    int          n;
    int          p99_idx;

    sorted = samples;
    n      = sorted.size();
    for (int i = 0; i < n; i++) begin
        for (int j = i + 1; j < n; j++) begin
            if (sorted[j] < sorted[i]) begin
                tmp       = sorted[i];
                sorted[i] = sorted[j];
                sorted[j] = tmp;
            end
        end
    end

    sum = 0;
    for (int i = 0; i < n; i++) begin
        sum += sorted[i];
    end
    p99_idx = ((n * 99) + 99) / 100 - 1;
    if (p99_idx < 0)  p99_idx = 0;
    if (p99_idx >= n) p99_idx = n - 1;

    p99_val = sorted[p99_idx];
    max_val = sorted[n - 1];
    $display("    [%s] N=%0d | min=%0d  avg=%0.1f  p99=%0d  max=%0d cycles",
             label, n, sorted[0], real'(sum) / real'(n), p99_val, max_val);
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    logic [1:0]  bresp0, bresp1;
    int unsigned lat0, lat1;
    int unsigned total_chk_err;

    // 1. 复位初始化
    rst_n     = 1'b0;
    tb_err    = 0;
    M_AW      = '0;
    M_AWVALID = '0;
    M_W       = '0;
    M_WVALID  = '0;
    M_BREADY  = '0;
    M_AR      = '0;
    M_ARVALID = '0;
    M_RREADY  = '0;

    for (int i = 0; i < MEM_DEPTH; i++) begin
        u_sram0.u_sram_mem.mem[i] = '0;
        u_sram1.u_sram_mem.mem[i] = '0;
    end

    repeat (4) @(posedge clk);
    #1;
    rst_n = 1'b1;
    @(posedge clk);
    #1;

    //==========================================================================
    // Case 1: 无冲突并发读写（M0->S0, M1->S1）+ Region 0/1 映射校验
    //==========================================================================
    $display("--- Case 1: Parallel conflict-free M0->S0 & M1->S1 + Region 0/1 ---");
    fork
        begin
            axi_write(0, 4'd1, 32'h0000_0040, 8'd7, 4'd4, 1'b0, 32'hA000_0100, 1'b0, bresp0);
            if (axi4_resp_e'(bresp0) !== AXI4_RESP_OKAY) begin $error("[Case1] M0 write bresp=%0d", bresp0); tb_err++; end
            // 通过 S0 的 Region 1 (0x1000_0040) 读回刚才写入 Region 0 (0x0000_0040) 的数据
            axi_read (0, 4'd1, 32'h1000_0040, 8'd7, 4'd4, 1'b0, 1'b1, 32'hA000_0100, AXI4_RESP_OKAY, 1'b0, lat0);
        end
        begin
            axi_write(1, 4'd2, 32'h2000_0080, 8'd7, 4'd4, 1'b0, 32'hB000_0200, 1'b0, bresp1);
            if (axi4_resp_e'(bresp1) !== AXI4_RESP_OKAY) begin $error("[Case1] M1 write bresp=%0d", bresp1); tb_err++; end
            // 通过 S1 的 Region 1 (0x2000_1080) 读回刚才写入 Region 0 (0x2000_0080) 的数据
            axi_read (1, 4'd2, 32'h2000_1080, 8'd7, 4'd4, 1'b0, 1'b1, 32'hB000_0200, AXI4_RESP_OKAY, 1'b0, lat1);
        end
    join

    //==========================================================================
    // Case 2: 双主冲突抢占同一从机 S0（QoS 抢占 + 低 QoS 防饿死）
    //==========================================================================
    $display("--- Case 2: Contention on S0 (M0 QoS=1 vs M1 QoS=14) ---");
    fork
        begin
            for (int k = 0; k < 6; k++) begin
                axi_write(0, 4'd3, 32'h0000_0200 + 32'(k * 16), 8'd3, 4'd1, 1'b0, 32'h1100_0000 + 32'(k * 16), 1'b0, bresp0);
                if (axi4_resp_e'(bresp0) !== AXI4_RESP_OKAY) tb_err++;
            end
        end
        begin
            for (int k = 0; k < 6; k++) begin
                axi_write(1, 4'd4, 32'h0000_0300 + 32'(k * 16), 8'd3, 4'd14, 1'b0, 32'h2200_0000 + 32'(k * 16), 1'b0, bresp1);
                if (axi4_resp_e'(bresp1) !== AXI4_RESP_OKAY) tb_err++;
            end
        end
    join
    // 回读校验无数据错乱
    axi_read(0, 4'd3, 32'h0000_0200, 8'd3, 4'd1,  1'b0, 1'b1, 32'h1100_0000, AXI4_RESP_OKAY, 1'b0, lat0);
    axi_read(1, 4'd4, 32'h0000_0300, 8'd3, 4'd14, 1'b0, 1'b1, 32'h2200_0000, AXI4_RESP_OKAY, 1'b0, lat1);

    //==========================================================================
    // Case 3: 同 Master 同 ID 跨 Slave 保序（AXI4_idScoreboard 实测）
    //   M0 用 ID=2 先向 S0 发 16 拍长读，紧接着下一拍用同一 ID=2 向 S1 发 1 拍短读
    //   验证：AR[S1] 必须被 Scoreboard 拦截，直到 S0 的 16 拍全部回完后才放行！
    //==========================================================================
    $display("--- Case 3: Same-ID cross-slave ordering (M0 ID=2: S0 16-beat -> S1 1-beat) ---");
    axi_write(0, 4'd0, 32'h0000_0400, 8'd15, 4'd0, 1'b0, 32'hC000_0000, 1'b0, bresp0);
    axi_write(0, 4'd0, 32'h2000_0400, 8'd0,  4'd0, 1'b0, 32'hD000_0000, 1'b0, bresp0);
    begin
        int unsigned r_seq_cnt;
        logic [31:0] r_log [0:16];
        bit          s1_ar_blocked_ok;

        r_seq_cnt        = 0;
        s1_ar_blocked_ok = 1'b1;

        fork
            // 线程 A：背靠背发两笔同 ID=2 读（先 S0 16拍，紧接 S1 1拍）
            begin
                M_AR[0]      = '{id: 4'd2, addr: 32'h0000_0400, len: 8'd15, size: 3'd2, burst: AXI4_BURST_INCR,
                                 lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd0, region: 4'd0};
                M_ARVALID[0] = 1'b1;
                do @(posedge clk); while (!M_ARREADY[0]);
                #1;
                // 立刻无缝切换为 S1 1 拍读（同 ID=2！）
                M_AR[0]      = '{id: 4'd2, addr: 32'h2000_0400, len: 8'd0, size: 3'd2, burst: AXI4_BURST_INCR,
                                 lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd0, region: 4'd0};
                M_ARVALID[0] = 1'b1;
                // 此时 S0 的 16 拍还没回完，M_ARREADY[0] 必须为 0！
                if (M_ARREADY[0] !== 1'b0) begin
                    $error("[Case3 FAIL] Scoreboard failed to block same-ID cross-slave AR!");
                    s1_ar_blocked_ok = 1'b0;
                    tb_err++;
                end
                do @(posedge clk); while (!M_ARREADY[0]);
                #1;
                M_ARVALID[0] = 1'b0;
            end
            // 线程 B：收满 16 + 1 = 17 拍 R 数据，验证严格先 S0 后 S1
            begin
                M_RREADY[0] = 1'b1;
                while (r_seq_cnt < 17) begin
                    @(posedge clk);
                    if (M_RVALID[0] && M_RREADY[0]) begin
                        r_log[r_seq_cnt] = M_R[0].data;
                        r_seq_cnt++;
                    end
                end
                #1;
                M_RREADY[0] = 1'b0;
            end
        join

        for (int i = 0; i < 16; i++) begin
            if (r_log[i] !== (32'hC000_0000 + 32'(i))) begin
                $error("[Case3 FAIL] Out-of-order beat %0d: exp=0x%08h got=0x%08h", i, 32'hC000_0000 + 32'(i), r_log[i]);
                tb_err++;
            end
        end
        if (r_log[16] !== 32'hD000_0000) begin
            $error("[Case3 FAIL] Final S1 beat mismatch: exp=0xD0000000 got=0x%08h", r_log[16]);
            tb_err++;
        end
        if (s1_ar_blocked_ok) begin
            $display("    -> Scoreboard blocked S1 AR until all 16 S0 beats completed (strict in-order!)");
        end
    end

    //==========================================================================
    // Case 4: 跨 Master 独占访问（M0/M1 使用相同本地 ID=1 竞争 S0 同一地址）
    //==========================================================================
    $display("--- Case 4: Cross-master Exclusive Access (M0 & M1 same local ID=1 on S0) ---");
    axi_write(0, 4'd0, 32'h0000_0500, 8'd0, 4'd0, 1'b0, 32'h5555_0000, 1'b0, bresp0);
    // M0(ID=1) 与 M1(ID=1) 先后对同一地址发起 LDREX，验证均获得 EXOKAY（高位 ID 完美隔离！）
    axi_read (0, 4'd1, 32'h0000_0500, 8'd0, 4'd0, 1'b1, 1'b1, 32'h5555_0000, AXI4_RESP_EXOKAY, 1'b0, lat0);
    axi_read (1, 4'd1, 32'h0000_0500, 8'd0, 4'd0, 1'b1, 1'b1, 32'h5555_0000, AXI4_RESP_EXOKAY, 1'b0, lat1);
    // M0 先 STREX -> 必成功(EXOKAY)，同时自动作废 M1 的独占监视槽
    axi_write(0, 4'd1, 32'h0000_0500, 8'd0, 4'd0, 1'b1, 32'hAAAA_1111, 1'b0, bresp0);
    if (axi4_resp_e'(bresp0) !== AXI4_RESP_EXOKAY) begin
        $error("[Case4 FAIL] M0 STREX expected EXOKAY, got %0d", bresp0);
        tb_err++;
    end
    // M1 后 STREX -> 必失败(OKAY)，且不覆盖 M0 写入的数据
    axi_write(1, 4'd1, 32'h0000_0500, 8'd0, 4'd0, 1'b1, 32'hBBBB_2222, 1'b0, bresp1);
    if (axi4_resp_e'(bresp1) !== AXI4_RESP_OKAY) begin
        $error("[Case4 FAIL] M1 STREX expected OKAY (atomic fail), got %0d", bresp1);
        tb_err++;
    end
    axi_read (0, 4'd0, 32'h0000_0500, 8'd0, 4'd0, 1'b0, 1'b1, 32'hAAAA_1111, AXI4_RESP_OKAY, 1'b0, lat0);

    //==========================================================================
    // Case 5: 未映射越界地址并发访问内置 Default Slave（DECERR 且不死锁）
    //==========================================================================
    $display("--- Case 5: Concurrent unmapped addresses -> internal Default Slave (DECERR) ---");
    fork
        begin
            axi_write(0, 4'd5, 32'h3000_0000, 8'd3, 4'd2, 1'b0, 32'hDEAD_0000, 1'b1, bresp0);
            if (axi4_resp_e'(bresp0) !== AXI4_RESP_DECERR) begin
                $error("[Case5 FAIL] M0 unmapped write expected DECERR, got %0d", bresp0);
                tb_err++;
            end
            axi_read (0, 4'd5, 32'h4000_0100, 8'd3, 4'd2, 1'b0, 1'b0, 32'd0, AXI4_RESP_DECERR, 1'b1, lat0);
        end
        begin
            axi_read (1, 4'd6, 32'hDEAD_0000, 8'd3, 4'd8, 1'b0, 1'b0, 32'd0, AXI4_RESP_DECERR, 1'b1, lat1);
            axi_write(1, 4'd6, 32'hF000_0000, 8'd3, 4'd8, 1'b0, 32'hBEEF_0000, 1'b1, bresp1);
            if (axi4_resp_e'(bresp1) !== AXI4_RESP_DECERR) begin
                $error("[Case5 FAIL] M1 unmapped write expected DECERR, got %0d", bresp1);
                tb_err++;
            end
        end
    join

    //==========================================================================
    // Case 6: 多在途跨从机写交错 + 双 FIFO 写通道压测（带随机反压）
    //   M0 连续发 AW(S0) -> AW(S1) 同时 M1 连续发 AW(S1) -> AW(S0)，验证零死锁
    //==========================================================================
    $display("--- Case 6: Multi-outstanding cross-slave write dual-FIFO stress ---");
    fork
        // M0: 连续背靠背发 2 笔 AW（先 S0 后 S1），再依次发 2 组 W，最后收 2 笔 B
        begin
            int b_cnt;
            fork
                begin
                    M_AW[0] = '{id: 4'd0, addr: 32'h0000_0600, len: 8'd3, size: 3'd2, burst: AXI4_BURST_INCR,
                                lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd3, region: 4'd0};
                    M_AWVALID[0] = 1'b1;
                    do @(posedge clk); while (!M_AWREADY[0]);
                    #1;
                    M_AW[0] = '{id: 4'd1, addr: 32'h2000_0600, len: 8'd3, size: 3'd2, burst: AXI4_BURST_INCR,
                                lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd3, region: 4'd0};
                    M_AWVALID[0] = 1'b1;
                    do @(posedge clk); while (!M_AWREADY[0]);
                    #1;
                    M_AWVALID[0] = 1'b0;
                end
                begin
                    for (int beat = 0; beat < 4; beat++) begin
                        M_W[0]      = '{data: 32'h6000_0000 + 32'(beat), strb: 4'hF, last: (beat == 3)};
                        M_WVALID[0] = 1'b1;
                        do @(posedge clk); while (!M_WREADY[0]);
                        #1;
                    end
                    for (int beat = 0; beat < 4; beat++) begin
                        M_W[0]      = '{data: 32'h6100_0000 + 32'(beat), strb: 4'hF, last: (beat == 3)};
                        M_WVALID[0] = 1'b1;
                        do @(posedge clk); while (!M_WREADY[0]);
                        #1;
                    end
                    M_WVALID[0] = 1'b0;
                end
                begin
                    b_cnt       = 0;
                    M_BREADY[0] = 1'b1;
                    while (b_cnt < 2) begin
                        @(posedge clk);
                        if (M_BVALID[0] && M_BREADY[0]) begin
                            if (axi4_resp_e'(M_B[0].resp) !== AXI4_RESP_OKAY) tb_err++;
                            b_cnt++;
                        end
                    end
                    #1;
                    M_BREADY[0] = 1'b0;
                end
            join
        end
        // M1: 反向背靠背发 2 笔 AW（先 S1 后 S0），与 M0 形成十字交叉竞争！
        begin
            int b_cnt;
            fork
                begin
                    M_AW[1] = '{id: 4'd2, addr: 32'h2000_0700, len: 8'd3, size: 3'd2, burst: AXI4_BURST_INCR,
                                lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd5, region: 4'd0};
                    M_AWVALID[1] = 1'b1;
                    do @(posedge clk); while (!M_AWREADY[1]);
                    #1;
                    M_AW[1] = '{id: 4'd3, addr: 32'h0000_0700, len: 8'd3, size: 3'd2, burst: AXI4_BURST_INCR,
                                lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd5, region: 4'd0};
                    M_AWVALID[1] = 1'b1;
                    do @(posedge clk); while (!M_AWREADY[1]);
                    #1;
                    M_AWVALID[1] = 1'b0;
                end
                begin
                    for (int beat = 0; beat < 4; beat++) begin
                        M_W[1]      = '{data: 32'h7000_0000 + 32'(beat), strb: 4'hF, last: (beat == 3)};
                        M_WVALID[1] = 1'b1;
                        do @(posedge clk); while (!M_WREADY[1]);
                        #1;
                    end
                    for (int beat = 0; beat < 4; beat++) begin
                        M_W[1]      = '{data: 32'h7100_0000 + 32'(beat), strb: 4'hF, last: (beat == 3)};
                        M_WVALID[1] = 1'b1;
                        do @(posedge clk); while (!M_WREADY[1]);
                        #1;
                    end
                    M_WVALID[1] = 1'b0;
                end
                begin
                    b_cnt       = 0;
                    M_BREADY[1] = 1'b1;
                    while (b_cnt < 2) begin
                        @(posedge clk);
                        if (M_BVALID[1] && M_BREADY[1]) begin
                            if (axi4_resp_e'(M_B[1].resp) !== AXI4_RESP_OKAY) tb_err++;
                            b_cnt++;
                        end
                    end
                    #1;
                    M_BREADY[1] = 1'b0;
                end
            join
        end
    join
    // 回读校验全部 4 组交叉写入数据
    axi_read(0, 4'd0, 32'h0000_0600, 8'd3, 4'd0, 1'b0, 1'b1, 32'h6000_0000, AXI4_RESP_OKAY, 1'b1, lat0);
    axi_read(0, 4'd1, 32'h2000_0600, 8'd3, 4'd0, 1'b0, 1'b1, 32'h6100_0000, AXI4_RESP_OKAY, 1'b1, lat0);
    axi_read(1, 4'd2, 32'h2000_0700, 8'd3, 4'd0, 1'b0, 1'b1, 32'h7000_0000, AXI4_RESP_OKAY, 1'b1, lat1);
    axi_read(1, 4'd3, 32'h0000_0700, 8'd3, 4'd0, 1'b0, 1'b1, 32'h7100_0000, AXI4_RESP_OKAY, 1'b1, lat1);

    //==========================================================================
    // Case 7: 混流尾延迟实测（DMA 16-beat 长突发 QoS=1 + CPU 流水 4 笔 CSR 读 QoS=1 vs QoS=15）
    //==========================================================================
    $display("--- Case 7: Mixed-traffic tail latency (DMA 16-beat QoS=1 + CPU pipelined 4x1-beat CSR reads) ---");
    begin
        bit          dma_stop;
        int unsigned cpu_lat_lo [$];
        int unsigned cpu_lat_hi [$];
        int unsigned p99_lo, max_lo;
        int unsigned p99_hi, max_hi;
        int unsigned dummy_lat;
        int unsigned ar_t0 [0:3];

        // 子实验 A：CPU QoS = 1（与 DMA 同级，每轮连续流水发 4 笔单拍 CSR 读 × 10 轮 = 40 笔）
        dma_stop = 1'b0;
        cpu_lat_lo.delete();
        fork
            begin
                while (!dma_stop) begin
                    axi_read(0, 4'd0, 32'h0000_0400, 8'd15, 4'd1, 1'b0, 1'b0, 32'd0, AXI4_RESP_OKAY, 1'b0, dummy_lat);
                end
            end
            begin
                repeat (3) @(posedge clk);
                #1;
                for (int r = 0; r < 10; r++) begin
                    fork
                        // 线程 1：背靠背流水发出 4 笔单拍 AR（无气泡，真实 CPU 读 CSR 序列）
                        begin
                            for (int k = 0; k < 4; k++) begin
                                ar_t0[k]     = cyc_cnt;
                                M_AR[1]      = '{id: 4'd1, addr: 32'h0000_0040 + 32'(k * 4), len: 8'd0, size: 3'd2,
                                                 burst: AXI4_BURST_INCR, lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd1, region: 4'd0};
                                M_ARVALID[1] = 1'b1;
                                do @(posedge clk); while (!M_ARREADY[1]);
                                #1;
                            end
                            M_ARVALID[1] = 1'b0;
                        end
                        // 线程 2：并发收回 4 笔 R 并记录每笔端到端延迟
                        begin
                            int rc;
                            rc          = 0;
                            M_RREADY[1] = 1'b1;
                            while (rc < 4) begin
                                @(posedge clk);
                                if (M_RVALID[1] && M_RREADY[1]) begin
                                    cpu_lat_lo.push_back(cyc_cnt - ar_t0[rc]);
                                    rc++;
                                end
                            end
                            #1;
                            M_RREADY[1] = 1'b0;
                        end
                    join
                    repeat (4) @(posedge clk);
                    #1;
                end
                dma_stop = 1'b1;
            end
        join
        report_latency("CPU QoS=1  (same as DMA)", cpu_lat_lo, p99_lo, max_lo);

        // 子实验 B：CPU QoS = 15（高优先级连续抢占 DMA，每轮连续流水发 4 笔单拍 CSR 读 × 10 轮 = 40 笔）
        dma_stop = 1'b0;
        cpu_lat_hi.delete();
        fork
            begin
                while (!dma_stop) begin
                    axi_read(0, 4'd0, 32'h0000_0400, 8'd15, 4'd1, 1'b0, 1'b0, 32'd0, AXI4_RESP_OKAY, 1'b0, dummy_lat);
                end
            end
            begin
                repeat (3) @(posedge clk);
                #1;
                for (int r = 0; r < 10; r++) begin
                    fork
                        begin
                            for (int k = 0; k < 4; k++) begin
                                ar_t0[k]     = cyc_cnt;
                                M_AR[1]      = '{id: 4'd1, addr: 32'h0000_0040 + 32'(k * 4), len: 8'd0, size: 3'd2,
                                                 burst: AXI4_BURST_INCR, lock: 1'b0, cache: 4'd0, prot: 3'd0, qos: 4'd15, region: 4'd0};
                                M_ARVALID[1] = 1'b1;
                                do @(posedge clk); while (!M_ARREADY[1]);
                                #1;
                            end
                            M_ARVALID[1] = 1'b0;
                        end
                        begin
                            int rc;
                            rc          = 0;
                            M_RREADY[1] = 1'b1;
                            while (rc < 4) begin
                                @(posedge clk);
                                if (M_RVALID[1] && M_RREADY[1]) begin
                                    cpu_lat_hi.push_back(cyc_cnt - ar_t0[rc]);
                                    rc++;
                                end
                            end
                            #1;
                            M_RREADY[1] = 1'b0;
                        end
                    join
                    repeat (4) @(posedge clk);
                    #1;
                end
                dma_stop = 1'b1;
            end
        join
        report_latency("CPU QoS=15 (high prio)  ", cpu_lat_hi, p99_hi, max_hi);

        if (p99_hi > p99_lo) begin
            $error("[Case7 FAIL] High-QoS p99 (%0d) unexpectedly worse than Low-QoS p99 (%0d)!", p99_hi, p99_lo);
            tb_err++;
        end
    end

    //==========================================================================
    // 汇总判定
    //==========================================================================
    repeat (5) @(posedge clk);
    total_chk_err = chk_m_err[0] + chk_m_err[1] + chk_s_err[0] + chk_s_err[1];
    $display("=============================================");
    $display("TB_ERR=%0d  CHK_ERR(M0=%0d, M1=%0d, S0=%0d, S1=%0d)",
             tb_err, chk_m_err[0], chk_m_err[1], chk_s_err[0], chk_s_err[1]);
    if ((tb_err == 0) && (total_chk_err == 0)) begin
        $display("RESULT: PASS");
    end
    else begin
        $display("RESULT: FAIL");
    end
    $display("=============================================");
    $finish;
end

// 死锁看门狗（防死锁卡死仿真）
initial begin
    #200000;
    $display("[WATCHDOG TIMEOUT] Crossbar simulation deadlocked!");
    $display("RESULT: FAIL");
    $finish;
end

endmodule
