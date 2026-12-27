//==============================================================================
// Module  : asyncFifo_fwft
// Author  : FeelinGood
// Date    : 2026-12-26
// Function: 通用跨时钟域异步首字直通 FIFO（Gray Code CDC + FWFT）
//           - 格雷码读写指针 + 两级触发器同步，支持任意不同频率读写时钟域
//           - 采用标准 Valid/Ready 握手接口，适合后续跨时钟域（CDC）场景直接复用
//           - 满时不直通（inReady = !wr_full），杜绝跨钟域组合路径
//==============================================================================
module asyncFifo_fwft #(
    parameter int DATA_W = 32,
    parameter int DEPTH  = 16   // 必须为 2 的幂次且 >= 4（如 4, 8, 16, 32）
) (
    // 写时钟域（上游写入侧，标准 Valid/Ready 握手）
    input  logic              wr_clk,
    input  logic              wr_rst_n,
    input  logic              afifo_inValid,
    output logic              afifo_inReady,
    input  logic [DATA_W-1:0] afifo_inData,

    // 读时钟域（下游读出侧，FWFT 首字直通）
    input  logic              rd_clk,
    input  logic              rd_rst_n,
    output logic              afifo_outValid,
    input  logic              afifo_outReady,
    output logic [DATA_W-1:0] afifo_outData
);

localparam int PTR_W = $clog2(DEPTH);

//------------------------------------------------------------------------------
// 存储阵列与二进制 / 格雷码指针（最高位用于圈计数）
//------------------------------------------------------------------------------
logic [DATA_W-1:0]  mem [0:DEPTH-1];

// 写时钟域信号
logic [PTR_W:0]     pwr_bin;
logic [PTR_W:0]     pwr_bin_next;
logic [PTR_W:0]     pwr_grey;
logic [PTR_W:0]     pwr_grey_next;
logic [PTR_W:0]     prd_grey_d;
logic [PTR_W:0]     prd_grey_dd;
logic               wr_full;
logic               wr_full_next;
logic               wr_fire;

// 读时钟域信号
logic [PTR_W:0]     prd_bin;
logic [PTR_W:0]     prd_bin_next;
logic [PTR_W:0]     prd_grey;
logic [PTR_W:0]     prd_grey_next;
logic [PTR_W:0]     pwr_grey_d;
logic [PTR_W:0]     pwr_grey_dd;
logic               rd_empty;
logic               rd_empty_next;
logic               rd_fire;

//------------------------------------------------------------------------------
// 写时钟域（wr_clk）
//------------------------------------------------------------------------------
assign afifo_inReady = !wr_full;
assign wr_fire       = afifo_inValid && afifo_inReady;

assign pwr_bin_next  = pwr_bin + {{PTR_W{1'b0}}, wr_fire};
assign pwr_grey_next = pwr_bin_next ^ (pwr_bin_next >> 1);

// 格雷码写满判定：高两位相反，其余位相等
assign wr_full_next  = (pwr_grey_next == {~prd_grey_dd[PTR_W:PTR_W-1], prd_grey_dd[PTR_W-2:0]});

// 读指针格雷码同步到写时钟域（两级打拍）
always_ff @(posedge wr_clk or negedge wr_rst_n) begin
    if (!wr_rst_n) begin
        prd_grey_d  <= '0;
        prd_grey_dd <= '0;
    end
    else begin
        prd_grey_d  <= prd_grey;
        prd_grey_dd <= prd_grey_d;
    end
end

// 写指针更新、数据写入与满标志寄存
always_ff @(posedge wr_clk or negedge wr_rst_n) begin
    if (!wr_rst_n) begin
        pwr_bin  <= '0;
        pwr_grey <= '0;
        wr_full  <= 1'b0;
    end
    else begin
        if (wr_fire) begin
            mem[pwr_bin[PTR_W-1:0]] <= afifo_inData;
        end
        pwr_bin  <= pwr_bin_next;
        pwr_grey <= pwr_grey_next;
        wr_full  <= wr_full_next;
    end
end

//------------------------------------------------------------------------------
// 读时钟域（rd_clk）
//------------------------------------------------------------------------------
assign afifo_outValid = !rd_empty;
assign rd_fire        = afifo_outValid && afifo_outReady;

// FWFT 首字直通：写指针经过两拍 CDC 同步后 rd_empty 才拉低，此时 mem 数据早已稳定
assign afifo_outData  = mem[prd_bin[PTR_W-1:0]];

assign prd_bin_next   = prd_bin + {{PTR_W{1'b0}}, rd_fire};
assign prd_grey_next  = prd_bin_next ^ (prd_bin_next >> 1);

// 格雷码读空判定：完全相等
assign rd_empty_next  = (prd_grey_next == pwr_grey_dd);

// 写指针格雷码同步到读时钟域（两级打拍）
always_ff @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) begin
        pwr_grey_d  <= '0;
        pwr_grey_dd <= '0;
    end
    else begin
        pwr_grey_d  <= pwr_grey;
        pwr_grey_dd <= pwr_grey_d;
    end
end

// 读指针更新与空标志寄存
always_ff @(posedge rd_clk or negedge rd_rst_n) begin
    if (!rd_rst_n) begin
        prd_bin  <= '0;
        prd_grey <= '0;
        rd_empty <= 1'b1;
    end
    else begin
        prd_bin  <= prd_bin_next;
        prd_grey <= prd_grey_next;
        rd_empty <= rd_empty_next;
    end
end

endmodule
