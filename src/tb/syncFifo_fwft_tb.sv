`timescale 1ns/1ps

//==============================================================================
// Module  : syncFifo_fwft_tb
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: syncFifo_fwft 自动化验证平台（含 SVA 握手断言与随机读写压测）
//==============================================================================
module syncFifo_fwft_tb;

localparam int DATA_W = 32;
localparam int DEPTH  = 8;

logic                       clk;
logic                       rst_n;

logic                       fifo_inValid;
logic                       fifo_inReady;
logic [DATA_W-1:0]          fifo_inData;

logic                       fifo_outValid;
logic                       fifo_outReady;
logic [DATA_W-1:0]          fifo_outData;
logic [$clog2(DEPTH+1)-1:0] fifo_count;

initial clk = 1'b0;
always #5 clk = ~clk;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
syncFifo_fwft #(
    .DATA_W (DATA_W),
    .DEPTH  (DEPTH)
) u_dut (
    .clk           (clk),
    .rst_n         (rst_n),
    .fifo_inValid  (fifo_inValid),
    .fifo_inReady  (fifo_inReady),
    .fifo_inData   (fifo_inData),
    .fifo_outValid (fifo_outValid),
    .fifo_outReady (fifo_outReady),
    .fifo_outData  (fifo_outData),
    .fifo_count    (fifo_count)
);

//------------------------------------------------------------------------------
// SVA 协议断言
//------------------------------------------------------------------------------
property p_reset_valid_low;
    @(posedge clk) !rst_n |-> (fifo_outValid === 1'b0 && fifo_count === '0);
endproperty
a_reset_valid_low: assert property (p_reset_valid_low)
    else $error("[SVA FAIL] Reset state invalid!");

property p_valid_hold;
    @(posedge clk) disable iff (!rst_n)
    (fifo_outValid && !fifo_outReady) |=> fifo_outValid;
endproperty
a_valid_hold: assert property (p_valid_hold)
    else $error("[SVA FAIL] outValid dropped while outReady was 0!");

property p_data_stable;
    @(posedge clk) disable iff (!rst_n)
    (fifo_outValid && !fifo_outReady) |=> $stable(fifo_outData);
endproperty
a_data_stable: assert property (p_data_stable)
    else $error("[SVA FAIL] outData changed while outReady was 0!");

//------------------------------------------------------------------------------
// 记分牌
//------------------------------------------------------------------------------
logic [DATA_W-1:0] exp_q[$];
int unsigned       tx_cnt;
int unsigned       rx_cnt;
int unsigned       err_cnt;

always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        exp_q.delete();
        tx_cnt  <= 0;
        rx_cnt  <= 0;
        err_cnt <= 0;
    end
    else begin
        // 检查 count 是否与队列实时长度一致
        if (fifo_count !== exp_q.size()) begin
            $error("[SB FAIL] Count mismatch! exp=%0d got=%0d", exp_q.size(), fifo_count);
            err_cnt <= err_cnt + 1;
        end

        if (fifo_inValid && fifo_inReady) begin
            exp_q.push_back(fifo_inData);
            tx_cnt <= tx_cnt + 1;
        end
        if (fifo_outValid && fifo_outReady) begin
            if (exp_q.size() == 0) begin
                $error("[SB FAIL] Unexpected output 0x%08h when queue is empty!", fifo_outData);
                err_cnt <= err_cnt + 1;
            end
            else begin
                logic [DATA_W-1:0] exp_d;
                exp_d = exp_q.pop_front();
                if (fifo_outData !== exp_d) begin
                    $error("[SB FAIL] Data mismatch! exp=0x%08h got=0x%08h", exp_d, fifo_outData);
                    err_cnt <= err_cnt + 1;
                end
            end
            rx_cnt <= rx_cnt + 1;
        end
    end
end

//------------------------------------------------------------------------------
// 测试激励：1. 写满 DEPTH 笔再全部读空  2. 同时读写  3. 300 拍随机压测
//------------------------------------------------------------------------------
initial begin
    rst_n         = 1'b0;
    fifo_inValid  = 1'b0;
    fifo_inData   = '0;
    fifo_outReady = 1'b0;

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 写满 DEPTH=8 笔，检查 inReady 拉低，再全部读空
    $display("--- Case 1: Fill to full (%0d) then drain to empty ---", DEPTH);
    fifo_outReady <= 1'b0;
    for (int i = 0; i < DEPTH; i++) begin
        fifo_inValid <= 1'b1;
        fifo_inData  <= 32'h1100_0000 + i;
        do @(posedge clk); while (!fifo_inReady);
    end
    // 满后尝试多推 2 拍（应该被 inReady=0 拦住不写入）
    fifo_inData <= 32'hBAD0_BAD0;
    repeat (2) @(posedge clk);
    fifo_inValid <= 1'b0;

    // 全部读空
    fifo_outReady <= 1'b1;
    repeat (DEPTH + 2) @(posedge clk);
    fifo_outReady <= 1'b0;

    // Case 2: 半满后同时读写（满速吞吐 + 指针回绕测试）
    $display("--- Case 2: Simultaneous R/W & pointer wrap-around ---");
    for (int i = 0; i < 4; i++) begin
        fifo_inValid <= 1'b1;
        fifo_inData  <= 32'h2200_0000 + i;
        do @(posedge clk); while (!fifo_inReady);
    end
    fifo_outReady <= 1'b1;
    for (int i = 4; i < 24; i++) begin
        fifo_inValid <= 1'b1;
        fifo_inData  <= 32'h2200_0000 + i;
        do @(posedge clk); while (!fifo_inReady);
    end
    fifo_inValid <= 1'b0;
    repeat (8) @(posedge clk);

    // Case 3: 随机读写压力测试（150 笔）
    $display("--- Case 3: Random valid & random ready stress (150 items) ---");
    fork
        begin : drv_in
            int sent;
            sent = 0;
            while (sent < 150) begin
                if ($urandom_range(0, 1)) begin
                    fifo_inValid <= 1'b1;
                    fifo_inData  <= 32'hA500_0000 + sent;
                    do @(posedge clk); while (!fifo_inReady);
                    sent++;
                end
                else begin
                    fifo_inValid <= 1'b0;
                    @(posedge clk);
                end
            end
            fifo_inValid <= 1'b0;
        end
        begin : drv_out
            repeat (350) begin
                fifo_outReady <= $urandom_range(0, 1);
                @(posedge clk);
            end
            fifo_outReady <= 1'b1;
        end
    join

    repeat (DEPTH + 4) @(posedge clk);

    $display("=============================================");
    $display("TX=%0d  RX=%0d  REMAIN=%0d  ERRORS=%0d", tx_cnt, rx_cnt, exp_q.size(), err_cnt);
    if (err_cnt == 0 && exp_q.size() == 0 && tx_cnt == rx_cnt) begin
        $display("RESULT: PASS");
    end
    else begin
        $display("RESULT: FAIL");
    end
    $display("=============================================");
    $finish;
end

endmodule
