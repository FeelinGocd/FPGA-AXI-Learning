`timescale 1ns/1ps

//==============================================================================
// Module  : skidBuffer_tb
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: skidBuffer 自动化验证平台（含 SVA 握手断言与随机反压测试）
//==============================================================================
module skidBuffer_tb;

localparam int DATA_W = 32;

logic              clk;
logic              rst_n;

logic              skid_inValid;
logic              skid_inReady;
logic [DATA_W-1:0] skid_inData;

logic              skid_outValid;
logic              skid_outReady;
logic [DATA_W-1:0] skid_outData;

// 100 MHz 时钟
initial clk = 1'b0;
always #5 clk = ~clk;

//------------------------------------------------------------------------------
// 例化待测模块 DUT
//------------------------------------------------------------------------------
skidBuffer #(
    .DATA_W (DATA_W)
) u_dut (
    .clk           (clk),
    .rst_n         (rst_n),
    .skid_inValid  (skid_inValid),
    .skid_inReady  (skid_inReady),
    .skid_inData   (skid_inData),
    .skid_outValid (skid_outValid),
    .skid_outReady (skid_outReady),
    .skid_outData  (skid_outData)
);

//------------------------------------------------------------------------------
// SVA 协议断言（自动检查握手铁律）
//------------------------------------------------------------------------------
// 1. 复位期间 outValid 必须为 0
property p_reset_valid_low;
    @(posedge clk) !rst_n |-> (skid_outValid === 1'b0);
endproperty
a_reset_valid_low: assert property (p_reset_valid_low)
    else $error("[SVA FAIL] outValid must be 0 during reset!");

// 2. 反压时（outValid=1 && outReady=0），下一拍 outValid 必须保持为 1
property p_valid_hold;
    @(posedge clk) disable iff (!rst_n)
    (skid_outValid && !skid_outReady) |=> skid_outValid;
endproperty
a_valid_hold: assert property (p_valid_hold)
    else $error("[SVA FAIL] outValid dropped while outReady was 0!");

// 3. 反压时（outValid=1 && outReady=0），下一拍 outData 必须保持不变
property p_data_stable;
    @(posedge clk) disable iff (!rst_n)
    (skid_outValid && !skid_outReady) |=> $stable(skid_outData);
endproperty
a_data_stable: assert property (p_data_stable)
    else $error("[SVA FAIL] outData changed while outReady was 0!");

//------------------------------------------------------------------------------
// 记分牌（SV Queue 队列：上游握手入队，下游握手出队比对）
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
        if (skid_inValid && skid_inReady) begin
            exp_q.push_back(skid_inData);
            tx_cnt <= tx_cnt + 1;
        end
        if (skid_outValid && skid_outReady) begin
            if (exp_q.size() == 0) begin
                $error("[SB FAIL] Unexpected output 0x%08h when queue is empty!", skid_outData);
                err_cnt <= err_cnt + 1;
            end
            else begin
                logic [DATA_W-1:0] exp_d;
                exp_d = exp_q.pop_front();
                if (skid_outData !== exp_d) begin
                    $error("[SB FAIL] Data mismatch! exp=0x%08h got=0x%08h", exp_d, skid_outData);
                    err_cnt <= err_cnt + 1;
                end
            end
            rx_cnt <= rx_cnt + 1;
        end
    end
end

//------------------------------------------------------------------------------
// 测试激励：1. 单拍测试  2. 满速零气泡流水  3. 连续刹车反压  4. 随机压力测试
//------------------------------------------------------------------------------
task automatic send_one(input logic [DATA_W-1:0] d);
    skid_inValid <= 1'b1;
    skid_inData  <= d;
    do @(posedge clk); while (!skid_inReady);
    skid_inValid <= 1'b0;
endtask

initial begin
    rst_n         = 1'b0;
    skid_inValid  = 1'b0;
    skid_inData   = '0;
    skid_outReady = 1'b0;

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 单拍直通测试
    $display("--- Case 1: Single beat ---");
    skid_outReady <= 1'b1;
    send_one(32'hDEAD_BEEF);
    repeat (3) @(posedge clk);

    // Case 2: 满速零气泡连续发送 16 拍
    $display("--- Case 2: Full-throughput back-to-back (16 beats) ---");
    skid_outReady <= 1'b1;
    for (int i = 0; i < 16; i++) begin
        skid_inValid <= 1'b1;
        skid_inData  <= 32'h1000_0000 + i;
        do @(posedge clk); while (!skid_inReady);
    end
    skid_inValid <= 1'b0;
    repeat (4) @(posedge clk);

    // Case 3: 突然刹车反压 5 拍（触发 EMPTY->BUSY->FULL 完整路径）
    $display("--- Case 3: Sudden backpressure stall ---");
    skid_outReady <= 1'b0;
    for (int i = 0; i < 4; i++) begin
        skid_inValid <= 1'b1;
        skid_inData  <= 32'h2000_0000 + i;
        @(posedge clk);
        if (!skid_inReady) begin
            // 上游被刹停后，保持 VALID 和 DATA 不变，等待 5 拍后下游恢复
            repeat (5) @(posedge clk);
            skid_outReady <= 1'b1;
            do @(posedge clk); while (!skid_inReady);
        end
    end
    skid_inValid  <= 1'b0;
    skid_outReady <= 1'b1;
    repeat (6) @(posedge clk);

    // Case 4: 200 拍随机激励 + 随机反压并发压测
    $display("--- Case 4: Random valid & random ready stress (200 cycles) ---");
    fork
        begin : drv_in
            int sent;
            sent = 0;
            while (sent < 100) begin
                if ($urandom_range(0, 1)) begin
                    skid_inValid <= 1'b1;
                    skid_inData  <= 32'hA000_0000 + sent;
                    do @(posedge clk); while (!skid_inReady);
                    sent++;
                end
                else begin
                    skid_inValid <= 1'b0;
                    @(posedge clk);
                end
            end
            skid_inValid <= 1'b0;
        end
        begin : drv_out
            repeat (260) begin
                skid_outReady <= $urandom_range(0, 1);
                @(posedge clk);
            end
            skid_outReady <= 1'b1;
        end
    join

    // 等待队列排空
    repeat (10) @(posedge clk);

    if (exp_q.size() != 0) begin
        $error("[FINAL FAIL] %0d items stuck in buffer!", exp_q.size());
    end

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
