`timescale 1ns/1ps

//==============================================================================
// Module  : asyncFifo_fwft_tb
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: asyncFifo_fwft 自动化验证平台（双异步时钟 + SVA 握手断言）
//==============================================================================
module asyncFifo_fwft_tb;

localparam int DATA_W = 32;
localparam int DEPTH  = 16;

// 异步双时钟：wr_clk = 100 MHz (10 ns), rd_clk ≈ 71.4 MHz (14 ns)
logic              wr_clk, wr_rst_n;
logic              rd_clk, rd_rst_n;

logic              afifo_inValid;
logic              afifo_inReady;
logic [DATA_W-1:0] afifo_inData;

logic              afifo_outValid;
logic              afifo_outReady;
logic [DATA_W-1:0] afifo_outData;

initial wr_clk = 1'b0;
always #5 wr_clk = ~wr_clk;

initial rd_clk = 1'b0;
always #7 rd_clk = ~rd_clk;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
asyncFifo_fwft #(
    .DATA_W (DATA_W),
    .DEPTH  (DEPTH)
) u_dut (
    .wr_clk         (wr_clk),
    .wr_rst_n       (wr_rst_n),
    .afifo_inValid  (afifo_inValid),
    .afifo_inReady  (afifo_inReady),
    .afifo_inData   (afifo_inData),
    .rd_clk         (rd_clk),
    .rd_rst_n       (rd_rst_n),
    .afifo_outValid (afifo_outValid),
    .afifo_outReady (afifo_outReady),
    .afifo_outData  (afifo_outData)
);

//------------------------------------------------------------------------------
// SVA 协议断言（读时钟域检查出口握手稳定性）
//------------------------------------------------------------------------------
property p_reset_valid_low;
    @(posedge rd_clk) !rd_rst_n |-> (afifo_outValid === 1'b0);
endproperty
a_reset_valid_low: assert property (p_reset_valid_low)
    else $error("[SVA FAIL] outValid must be 0 during rd_rst_n!");

property p_valid_hold;
    @(posedge rd_clk) disable iff (!rd_rst_n)
    (afifo_outValid && !afifo_outReady) |=> afifo_outValid;
endproperty
a_valid_hold: assert property (p_valid_hold)
    else $error("[SVA FAIL] outValid dropped while outReady was 0!");

property p_data_stable;
    @(posedge rd_clk) disable iff (!rd_rst_n)
    (afifo_outValid && !afifo_outReady) |=> $stable(afifo_outData);
endproperty
a_data_stable: assert property (p_data_stable)
    else $error("[SVA FAIL] outData changed while outReady was 0!");

//------------------------------------------------------------------------------
// 跨时钟域记分牌
//------------------------------------------------------------------------------
logic [DATA_W-1:0] exp_q[$];
int unsigned       tx_cnt;
int unsigned       rx_cnt;
int unsigned       err_cnt;

always @(posedge wr_clk or negedge wr_rst_n) begin
    if (!wr_rst_n) begin
        exp_q.delete();
        tx_cnt <= 0;
    end
    else if (afifo_inValid && afifo_inReady) begin
        exp_q.push_back(afifo_inData);
        tx_cnt <= tx_cnt + 1;
    end
end

always @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) begin
        rx_cnt  <= 0;
        err_cnt <= 0;
    end
    else if (afifo_outValid && afifo_outReady) begin
        if (exp_q.size() == 0) begin
            $error("[SB FAIL] Unexpected output 0x%08h when queue is empty!", afifo_outData);
            err_cnt <= err_cnt + 1;
        end
        else begin
            logic [DATA_W-1:0] exp_d;
            exp_d = exp_q.pop_front();
            if (afifo_outData !== exp_d) begin
                $error("[SB FAIL] Data mismatch! exp=0x%08h got=0x%08h", exp_d, afifo_outData);
                err_cnt <= err_cnt + 1;
            end
        end
        rx_cnt <= rx_cnt + 1;
    end
end

//------------------------------------------------------------------------------
// 异步跨时钟域压力测试（快写慢读 + 随机反压，200 笔数据）
//------------------------------------------------------------------------------
initial begin
    wr_rst_n       = 1'b0;
    rd_rst_n       = 1'b0;
    afifo_inValid  = 1'b0;
    afifo_inData   = '0;
    afifo_outReady = 1'b0;

    repeat (4) @(posedge rd_clk);
    wr_rst_n = 1'b1;
    rd_rst_n = 1'b1;
    @(posedge wr_clk);

    $display("--- Async CDC Stress: wr_clk=100MHz, rd_clk=71.4MHz, 200 items ---");
    fork
        begin : wr_proc
            int sent;
            sent = 0;
            while (sent < 200) begin
                if ($urandom_range(0, 2) != 0) begin // ~66% 写入压力，故意频繁写满
                    afifo_inValid <= 1'b1;
                    afifo_inData  <= 32'hC0DE_0000 + sent;
                    do @(posedge wr_clk); while (!afifo_inReady);
                    sent++;
                end
                else begin
                    afifo_inValid <= 1'b0;
                    @(posedge wr_clk);
                end
            end
            afifo_inValid <= 1'b0;
        end
        begin : rd_proc
            repeat (450) begin
                afifo_outReady <= $urandom_range(0, 1);
                @(posedge rd_clk);
            end
            afifo_outReady <= 1'b1;
        end
    join

    // 等待全部排空
    repeat (DEPTH + 10) @(posedge rd_clk);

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
