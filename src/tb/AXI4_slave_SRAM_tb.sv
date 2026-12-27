`timescale 1ns/1ps

//==============================================================================
// Module  : AXI4_slave_SRAM_tb
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: AXI4_slave_SRAM + SRAM_dp_mem 自动化验证平台（含 SVA 断言与突发测试）
//==============================================================================
module AXI4_slave_SRAM_tb
    import AXI4_common_pkg::*;
;

localparam int MEM_ADDR_W = 10;
localparam int MEM_DEPTH  = 1 << MEM_ADDR_W;
localparam int ADDR_LSB   = $clog2(AXI4_STRB_W);

logic                    clk;
logic                    rst_n;

// AXI4 通道信号
axi4_aw_t                AXI4_SRAM_AW;
logic                    AXI4_SRAM_AWVALID;
logic                    AXI4_SRAM_AWREADY;

axi4_w_t                 AXI4_SRAM_W;
logic                    AXI4_SRAM_WVALID;
logic                    AXI4_SRAM_WREADY;

axi4_b_t                 AXI4_SRAM_B;
logic                    AXI4_SRAM_BVALID;
logic                    AXI4_SRAM_BREADY;

axi4_ar_t                AXI4_SRAM_AR;
logic                    AXI4_SRAM_ARVALID;
logic                    AXI4_SRAM_ARREADY;

axi4_r_t                 AXI4_SRAM_R;
logic                    AXI4_SRAM_RVALID;
logic                    AXI4_SRAM_RREADY;

// 参考金标准存储模型（按字节记录期望值）
logic [7:0]              ref_mem [0:(MEM_DEPTH*AXI4_STRB_W)-1];
int unsigned             err_cnt;
int unsigned             chk_err_cnt;
int unsigned             wr_txn_cnt;
int unsigned             rd_txn_cnt;

initial clk = 1'b0;
always #5 clk = ~clk;

//------------------------------------------------------------------------------
// 例化完整 AXI4_slave_SRAM（内部已封装 AXI4_slave_interface + SRAM_dp_mem）
//------------------------------------------------------------------------------
AXI4_slave_SRAM #(
    .MEM_ADDR_W               (MEM_ADDR_W)
) u_dut (
    .clk                      (clk),
    .rst_n                    (rst_n),
    .AXI4_SRAM_AW             (AXI4_SRAM_AW),
    .AXI4_SRAM_AWVALID        (AXI4_SRAM_AWVALID),
    .AXI4_SRAM_AWREADY        (AXI4_SRAM_AWREADY),
    .AXI4_SRAM_W              (AXI4_SRAM_W),
    .AXI4_SRAM_WVALID         (AXI4_SRAM_WVALID),
    .AXI4_SRAM_WREADY         (AXI4_SRAM_WREADY),
    .AXI4_SRAM_B              (AXI4_SRAM_B),
    .AXI4_SRAM_BVALID         (AXI4_SRAM_BVALID),
    .AXI4_SRAM_BREADY         (AXI4_SRAM_BREADY),
    .AXI4_SRAM_AR             (AXI4_SRAM_AR),
    .AXI4_SRAM_ARVALID        (AXI4_SRAM_ARVALID),
    .AXI4_SRAM_ARREADY        (AXI4_SRAM_ARREADY),
    .AXI4_SRAM_R              (AXI4_SRAM_R),
    .AXI4_SRAM_RVALID         (AXI4_SRAM_RVALID),
    .AXI4_SRAM_RREADY         (AXI4_SRAM_RREADY)
);

//------------------------------------------------------------------------------
// 挂载可复用 AXI4 五通道被动协议探针（Case 8 会故意注入跨 4KB 错误，故 CHECK_4KB=0）
//------------------------------------------------------------------------------
AXI4_protocol_chk #(
    .NAME                     ("SRAM_SLAVE_CHK"),
    .CHECK_4KB                (1'b0)
) u_protocol_chk (
    .clk                      (clk),
    .rst_n                    (rst_n),
    .AXI4_protocolChk_AW      (AXI4_SRAM_AW),
    .AXI4_protocolChk_AWVALID (AXI4_SRAM_AWVALID),
    .AXI4_protocolChk_AWREADY (AXI4_SRAM_AWREADY),
    .AXI4_protocolChk_W       (AXI4_SRAM_W),
    .AXI4_protocolChk_WVALID  (AXI4_SRAM_WVALID),
    .AXI4_protocolChk_WREADY  (AXI4_SRAM_WREADY),
    .AXI4_protocolChk_B       (AXI4_SRAM_B),
    .AXI4_protocolChk_BVALID  (AXI4_SRAM_BVALID),
    .AXI4_protocolChk_BREADY  (AXI4_SRAM_BREADY),
    .AXI4_protocolChk_AR      (AXI4_SRAM_AR),
    .AXI4_protocolChk_ARVALID (AXI4_SRAM_ARVALID),
    .AXI4_protocolChk_ARREADY (AXI4_SRAM_ARREADY),
    .AXI4_protocolChk_R       (AXI4_SRAM_R),
    .AXI4_protocolChk_RVALID  (AXI4_SRAM_RVALID),
    .AXI4_protocolChk_RREADY  (AXI4_SRAM_RREADY),
    .AXI4_protocolChk_errCnt  (chk_err_cnt)
);

//------------------------------------------------------------------------------
// 辅助任务：发起一次 AXI4 写突发，并同步更新 ref_mem
//------------------------------------------------------------------------------
task automatic do_write(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size,
    input logic [1:0]             burst,
    input logic [AXI4_STRB_W-1:0] first_strb,
    input bit                     early_wvalid,
    input bit                     rand_stall
);
    logic [31:0] cur_addr;
    logic [31:0] wdata;
    logic [3:0]  wstrb;
    int          word_base;

    cur_addr = addr;

    // 测试特殊场景：WVALID 比 AWVALID 提前 2 拍拉高（按 AXI4 协议，提前拉高时即送出首拍合法数据并保持稳定）
    if (early_wvalid) begin
        wdata            = 32'h5A00_0000 | ((wr_txn_cnt & 8'hFF) << 12) | id;
        AXI4_SRAM_W      <= '{data: wdata, strb: first_strb, last: (beats == 1)};
        AXI4_SRAM_WVALID <= 1'b1;
        repeat (2) @(posedge clk);
    end

    // 1. 发 AW
    AXI4_SRAM_AW      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: burst, lock: 1'b0, cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_AWVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_AWREADY);
    AXI4_SRAM_AWVALID <= 1'b0;

    // 2. 发 beats 拍 W
    for (int i = 0; i < beats; i++) begin
        if (!(early_wvalid && i == 0)) begin
            if (rand_stall && $urandom_range(0, 1)) begin
                AXI4_SRAM_WVALID <= 1'b0;
                @(posedge clk);
            end
        end
        wdata = 32'h5A00_0000 | ((wr_txn_cnt & 8'hFF) << 12) | ((i & 8'hFF) << 4) | id;
        wstrb = (i == 0) ? first_strb : 4'hF;

        AXI4_SRAM_W      <= '{data: wdata, strb: wstrb, last: (i == beats - 1)};
        AXI4_SRAM_WVALID <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_WREADY);

        // 同步更新金标准参考内存
        word_base = cur_addr[ADDR_LSB +: MEM_ADDR_W] * AXI4_STRB_W;
        for (int b = 0; b < AXI4_STRB_W; b++) begin
            if (wstrb[b]) begin
                ref_mem[word_base + b] = wdata[b*8 +: 8];
            end
        end
        cur_addr = axi4_next_addr(cur_addr, size, 8'(beats - 1), burst);
    end
    AXI4_SRAM_WVALID <= 1'b0;

    // 3. 收 B 响应
    if (rand_stall) begin
        AXI4_SRAM_BREADY <= 1'b0;
        repeat ($urandom_range(1, 3)) @(posedge clk);
    end
    AXI4_SRAM_BREADY <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_BVALID);

    if (AXI4_SRAM_B.id !== id) begin
        $error("[WR FAIL] BID mismatch! exp=0x%0h got=0x%0h", id, AXI4_SRAM_B.id);
        err_cnt++;
    end
    if (axi4_resp_e'(AXI4_SRAM_B.resp) !== AXI4_RESP_OKAY) begin
        $error("[WR FAIL] BRESP not OKAY! got=2'b%02b", AXI4_SRAM_B.resp);
        err_cnt++;
    end
    AXI4_SRAM_BREADY <= 1'b0;
    wr_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：发起一次 AXI4 读突发，并与 ref_mem 逐拍精确比对
//------------------------------------------------------------------------------
task automatic do_read(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size,
    input logic [1:0]             burst,
    input bit                     rand_stall
);
    logic [31:0] cur_addr;
    logic [31:0] exp_data;
    int          word_base;

    cur_addr = addr;

    // 1. 发 AR
    AXI4_SRAM_AR      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: burst, lock: 1'b0, cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_ARVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_ARREADY);
    AXI4_SRAM_ARVALID <= 1'b0;

    // 2. 收 beats 拍 R
    for (int i = 0; i < beats; i++) begin
        if (rand_stall) begin
            AXI4_SRAM_RREADY <= 1'b0;
            repeat ($urandom_range(0, 3)) @(posedge clk);
        end
        AXI4_SRAM_RREADY <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_RVALID);

        word_base = cur_addr[ADDR_LSB +: MEM_ADDR_W] * AXI4_STRB_W;
        for (int b = 0; b < AXI4_STRB_W; b++) begin
            exp_data[b*8 +: 8] = ref_mem[word_base + b];
        end

        if (AXI4_SRAM_R.id !== id) begin
            $error("[RD FAIL] Beat %0d RID mismatch! exp=0x%0h got=0x%0h", i, id, AXI4_SRAM_R.id);
            err_cnt++;
        end
        if (AXI4_SRAM_R.data !== exp_data) begin
            $error("[RD FAIL] Beat %0d @0x%08h RDATA mismatch! exp=0x%08h got=0x%08h",
                   i, cur_addr, exp_data, AXI4_SRAM_R.data);
            err_cnt++;
        end
        if (axi4_resp_e'(AXI4_SRAM_R.resp) !== AXI4_RESP_OKAY) begin
            $error("[RD FAIL] Beat %0d RRESP not OKAY! got=2'b%02b", i, AXI4_SRAM_R.resp);
            err_cnt++;
        end
        if (AXI4_SRAM_R.last !== (i == beats - 1)) begin
            $error("[RD FAIL] Beat %0d RLAST mismatch! exp=%0b got=%0b",
                   i, (i == beats - 1), AXI4_SRAM_R.last);
            err_cnt++;
        end
        cur_addr = axi4_next_addr(cur_addr, size, 8'(beats - 1), burst);
    end
    AXI4_SRAM_RREADY <= 1'b0;
    rd_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：发起一次预期返回 SLVERR 的非法写突发（验证不污染内存且返回 SLVERR）
//------------------------------------------------------------------------------
task automatic do_write_err(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size,
    input logic [1:0]             burst
);
    // 1. 发非法 AW
    AXI4_SRAM_AW      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: burst, lock: 1'b0, cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_AWVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_AWREADY);
    AXI4_SRAM_AWVALID <= 1'b0;

    // 2. 发完所有 W 拍（总线必须照常消化完直到 WLAST，且不能写入 SRAM）
    for (int i = 0; i < beats; i++) begin
        AXI4_SRAM_W      <= '{data: 32'hDEAD_C0DE, strb: 4'hF, last: (i == beats - 1)};
        AXI4_SRAM_WVALID <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_WREADY);
    end
    AXI4_SRAM_WVALID <= 1'b0;

    // 3. 收 B 响应，必须为 SLVERR
    AXI4_SRAM_BREADY <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_BVALID);

    if (AXI4_SRAM_B.id !== id) begin
        $error("[WR ERR FAIL] BID mismatch! exp=0x%0h got=0x%0h", id, AXI4_SRAM_B.id);
        err_cnt++;
    end
    if (axi4_resp_e'(AXI4_SRAM_B.resp) !== AXI4_RESP_SLVERR) begin
        $error("[WR ERR FAIL] Expected SLVERR! got=2'b%02b", AXI4_SRAM_B.resp);
        err_cnt++;
    end
    AXI4_SRAM_BREADY <= 1'b0;
    wr_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：发起一次预期返回 SLVERR 的非法读突发（验证吐完所有拍、数据为 0 且返回 SLVERR）
//------------------------------------------------------------------------------
task automatic do_read_err(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size,
    input logic [1:0]             burst
);
    // 1. 发非法 AR
    AXI4_SRAM_AR      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: burst, lock: 1'b0, cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_ARVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_ARREADY);
    AXI4_SRAM_ARVALID <= 1'b0;

    // 2. 收完 beats 拍 R，每拍都必须为 SLVERR + 数据 0 + 末拍 RLAST
    for (int i = 0; i < beats; i++) begin
        AXI4_SRAM_RREADY <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_RVALID);

        if (AXI4_SRAM_R.id !== id) begin
            $error("[RD ERR FAIL] Beat %0d RID mismatch! exp=0x%0h got=0x%0h", i, id, AXI4_SRAM_R.id);
            err_cnt++;
        end
        if (AXI4_SRAM_R.data !== '0) begin
            $error("[RD ERR FAIL] Beat %0d RDATA not zero! got=0x%08h", i, AXI4_SRAM_R.data);
            err_cnt++;
        end
        if (axi4_resp_e'(AXI4_SRAM_R.resp) !== AXI4_RESP_SLVERR) begin
            $error("[RD ERR FAIL] Beat %0d Expected SLVERR! got=2'b%02b", i, AXI4_SRAM_R.resp);
            err_cnt++;
        end
        if (AXI4_SRAM_R.last !== (i == beats - 1)) begin
            $error("[RD ERR FAIL] Beat %0d RLAST mismatch! exp=%0b got=%0b",
                   i, (i == beats - 1), AXI4_SRAM_R.last);
            err_cnt++;
        end
    end
    AXI4_SRAM_RREADY <= 1'b0;
    rd_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：独占读（ARLOCK=1，校验返回 EXOKAY 且数据与 ref_mem 一致）
//------------------------------------------------------------------------------
task automatic do_excl_read(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size
);
    logic [31:0] cur_addr;
    logic [31:0] exp_data;
    int          word_base;

    cur_addr = addr;

    AXI4_SRAM_AR      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: AXI4_BURST_INCR, lock: AXI4_LOCK_EXCL,
                           cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_ARVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_ARREADY);
    AXI4_SRAM_ARVALID <= 1'b0;

    for (int i = 0; i < beats; i++) begin
        AXI4_SRAM_RREADY <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_RVALID);

        word_base = cur_addr[ADDR_LSB +: MEM_ADDR_W] * AXI4_STRB_W;
        for (int b = 0; b < AXI4_STRB_W; b++) begin
            exp_data[b*8 +: 8] = ref_mem[word_base + b];
        end

        if (AXI4_SRAM_R.id !== id) begin
            $error("[EXCL RD FAIL] Beat %0d RID mismatch! exp=0x%0h got=0x%0h", i, id, AXI4_SRAM_R.id);
            err_cnt++;
        end
        if (AXI4_SRAM_R.data !== exp_data) begin
            $error("[EXCL RD FAIL] Beat %0d @0x%08h RDATA mismatch! exp=0x%08h got=0x%08h",
                   i, cur_addr, exp_data, AXI4_SRAM_R.data);
            err_cnt++;
        end
        if (axi4_resp_e'(AXI4_SRAM_R.resp) !== AXI4_RESP_EXOKAY) begin
            $error("[EXCL RD FAIL] Beat %0d Expected EXOKAY! got=2'b%02b", i, AXI4_SRAM_R.resp);
            err_cnt++;
        end
        if (AXI4_SRAM_R.last !== (i == beats - 1)) begin
            $error("[EXCL RD FAIL] Beat %0d RLAST mismatch!", i);
            err_cnt++;
        end
        cur_addr = axi4_next_addr(cur_addr, size, 8'(beats - 1), AXI4_BURST_INCR);
    end
    AXI4_SRAM_RREADY <= 1'b0;
    rd_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 辅助任务：独占写（AWLOCK=1，按 expect_pass 校验 EXOKAY/OKAY，仅成功时更新 ref_mem）
//------------------------------------------------------------------------------
task automatic do_excl_write(
    input logic [AXI4_ID_W-1:0]   id,
    input logic [AXI4_ADDR_W-1:0] addr,
    input int                     beats,
    input logic [2:0]             size,
    input logic [31:0]            base_data,
    input bit                     expect_pass
);
    logic [31:0] cur_addr;
    logic [31:0] wdata;
    int          word_base;
    axi4_resp_e  exp_resp;

    cur_addr = addr;
    exp_resp = expect_pass ? AXI4_RESP_EXOKAY : AXI4_RESP_OKAY;

    AXI4_SRAM_AW      <= '{id: id, addr: addr, len: 8'(beats - 1), size: size,
                           burst: AXI4_BURST_INCR, lock: AXI4_LOCK_EXCL,
                           cache: '0, prot: '0, qos: '0, region: '0};
    AXI4_SRAM_AWVALID <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_AWREADY);
    AXI4_SRAM_AWVALID <= 1'b0;

    for (int i = 0; i < beats; i++) begin
        wdata            = base_data + i;
        AXI4_SRAM_W      <= '{data: wdata, strb: 4'hF, last: (i == beats - 1)};
        AXI4_SRAM_WVALID <= 1'b1;
        do @(posedge clk); while (!AXI4_SRAM_WREADY);

        if (expect_pass) begin
            word_base = cur_addr[ADDR_LSB +: MEM_ADDR_W] * AXI4_STRB_W;
            for (int b = 0; b < AXI4_STRB_W; b++) begin
                ref_mem[word_base + b] = wdata[b*8 +: 8];
            end
        end
        cur_addr = axi4_next_addr(cur_addr, size, 8'(beats - 1), AXI4_BURST_INCR);
    end
    AXI4_SRAM_WVALID <= 1'b0;

    AXI4_SRAM_BREADY <= 1'b1;
    do @(posedge clk); while (!AXI4_SRAM_BVALID);

    if (AXI4_SRAM_B.id !== id) begin
        $error("[EXCL WR FAIL] BID mismatch! exp=0x%0h got=0x%0h", id, AXI4_SRAM_B.id);
        err_cnt++;
    end
    if (axi4_resp_e'(AXI4_SRAM_B.resp) !== exp_resp) begin
        $error("[EXCL WR FAIL] ID=0x%0h @0x%08h BRESP mismatch! exp=2'b%02b got=2'b%02b",
               id, addr, exp_resp, AXI4_SRAM_B.resp);
        err_cnt++;
    end
    AXI4_SRAM_BREADY <= 1'b0;
    wr_txn_cnt++;
endtask

//------------------------------------------------------------------------------
// 主测试流程
//------------------------------------------------------------------------------
initial begin
    rst_n             = 1'b0;
    AXI4_SRAM_AW      = '0;
    AXI4_SRAM_AWVALID = 1'b0;
    AXI4_SRAM_W       = '0;
    AXI4_SRAM_WVALID  = 1'b0;
    AXI4_SRAM_BREADY  = 1'b0;
    AXI4_SRAM_AR      = '0;
    AXI4_SRAM_ARVALID = 1'b0;
    AXI4_SRAM_RREADY  = 1'b0;
    err_cnt           = 0;
    wr_txn_cnt        = 0;
    rd_txn_cnt        = 0;

    // 初始化 SRAM 与参考内存为全 0
    for (int i = 0; i < MEM_DEPTH; i++) begin
        u_dut.u_sram_mem.mem[i] = '0;
    end
    for (int i = 0; i < MEM_DEPTH * AXI4_STRB_W; i++) begin
        ref_mem[i] = 8'h00;
    end

    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Case 1: 单拍写 & 单拍读
    $display("--- Case 1: Single-beat write & read ---");
    do_write(4'h1, 32'h0000_0000, 1, 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b0, 1'b0);
    do_read (4'h1, 32'h0000_0000, 1, 3'd2, AXI4_BURST_INCR, 1'b0);

    // Case 2: INCR 多拍突发读写（8 拍，带随机反压）
    $display("--- Case 2: INCR 8-beat burst with backpressure ---");
    do_write(4'h2, 32'h0000_0040, 8, 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b0, 1'b1);
    do_read (4'h2, 32'h0000_0040, 8, 3'd2, AXI4_BURST_INCR, 1'b1);

    // Case 3: WRAP 回绕突发（16B 边界 0x100~0x10F，从 0x108 起写 4 拍 -> 0x108, 0x10C, 0x100, 0x104）
    $display("--- Case 3: WRAP 4-beat burst ---");
    do_write(4'h3, 32'h0000_0108, 4, 3'd2, AXI4_BURST_WRAP, 4'b1111, 1'b0, 1'b1);
    do_read (4'h3, 32'h0000_0100, 4, 3'd2, AXI4_BURST_INCR, 1'b1); // 用 INCR 顺序读回核对回绕位置！
    do_read (4'h3, 32'h0000_0108, 4, 3'd2, AXI4_BURST_WRAP, 1'b1); // 再用 WRAP 读回核对！

    // Case 4: FIXED 固定地址突发（4 拍写同一字，读回必等于最后 1 拍）
    $display("--- Case 4: FIXED 4-beat burst ---");
    do_write(4'h4, 32'h0000_0200, 4, 3'd2, AXI4_BURST_FIXED, 4'b1111, 1'b0, 1'b0);
    do_read (4'h4, 32'h0000_0200, 4, 3'd2, AXI4_BURST_FIXED, 1'b1);

    // Case 5: 非对齐首拍 + WSTRB 字节掩码（先写满 0x300~0x307，再从 0x301 用 strb=4'b1110 写 2 拍）
    $display("--- Case 5: Unaligned address + WSTRB byte mask ---");
    do_write(4'h5, 32'h0000_0300, 2, 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b0, 1'b0);
    do_write(4'h6, 32'h0000_0301, 2, 3'd2, AXI4_BURST_INCR, 4'b1110, 1'b0, 1'b0);
    do_read (4'h6, 32'h0000_0300, 2, 3'd2, AXI4_BURST_INCR, 1'b0);
    do_read (4'h7, 32'h0000_0301, 2, 3'd2, AXI4_BURST_INCR, 1'b1);

    // Case 6: WVALID 比 AWVALID 提前拉高（检验不会误写旧地址！）
    $display("--- Case 6: Early WVALID before AWVALID ---");
    do_write(4'h8, 32'h0000_0400, 4, 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b1, 1'b1);
    do_read (4'h8, 32'h0000_0300, 2, 3'd2, AXI4_BURST_INCR, 1'b0); // 确认旧地址 0x300 没被污染！
    do_read (4'h8, 32'h0000_0400, 4, 3'd2, AXI4_BURST_INCR, 1'b0);

    // Case 7: 读写并发压测（写高半区 0x800~0xBFF，同时读低半区 0x000~0x3FF，随机反压）
    $display("--- Case 7: Concurrent R/W random stress (16 WR + 16 RD) ---");
    fork
        begin
            for (int t = 0; t < 16; t++) begin
                do_write(AXI4_ID_W'($urandom_range(0, 15)), 32'h0000_0800 + (t * 32),
                         $urandom_range(1, 8), 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b0, 1'b1);
            end
        end
        begin
            for (int t = 0; t < 16; t++) begin
                do_read(AXI4_ID_W'($urandom_range(0, 15)), 32'h0000_0040,
                        $urandom_range(1, 8), 3'd2, AXI4_BURST_INCR, 1'b1);
            end
        end
    join
    // 并发写完后再统一读回高半区校验
    for (int t = 0; t < 16; t++) begin
        do_read(4'hF, 32'h0000_0800 + (t * 32), 8, 3'd2, AXI4_BURST_INCR, 1'b0);
    end

    // Case 8: 协议错误防呆（SLVERR + 写屏蔽不污染内存 + 不卡死总线）
    $display("--- Case 8: Protocol error defense (SLVERR checks) ---");
    // 8.1 保留突发编码 burst=2'b11
    do_write_err(4'h9, 32'h0000_0000, 2, 3'd2, 2'b11);
    do_read_err (4'h9, 32'h0000_0000, 2, 3'd2, 2'b11);
    // 8.2 超宽传输 size=3'd3 (8B > 4B 总线宽)
    do_write_err(4'hA, 32'h0000_0000, 1, 3'd3, AXI4_BURST_INCR);
    do_read_err (4'hA, 32'h0000_0000, 1, 3'd3, AXI4_BURST_INCR);
    // 8.3 INCR 跨 4 KB 边界 (0x0FF8 起 4 拍 -> 跨越 0x1000)
    do_write_err(4'hB, 32'h0000_0FF8, 4, 3'd2, AXI4_BURST_INCR);
    do_read_err (4'hB, 32'h0000_0FF8, 4, 3'd2, AXI4_BURST_INCR);
    // 8.4 非法 WRAP 长度 (5 拍, len=4 不在 {1,3,7,15})
    do_write_err(4'hC, 32'h0000_0000, 5, 3'd2, AXI4_BURST_WRAP);
    do_read_err (4'hC, 32'h0000_0000, 5, 3'd2, AXI4_BURST_WRAP);
    // 8.5 确认 0x0000 地址数据未被上面任何非法写污染，且出错后正常读立即可恢复！
    do_read     (4'h1, 32'h0000_0000, 1, 3'd2, AXI4_BURST_INCR, 1'b0);

    // Case 9: 独占访问全场景（AXI4_EAMonitor）
    $display("--- Case 9: Exclusive access (EAMonitor full suite) ---");
    // 9.1 正常独占读 -> 独占写 -> 复读校验
    do_excl_read (4'h1, 32'h0000_0500, 1, 3'd2);
    do_excl_write(4'h1, 32'h0000_0500, 1, 3'd2, 32'h1111_2222, 1'b1);
    do_read      (4'h1, 32'h0000_0500, 1, 3'd2, AXI4_BURST_INCR, 1'b0);

    // 9.2 双 ID 抢同一地址锁 + 无关 ID 互不干扰
    do_excl_read (4'h2, 32'h0000_0510, 1, 3'd2); // ID=2 监视 0x510
    do_excl_read (4'h3, 32'h0000_0510, 1, 3'd2); // ID=3 也监视 0x510
    do_excl_read (4'h4, 32'h0000_0540, 1, 3'd2); // ID=4 监视无关地址 0x540
    do_excl_write(4'h2, 32'h0000_0510, 1, 3'd2, 32'hAAAA_BBBB, 1'b1); // ID=2 抢锁成功 -> EXOKAY
    do_excl_write(4'h3, 32'h0000_0510, 1, 3'd2, 32'hBAD0_BAD0, 1'b0); // ID=3 抢锁失败 -> OKAY + 禁写
    do_excl_write(4'h4, 32'h0000_0540, 1, 3'd2, 32'h4444_5555, 1'b1); // ID=4 不受影响 -> EXOKAY
    do_read      (4'h2, 32'h0000_0510, 1, 3'd2, AXI4_BURST_INCR, 1'b0); // 确认仍是 0xAAAA_BBBB
    do_read      (4'h4, 32'h0000_0540, 1, 3'd2, AXI4_BURST_INCR, 1'b0); // 确认是 0x4444_5555

    // 9.3 普通 INCR 突发写覆盖监视地址 -> 触发区间碰撞作废
    do_excl_read (4'h5, 32'h0000_0528, 1, 3'd2); // ID=5 监视 0x528
    do_write     (4'h6, 32'h0000_0520, 8, 3'd2, AXI4_BURST_INCR, 4'b1111, 1'b0, 1'b0); // 写 0x520~0x53F
    do_excl_write(4'h5, 32'h0000_0528, 1, 3'd2, 32'hBAD1_BAD1, 1'b0); // 被覆盖 -> 必须失败 OKAY
    do_read      (4'h5, 32'h0000_0528, 1, 3'd2, AXI4_BURST_INCR, 1'b0); // 确认数据未被 0xBAD1_BAD1 篡改

    // 9.4 未先独占读直接发独占写 -> 必须失败 OKAY 且不写内存
    do_excl_write(4'h7, 32'h0000_0550, 1, 3'd2, 32'hBAD2_BAD2, 1'b0);
    do_read      (4'h7, 32'h0000_0550, 1, 3'd2, AXI4_BURST_INCR, 1'b0);

    // 9.5 同一 ID 连续两次独占写（凭证消费检查）-> 第二次必须失败 OKAY
    do_excl_write(4'h1, 32'h0000_0500, 1, 3'd2, 32'hBAD3_BAD3, 1'b0);
    do_read      (4'h1, 32'h0000_0500, 1, 3'd2, AXI4_BURST_INCR, 1'b0);

    // 9.6 多拍独占突发（16B 对齐 4 拍）
    do_excl_read (4'h8, 32'h0000_0580, 4, 3'd2);
    do_excl_write(4'h8, 32'h0000_0580, 4, 3'd2, 32'h8800_0000, 1'b1);
    do_read      (4'h8, 32'h0000_0580, 4, 3'd2, AXI4_BURST_INCR, 1'b0);

    repeat (4) @(posedge clk);

    $display("=============================================");
    $display("WR_TXNS=%0d  RD_TXNS=%0d  TB_ERR=%0d  CHK_ERR=%0d",
             wr_txn_cnt, rd_txn_cnt, err_cnt, chk_err_cnt);
    if (err_cnt == 0 && chk_err_cnt == 0) begin
        $display("RESULT: PASS");
    end
    else begin
        $display("RESULT: FAIL");
    end
    $display("=============================================");
    $finish;
end

endmodule
