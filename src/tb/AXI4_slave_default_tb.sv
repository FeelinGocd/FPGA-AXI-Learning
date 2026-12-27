`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_slave_default_tb
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: AXI4_slave_default 自动化验证平台（含 SVA 断言与并发压力测试）
//==============================================================================
module AXI4_slave_default_tb;

localparam int ID_W   = 4;
localparam int DATA_W = 32;

logic              clk;
logic              rst_n;

// AW
logic [ID_W-1:0]   AXI4_defaultSlave_AWID;
logic              AXI4_defaultSlave_AWVALID;
logic              AXI4_defaultSlave_AWREADY;

// W
logic              AXI4_defaultSlave_WLAST;
logic              AXI4_defaultSlave_WVALID;
logic              AXI4_defaultSlave_WREADY;

// B
logic [ID_W-1:0]   AXI4_defaultSlave_BID;
logic [1:0]        AXI4_defaultSlave_BRESP;
logic              AXI4_defaultSlave_BVALID;
logic              AXI4_defaultSlave_BREADY;

// AR
logic [ID_W-1:0]   AXI4_defaultSlave_ARID;
logic [7:0]        AXI4_defaultSlave_ARLEN;
logic              AXI4_defaultSlave_ARVALID;
logic              AXI4_defaultSlave_ARREADY;

// R
logic [ID_W-1:0]   AXI4_defaultSlave_RID;
logic [DATA_W-1:0] AXI4_defaultSlave_RDATA;
logic [1:0]        AXI4_defaultSlave_RRESP;
logic              AXI4_defaultSlave_RLAST;
logic              AXI4_defaultSlave_RVALID;
logic              AXI4_defaultSlave_RREADY;

int unsigned err_cnt;
int unsigned wr_txn_cnt;
int unsigned rd_txn_cnt;

initial clk = 1'b0;
always #5 clk = ~clk;

AXI4_slave_default #(
    .ID_W   (ID_W),
    .DATA_W (DATA_W)
) u_dut (
    .clk                       (clk),
    .rst_n                     (rst_n),
    .AXI4_defaultSlave_AWID    (AXI4_defaultSlave_AWID),
    .AXI4_defaultSlave_AWVALID (AXI4_defaultSlave_AWVALID),
    .AXI4_defaultSlave_AWREADY (AXI4_defaultSlave_AWREADY),
    .AXI4_defaultSlave_WLAST   (AXI4_defaultSlave_WLAST),
    .AXI4_defaultSlave_WVALID  (AXI4_defaultSlave_WVALID),
    .AXI4_defaultSlave_WREADY  (AXI4_defaultSlave_WREADY),
    .AXI4_defaultSlave_BID     (AXI4_defaultSlave_BID),
    .AXI4_defaultSlave_BRESP   (AXI4_defaultSlave_BRESP),
    .AXI4_defaultSlave_BVALID  (AXI4_defaultSlave_BVALID),
    .AXI4_defaultSlave_BREADY  (AXI4_defaultSlave_BREADY),
    .AXI4_defaultSlave_ARID    (AXI4_defaultSlave_ARID),
    .AXI4_defaultSlave_ARLEN   (AXI4_defaultSlave_ARLEN),
    .AXI4_defaultSlave_ARVALID (AXI4_defaultSlave_ARVALID),
    .AXI4_defaultSlave_ARREADY (AXI4_defaultSlave_ARREADY),
    .AXI4_defaultSlave_RID     (AXI4_defaultSlave_RID),
    .AXI4_defaultSlave_RDATA   (AXI4_defaultSlave_RDATA),
    .AXI4_defaultSlave_RRESP   (AXI4_defaultSlave_RRESP),
    .AXI4_defaultSlave_RLAST   (AXI4_defaultSlave_RLAST),
    .AXI4_defaultSlave_RVALID  (AXI4_defaultSlave_RVALID),
    .AXI4_defaultSlave_RREADY  (AXI4_defaultSlave_RREADY)
);

//------------------------------------------------------------------------------
// SVA 协议断言（检查 B / R 通道复位与反压稳定性）
//------------------------------------------------------------------------------
property p_rst_valid_low;
    @(posedge clk) !rst_n |-> (AXI4_defaultSlave_BVALID === 1'b0 && AXI4_defaultSlave_RVALID === 1'b0);
endproperty
a_rst_valid_low: assert property (p_rst_valid_low)
    else $error("[SVA FAIL] BVALID/RVALID must be 0 during reset!");

property p_b_hold;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_defaultSlave_BVALID && !AXI4_defaultSlave_BREADY) |=>
        (AXI4_defaultSlave_BVALID && $stable(AXI4_defaultSlave_BID) && $stable(AXI4_defaultSlave_BRESP));
endproperty
a_b_hold: assert property (p_b_hold)
    else $error("[SVA FAIL] B channel unstable during backpressure!");

property p_r_hold;
    @(posedge clk) disable iff (!rst_n)
    (AXI4_defaultSlave_RVALID && !AXI4_defaultSlave_RREADY) |=>
        (AXI4_defaultSlave_RVALID && $stable(AXI4_defaultSlave_RID) &&
         $stable(AXI4_defaultSlave_RDATA) && $stable(AXI4_defaultSlave_RRESP) &&
         $stable(AXI4_defaultSlave_RLAST));
endproperty
a_r_hold: assert property (p_r_hold)
    else $error("[SVA FAIL] R channel unstable during backpressure!");

//------------------------------------------------------------------------------
// 辅助任务：发起一次写突发并检查 BID + DECERR
//------------------------------------------------------------------------------
task automatic do_write(
    input logic [ID_W-1:0] id,
    input int              beats,
    input bit              rand_stall
);
    // 1. 发 AW
    AXI4_defaultSlave_AWID    <= id;
    AXI4_defaultSlave_AWVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_defaultSlave_AWREADY);
    AXI4_defaultSlave_AWVALID <= 1'b0;

    // 2. 发 beats 拍 W（最后一拍拉高 WLAST）
    for (int i = 0; i < beats; i++) begin
        if (rand_stall && $urandom_range(0, 1)) begin
            AXI4_defaultSlave_WVALID <= 1'b0;
            AXI4_defaultSlave_WLAST  <= 1'b0;
            @(posedge clk);
        end
        AXI4_defaultSlave_WVALID <= 1'b1;
        AXI4_defaultSlave_WLAST  <= (i == beats - 1);
        do @(posedge clk); while (!AXI4_defaultSlave_WREADY);
    end
    AXI4_defaultSlave_WVALID <= 1'b0;
    AXI4_defaultSlave_WLAST  <= 1'b0;

    // 3. 收 B 响应（故意带随机反压测试 B 通道保持）
    if (rand_stall) begin
        AXI4_defaultSlave_BREADY <= 1'b0;
        repeat ($urandom_range(1, 4)) @(posedge clk);
    end
    AXI4_defaultSlave_BREADY <= 1'b1;
    do @(posedge clk); while (!AXI4_defaultSlave_BVALID);

    if (AXI4_defaultSlave_BID !== id) begin
        $error("[WR FAIL] BID mismatch! exp=0x%0h got=0x%0h", id, AXI4_defaultSlave_BID);
        err_cnt++;
    end
    if (AXI4_defaultSlave_BRESP !== 2'b11) begin
        $error("[WR FAIL] BRESP not DECERR! got=2'b%02b", AXI4_defaultSlave_BRESP);
        err_cnt++;
    end
    AXI4_defaultSlave_BREADY <= 1'b0;
    wr_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：发起一次读突发并逐拍检查 RID / RDATA / RRESP / RLAST
//------------------------------------------------------------------------------
task automatic do_read(
    input logic [ID_W-1:0] id,
    input int              beats,
    input bit              rand_stall
);
    // 1. 发 AR
    AXI4_defaultSlave_ARID    <= id;
    AXI4_defaultSlave_ARLEN   <= 8'(beats - 1);
    AXI4_defaultSlave_ARVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_defaultSlave_ARREADY);
    AXI4_defaultSlave_ARVALID <= 1'b0;

    // 2. 收 beats 拍 R（带随机 RREADY 反压）
    for (int i = 0; i < beats; i++) begin
        if (rand_stall) begin
            AXI4_defaultSlave_RREADY <= 1'b0;
            repeat ($urandom_range(0, 3)) @(posedge clk);
        end
        AXI4_defaultSlave_RREADY <= 1'b1;
        do @(posedge clk); while (!AXI4_defaultSlave_RVALID);

        if (AXI4_defaultSlave_RID !== id) begin
            $error("[RD FAIL] Beat %0d RID mismatch! exp=0x%0h got=0x%0h", i, id, AXI4_defaultSlave_RID);
            err_cnt++;
        end
        if (AXI4_defaultSlave_RDATA !== '0) begin
            $error("[RD FAIL] Beat %0d RDATA not zero! got=0x%08h", i, AXI4_defaultSlave_RDATA);
            err_cnt++;
        end
        if (AXI4_defaultSlave_RRESP !== 2'b11) begin
            $error("[RD FAIL] Beat %0d RRESP not DECERR! got=2'b%02b", i, AXI4_defaultSlave_RRESP);
            err_cnt++;
        end
        if (AXI4_defaultSlave_RLAST !== (i == beats - 1)) begin
            $error("[RD FAIL] Beat %0d RLAST mismatch! exp=%0b got=%0b", i, (i == beats - 1), AXI4_defaultSlave_RLAST);
            err_cnt++;
        end
    end
    AXI4_defaultSlave_RREADY <= 1'b0;
    rd_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    rst_n                     = 1'b0;
    AXI4_defaultSlave_AWID    = '0;
    AXI4_defaultSlave_AWVALID = 1'b0;
    AXI4_defaultSlave_WLAST   = 1'b0;
    AXI4_defaultSlave_WVALID  = 1'b0;
    AXI4_defaultSlave_BREADY  = 1'b0;
    AXI4_defaultSlave_ARID    = '0;
    AXI4_defaultSlave_ARLEN   = '0;
    AXI4_defaultSlave_ARVALID = 1'b0;
    AXI4_defaultSlave_RREADY  = 1'b0;
    err_cnt                   = 0;
    wr_txn_cnt                = 0;
    rd_txn_cnt                = 0;

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 单拍写 & 单拍读（最容易暴露晚 1 拍 Bug！）
    $display("--- Case 1: Single-beat write & read ---");
    do_write(4'h3, 1, 1'b0);
    do_read (4'hA, 1, 1'b0);

    // Case 2: 多拍突发写 & 读（带随机反压）
    $display("--- Case 2: Multi-beat burst with backpressure ---");
    do_write(4'h5, 8,  1'b1);
    do_read (4'hC, 16, 1'b1);

    // Case 3: 读写同时并发压测（各 20 笔随机 ID / 随机长度 / 随机反压）
    $display("--- Case 3: Concurrent R/W random stress (20 WR + 20 RD) ---");
    fork
        begin
            for (int t = 0; t < 20; t++) begin
                do_write(ID_W'($urandom_range(0, 15)), $urandom_range(1, 16), 1'b1);
            end
        end
        begin
            for (int t = 0; t < 20; t++) begin
                do_read(ID_W'($urandom_range(0, 15)), $urandom_range(1, 16), 1'b1);
            end
        end
    join

    repeat (4) @(posedge clk);

    $display("=============================================");
    $display("WR_TXNS=%0d  RD_TXNS=%0d  ERRORS=%0d", wr_txn_cnt, rd_txn_cnt, err_cnt);
    if (err_cnt == 0 && wr_txn_cnt == 22 && rd_txn_cnt == 22) begin
        $display("RESULT: PASS");
    end
    else begin
        $display("RESULT: FAIL");
    end
    $display("=============================================");
    $finish;
end

endmodule
